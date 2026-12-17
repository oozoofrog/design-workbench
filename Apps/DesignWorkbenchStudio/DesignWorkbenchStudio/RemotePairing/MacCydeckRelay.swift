#if os(macOS)
import Darwin
import DesignWorkbenchSwiftailKit
import Foundation
import Network
import Security

/// Only the Studio instance holding hub.lock polls this private mailbox.
/// A request opens one temporary tailnet listener, never a LAN socket.
actor MacCydeckRelay {
    private let files: CydeckRelayFiles
    private var service: StudioTailnetHostService?
    private var session: Task<Void, Never>?

    init(supportRoot: URL) { files = CydeckRelayFiles(supportRoot: supportRoot) }

    func start(service: StudioTailnetHostService) {
        guard files.prepare() else { return }
        self.service = service
    }

    func stop() async {
        service = nil
        await cancel()
    }

    private func cancel() async {
        session?.cancel()
        await session?.value
        session = nil
        files.removeInvite()
        files.status("idle")
    }

    func poll() async {
        guard let service, let command = files.consume() else { return }
        await cancel()
        guard command == .start, self.service === service, !Task.isCancelled else { return }
        session = Task { await self.serve(service) }
    }

    private func serve(_ service: StudioTailnetHostService) async {
        defer { files.removeInvite() }
        do {
            try Task.checkCancellation()
            let ticket = try CydeckTicket()
            let listener = try await service.listenForCydeck()
            let deadline = ContinuousClock.now.advanced(by: .seconds(300))
            guard !Task.isCancelled, files.invite(host: listener.host, ticket: ticket) else {
                await listener.close()
                throw LiveRelayFailure.invalid
            }
            files.status("waiting")
            let expiry = Task {
                do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
                await listener.close()
            }
            var accepted: (any ByteStreamConnection)?
            while !Task.isCancelled, ContinuousClock.now < deadline, let peer = await listener.accept() {
                let limit = min(deadline, ContinuousClock.now.advanced(by: .seconds(5)))
                if await ticket.verify(peer, until: limit) {
                    accepted = peer
                    break
                }
                await peer.abort()
            }
            expiry.cancel()
            files.removeInvite()
            await listener.close()
            guard let accepted else {
                files.status(ContinuousClock.now >= deadline ? "expired" : "failed")
                return
            }
            do {
                try Task.checkCancellation()
                try await relay(accepted, ticket: ticket)
                await accepted.close()
                files.status("idle")
            } catch {
                await accepted.abort()
                throw error
            }
        } catch {
            files.status(Task.isCancelled ? "idle" : "failed")
        }
    }

    /// The ticket precedes the opaque application stream. No peer-supplied
    /// field can select another host, service, or port.
    private func relay(_ peer: any ByteStreamConnection, ticket: CydeckTicket) async throws {
        let tcp = NWProtocolTCP.Options()
        tcp.connectionTimeout = 5
        let parameters = NWParameters(tls: nil, tcp: tcp)
        parameters.requiredInterfaceType = .loopback
        let local = NWConnection(host: .ipv4(.loopback), port: 54751, using: parameters)
        local.stateUpdateHandler = { [weak local] state in
            if case .waiting = state { local?.cancel() }
        }
        local.start(queue: LiveRelayWire.queue)
        defer { local.cancel() }
        try await withTaskCancellationHandler {
            try await LiveRelayWire.send(Data(ticket.hex.utf8), to: local)
            files.status("connected")
            // One read followed by one awaited write per direction bounds queued
            // bytes. Either EOF ends the session and wakes the other direction.
            await withTaskGroup(of: Void.self) { group in
                group.addTask {
                    do {
                        while !Task.isCancelled, let bytes = try await peer.read(upTo: 65536), !bytes.isEmpty {
                            try await LiveRelayWire.send(Data(bytes), to: local)
                        }
                    } catch {}
                }
                group.addTask {
                    do {
                        while !Task.isCancelled {
                            let data = try await LiveRelayWire.read(local)
                            try await peer.write(Array(data))
                        }
                    } catch {}
                }
                await group.next()
                local.cancel()
                group.cancelAll()
                await peer.close()
            }
        } onCancel: {
            local.cancel()
        }
    }
}

