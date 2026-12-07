import Foundation
import SwiftUI

enum PlatformTarget: String, Codable, Sendable, Hashable, CaseIterable {
    case web
    case apple
    case threeD = "3d"

    var displayLabel: String {
        switch self {
        case .web: "Web"
        case .apple: "Apple"
        case .threeD: "3D"
        }
    }
}

enum AppleFontDesign: String, Codable, Sendable, Hashable, CaseIterable {
    case `default`
    case rounded
    case monospaced
    case serif

    var swiftUIFontDesign: Font.Design {
        switch self {
        case .default: .default
        case .rounded: .rounded
        case .monospaced: .monospaced
        case .serif: .serif
        }
    }
}

enum LightingMood: String, Codable, Sendable, Hashable, CaseIterable {
    case studioSoftbox = "studio-softbox"
    case naturalDaylight = "natural-daylight"
    case highKeyMinimal = "high-key-minimal"
    case dramaticRim = "dramatic-rim"

    var title: String {
        switch self {
        case .studioSoftbox: "Studio Softbox"
        case .naturalDaylight: "Natural Daylight"
        case .highKeyMinimal: "High-Key Minimal"
        case .dramaticRim: "Dramatic Rim"
        }
    }
}

enum MaterialFeel: String, Codable, Sendable, Hashable, CaseIterable {
    case matteCeramic = "matte-ceramic"
    case brushedMetal = "brushed-metal"
    case translucentGlass = "translucent-glass"
    case cadClayWire = "cad-clay-wire"

    var title: String {
        switch self {
        case .matteCeramic: "Matte Ceramic"
        case .brushedMetal: "Brushed Metal"
        case .translucentGlass: "Translucent Glass"
        case .cadClayWire: "CAD Clay / Wire"
        }
    }
}

enum CameraPerspective: String, Codable, Sendable, Hashable, CaseIterable {
    case isometricPrecision = "isometric-precision"
    case productHero = "product-hero"
    case spatialPerspective = "spatial-perspective"

    var title: String {
        switch self {
        case .isometricPrecision: "Isometric"
        case .productHero: "Product Hero"
        case .spatialPerspective: "Spatial"
        }
    }
}

enum MotionBudget3D: String, Codable, Sendable, Hashable, CaseIterable {
    case staticLowPower = "static-low-power"
    case interactive60fpsFallback = "interactive-60fps-fallback"

    var title: String {
        switch self {
        case .staticLowPower: "Static / Low Power"
        case .interactive60fpsFallback: "Interactive 60fps"
        }
    }
}

struct SemanticColorScheme: Codable, Sendable, Equatable, Hashable {
    var canvas: String
    var surface: String
    var surfaceElevated: String
    var textPrimary: String
    var textSecondary: String
    var border: String
    var borderStrong: String
    var accent: String
    var accentForeground: String
    var danger: String
    var success: String
    var warning: String
}

struct PartialSemanticColorScheme: Codable, Sendable, Equatable, Hashable {
    var canvas: String?
    var surface: String?
    var surfaceElevated: String?
    var textPrimary: String?
    var textSecondary: String?
    var border: String?
    var borderStrong: String?
    var accent: String?
    var accentForeground: String?
    var danger: String?
    var success: String?
    var warning: String?
}

struct CandidatePalette: Codable, Sendable, Equatable, Hashable {
    var light: SemanticColorScheme
    var dark: SemanticColorScheme
    var highContrastLight: PartialSemanticColorScheme?
    var highContrastDark: PartialSemanticColorScheme?
}

struct TypographySpec: Codable, Sendable, Equatable, Hashable {
    var displayFont: String
    var bodyFont: String
    var monoFont: String
    var appleFontDesign: AppleFontDesign
    var baseSizePx: Double
    var scaleRatio: Double
}

struct DialSettings: Codable, Sendable, Equatable, Hashable {
    var density: Double
    var warmth: Double
    var borderClarity: Double
    var roundness: Double
    var motion: Double
}

struct Dial3DSettings: Codable, Sendable, Equatable, Hashable {
    var lightingMood: LightingMood
    var materialFeel: MaterialFeel
    var cameraPerspective: CameraPerspective
    var motionBudget: MotionBudget3D
    var baseMaterialColor: String
    var accentMaterialColor: String
    var backdropLight: String
    var backdropDark: String
}

struct CandidateDirection: Codable, Sendable, Equatable, Hashable, Identifiable {
    var id: String
    var name: String
    var tagline: String
    var rationale: String
    var referenceMetaphor: String
    var palette: CandidatePalette
    var typography: TypographySpec
    var defaultDials: DialSettings
    var default3D: Dial3DSettings?
    var appleNotes: String?
    var sceneNotes: String?
}

struct ServiceMetric: Codable, Sendable, Equatable, Hashable {
    var label: String
    var value: String
    var delta: String?
}

struct WorkspaceItem: Codable, Sendable, Equatable, Hashable {
    var title: String
    var subtitle: String
    var status: String
    var meta: String
}

