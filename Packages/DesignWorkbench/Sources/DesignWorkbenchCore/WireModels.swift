import Foundation

// MARK: - Review session wire models (shared with Apps/DesignWorkbenchStudio)

public enum ReviewStatus: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case pending
    case feedbackReceived = "feedback_received"
    case rejected
    case finalized
    case held
    case expired

    /// Statuses that resolve `waitForDecision()`.
    public var isTerminalDecision: Bool {
        switch self {
        case .feedbackReceived, .rejected, .finalized, .expired: true
        case .pending, .held: false
        }
    }
}

/// Review transport. Mac Studio Hub 1-time pairing is the sole remote transport; legacy
/// `cloudflared`, `lan`, and `swiftail` values decode as `.local` so older
/// `.design-env/review-session.json` files still load.
public enum ReviewTransport: String, Codable, Sendable, Equatable, Hashable {
    case hub
    case local

    public static let legacyLocalAliases: Set<String> = ["cloudflared", "lan", "swiftail"]

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        if let known = ReviewTransport(rawValue: raw) {
            self = known
        } else if Self.legacyLocalAliases.contains(raw) {
            self = .local
        } else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath, debugDescription: "Unknown review transport \"\(raw)\""))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

public enum ReviewDecisionKind: String, Codable, Sendable, Equatable, Hashable {
    case approve
    case revise
    case reject
    case hold
}

public enum ReviewDecisionSource: String, Codable, Sendable, Equatable, Hashable {
    case studio
    case remotedebug
    case ttl
}

public struct MountedDraftInfo: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String
    public var label: String
    public var relativePath: String?
    public var url: String
    public var candidateId: String?

    public init(id: String, label: String, relativePath: String?, url: String, candidateId: String? = nil) {
        self.id = id
        self.label = label
        self.relativePath = relativePath
        self.url = url
        self.candidateId = candidateId
    }
}

public struct RemoteDebugMeta: Codable, Sendable, Equatable {
    public var reviewId: String?
    public var itemId: String?
    public var project: String?

    public init(reviewId: String? = nil, itemId: String? = nil, project: String? = nil) {
        self.reviewId = reviewId
        self.itemId = itemId
        self.project = project
    }
}

public struct ReviewDecisionOutcome: Codable, Sendable, Equatable {
    public var status: ReviewStatus
    public var decision: ReviewDecisionKind?
    public var source: ReviewDecisionSource
    public var selectedCandidateId: String?
    public var savedPath: String?
    public var decisionsPath: String?
    public var writtenFiles: [String]?
    public var note: String?
    public var at: String

    public init(
        status: ReviewStatus, decision: ReviewDecisionKind? = nil, source: ReviewDecisionSource,
        selectedCandidateId: String? = nil, savedPath: String? = nil, decisionsPath: String? = nil,
        writtenFiles: [String]? = nil, note: String? = nil, at: String
    ) {
        self.status = status
        self.decision = decision
        self.source = source
        self.selectedCandidateId = selectedCandidateId
        self.savedPath = savedPath
        self.decisionsPath = decisionsPath
        self.writtenFiles = writtenFiles
        self.note = note
        self.at = at
    }
}

public struct ReviewStatusSnapshot: Codable, Sendable, Equatable {
    public var version: Int
    public var status: ReviewStatus
    public var round: Int
    public var projectSlug: String
    public var transport: ReviewTransport
    public var startedAt: String
    public var expiresAt: String?
    public var closedAt: String?
    public var drafts: [MountedDraftInfo]
    public var remotedebug: RemoteDebugMeta?
    public var lastEvent: ReviewDecisionOutcome?

    enum CodingKeys: String, CodingKey {
        case version, status, round, projectSlug, transport, startedAt, expiresAt, closedAt, drafts,
            remotedebug, lastEvent
    }

