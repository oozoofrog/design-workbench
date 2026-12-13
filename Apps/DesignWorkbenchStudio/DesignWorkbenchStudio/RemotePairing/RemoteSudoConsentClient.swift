#if os(macOS)
import Darwin
import Foundation
import Security

/// A consent RemoteSudo issued for one pairing request. Single use, bound to this app's code identity.
struct RemotePairConsentLease: Sendable, Equatable {
    var leaseID: String
    var parametersDigest: String
    var expiresAt: Date
    var approverDeviceID: String
    var approverKeySHA256: String
    var approverName: String?
    var authMethod: String
}

struct RemotePairApproverDevice: Sendable, Equatable, Codable, Identifiable {
    var id: String { deviceID }
    var deviceID: String
    var deviceName: String
    var keySHA256: String

    /// `3F9A 1C2E`: the first eight hex digits, for people to compare.
    var shortFingerprint: String {
        let upper = keySHA256.uppercased()
        return "\(upper.prefix(4)) \(upper.dropFirst(4).prefix(4))"
    }
}

enum RemotePairConsentError: Error, Equatable, Sendable {
    /// RemoteSudo is not running, refused the caller, or the channel failed: never an approval.
    case unavailable(String)
    case untrustedServer(String)
    case timedOut
    case denied(code: String)
    case invalidResponse(String)
    case cancelled
}

/// Who Design Studio asks for a person's consent. Implemented by RemoteSudo; replaced by a mock in tests.
protocol RemotePairConsentProvider: Sendable {
    func listApprovers() async throws(RemotePairConsentError) -> [RemotePairApproverDevice]
    /// `summary` is what the approver sees; it never contains the confirmation number. `confirmation` stays on
    /// this Mac (local socket only) and lets RemoteSudo check the number the approver typed.
    func authorize(
        parametersDigest: String, summary: String, approver: RemotePairApproverDevice,
        confirmation: RemotePairConfirmationCommitment
    ) async throws(RemotePairConsentError) -> RemotePairConsentLease
    func consume(_ lease: RemotePairConsentLease) async throws(RemotePairConsentError)
}

/// RemoteSudo's IPC socket, `~/Library/Application Support/kc-secret/ipc.sock`.
///
/// The server must run as this user and be the RemoteSudo Mac app signed by team HY47J4787Q (checked with the
/// kernel audit token before anything is written). Every answer is checked against the request: scope, digest,
/// single use, `remote_ios_device_key`, and the pinned approver's device ID and key hash. Anything else fails closed.
struct RemoteSudoConsentClient: RemotePairConsentProvider {
    static let subject = "design-studio"
    static let operation = "approve_pairing"
    static let kind = "agent_tool"
    static let requiredAuthMethod = "remote_ios_device_key"
    static let serverRequirement =
        #"identifier "dev.oozoofrog.RemoteSudoMac" and anchor apple generic"#
        + #" and certificate leaf[subject.OU] = "HY47J4787Q""#
    static let maxPayload = 2_097_152

    var socketPath: String
    var verifiesServer = true
    var timeoutSeconds = 150

    static func defaultSocketPath() -> String {
        FileManager.default.homeDirectoryForCurrentUser.path + "/Library/Application Support/kc-secret/ipc.sock"
    }

    // MARK: Wire

    struct Request: Encodable {
        var id: String
        var method: String
        var authorizeAction: Authorize?
        var consumeAction: Consume?
    }

    struct Authorize: Encodable {
        var kind = RemoteSudoConsentClient.kind
        var subject = RemoteSudoConsentClient.subject
        var operation = RemoteSudoConsentClient.operation
        var summary: String
        var parametersDigest: String
        var onBehalfOf = "Design Studio"
        var requestedTTLSeconds = Int(RemotePairConstants.claimLifetime)
        var requestedMaxUses = 1
        var risk = "strict"
        var allowRemoteUnlock = true
        var preferRemoteUnlock = true
        var requiredApproverDeviceID: String
        var confirmationSalt: String
        var confirmationCommitment: String
    }

    struct Consume: Encodable {
        var leaseId: String
        var kind = RemoteSudoConsentClient.kind
        var subject = RemoteSudoConsentClient.subject
        var operation = RemoteSudoConsentClient.operation
        var parametersDigest: String
    }

