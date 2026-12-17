import Foundation

/// Matches only the Cydeck live-view capability. No pairing or shell operations.
struct ViewConsent {
    struct Request: Encodable {
        let id = UUID().uuidString
        let method: String
        var authorizeAction: Action?
        var consumeAction: Consume?
    }
    struct Action: Encodable {
        let kind = "agent_tool", subject = "cydeck-live", operation = "share_view"
        let summary: String
        let parametersDigest: String
        let onBehalfOf = "Cydeck"
        let requestedTTLSeconds = 120, requestedMaxUses = 1
        let risk = "strict"
        let allowRemoteUnlock = true, preferRemoteUnlock = true
    }
    struct Consume: Encodable {
        let leaseId: String
        let kind = "agent_tool", subject = "cydeck-live", operation = "share_view"
        let parametersDigest: String
    }

    struct Response: Decodable {
        struct Grant: Decodable {
            let leaseId, kind, subject, operation, parametersDigest, authMethod: String
            let remainingUses: Int
            let expiresAt: Date
        }
        struct Consumption: Decodable { let leaseId: String; let remainingUses: Int }
        let id: String
        let ok: Bool
        let actionAuthorized: Grant?
        let actionConsumed: Consumption?
    }

    static func approve(_ proof: LiveRelayHandshake) async throws {
        let socket = RemoteSudoSocket(
            socketPath: FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/kc-secret/ipc.sock").path,
            verifiesServer: true, timeoutSeconds: 120)
        let action = Action(summary: "Cydeck · 메인 화면 · \(proof.peer) · 15분 화면 조작 · 확인 번호 \(proof.code)",
                            parametersDigest: proof.digest)
        let request = Request(method: "authorize_action", authorizeAction: action)
        let reply: Response = try await socket.exchange(request)
        guard reply.ok, reply.id.uppercased() == request.id, let grant = reply.actionAuthorized,
              grant.kind == action.kind, grant.subject == action.subject, grant.operation == action.operation,
              grant.parametersDigest == proof.digest, grant.remainingUses == 1, grant.expiresAt > Date(),
              grant.authMethod == "remote_ios_device_key", UUID(uuidString: grant.leaseId) != nil else {
            throw LiveRelayFailure.rejected
        }
        try Task.checkCancellation()
        let consume = Request(method: "consume_action", consumeAction: .init(leaseId: grant.leaseId, parametersDigest: proof.digest))
        let result: Response = try await socket.exchange(consume)
        guard result.ok, result.id.uppercased() == consume.id, let used = result.actionConsumed,
              used.leaseId.uppercased() == grant.leaseId.uppercased(), used.remainingUses == 0 else {
            throw LiveRelayFailure.rejected
        }
    }
}