    public init(
        version: Int = 1, status: ReviewStatus, round: Int, projectSlug: String,
        transport: ReviewTransport, startedAt: String, expiresAt: String? = nil, closedAt: String? = nil,
        drafts: [MountedDraftInfo], remotedebug: RemoteDebugMeta? = nil,
        lastEvent: ReviewDecisionOutcome? = nil
    ) {
        self.version = version
        self.status = status
        self.round = round
        self.projectSlug = projectSlug
        self.transport = transport
        self.startedAt = startedAt
        self.expiresAt = expiresAt
        self.closedAt = closedAt
        self.drafts = drafts
        self.remotedebug = remotedebug
        self.lastEvent = lastEvent
    }

    /// Emits explicit `null` for `closedAt`, `remotedebug`, and `lastEvent` (wire parity).
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(version, forKey: .version)
        try c.encode(status, forKey: .status)
        try c.encode(round, forKey: .round)
        try c.encode(projectSlug, forKey: .projectSlug)
        try c.encode(transport, forKey: .transport)
        try c.encode(startedAt, forKey: .startedAt)
        try c.encodeIfPresent(expiresAt, forKey: .expiresAt)
        try c.encode(closedAt, forKey: .closedAt)
        try c.encode(drafts, forKey: .drafts)
        try c.encode(remotedebug, forKey: .remotedebug)
        try c.encode(lastEvent, forKey: .lastEvent)
    }
}

public struct StudioLiveState: Codable, Sendable, Equatable {
    public var revision: Int
    public var updatedAt: String
    public var selectedCandidateId: String
    public var dials: DialSettings
    public var dials3D: Dial3DSettings?
    public var rejectedPatterns: [String]
    public var notes: String
    public var activeDraftId: String?
    public var clientId: String?

    public init(
        revision: Int, updatedAt: String, selectedCandidateId: String, dials: DialSettings,
        dials3D: Dial3DSettings? = nil, rejectedPatterns: [String], notes: String,
        activeDraftId: String? = nil, clientId: String? = nil
    ) {
        self.revision = revision
        self.updatedAt = updatedAt
        self.selectedCandidateId = selectedCandidateId
        self.dials = dials
        self.dials3D = dials3D
        self.rejectedPatterns = rejectedPatterns
        self.notes = notes
        self.activeDraftId = activeDraftId
        self.clientId = clientId
    }
}

public struct StudioSessionResponse: Codable, Sendable, Equatable {
    public var session: SessionSpec
    public var feedback: FeedbackSpec?
    public var drafts: [MountedDraftInfo]
    public var reviewStatus: ReviewStatusSnapshot
    public var liveState: StudioLiveState

    enum CodingKeys: String, CodingKey {
        case session, feedback, drafts, reviewStatus, liveState
    }

    public init(
        session: SessionSpec, feedback: FeedbackSpec?, drafts: [MountedDraftInfo],
        reviewStatus: ReviewStatusSnapshot, liveState: StudioLiveState
    ) {
        self.session = session
        self.feedback = feedback
        self.drafts = drafts
        self.reviewStatus = reviewStatus
        self.liveState = liveState
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(session, forKey: .session)
        try c.encode(feedback, forKey: .feedback)
        try c.encode(drafts, forKey: .drafts)
        try c.encode(reviewStatus, forKey: .reviewStatus)
        try c.encode(liveState, forKey: .liveState)
    }
}

// MARK: - Mac Studio Hub wire models

public struct PersistedHubProjectEntry: Codable, Sendable, Equatable {
    public var projectId: String
    public var projectName: String
    public var projectSlug: String
    public var projectDir: String
    public var round: Int
    public var status: ReviewStatus
    public var draftCount: Int
    public var updatedAt: String
    /// Absolute path of the native `design-workbench` binary that can `review` this project.
    public var cliBinPath: String?

    public init(
        projectId: String, projectName: String, projectSlug: String, projectDir: String, round: Int,
        status: ReviewStatus, draftCount: Int, updatedAt: String, cliBinPath: String? = nil
    ) {
        self.projectId = projectId
        self.projectName = projectName
        self.projectSlug = projectSlug
        self.projectDir = projectDir
        self.round = round
        self.status = status
        self.draftCount = draftCount
        self.updatedAt = updatedAt
        self.cliBinPath = cliBinPath
    }
}

