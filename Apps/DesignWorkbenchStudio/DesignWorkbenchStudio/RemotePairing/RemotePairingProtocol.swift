import CryptoKit
import DesignWorkbenchSwiftailKit
import Foundation
import Security

// Remote pairing (request – consent – claim) and recovery, on tailnet port 4749.
//
// Nothing secret crosses chat, notifications, logs or process arguments: the request link carries only the
// Mac address and a window ID, the confirmation number is computed on both ends after a commit-reveal, the
// pairing offer travels only inside an authenticated tailnet connection, and recovery codes are never sent
// (both ends prove knowledge with an HMAC over the session transcript).

enum RemotePairConstants {
    static let port: UInt16 = 4749
    static let version = 1
    static let linkScheme = "design-workbench"
    static let linkHost = "remote-pair"
    static let maxFrameBytes = 16 * 1024
    static let ioTimeoutSeconds: Double = 20
    /// Request window opened by `remote-open` or the Mac sheet.
    static let windowLifetime: TimeInterval = 600
    static let maxRequestsPerWindow = 3
    /// How long an approved request may be claimed: RemoteSudo's `agent_tool` lease ceiling.
    static let claimLifetime: TimeInterval = 300
    /// Lifetime of the keyless offer handed to a verified claimant (Swiftail's floor).
    static let claimOfferLifetimeSeconds = 60
    static let consentScope = "studio.peer.all-projects.v1"
    static let recoverWindowID = "recover"

    static let labelCommitRequester = "ds-remote-pair-1 commit requester"
    static let labelCommitHost = "ds-remote-pair-1 commit host"
    static let labelSAS = "ds-remote-pair-1 sas"
    static let labelKeyProof = "ds-remote-pair-1 keyproof"
    static let labelClaim = "ds-remote-pair-1 claim"
    static let labelConsent = "ds-pair-consent-v1"
    static let labelRecoveryKey = "ds-recovery-v1 key"
    static let labelRecoveryClient = "ds-recovery-v1 client"
    static let labelRecoveryHost = "ds-recovery-v1 host"
}

enum RemotePairOp: String, Codable, Sendable {
    case request, claim, cancel, recover
}

/// Outcome codes shared by both ends. Displayed text lives in `RemotePairText`.
enum RemotePairStatus: String, Codable, Sendable, Equatable {
    case pending
    case approved
    case denied
    case expired
    case cancelledByMac = "cancelled_by_mac"
    case cancelledByRequester = "cancelled_by_requester"
    case remoteApprovalOff = "remote_approval_off"
    case unavailable = "approval_unavailable"
    case busy
    case windowClosed = "window_closed"
    case macNodeNotReady = "mac_node_not_ready"
    case notFound = "not_found"
    case identityMismatch = "identity_mismatch"
    case protocolError = "protocol_error"
    case recoveryRejected = "recovery_rejected"
    case recoveryLocked = "recovery_locked"
    case recoveryUnavailable = "recovery_unavailable"
    case paired
}

/// One frame on the wire. Optional fields are set per step.
struct RemotePairMessage: Codable, Sendable, Equatable {
    var type: String
    var version: Int = RemotePairConstants.version
    var op: RemotePairOp?
    var windowID: String?
    var requestID: String?
    var commit: Data?
    var nonce: Data?
    var appPublicKey: Data?
    var signature: Data?
    var proof: Data?
    var kitSalt: Data?
    var deviceName: String?
    var macName: String?
    var hostID: String?
    var expiresAt: Date?
    var status: RemotePairStatus?
    var offerLink: String?

    init(type: String) { self.type = type }
}

enum RemotePairWireError: Error, Equatable {
    case closed
    case timedOut
    case frameTooLarge
    case malformed
    case unexpected(String)
}

/// 4-byte big-endian length, then JSON. One reader per connection keeps any read-ahead.
final class RemotePairFrameIO: @unchecked Sendable {
    let connection: any ByteStreamConnection
    private var buffer: [UInt8] = []
    private let timeout: Double

    init(_ connection: any ByteStreamConnection, timeout: Double = RemotePairConstants.ioTimeoutSeconds) {
        self.connection = connection
        self.timeout = timeout
    }

