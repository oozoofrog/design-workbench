#if os(iOS) || os(macOS)
import Foundation
import CryptoKit
import Network

/// A rendezvous is not a view capability. Even someone who has the link must
/// independently obtain authorization for the exact ephemeral key exchange.
struct LiveRelayOffer: Equatable, Sendable {
    let host: String
    let ticket: String

    init?(url: URL) {
        guard url.scheme == "design-workbench", url.host == "cydeck-live",
              url.user == nil, url.password == nil, url.port == nil, url.query == nil, url.fragment == nil else { return nil }
        let parts = url.pathComponents
        guard parts.count == 3 else { return nil }
        self.init(host: parts[1], ticket: parts[2])
        guard url.absoluteString == "design-workbench://cydeck-live/\(host)/\(ticket)" else { return nil }
    }

    init?(host: String, ticket: String) {
        let address = host.split(separator: ".", omittingEmptySubsequences: false)
        guard address.count == 4, address.allSatisfy({ part in UInt8(part).map { String($0) == part } ?? false }),
              address[0] == "100", let second = UInt8(address[1]), (64...127).contains(second),
              host != "100.100.100.100",
              ticket.utf8.count == 64, ticket.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return nil }
        self.host = host
        self.ticket = ticket
    }
}

enum LiveRelayFailure: Error { case rejected, invalid, closed, deadline }

struct LiveRelayHandshake: Sendable {
    let key: SymmetricKey
    let digest: String
    let code: String
    let peer: String

    static func commitment(_ pub: Data, ticket: String) -> Data {
        Data(SHA256.hash(data: Data("cydeck-commit-v1:\(ticket)".utf8) + pub))
    }

    init(ticket: String, local: Curve25519.KeyAgreement.PrivateKey, peer remote: Data, server: Bool) throws {
        let pub = local.publicKey.rawRepresentation
        let phone = server ? remote : pub
        let mac = server ? pub : remote
        let secret = try local.sharedSecretFromKeyAgreement(with: .init(rawRepresentation: remote))
        let hash = Data(SHA256.hash(data: Data("cydeck-live-v1:panel:900:\(ticket)".utf8) + phone + mac))
        let shared = secret.hkdfDerivedSymmetricKey(using: SHA256.self, salt: hash,
                                                    sharedInfo: Data("live-invitation".utf8), outputByteCount: 32)
        let comparison = HMAC<SHA256>.authenticationCode(for: Data("compare".utf8), using: shared)
        let n = comparison.prefix(4).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        code = String(format: "%06u", UInt32(n % 1_000_000))
        digest = SHA256.hash(data: hash + Data(code.utf8)).map { String(format: "%02x", $0) }.joined()
        peer = "iPhone " + SHA256.hash(data: phone).prefix(4).map { String(format: "%02X", $0) }.joined()
        key = shared
    }

    func seal(_ base64: String) throws -> Data {
        guard let bytes = Data(base64Encoded: base64), bytes.count == 32,
              let wire = try AES.GCM.seal(bytes, using: key, authenticating: Data(digest.utf8)).combined else {
            throw LiveRelayFailure.invalid
        }
        return wire
    }
    func unseal(_ wire: Data) throws -> String {
        guard wire.count == 60 else { throw LiveRelayFailure.invalid }
        return try AES.GCM.open(.init(combined: wire), using: key,
                                authenticating: Data(digest.utf8)).base64EncodedString()
    }
}

enum LiveRelayWire {
    static let queue = DispatchQueue(label: "studio.live.relay", qos: .userInitiated)

    static func send(_ bytes: Data, to connection: NWConnection) async throws {
        try Task.checkCancellation()
        try await withCheckedThrowingContinuation { (reply: CheckedContinuation<Void, Error>) in
            connection.send(content: bytes, completion: .contentProcessed { error in
                if let error { reply.resume(throwing: error) } else { reply.resume() }
            })
        }
    }

    static func read(_ connection: NWConnection, exact: Int? = nil) async throws -> Data {
        try Task.checkCancellation()
        return try await withCheckedThrowingContinuation { reply in
            connection.receive(minimumIncompleteLength: exact ?? 1, maximumLength: exact ?? 65536) { data, _, _, error in
                if let error { reply.resume(throwing: error) }
                else if let data, !data.isEmpty, exact == nil || exact == data.count { reply.resume(returning: data) }
                else { reply.resume(throwing: LiveRelayFailure.closed) }
            }
        }
    }

    static func bridge(_ left: NWConnection, _ right: NWConnection) async {
        await withTaskCancellationHandler {
            await withTaskGroup(of: Void.self) { group in
                for (from, to) in [(left, right), (right, left)] {
                    group.addTask {
                        do {
                            while !Task.isCancelled { try await send(try await read(from), to: to) }
                        } catch { }
                    }
                }
                await group.next()
                left.cancel()
                right.cancel()
                group.cancelAll()
            }
        } onCancel: {
            left.cancel()
            right.cancel()
        }
    }

    static func loopbackListener() throws -> NWListener {
        let params = NWParameters.tcp
        params.requiredInterfaceType = .loopback
        params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        return try NWListener(using: params)
    }
}
#endif