struct CydeckTicket: Sendable {
    let hex: String

    init() throws {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw LiveRelayFailure.invalid
        }
        hex = RemotePairCrypto.hex(Data(bytes))
    }

    /// One deadline covers all fragments. Leave the next protocol byte unread.
    func verify(_ peer: any ByteStreamConnection, until deadline: ContinuousClock.Instant) async -> Bool {
        guard ContinuousClock.now < deadline, !Task.isCancelled else { return false }
        return await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                var input: [UInt8] = []
                do {
                    while input.count < 64 {
                        guard let part = try await peer.read(upTo: 64 - input.count), !part.isEmpty else { return false }
                        input += part
                    }
                } catch { return false }
                guard input.count == 64, !Task.isCancelled, ContinuousClock.now < deadline else { return false }
                var difference: UInt8 = 0
                for (actual, expected) in zip(input, hex.utf8) { difference |= actual ^ expected }
                return difference == 0
            }
            group.addTask {
                do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return false }
                await peer.abort()
                return false
            }
            defer { group.cancelAll() }
            return await group.next() ?? false
        }
    }
}

struct CydeckRelayFiles: Sendable {
    enum Command: String { case start, stop }
    private let root: URL
    private var request: URL { root.appendingPathComponent("request") }
    private var invitation: URL { root.appendingPathComponent("invite.json") }

    init(supportRoot: URL) {
        root = supportRoot.appendingPathComponent("cydeck-relay", isDirectory: true)
    }

    private var isPrivate: Bool {
        var info = stat()
        return lstat(root.path, &info) == 0 && info.st_uid == geteuid()
            && (info.st_mode & S_IFMT) == S_IFDIR && (info.st_mode & 0o777) == 0o700
    }

    func prepare() -> Bool {
        guard mkdir(root.path, 0o700) == 0 || errno == EEXIST, isPrivate else { return false }
        // A request left by an earlier Studio instance never opens a port at launch.
        unlink(request.path)
        removeInvite()
        status("idle")
        return true
    }

    func consume() -> Command? {
        guard isPrivate, access(request.path, F_OK) == 0 else { return nil }
        let item = root.appendingPathComponent(UUID().uuidString)
        guard rename(request.path, item.path) == 0 else { return nil }
        defer { unlink(item.path) }
        let fd = open(item.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
              info.st_uid == geteuid(), info.st_nlink == 1, (info.st_mode & 0o7777) == 0o600,
              (4...6).contains(info.st_size) else { return nil }
        var bytes = [UInt8](repeating: 0, count: Int(info.st_size))
        let n = bytes.withUnsafeMutableBytes { read(fd, $0.baseAddress!, $0.count) }
        guard n == bytes.count else { return nil }
        if bytes.last == 10 { bytes.removeLast() }
        let command = Command(rawValue: String(decoding: bytes, as: UTF8.self))
        // Never arm a delayed request after wake. A stop remains valid at any age.
        if command == .start, abs(Date().timeIntervalSince1970 - Double(info.st_mtimespec.tv_sec)) >= 20 {
            return nil
        }
        return command
    }

    func invite(host: String, ticket: CydeckTicket) -> Bool {
        struct Invitation: Encodable {
            let host, ticket: String
            let port = StudioCydeckListener.port
            let expiresAt = Date().addingTimeInterval(300)
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard isPrivate, LiveRelayOffer(host: host, ticket: ticket.hex) != nil,
              let data = try? encoder.encode(Invitation(host: host, ticket: ticket.hex)) else { return false }
        return RemotePairFiles.writeAtomically(data, to: invitation)
    }

    func removeInvite() {
        if isPrivate { unlink(invitation.path) }
    }

    func status(_ state: String) {
        struct Status: Encodable { let state: String; let pid = getpid() }
        guard isPrivate, let data = try? JSONEncoder().encode(Status(state: state)) else { return }
        RemotePairFiles.writeAtomically(data, to: root.appendingPathComponent("status.json"))
    }
}
#endif