    static func encode(_ message: RemotePairMessage) throws -> [UInt8] {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        let body = try encoder.encode(message)
        guard body.count <= RemotePairConstants.maxFrameBytes else { throw RemotePairWireError.frameTooLarge }
        var out = withUnsafeBytes(of: UInt32(body.count).bigEndian) { Array($0) }
        out.append(contentsOf: body)
        return out
    }

    func send(_ message: RemotePairMessage) async throws {
        try await connection.write(Self.encode(message))
    }

    func receive(expecting type: String? = nil) async throws -> RemotePairMessage {
        let header = try await readExactly(4)
        let length = header.reduce(0) { $0 << 8 | Int($1) }
        guard length > 0, length <= RemotePairConstants.maxFrameBytes else { throw RemotePairWireError.frameTooLarge }
        let body = try await readExactly(length)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        guard let message = try? decoder.decode(RemotePairMessage.self, from: Data(body)),
              message.version == RemotePairConstants.version else {
            throw RemotePairWireError.malformed
        }
        if let type, message.type != type {
            if message.type == "error" { throw RemotePairWireError.unexpected(message.status?.rawValue ?? "error") }
            throw RemotePairWireError.unexpected(message.type)
        }
        return message
    }

    private func readExactly(_ count: Int) async throws -> [UInt8] {
        while buffer.count < count {
            let chunk = try await readWithTimeout(maximum: max(4096, count - buffer.count))
            guard let chunk, !chunk.isEmpty else { throw RemotePairWireError.closed }
            buffer.append(contentsOf: chunk)
            if buffer.count > RemotePairConstants.maxFrameBytes + 4 { throw RemotePairWireError.frameTooLarge }
        }
        let out = Array(buffer.prefix(count))
        buffer.removeFirst(count)
        return out
    }

    private func readWithTimeout(maximum: Int) async throws -> [UInt8]? {
        let connection = self.connection
        let timeout = self.timeout
        return try await withThrowingTaskGroup(of: [UInt8]?.self) { group in
            group.addTask { try await connection.read(upTo: maximum) }
            group.addTask {
                try await Task.sleep(for: .seconds(timeout))
                // A transport read may ignore cancellation; aborting ends it so the group can return.
                await connection.abort()
                throw RemotePairWireError.timedOut
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw RemotePairWireError.closed }
            return first
        }
    }

    func sendError(_ status: RemotePairStatus) async {
        var message = RemotePairMessage(type: "error")
        message.status = status
        try? await send(message)
    }
}

// MARK: - Crypto

