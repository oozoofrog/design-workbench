#if os(iOS)
import CryptoKit
import Foundation
import Network
import SwiftalPreview

/// One approved live-view session. The host and ticket must already have
/// passed LiveRelayOffer validation. Parsing an offer never starts this client.
@MainActor
final class LiveRelayClient {
    private var session: Session?

    init() {}

    func connect(_ offer: LiveRelayOffer,
                 isForeground: @escaping @MainActor () -> Bool,
                 onCompare: @escaping @MainActor (String) -> Void) async throws -> PreviewInvitation {
        try Task.checkCancellation()
        guard session?.ended != false else { throw LiveRelayFailure.rejected }
        guard let address = IPv4Address(offer.host) else { throw LiveRelayFailure.invalid }
        let active = Session(address: address)
        session = active
        do {
            return try await withTaskCancellationHandler {
                try await active.open(ticket: offer.ticket, isForeground: isForeground, onCompare: onCompare)
            } onCancel: {
                Task { @MainActor in active.finish(CancellationError()) }
            }
        } catch {
            active.finish(error)
            if session === active { session = nil }
            try Task.checkCancellation()
            throw active.failure ?? error
        }
    }

    func stop() {
        session?.finish(CancellationError())
        session = nil
    }

    /// Each connection has its own timers and callbacks. A late completion
    /// from a cancelled offer cannot interfere with the next connection.
    @MainActor
    private final class Session {
        private let remote: NWConnection
        private var listener: NWListener?
        private var local: NWConnection?
        private var waiting: CheckedContinuation<UInt16, any Error>?
        private var timer: Task<Void, Never>?
        private var bridge: Task<Void, Never>?
        private(set) var failure: (any Error)?
        var ended: Bool { failure != nil }

        init(address: IPv4Address) {
            remote = NWConnection(host: .ipv4(address), port: 4751, using: .tcp)
        }

        deinit {
            timer?.cancel()
            bridge?.cancel()
            listener?.cancel()
            local?.cancel()
            remote.cancel()
        }

        func open(ticket: String, isForeground: @escaping @MainActor () -> Bool,
                  onCompare: @escaping @MainActor (String) -> Void) async throws -> PreviewInvitation {
            try checkActive()
            deadline(.seconds(15))
            remote.stateUpdateHandler = { [weak self] state in
                switch state {
                case .failed(let error): Task { @MainActor in self?.finish(error) }
                case .cancelled: Task { @MainActor in self?.finish(LiveRelayFailure.closed) }
                default: break
                }
            }
            remote.start(queue: LiveRelayWire.queue)

            let ephemeral = Curve25519.KeyAgreement.PrivateKey()
            let phone = ephemeral.publicKey.rawRepresentation
            let commitment = LiveRelayHandshake.commitment(phone, ticket: ticket)
            try await LiveRelayWire.send(Data(ticket.utf8) + commitment, to: remote)
            let mac = try await LiveRelayWire.read(remote, exact: 32)
            try checkActive()
            try await LiveRelayWire.send(phone, to: remote)
            let handshake = try LiveRelayHandshake(ticket: ticket, local: ephemeral, peer: mac, server: false)
            try checkActive()
            deadline(.seconds(120))
            onCompare(handshake.code)
            try checkActive()
            let sealed = try await LiveRelayWire.read(remote, exact: 60)
            try checkActive()
            let key = try handshake.unseal(sealed)

            // Never start the local viewer bridge while the owner is in RemoteSudo.
            // Waiting for foreground shares the existing 30-second connection deadline.
            deadline(.seconds(30))
            try await waitForForeground(isForeground)
            let port = try await openLocalPort()
            try await waitForForeground(isForeground)
            guard let invitation = PreviewInvitation(host: "127.0.0.1", port: port, key: key)
            else { throw LiveRelayFailure.invalid }
            return invitation
        }

        private func waitForForeground(_ isForeground: @MainActor () -> Bool) async throws {
            try checkActive()
            while !isForeground() {
                try await Task.sleep(for: .milliseconds(100))
                try checkActive()
            }
        }

        private func checkActive() throws {
            try Task.checkCancellation()
            if let failure { throw failure }
        }

        private func openLocalPort() async throws -> UInt16 {
            let server = try LiveRelayWire.loopbackListener()
            server.newConnectionLimit = 1
            listener = server
            return try await withCheckedThrowingContinuation { reply in
                waiting = reply
                server.stateUpdateHandler = { [weak self] state in
                    Task { @MainActor in
                        guard let self, let listener = self.listener else { return }
                        switch state {
                        case .ready:
                            guard let waiting = self.waiting else { return }
                            guard let port = listener.port else { self.finish(LiveRelayFailure.invalid); return }
                            self.waiting = nil
                            waiting.resume(returning: port.rawValue)
                        case .failed(let error): self.finish(error)
                        case .cancelled: self.finish(LiveRelayFailure.closed)
                        default: break
                        }
                    }
                }
                server.newConnectionHandler = { [weak self] peer in
                    Task { @MainActor in
                        guard let self, self.waiting == nil, let listener = self.listener,
                              self.local == nil, !self.ended else { peer.cancel(); return }
                        self.listener = nil
                        listener.cancel()
                        self.local = peer
                        self.deadline(.seconds(900))
                        peer.start(queue: LiveRelayWire.queue)
                        let remote = self.remote
                        self.bridge = Task { @MainActor [weak self] in
                            await LiveRelayWire.bridge(peer, remote)
                            self?.finish(LiveRelayFailure.closed)
                        }
                    }
                }
                server.start(queue: LiveRelayWire.queue)
            }
        }

        private func deadline(_ duration: Duration) {
            timer?.cancel()
            timer = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: duration) } catch { return }
                if !Task.isCancelled { self?.finish(LiveRelayFailure.deadline) }
            }
        }

        func finish(_ reason: any Error) {
            guard !ended else { return }
            failure = reason
            timer?.cancel()
            timer = nil
            bridge?.cancel()
            bridge = nil
            listener?.cancel()
            listener = nil
            local?.cancel()
            local = nil
            remote.cancel()
            let pending = waiting
            waiting = nil
            pending?.resume(throwing: reason)
        }
    }
}
#endif
