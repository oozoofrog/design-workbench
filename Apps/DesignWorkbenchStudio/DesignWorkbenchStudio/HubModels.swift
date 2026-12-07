import Foundation
import Security

enum StudioHubConstants {
    static let pairingPort: UInt16 = 4747
    static let hubTailnetPort: UInt16 = 4748
    static let defaultLocalHubPort: UInt16 = 4389
    static let pairLinkBase = URL(string: "design-workbench://pair")!
    static let draftScheme = "dw-draft"
    static let projectHeader = "X-DW-Project-Id"
}

enum HubProjectActivityState: String, Codable, Sendable, Equatable {
    case live
    case idle
}

struct HubProjectSummary: Codable, Sendable, Equatable, Identifiable {
    var id: String { projectId }
    var projectId: String
    var projectName: String
    var projectSlug: String
    var projectDir: String
    var transport: ReviewTransport
    var status: ReviewStatus
    var round: Int
    var activity: HubProjectActivityState
    var draftCount: Int
    var updatedAt: String
    var expiresAt: String?
    var localPort: Int?
    var lastError: String?
}

struct HubInfoResponse: Codable, Sendable, Equatable {
    var hostId: String
    var hostName: String
    var fqdn: String?
    var appVersion: String
    var pairedPeerCount: Int
    var projects: [HubProjectSummary]
}

struct HubSSESnapshotEnvelope: Codable, Sendable, Equatable {
    var hostId: String
    var hostName: String
    var projects: [HubProjectSummary]
}

struct HubLocalRegistrationRequest: Codable, Sendable, Equatable {
    var projectId: String
    var projectName: String
    var projectSlug: String
    var projectDir: String
    var port: Int
    var authToken: String?
    var transport: ReviewTransport
    var status: ReviewStatus
    var round: Int
    var draftCount: Int
    var expiresAt: String?
    var pid: Int32
}

struct HubLocalHeartbeatRequest: Codable, Sendable, Equatable {
    var projectId: String
    var pid: Int32
    var status: ReviewStatus?
    var round: Int?
    var draftCount: Int?
}

struct HubLocalUnregisterRequest: Codable, Sendable, Equatable {
    var projectId: String
    var finalStatus: ReviewStatus?
    var lastSessionSnapshot: StudioSessionResponse?
}

struct HubDiscoveryFile: Codable, Sendable, Equatable {
    var version: Int
    var pid: Int32
    var port: Int
    var hubToken: String
    var hostId: String
    var hostName: String
    var fqdn: String?
    var nodeState: String
    var pairedPeerCount: Int
    var tailnetLockSignCommand: String?
    var updatedAt: String
}

struct PersistedHubProjectEntry: Codable, Sendable, Equatable {
    var projectId: String
    var projectName: String
    var projectSlug: String
    var projectDir: String
    var round: Int
    var status: ReviewStatus
    var draftCount: Int
    var updatedAt: String
    var nodeExecPath: String?
    var cliScriptPath: String?
}

struct StoredTailscaleOAuthConfig: Codable, Sendable, Equatable {
    var id: String
    var secret: String
    var tags: [String]
}

enum OAuthClientKeychainStore {
    private static let service = "dev.oozoofrog.DesignWorkbenchStudio.tailscale-oauth"
    private static let account = "default"

    private static var baseQuery: [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
        ]
    }

    static func load() -> StoredTailscaleOAuthConfig? {
        var query = baseQuery
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let decoded = try? JSONDecoder().decode(StoredTailscaleOAuthConfig.self, from: data) else {
            return nil
        }
        return decoded
    }

    @discardableResult
    static func save(_ config: StoredTailscaleOAuthConfig) -> Bool {
        guard let data = try? JSONEncoder().encode(config) else { return false }
        remove()
        var attrs = baseQuery
        attrs[kSecValueData] = data
        return SecItemAdd(attrs as CFDictionary, nil) == errSecSuccess
    }

    static func remove() {
        SecItemDelete(baseQuery as CFDictionary)
    }
}