struct EmptyStateCopy: Codable, Sendable, Equatable, Hashable {
    var title: String
    var body: String
    var action: String
}

struct ErrorStateCopy: Codable, Sendable, Equatable, Hashable {
    var title: String
    var body: String
    var retryLabel: String
}

struct SceneSubjectSpec: Codable, Sendable, Equatable, Hashable {
    var name: String
    var caption: String
    var presetKind: String
}

struct RealServiceContent: Codable, Sendable, Equatable, Hashable {
    var appTitle: String
    var primaryAction: String
    var secondaryAction: String
    var navItems: [String]
    var metrics: [ServiceMetric]
    var workspaceTitle: String
    var workspaceItems: [WorkspaceItem]
    var longStringSample: String
    var emptyState: EmptyStateCopy
    var errorState: ErrorStateCopy
    var sceneSubject: SceneSubjectSpec?
}

struct SessionProjectInfo: Codable, Sendable, Equatable, Hashable {
    var name: String
    var slug: String
    var oneLiner: String
    var audience: String
    var platforms: [PlatformTarget]
    var references: [String]
    var constraints: [String]
}

struct SessionDraftSpec: Codable, Sendable, Equatable, Hashable, Identifiable {
    var id: String
    var label: String
    var path: String
    var candidateId: String?
    var entryPoint: String?
}

struct SessionSpec: Codable, Sendable, Equatable {
    var version: Int
    var round: Int
    var project: SessionProjectInfo
    var realContent: RealServiceContent
    var candidates: [CandidateDirection]
    var drafts: [SessionDraftSpec]?
}

enum FeedbackDecisionIntent: String, Codable, Sendable, Hashable {
    case revise
    case reject
    case hold
}

struct FeedbackSpec: Codable, Sendable, Equatable {
    var version: Int
    var round: Int
    var timestamp: String
    var selectedCandidateId: String
    var dials: DialSettings
    var dials3D: Dial3DSettings?
    var rejectedPatterns: [String]
    var notes: String
    var decision: FeedbackDecisionIntent?
}

struct MountedDraftInfo: Codable, Sendable, Equatable, Hashable, Identifiable {
    var id: String
    var label: String
    var relativePath: String?
    var url: String
    var candidateId: String?
}

enum ReviewStatus: String, Codable, Sendable, Hashable {
    case pending
    case feedbackReceived = "feedback_received"
    case rejected
    case finalized
    case held
    case expired

    var badgeTitle: String {
        switch self {
        case .pending: "검토 대기"
        case .feedbackReceived: "수정 요청됨"
        case .rejected: "반려됨"
        case .finalized: "승인 · 확정됨"
        case .held: "보류 중"
        case .expired: "만료됨"
        }
    }
}

enum ReviewTransport: String, Codable, Sendable, Hashable {
    case hub
    case swiftail
    case cloudflared
    case lan
    case local

    var badgeTitle: String {
        switch self {
        case .hub: "Paired Mac"
        case .swiftail: "Swiftail"
        case .cloudflared: "Cloudflare"
        case .lan: "LAN"
        case .local: "Local"
        }
    }
}

struct RemoteDebugMeta: Codable, Sendable, Equatable {
    var reviewId: String?
    var itemId: String?
    var project: String?
}

struct SwiftailMeta: Codable, Sendable, Equatable {
    var url: String?
    var owner: String?
}

struct ReviewDecisionOutcome: Codable, Sendable, Equatable {
    var status: ReviewStatus
    var decision: String?
    var source: String
    var selectedCandidateId: String?
    var savedPath: String?
    var decisionsPath: String?
    var writtenFiles: [String]?
    var note: String?
    var at: String
}

struct ReviewStatusSnapshot: Codable, Sendable, Equatable {
    var version: Int
    var status: ReviewStatus
    var round: Int
    var projectSlug: String
    var transport: ReviewTransport
    var startedAt: String
    var expiresAt: String?
    var closedAt: String?
    var drafts: [MountedDraftInfo]
    var remotedebug: RemoteDebugMeta?
    var swiftail: SwiftailMeta?
    var lastEvent: ReviewDecisionOutcome?
}

struct StudioLiveState: Codable, Sendable, Equatable {
    var revision: Int
    var updatedAt: String
    var selectedCandidateId: String
    var dials: DialSettings
    var dials3D: Dial3DSettings?
    var rejectedPatterns: [String]
    var notes: String
    var activeDraftId: String?
    var clientId: String?
}

struct StudioSessionResponse: Codable, Sendable, Equatable {
    var session: SessionSpec
    var feedback: FeedbackSpec?
    var drafts: [MountedDraftInfo]
    var reviewStatus: ReviewStatusSnapshot
    var liveState: StudioLiveState
}

struct StudioLiveStatePatchRequest: Codable, Sendable, Equatable {
    var selectedCandidateId: String
    var dials: DialSettings
    var dials3D: Dial3DSettings?
    var rejectedPatterns: [String]
    var notes: String
    var activeDraftId: String?
    var clientId: String?
}