enum RemotePairCrypto {
    static func randomBytes(_ count: Int = 32) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        precondition(status == errSecSuccess, "SecRandomCopyBytes failed")
        return Data(bytes)
    }

    static func sha256(_ data: Data) -> Data { Data(SHA256.hash(data: data)) }

    static func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }

    /// Length-prefixed concatenation: each part is a 4-byte big-endian length, then its bytes.
    static func lengthPrefixed(_ parts: [Data]) -> Data {
        var out = Data()
        for part in parts {
            withUnsafeBytes(of: UInt32(part.count).bigEndian) { out.append(contentsOf: $0) }
            out.append(part)
        }
        return out
    }

    static func utf8(_ value: String) -> Data { Data(value.utf8) }

    static func commit(label: String, nonce: Data) -> Data {
        sha256(lengthPrefixed([utf8(label), nonce]))
    }

    /// The session transcript T (design §8.8). Only values both ends see identically go in: the two commitments
    /// and nonces, the app key, the two node StableIDs (each end reads the peer's from its own netmap via whoIs),
    /// the Mac's host ID and the window. Network addresses and ports are left out on purpose: NAT, DERP relays and
    /// 4via6 can make the two ends see different endpoints, which would make honest numbers disagree.
    struct Transcript: Sendable, Equatable {
        var commitRequester: Data
        var commitHost: Data
        var nonceRequester: Data
        var nonceHost: Data
        var appPublicKey: Data
        var requesterStableID: String
        var hostStableID: String
        var hostID: String
        var windowID: String

        var bytes: Data {
            lengthPrefixed([
                commitRequester, commitHost, nonceRequester, nonceHost, sha256(appPublicKey),
                utf8(requesterStableID), utf8(hostStableID), utf8(hostID), utf8(windowID),
            ])
        }

        var sha256Hex: String { hex(sha256(bytes)) }

        /// Six digits: the first four bytes (big-endian) of SHA-256(label ‖ T) mod 1 000 000.
        var confirmationCode: String {
            let digest = sha256(lengthPrefixed([utf8(RemotePairConstants.labelSAS), bytes]))
            let value = digest.prefix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
            return String(format: "%06u", value % 1_000_000)
        }
    }

    /// What the requester's app key signs in its reveal: fresh because it covers the host's commitment.
    static func keyProofMessage(
        commitRequester: Data, commitHost: Data, nonceRequester: Data,
        requesterStableID: String, hostStableID: String, windowID: String
    ) -> Data {
        lengthPrefixed([
            utf8(RemotePairConstants.labelKeyProof), commitRequester, commitHost, nonceRequester,
            utf8(requesterStableID), utf8(hostStableID), utf8(windowID),
        ])
    }

    static func claimMessage(requestID: String, nonce: Data, requesterStableID: String, hostStableID: String, op: RemotePairOp) -> Data {
        lengthPrefixed([
            utf8(RemotePairConstants.labelClaim), utf8(requestID), nonce,
            utf8(requesterStableID), utf8(hostStableID), utf8(op.rawValue),
        ])
    }

    static func verifySignature(_ signature: Data, message: Data, publicKeyX963: Data) -> Bool {
        guard let key = try? P256.Signing.PublicKey(x963Representation: publicKeyX963),
              let parsed = try? P256.Signing.ECDSASignature(derRepresentation: signature) else { return false }
        return key.isValidSignature(parsed, for: message)
    }

    static func constantTimeEqual(_ lhs: Data, _ rhs: Data) -> Bool {
        guard lhs.count == rhs.count else { return false }
        var diff: UInt8 = 0
        for (a, b) in zip(lhs, rhs) { diff |= a ^ b }
        return diff == 0
    }

    // Recovery: the Mac stores only K = SHA-256(label ‖ salt ‖ code); both ends prove K with HMAC over T.

    static func recoveryVerifier(code: String, salt: Data) -> Data {
        sha256(lengthPrefixed([utf8(RemotePairConstants.labelRecoveryKey), salt, utf8(code)]))
    }

    static func recoveryProof(verifier: Data, label: String, transcript: Data) -> Data {
        let mac = HMAC<SHA256>.authenticationCode(
            for: lengthPrefixed([utf8(label), transcript]), using: SymmetricKey(data: verifier)
        )
        return Data(mac)
    }
}

/// The fields RemoteSudo signs over, via `parametersDigest` (design §8.5).
/// Stage 3: the approver types the number the requester shows. RemoteSudo only receives a salted commitment over
/// the local socket, never the number; the typed number travels E2EE-sealed to the RemoteSudo daemon, which
/// compares. Must match RemoteSudo's `DesignStudioPairingConsent.commitment` (SHA-256(label ‖ salt ‖ number)).
struct RemotePairConfirmationCommitment: Sendable, Equatable {
    static let label = "ds-pair-confirm-v1"
    var salt: Data
    var commitment: Data

    init(number: String, salt: Data = RemotePairCrypto.randomBytes(32)) {
        self.salt = salt
        var material = Data(Self.label.utf8)
        material.append(salt)
        material.append(Data(number.utf8))
        commitment = RemotePairCrypto.sha256(material)
    }
}

struct RemotePairConsentBinding: Sendable, Equatable {
    var requestID: String
    var hostID: String
    var hostStableID: String
    var hostFQDN: String
    var requesterStableID: String
    var requesterAppKeySHA256: String
    var requesterNodeName: String
    var requesterLoginName: String
    var requesterDeviceName: String
    var sessionTranscriptSHA256: String
    var approverDeviceID: String
    var approverKeySHA256: String
    var issuedAtUnix: Int64
    var expiresAtUnix: Int64