public struct HubDiscoveryFile: Codable, Sendable, Equatable {
    public var version: Int
    public var pid: Int32
    public var port: Int
    public var hubToken: String
    public var hostId: String
    public var hostName: String
    public var fqdn: String?
    public var nodeState: String
    public var pairedPeerCount: Int
    public var tailnetLockSignCommand: String?
    public var updatedAt: String

    public init(
        version: Int = 1, pid: Int32, port: Int, hubToken: String, hostId: String, hostName: String,
        fqdn: String? = nil, nodeState: String, pairedPeerCount: Int,
        tailnetLockSignCommand: String? = nil, updatedAt: String
    ) {
        self.version = version
        self.pid = pid
        self.port = port
        self.hubToken = hubToken
        self.hostId = hostId
        self.hostName = hostName
        self.fqdn = fqdn
        self.nodeState = nodeState
        self.pairedPeerCount = pairedPeerCount
        self.tailnetLockSignCommand = tailnetLockSignCommand
        self.updatedAt = updatedAt
    }
}

public struct HubLocalRegistrationRequest: Codable, Sendable, Equatable {
    public var projectId: String
    public var projectName: String
    public var projectSlug: String
    public var projectDir: String
    public var port: Int
    public var authToken: String?
    public var transport: ReviewTransport
    public var status: ReviewStatus
    public var round: Int
    public var draftCount: Int
    public var expiresAt: String?
    public var pid: Int32

    public init(
        projectId: String, projectName: String, projectSlug: String, projectDir: String, port: Int,
        authToken: String?, transport: ReviewTransport, status: ReviewStatus, round: Int,
        draftCount: Int, expiresAt: String?, pid: Int32
    ) {
        self.projectId = projectId
        self.projectName = projectName
        self.projectSlug = projectSlug
        self.projectDir = projectDir
        self.port = port
        self.authToken = authToken
        self.transport = transport
        self.status = status
        self.round = round
        self.draftCount = draftCount
        self.expiresAt = expiresAt
        self.pid = pid
    }
}

public struct HubLocalHeartbeatRequest: Codable, Sendable, Equatable {
    public var projectId: String
    public var pid: Int32
    public var status: ReviewStatus?
    public var round: Int?
    public var draftCount: Int?

    public init(projectId: String, pid: Int32, status: ReviewStatus?, round: Int?, draftCount: Int?) {
        self.projectId = projectId
        self.pid = pid
        self.status = status
        self.round = round
        self.draftCount = draftCount
    }
}

public struct HubLocalUnregisterRequest: Codable, Sendable, Equatable {
    public var projectId: String
    public var finalStatus: ReviewStatus?
    public var lastSessionSnapshot: StudioSessionResponse?

    public init(projectId: String, finalStatus: ReviewStatus?, lastSessionSnapshot: StudioSessionResponse?) {
        self.projectId = projectId
        self.finalStatus = finalStatus
        self.lastSessionSnapshot = lastSessionSnapshot
    }
}

public struct HubLocalProjectSummary: Codable, Sendable, Equatable {
    public var projectId: String
    /// `live` | `idle`
    public var activity: String
    public var localPort: Int?
    public var status: String?
    public var round: Int?
    public var draftCount: Int?
    public var projectDir: String?

    public init(
        projectId: String, activity: String, localPort: Int? = nil, status: String? = nil,
        round: Int? = nil, draftCount: Int? = nil, projectDir: String? = nil
    ) {
        self.projectId = projectId
        self.activity = activity
        self.localPort = localPort
        self.status = status
        self.round = round
        self.draftCount = draftCount
        self.projectDir = projectDir
    }

    public var livePort: Int? {
        guard activity == "live", let localPort, localPort > 0 else { return nil }
        return localPort
    }
}