    struct Response: Decodable {
        struct Authorized: Decodable {
            var leaseId: String
            var kind: String
            var subject: String
            var operation: String
            var parametersDigest: String?
            var expiresAt: Date
            var remainingUses: Int
            var authMethod: String
            var approvedByDevice: String?
            var approvedByDeviceID: String?
            var approvedByDeviceKeySHA256: String?
        }
        struct Consumed: Decodable {
            var leaseId: String
            var remainingUses: Int
        }
        struct Approver: Decodable {
            var deviceID: String
            var deviceName: String
            var keySHA256: String
        }
        struct ErrorBody: Decodable {
            var error: String
        }
        var id: String
        var ok: Bool
        var actionAuthorized: Authorized?
        var actionConsumed: Consumed?
        var approverDevices: [Approver]?
        var error: ErrorBody?
    }

    // MARK: Provider

    func listApprovers() async throws(RemotePairConsentError) -> [RemotePairApproverDevice] {
        let request = Request(id: UUID().uuidString, method: "list_approver_devices")
        let response = try await exchange(request)
        try Self.checkEnvelope(response, request: request)
        return (response.approverDevices ?? []).map {
            RemotePairApproverDevice(deviceID: $0.deviceID.uppercased(), deviceName: $0.deviceName, keySHA256: $0.keySHA256.lowercased())
        }
    }

    func authorize(
        parametersDigest: String, summary: String, approver: RemotePairApproverDevice,
        confirmation: RemotePairConfirmationCommitment
    ) async throws(RemotePairConsentError) -> RemotePairConsentLease {
        let request = Request(
            id: UUID().uuidString, method: "authorize_action",
            authorizeAction: Authorize(
                summary: summary, parametersDigest: parametersDigest, requiredApproverDeviceID: approver.deviceID,
                confirmationSalt: RemotePairCrypto.hex(confirmation.salt),
                confirmationCommitment: RemotePairCrypto.hex(confirmation.commitment)
            )
        )
        let response = try await exchange(request)
        return try Self.lease(from: response, request: request, approver: approver)
    }

    func consume(_ lease: RemotePairConsentLease) async throws(RemotePairConsentError) {
        let request = Request(
            id: UUID().uuidString, method: "consume_action",
            consumeAction: Consume(leaseId: lease.leaseID, parametersDigest: lease.parametersDigest)
        )
        let response = try await exchange(request)
        try Self.checkEnvelope(response, request: request)
        guard let consumed = response.actionConsumed,
              consumed.leaseId.caseInsensitiveCompare(lease.leaseID) == .orderedSame, consumed.remainingUses == 0 else {
            throw .invalidResponse("RemoteSudo did not spend the lease")
        }
    }

    /// Validates an `authorize_action` answer. Static so tests can feed recorded JSON.
    static func lease(from response: Response, request: Request, approver: RemotePairApproverDevice) throws(RemotePairConsentError) -> RemotePairConsentLease {
        try checkEnvelope(response, request: request)
        guard let action = request.authorizeAction, let granted = response.actionAuthorized else {
            throw .invalidResponse("RemoteSudo approved without a lease")
        }
        guard granted.kind == action.kind, granted.subject == action.subject, granted.operation == action.operation,
              granted.parametersDigest == action.parametersDigest, granted.remainingUses == 1, !granted.leaseId.isEmpty else {
            throw .invalidResponse("RemoteSudo approved a different action")
        }
        guard granted.authMethod == requiredAuthMethod else {
            throw .invalidResponse("approval was not an iPhone device-key signature (\(granted.authMethod))")
        }
        guard let deviceID = granted.approvedByDeviceID, deviceID.caseInsensitiveCompare(approver.deviceID) == .orderedSame,
              let keyHash = granted.approvedByDeviceKeySHA256, keyHash.lowercased() == approver.keySHA256.lowercased() else {
            throw .invalidResponse("approval came from a device other than the pinned approver")
        }
        return RemotePairConsentLease(
            leaseID: granted.leaseId, parametersDigest: action.parametersDigest, expiresAt: granted.expiresAt,
            approverDeviceID: approver.deviceID, approverKeySHA256: approver.keySHA256,
            approverName: granted.approvedByDevice, authMethod: granted.authMethod
        )
    }

    static func checkEnvelope(_ response: Response, request: Request) throws(RemotePairConsentError) {
        guard response.id.caseInsensitiveCompare(request.id) == .orderedSame else {
            throw .invalidResponse("RemoteSudo answered another request")
        }
        guard response.ok else {
            let code = response.error?.error ?? "refused"
            switch code {
            case "approval_denied": throw .denied(code: code)
            case "approval_timeout": throw .timedOut
            default: throw .unavailable(code)
            }
        }
    }

    // MARK: Socket