    var parametersDigest: String {
        let u = RemotePairCrypto.utf8
        return RemotePairCrypto.hex(RemotePairCrypto.sha256(RemotePairCrypto.lengthPrefixed([
            u(RemotePairConstants.labelConsent), u(requestID), u(hostID), u(hostStableID), u(hostFQDN),
            u(requesterStableID), u(requesterAppKeySHA256), u(requesterNodeName), u(requesterLoginName),
            u(requesterDeviceName), u(sessionTranscriptSHA256), u(RemotePairConstants.consentScope),
            u(approverDeviceID), u(approverKeySHA256), u(String(issuedAtUnix)), u(String(expiresAtUnix)),
        ])))
    }
}

// MARK: - Links

/// `design-workbench://remote-pair#v=1&h=<Mac FQDN>&p=4749&w=<window ID>`. No secret: an address and an ID.
struct RemotePairRequestLink: Sendable, Equatable {
    var host: String
    var port: UInt16
    var windowID: String
    /// The Mac's Tailscale StableID; the phone checks it against its own netmap before sending anything.
    var hostStableID: String?

    var url: URL {
        var components = URLComponents()
        components.scheme = RemotePairConstants.linkScheme
        components.host = RemotePairConstants.linkHost
        components.fragment = "v=1&h=\(host)&p=\(port)&w=\(windowID)" + (hostStableID.map { "&s=\($0)" } ?? "")
        return components.url!
    }

    static func isRemotePairLink(_ raw: String) -> Bool {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("design-workbench://remote-pair")
    }

    init(host: String, port: UInt16 = RemotePairConstants.port, windowID: String, hostStableID: String? = nil) {
        self.host = host
        self.port = port
        self.windowID = windowID
        self.hostStableID = hostStableID
    }

    init?(link raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed),
              components.scheme?.lowercased() == RemotePairConstants.linkScheme,
              components.host?.lowercased() == RemotePairConstants.linkHost,
              let fragment = components.fragment else { return nil }
        var fields: [String: String] = [:]
        for pair in fragment.split(separator: "&") {
            let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
            guard kv.count == 2, fields[kv[0]] == nil else { return nil }
            fields[kv[0]] = kv[1]
        }
        guard fields["v"] == "1", let host = fields["h"], let portRaw = fields["p"], let port = UInt16(portRaw),
              port == RemotePairConstants.port, let window = fields["w"],
              Self.isValidHost(host), Self.isValidWindowID(window) else { return nil }
        if let stable = fields["s"], !Self.isValidStableID(stable) { return nil }
        self.init(host: host.lowercased(), port: port, windowID: window, hostStableID: fields["s"])
    }

    static func isValidHost(_ host: String) -> Bool {
        guard !host.isEmpty, host.count <= 253, !host.hasPrefix("."), !host.hasSuffix(".") else { return false }
        return host.unicodeScalars.allSatisfy { CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-").contains($0) }
    }

    static func isValidStableID(_ id: String) -> Bool {
        (1 ... 64).contains(id.count) && id.unicodeScalars.allSatisfy {
            CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_").contains($0)
        }
    }

    static func isValidWindowID(_ id: String) -> Bool {
        id.count >= 8 && id.count <= 64 && id.unicodeScalars.allSatisfy {
            CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-").contains($0)
        }
    }
}

// MARK: - Recovery codes

/// 128-bit codes written as 26 Crockford Base32 characters, shown in groups of five or six for paper.
enum RecoveryCodeFormat {
    private static let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")

    static func generate() -> String {
        encode(RemotePairCrypto.randomBytes(16))
    }

    static func encode(_ bytes: Data) -> String {
        var bits = 0
        var value = 0
        var out = ""
        for byte in bytes {
            value = (value << 8) | Int(byte)
            bits += 8
            while bits >= 5 {
                bits -= 5
                out.append(alphabet[(value >> bits) & 31])
            }
            value &= (1 << bits) - 1
        }
        if bits > 0 { out.append(alphabet[(value << (5 - bits)) & 31]) }
        return out
    }