struct StudioLiveStatePatchResponse: Codable, Sendable, Equatable {
    var ok: Bool
    var liveState: StudioLiveState
}

struct StudioSubmitPayload: Codable, Sendable, Equatable {
    var selectedCandidateId: String
    var dials: DialSettings
    var dials3D: Dial3DSettings?
    var rejectedPatterns: [String]
    var notes: String
    var decision: FeedbackDecisionIntent? = nil
}

struct StudioFeedbackResponse: Codable, Sendable, Equatable {
    var ok: Bool
    var status: ReviewStatus?
    var decision: FeedbackDecisionIntent?
    var savedPath: String
    var feedback: FeedbackSpec
}

struct StudioFinalizeResponse: Codable, Sendable, Equatable {
    var ok: Bool
    var decisionsPath: String
    var writtenFiles: [String]
}

struct StudioSSELiveStateEnvelope: Codable, Sendable, Equatable {
    var liveState: StudioLiveState
}

struct StudioSSEDraftUpdated: Codable, Sendable, Equatable {
    var draftId: String
    var updatedAt: String
}

struct StudioSSEDecision: Codable, Sendable, Equatable {
    var reviewStatus: ReviewStatusSnapshot
    var outcome: ReviewDecisionOutcome
    var liveState: StudioLiveState
}

struct ConnectionProfile: Codable, Sendable, Equatable, Hashable, Identifiable {
    var id: String
    var name: String
    var baseURLString: String
    var lastConnectedAt: Date
    var lastTransport: ReviewTransport?
}

struct StudioConnectionTarget: Sendable, Equatable, Hashable {
    let baseURL: URL
    let token: String?

    var canonicalKey: String {
        baseURL.absoluteString
    }

    var isPrivateLanIP: Bool {
        guard let host = baseURL.host?.lowercased(), !host.isEmpty else { return false }
        if host.hasSuffix(".local") { return true }
        let parts = host.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4 else { return false }
        let (a, b) = (parts[0], parts[1])
        if a == 10 { return true }
        if a == 192 && b == 168 { return true }
        if a == 172 && (16...31).contains(b) { return true }
        return false
    }

    var isLoopbackHost: Bool {
        guard let host = baseURL.host?.lowercased(), !host.isEmpty else { return false }
        return host == "127.0.0.1" || host == "localhost" || host == "::1" || host == "[::1]"
    }

    static func parse(_ rawInput: String, fallbackToken: String? = nil) -> StudioConnectionTarget? {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        guard let components = URLComponents(string: trimmed) else {
            if !trimmed.contains("://"),
               let assumed = URLComponents(string: "https://\(trimmed)") {
                return parseComponents(assumed, fallbackToken: fallbackToken)
            }
            return nil
        }

        if components.scheme?.lowercased() == "design-workbench" {
            let nested = components.queryItems?.first(where: { $0.name == "url" })?.value
            if let nested, !nested.isEmpty {
                let directToken = components.queryItems?.first(where: { $0.name == "t" || $0.name == "token" })?.value
                return parse(nested, fallbackToken: directToken ?? fallbackToken)
            }
            return nil
        }

        return parseComponents(components, fallbackToken: fallbackToken)
    }

    private static func parseComponents(
        _ components: URLComponents,
        fallbackToken: String?
    ) -> StudioConnectionTarget? {
        guard let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host,
              !host.isEmpty else {
            return nil
        }

        var token = components.queryItems?.first(where: { $0.name == "t" || $0.name == "token" })?.value
        if token == nil, let fragment = components.fragment, !fragment.isEmpty {
            let fragItems = URLComponents(string: "?\(fragment)")?.queryItems
            token = fragItems?.first(where: { $0.name == "t" || $0.name == "token" })?.value
        }

        var originComponents = URLComponents()
        originComponents.scheme = scheme
        originComponents.host = host
        originComponents.port = components.port

        guard let baseURL = originComponents.url else { return nil }
        let resolvedToken = [token, fallbackToken]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
        return StudioConnectionTarget(baseURL: baseURL, token: resolvedToken)
    }
}

enum StudioIncomingRoute: Equatable, Sendable {
    case pairingOffer(String)
    case hubProject(String)
    case directServer(StudioConnectionTarget)
    case invalid(String)

    static func classify(_ rawInput: String) -> StudioIncomingRoute {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .invalid(rawInput) }

        let lower = trimmed.lowercased()
        if lower.hasPrefix("design-workbench://pair"), trimmed.contains("#") {
            return .pairingOffer(trimmed)
        }

        if let components = URLComponents(string: trimmed),
           components.scheme?.lowercased() == "design-workbench",
           components.host?.lowercased() == "session" {
            if let projectId = components.queryItems?.first(where: { $0.name == "project" || $0.name == "id" })?.value?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !projectId.isEmpty {
                return .hubProject(projectId)
            }
            let pathID = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if !pathID.isEmpty {
                return .hubProject(pathID)
            }
        }

        if let target = StudioConnectionTarget.parse(trimmed) {
            return .directServer(target)
        }
        return .invalid(rawInput)
    }
}