    private func exchange(_ request: Request) async throws(RemotePairConsentError) -> Response {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let payload = try? encoder.encode(request) else { throw .invalidResponse("cannot encode the request") }
        let path = socketPath
        let verifies = verifiesServer
        let timeout = timeoutSeconds
        let holder = SocketHolder()
        let result: Result<Data, RemotePairConsentError> = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                // The answer waits for a person, so the blocking socket runs off the cooperative pool.
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(returning: Self.roundTrip(payload, path: path, verifies: verifies, timeout: timeout, holder: holder))
                }
            }
        } onCancel: {
            // Closing the socket makes RemoteSudo cancel the pending approval (client disconnect).
            holder.shutdown()
        }
        if Task.isCancelled { throw .cancelled }
        let data = try result.get()
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let response = try? decoder.decode(Response.self, from: data) else {
            throw .invalidResponse("RemoteSudo sent JSON this version cannot read")
        }
        return response
    }

    final class SocketHolder: @unchecked Sendable {
        private let lock = NSLock()
        private var descriptor: Int32 = -1
        private var cancelled = false

        func set(_ fd: Int32) -> Bool {
            lock.withLock {
                guard !cancelled else { return false }
                descriptor = fd
                return true
            }
        }

        func shutdown() {
            lock.withLock {
                cancelled = true
                if descriptor >= 0 { Darwin.shutdown(descriptor, SHUT_RDWR) }
            }
        }

        func clear() { lock.withLock { descriptor = -1 } }
    }

    private static func roundTrip(_ payload: Data, path: String, verifies: Bool, timeout: Int, holder: SocketHolder) -> Result<Data, RemotePairConsentError> {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return .failure(.unavailable("socket path too long")) }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return .failure(.unavailable("cannot create a socket")) }
        defer {
            holder.clear()
            close(fd)
        }
        guard holder.set(fd) else { return .failure(.cancelled) }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var tv = timeval(tv_sec: timeout, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else { return .failure(.unavailable("RemoteSudo is not running")) }
        if verifies, let problem = verifyServer(fd) { return .failure(.untrustedServer(problem)) }
        var framed = withUnsafeBytes(of: UInt32(payload.count).bigEndian) { Data($0) }
        framed.append(payload)
        guard writeAll(fd, framed) else { return .failure(.unavailable("lost the connection to RemoteSudo")) }
        switch readExactly(fd, 4) {
        case .failure(let error): return .failure(error)
        case .success(let header):
            let length = header.reduce(0) { $0 << 8 | Int($1) }
            guard length > 0, length <= maxPayload else { return .failure(.invalidResponse("response too large")) }
            return readExactly(fd, length)
        }
    }

    /// Nil when the peer is this user's RemoteSudo app signed by the owner's team; otherwise the reason.
    static func verifyServer(_ fd: Int32) -> String? {
        var credentials = xucred()
        var length = socklen_t(MemoryLayout<xucred>.size)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERCRED, &credentials, &length) == 0, credentials.cr_uid == getuid() else {
            return "the socket's server runs as another user"
        }
        var token = audit_token_t()
        length = socklen_t(MemoryLayout<audit_token_t>.size)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &length) == 0 else {
            return "cannot read the server's audit token"
        }
        let attributes = [kSecGuestAttributeAudit as String: withUnsafeBytes(of: &token) { Data($0) }]
        var code: SecCode?
        var requirement: SecRequirement?
        guard SecCodeCopyGuestWithAttributes(nil, attributes as CFDictionary, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(serverRequirement as CFString, [], &requirement) == errSecSuccess, let requirement,
              SecCodeCheckValidity(code, [], requirement) == errSecSuccess else {
            return "the socket's server is not the signed RemoteSudo app"
        }
        return nil
    }

    private static func writeAll(_ fd: Int32, _ data: Data) -> Bool {
        var offset = 0
        while offset < data.count {
            let n = data.withUnsafeBytes { buffer in
                buffer.baseAddress.map { Darwin.write(fd, $0 + offset, buffer.count - offset) } ?? -1
            }
            if n < 0, errno == EINTR { continue }
            guard n > 0 else { return false }
            offset += n
        }
        return true
    }

    private static func readExactly(_ fd: Int32, _ count: Int) -> Result<Data, RemotePairConsentError> {
        var data = Data(count: count)
        var offset = 0
        while offset < count {
            let n = data.withUnsafeMutableBytes { buffer in
                buffer.baseAddress.map { read(fd, $0 + offset, count - offset) } ?? -1
            }
            if n < 0, errno == EINTR { continue }
            if n < 0, errno == EAGAIN { return .failure(.timedOut) }
            guard n > 0 else { return .failure(.unavailable("RemoteSudo closed the connection")) }
            offset += n
        }
        return .success(data)
    }
}
#endif