    /// Upper-cases, drops spaces and hyphens, maps O→0 and I/L→1. Returns nil unless exactly 26 valid characters.
    static func normalize(_ raw: String) -> String? {
        var out = ""
        for ch in raw.uppercased() {
            switch ch {
            case " ", "-", "\n", "\t": continue
            case "O": out.append("0")
            case "I", "L": out.append("1")
            default:
                guard alphabet.contains(ch) else { return nil }
                out.append(ch)
            }
        }
        return out.count == 26 ? out : nil
    }

    static func grouped(_ code: String) -> String {
        var groups: [String] = []
        var rest = Substring(code)
        while !rest.isEmpty {
            let size = rest.count == 6 ? 6 : 5
            groups.append(String(rest.prefix(size)))
            rest = rest.dropFirst(size)
        }
        return groups.joined(separator: "-")
    }
}

/// `design-workbench-recovery:v1?h=<Mac FQDN>&c=<code>`: the paper kit's QR. Read only by the in-app camera.
struct RecoveryKitPayload: Sendable, Equatable {
    var host: String
    var code: String
    /// The Mac's Tailscale StableID when the kit was made. The phone refuses to talk to any other node at that
    /// address before it proves anything. Absent only for codes typed by hand.
    var hostStableID: String?

    var qrString: String {
        "design-workbench-recovery:v1?h=\(host)&c=\(code)" + (hostStableID.map { "&s=\($0)" } ?? "")
    }

    init(host: String, code: String, hostStableID: String? = nil) {
        self.host = host
        self.code = code
        self.hostStableID = hostStableID
    }

    init?(qr raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = "design-workbench-recovery:v1?"
        guard trimmed.hasPrefix(prefix) else { return nil }
        var fields: [String: String] = [:]
        for pair in trimmed.dropFirst(prefix.count).split(separator: "&") {
            let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
            guard kv.count == 2 else { return nil }
            fields[kv[0]] = kv[1]
        }
        guard let host = fields["h"], RemotePairRequestLink.isValidHost(host),
              let rawCode = fields["c"], let code = RecoveryCodeFormat.normalize(rawCode) else { return nil }
        if let stable = fields["s"], !RemotePairRequestLink.isValidStableID(stable) { return nil }
        self.init(host: host.lowercased(), code: code, hostStableID: fields["s"])
    }
}

// MARK: - Korean copy shared by both platforms

enum RemotePairText {
    static func outcome(_ status: RemotePairStatus) -> String {
        switch status {
        case .pending: "RemoteSudo 승인을 기다리는 중입니다."
        case .approved: "승인을 확인했습니다."
        case .denied: "RemoteSudo에서 거부했습니다."
        case .expired: "승인 시간이 지났습니다. 다시 요청하세요."
        case .cancelledByMac: "Mac에서 요청을 취소했습니다."
        case .cancelledByRequester: "이 기기에서 요청을 취소했습니다."
        case .remoteApprovalOff: "이 Mac은 원격 승인을 받지 않습니다. Mac 화면에서 QR로 페어링하세요."
        case .unavailable: "승인 기기에 연결하지 못했습니다. 승인된 것이 아닙니다. 잠시 뒤 다시 요청하세요."
        case .busy: "다른 페어링 요청을 처리하는 중입니다. 잠시 뒤 다시 요청하세요."
        case .windowClosed: "요청 창이 닫혔거나 만료됐습니다. 새 요청 링크를 받으세요."
        case .macNodeNotReady: "Mac의 Tailscale 노드가 준비되지 않았습니다."
        case .notFound: "이 요청을 Mac에서 찾지 못했습니다. 다시 요청하세요."
        case .identityMismatch: "요청한 기기와 지금 기기가 다릅니다. 승인된 것이 아닙니다."
        case .protocolError: "Mac과 주고받은 내용이 올바르지 않습니다. 승인된 것이 아닙니다."
        case .recoveryRejected: "복구 코드가 맞지 않거나 만료됐습니다."
        case .recoveryLocked: "복구 시도가 너무 많아 1시간 동안 막혔습니다."
        case .recoveryUnavailable: "이 Mac에는 쓸 수 있는 복구 키트가 없습니다."
        case .paired: "페어링을 마쳤습니다."
        }
    }
}
