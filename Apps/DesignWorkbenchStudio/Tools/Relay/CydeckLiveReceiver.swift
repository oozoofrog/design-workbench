import AppKit
import CryptoKit
import Foundation
import Network
import SwiftalPreview

/// Developer build only. A private local request arms exactly one loopback
/// connection. The ticket admits only the approval handshake, never input.
@MainActor final class CydeckLiveReceiver {
    static let shared = CydeckLiveReceiver()
    private let dir = URL.applicationSupportDirectory.appendingPathComponent("design-workbench/cydeck-relay", isDirectory: true)
    private var observer: NSObjectProtocol?
    private var listener: NWListener?
    private var connection: NWConnection?
    private var deadline: Task<Void, Never>?
    private var exchange: Task<Void, Never>?
    private var ticket = ""

    func install() {
        guard observer == nil else { return }
        observer = DistributedNotificationCenter.default().addObserver(
            forName: .init("dev.oozoofrog.cydeck.live-request"), object: nil, queue: .main
        ) { _ in Task { @MainActor in CydeckLiveReceiver.shared.check() } }
        check()
    }

    private func report(_ value: String) {
        try? Data(value.utf8).write(to: dir.appendingPathComponent("cydeck-status"), options: .atomic)
    }

    private func check() {
        let request = dir.appendingPathComponent("cydeck-request")
        guard let values = try? FileManager.default.attributesOfItem(atPath: request.path),
              values[.type] as? FileAttributeType == .typeRegular, values[.ownerAccountID] as? Int == Int(getuid()),
              values[.posixPermissions] as? Int == 0o600, let modified = values[.modificationDate] as? Date,
              abs(modified.timeIntervalSinceNow) < 20, let len = values[.size] as? Int, len <= 64,
              let value = try? String(contentsOf: request, encoding: .utf8) else { return }
        do { try FileManager.default.removeItem(at: request) } catch { return }
        if value == "stop" { finish("stopped"); return }
        guard value.utf8.count == 64, value.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              listener == nil, connection == nil else { return }
        guard LiveApplicationSharing.canShareSingleView else { report("open-one-view"); return }
        do {
            let parameters = NWParameters.tcp
            parameters.requiredInterfaceType = .loopback
            parameters.acceptLocalOnly = true
            parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: 54751)
            let server = try NWListener(using: parameters)
            listener = server
            ticket = value
            server.stateUpdateHandler = { [weak server] state in
                Task { @MainActor in
                    guard let server, self.listener === server else { return }
                    switch state {
                    case .ready: self.report("ready")
                    case .failed: self.finish("failed")
                    default: break
                    }
                }
            }
            server.newConnectionHandler = { [weak server] client in
                Task { @MainActor in
                    guard let server, self.listener === server, self.connection == nil else { client.cancel(); return }
                    self.listener = nil
                    server.cancel()
                    self.connection = client
                    self.timeout(12)
                    client.start(queue: LiveRelayWire.queue)
                    self.exchange = Task { await self.run(client) }
                }
            }
            timeout(300)
            server.start(queue: LiveRelayWire.queue)
        } catch { finish("failed") }
    }

    private func timeout(_ seconds: Int) {
        deadline?.cancel()
        deadline = Task {
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            finish("expired")
        }
    }

    private func finish(_ state: String) {
        deadline?.cancel()
        exchange?.cancel()
        listener?.cancel()
        connection?.cancel()
        deadline = nil
        exchange = nil
        listener = nil
        connection = nil
        ticket = ""
        report(state)
    }

    private func run(_ remote: NWConnection) async {
        var result = "failed"
        defer { if connection === remote { finish(result) } }
        do {
            let bytes = try await LiveRelayWire.read(remote, exact: 64)
            guard bytes == Data(ticket.utf8) else { return }
            let commitment = try await LiveRelayWire.read(remote, exact: 32)
            let local = Curve25519.KeyAgreement.PrivateKey()
            try await LiveRelayWire.send(local.publicKey.rawRepresentation, to: remote)
            let phone = try await LiveRelayWire.read(remote, exact: 32)
            guard commitment == LiveRelayHandshake.commitment(phone, ticket: ticket),
                  LiveApplicationSharing.canShareSingleView else { return }
            let proof = try LiveRelayHandshake(ticket: ticket, local: local, peer: phone, server: true)
            try Task.checkCancellation()
            timeout(120)
            report("awaiting-approval")
            result = "not-approved"
            try await ViewConsent.approve(proof)
            try Task.checkCancellation()
            guard connection === remote, LiveApplicationSharing.canShareSingleView else { return }
            result = "closed"
            report("approved")
            timeout(45)
            var pump: Task<Void, Never>?
            defer { pump?.cancel() }
            try await LiveApplicationSharing.shareApprovedView(onReady: { port, secret in
                let encrypted = try proof.seal(secret)
                let source = NWConnection(host: .ipv4(.loopback), port: .init(rawValue: port)!, using: .tcp)
                pump = Task {
                    source.start(queue: LiveRelayWire.queue)
                    defer { source.cancel(); remote.cancel() }
                    do {
                        try await LiveRelayWire.send(encrypted, to: remote)
                        await LiveRelayWire.bridge(remote, source)
                    } catch { }
                }
            }, onConnect: {
                self.deadline?.cancel()
                self.report("connected")
            })
        } catch {}
    }
}
