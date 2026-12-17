#if os(macOS)
import Darwin
import Foundation
import Security
import DesignWorkbenchSwiftailKit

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
        var requiredApproverDeviceID: String?
        var confirmationSalt: String?
        var confirmationCommitment: String?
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

    /// Setup is its own one-shot consent. It never grants a peer access.
    static let setupSubject = "design-studio-window"
    static let setupOperation = "enable_pairing_approvals"
    static let setupSummary = "Design Studio · 이 Mac의 원격 페어링 요청 받기 켜기 · 이 승인 기기로 고정 · 기기 등록마다 6자리 확인 필요"

    static func setupRequest(for host: RemotePairHostContext) -> Request {
        let id = UUID().uuidString
        let material = [setupSubject, setupOperation, id, host.hostID, host.stableID, host.fqdn].map { Data($0.utf8) }
        let digest = RemotePairCrypto.hex(RemotePairCrypto.sha256(RemotePairCrypto.lengthPrefixed(material)))
        return Request(id: id, method: "authorize_action", authorizeAction: Authorize(
            subject: setupSubject, operation: setupOperation, summary: setupSummary,
            parametersDigest: digest, requestedTTLSeconds: 120))
    }

    static func setupDevice(response: Response, request: Request, now: Date) throws(RemotePairConsentError) -> RemotePairApproverDevice {
        try checkEnvelope(response, request: request)
        guard let action = request.authorizeAction, action.subject == setupSubject, action.operation == setupOperation,
              let grant = response.actionAuthorized, let id = grant.approvedByDeviceID, UUID(uuidString: id) != nil,
              let hash = grant.approvedByDeviceKeySHA256, hash.utf8.count == 64,
              hash.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              UUID(uuidString: grant.leaseId) != nil, grant.expiresAt > now,
              grant.expiresAt.timeIntervalSince(now) <= 120 else { throw .invalidResponse("invalid setup grant") }
        let device = RemotePairApproverDevice(deviceID: id.uppercased(),
            deviceName: PairingDeviceNameSanitizer.sanitize(grant.approvedByDevice ?? "", fallback: "RemoteSudo"), keySHA256: hash)
        _ = try lease(from: response, request: request, approver: device)
        return device
    }

    func enablePairing(for host: RemotePairHostContext) async throws(RemotePairConsentError) -> RemotePairApproverDevice {
        let request = Self.setupRequest(for: host)
        let reply = try await exchange(request)
        let device = try Self.setupDevice(response: reply, request: request, now: Date())
        let lease = try Self.lease(from: reply, request: request, approver: device)
        guard !Task.isCancelled else { throw .cancelled }
        try await spend(lease, subject: Self.setupSubject, operation: Self.setupOperation)
        guard !Task.isCancelled, let registered = try await listApprovers().first(where: {
            $0.deviceID == device.deviceID && $0.keySHA256 == device.keySHA256
        }) else { throw .invalidResponse("setup approver unavailable") }
        return registered
    }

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
        try await spend(lease, subject: Self.subject, operation: Self.operation)
    }

    private func spend(_ lease: RemotePairConsentLease, subject: String, operation: String) async throws(RemotePairConsentError) {
        let request = Request(
            id: UUID().uuidString, method: "consume_action",
            consumeAction: Consume(leaseId: lease.leaseID, subject: subject, operation: operation, parametersDigest: lease.parametersDigest)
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
        try await RemoteSudoSocket(socketPath: socketPath, verifiesServer: verifiesServer, timeoutSeconds: timeoutSeconds).exchange(request)
    }
}
#endif
