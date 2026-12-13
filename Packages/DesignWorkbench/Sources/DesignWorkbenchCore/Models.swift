import Foundation

// MARK: - Enumerations

public enum PlatformTarget: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case web
    case apple
    case threeD = "3d"
}

public enum AppleFontDesign: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case `default`
    case rounded
    case monospaced
    case serif
}

public enum LightingMood: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case studioSoftbox = "studio-softbox"
    case naturalDaylight = "natural-daylight"
    case highKeyMinimal = "high-key-minimal"
    case dramaticRim = "dramatic-rim"
}

public enum MaterialFeel: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case matteCeramic = "matte-ceramic"
    case brushedMetal = "brushed-metal"
    case translucentGlass = "translucent-glass"
    case cadClayWire = "cad-clay-wire"
}

public enum CameraPerspective: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case isometricPrecision = "isometric-precision"
    case productHero = "product-hero"
    case spatialPerspective = "spatial-perspective"
}

public enum MotionBudget3D: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case staticLowPower = "static-low-power"
    case interactive60fpsFallback = "interactive-60fps-fallback"
}

public enum FeedbackDecisionIntent: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case revise
    case reject
    case hold
}

/// Ordered semantic color keys (canonical emission order).
public enum SemanticColorKey: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case canvas
    case surface
    case surfaceElevated
    case textPrimary
    case textSecondary
    case border
    case borderStrong
    case accent
    case accentForeground
    case danger
    case success
    case warning
}

// MARK: - Palette & typography

public struct SemanticColorScheme: Codable, Sendable, Equatable, Hashable {
    public var canvas: String
    public var surface: String
    public var surfaceElevated: String
    public var textPrimary: String
    public var textSecondary: String
    public var border: String
    public var borderStrong: String
    public var accent: String
    public var accentForeground: String
    public var danger: String
    public var success: String
    public var warning: String

    public init(
        canvas: String, surface: String, surfaceElevated: String, textPrimary: String,
        textSecondary: String, border: String, borderStrong: String, accent: String,
        accentForeground: String, danger: String, success: String, warning: String
    ) {
        self.canvas = canvas
        self.surface = surface
        self.surfaceElevated = surfaceElevated
        self.textPrimary = textPrimary
        self.textSecondary = textSecondary
        self.border = border
        self.borderStrong = borderStrong
        self.accent = accent
        self.accentForeground = accentForeground
        self.danger = danger
        self.success = success
        self.warning = warning
    }

    public subscript(key: SemanticColorKey) -> String {
        get {
            switch key {
            case .canvas: canvas
            case .surface: surface
            case .surfaceElevated: surfaceElevated
            case .textPrimary: textPrimary
            case .textSecondary: textSecondary
            case .border: border
            case .borderStrong: borderStrong
            case .accent: accent
            case .accentForeground: accentForeground
            case .danger: danger
            case .success: success
            case .warning: warning
            }
        }
        set {
            switch key {
            case .canvas: canvas = newValue
            case .surface: surface = newValue
            case .surfaceElevated: surfaceElevated = newValue
            case .textPrimary: textPrimary = newValue
            case .textSecondary: textSecondary = newValue
            case .border: border = newValue
            case .borderStrong: borderStrong = newValue
            case .accent: accent = newValue
            case .accentForeground: accentForeground = newValue
            case .danger: danger = newValue
            case .success: success = newValue
            case .warning: warning = newValue
            }
        }
    }
}

public struct PartialSemanticColorScheme: Codable, Sendable, Equatable, Hashable {
    public var canvas: String?
    public var surface: String?
    public var surfaceElevated: String?
    public var textPrimary: String?
    public var textSecondary: String?
    public var border: String?
    public var borderStrong: String?
    public var accent: String?
    public var accentForeground: String?
    public var danger: String?
    public var success: String?
    public var warning: String?

    public init() {}

    public subscript(key: SemanticColorKey) -> String? {
        switch key {
        case .canvas: canvas
        case .surface: surface
        case .surfaceElevated: surfaceElevated
        case .textPrimary: textPrimary
        case .textSecondary: textSecondary
        case .border: border
        case .borderStrong: borderStrong
        case .accent: accent
        case .accentForeground: accentForeground
        case .danger: danger
        case .success: success
        case .warning: warning
        }
    }
}

public struct CandidatePalette: Codable, Sendable, Equatable, Hashable {
    public var light: SemanticColorScheme
    public var dark: SemanticColorScheme
    public var highContrastLight: PartialSemanticColorScheme?
    public var highContrastDark: PartialSemanticColorScheme?

    public init(
        light: SemanticColorScheme, dark: SemanticColorScheme,
        highContrastLight: PartialSemanticColorScheme? = nil,
        highContrastDark: PartialSemanticColorScheme? = nil
    ) {
        self.light = light
        self.dark = dark
        self.highContrastLight = highContrastLight
        self.highContrastDark = highContrastDark
    }
}

public struct TypographySpec: Codable, Sendable, Equatable, Hashable {
    public var displayFont: String
    public var bodyFont: String
    public var monoFont: String
    public var appleFontDesign: AppleFontDesign
    public var baseSizePx: Double
    public var scaleRatio: Double

    public init(
        displayFont: String, bodyFont: String, monoFont: String,
        appleFontDesign: AppleFontDesign, baseSizePx: Double, scaleRatio: Double
    ) {
        self.displayFont = displayFont
        self.bodyFont = bodyFont
        self.monoFont = monoFont
        self.appleFontDesign = appleFontDesign
        self.baseSizePx = baseSizePx
        self.scaleRatio = scaleRatio
    }
}

public struct DialSettings: Codable, Sendable, Equatable, Hashable {
    /// 0 = spacious, 100 = dense
    public var density: Double
    /// 0 = crisp/cool precision, 100 = warm/soft
    public var warmth: Double
    /// 0 = soft tonal separation, 100 = crisp explicit rules
    public var borderClarity: Double
    /// 0 = crisp corners, 100 = rounded tactile
    public var roundness: Double
    /// 0 = immediate/crisp, 100 = spring physics
    public var motion: Double

    public init(density: Double, warmth: Double, borderClarity: Double, roundness: Double, motion: Double) {
        self.density = density
        self.warmth = warmth
        self.borderClarity = borderClarity
        self.roundness = roundness
        self.motion = motion
    }
}

public struct Dial3DSettings: Codable, Sendable, Equatable, Hashable {
    public var lightingMood: LightingMood
    public var materialFeel: MaterialFeel
    public var cameraPerspective: CameraPerspective
    public var motionBudget: MotionBudget3D
    public var baseMaterialColor: String
    public var accentMaterialColor: String
    public var backdropLight: String
    public var backdropDark: String

    public init(
        lightingMood: LightingMood, materialFeel: MaterialFeel, cameraPerspective: CameraPerspective,
        motionBudget: MotionBudget3D, baseMaterialColor: String, accentMaterialColor: String,
        backdropLight: String, backdropDark: String
    ) {
        self.lightingMood = lightingMood
        self.materialFeel = materialFeel
        self.cameraPerspective = cameraPerspective
        self.motionBudget = motionBudget
        self.baseMaterialColor = baseMaterialColor
        self.accentMaterialColor = accentMaterialColor
        self.backdropLight = backdropLight
        self.backdropDark = backdropDark
    }
}

public enum LayoutNavigationPattern: String, Codable, Sendable, CaseIterable, Equatable, Hashable {
    case sidebarRail = "sidebar-rail"
    case topTabs = "top-tabs"
    case splitMasterDetail = "split-master-detail"
    case floatingToolbar = "floating-toolbar"
    case inlineSwitcher = "inline-switcher"
}

public enum LayoutSurfaceTreatment: String, Codable, Sendable, CaseIterable, Equatable, Hashable {
    case tonalFlat = "tonal-flat"
    case hairlineGrid = "hairline-grid"
    case insetGrouped = "inset-grouped"
    case elevatedCards = "elevated-cards"
}

public enum LayoutContentPattern: String, Codable, Sendable, CaseIterable, Equatable, Hashable {
    case singleColumn = "single-column"
    case masterDetail = "master-detail"
    case bentoMetrics = "bento-metrics"
    case denseTable = "dense-table"
    case canvasStage = "canvas-stage"
}

public enum LayoutViewportFocus: String, Codable, Sendable, CaseIterable, Equatable, Hashable {
    case immediateWorkspace = "immediate-workspace"
    case metricsDashboard = "metrics-dashboard"
    case editorialIndex = "editorial-index"
    case canvasFirst = "canvas-first"
}

public struct LayoutProfile: Codable, Sendable, Equatable, Hashable {
    public var navigation: LayoutNavigationPattern
    public var surfaceTreatment: LayoutSurfaceTreatment
    public var contentLayout: LayoutContentPattern
    public var viewportFocus: LayoutViewportFocus

    public init(
        navigation: LayoutNavigationPattern,
        surfaceTreatment: LayoutSurfaceTreatment,
        contentLayout: LayoutContentPattern,
        viewportFocus: LayoutViewportFocus
    ) {
        self.navigation = navigation
        self.surfaceTreatment = surfaceTreatment
        self.contentLayout = contentLayout
        self.viewportFocus = viewportFocus
    }

    public func sharesArchetype(with other: LayoutProfile) -> Bool {
        navigation == other.navigation &&
            contentLayout == other.contentLayout &&
            surfaceTreatment == other.surfaceTreatment
    }
}

public struct CandidateDirection: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var tagline: String
    public var rationale: String
    public var referenceMetaphor: String
    public var palette: CandidatePalette
    public var typography: TypographySpec
    public var defaultDials: DialSettings
    public var default3D: Dial3DSettings?
    public var layoutProfile: LayoutProfile?
    public var appleNotes: String?
    public var sceneNotes: String?

    public init(
        id: String, name: String, tagline: String, rationale: String, referenceMetaphor: String,
        palette: CandidatePalette, typography: TypographySpec, defaultDials: DialSettings,
        default3D: Dial3DSettings? = nil, layoutProfile: LayoutProfile? = nil,
        appleNotes: String? = nil, sceneNotes: String? = nil
    ) {
        self.id = id
        self.name = name
        self.tagline = tagline
        self.rationale = rationale
        self.referenceMetaphor = referenceMetaphor
        self.palette = palette
        self.typography = typography
        self.defaultDials = defaultDials
        self.default3D = default3D
        self.layoutProfile = layoutProfile
        self.appleNotes = appleNotes
        self.sceneNotes = sceneNotes
    }
}

// MARK: - Real content

public struct ServiceMetric: Codable, Sendable, Equatable, Hashable {
    public var label: String
    public var value: String
    public var delta: String?

    public init(label: String, value: String, delta: String? = nil) {
        self.label = label
        self.value = value
        self.delta = delta
    }
}

public struct WorkspaceItem: Codable, Sendable, Equatable, Hashable {
    public var title: String
    public var subtitle: String
    public var status: String
    public var meta: String

    public init(title: String, subtitle: String, status: String, meta: String) {
        self.title = title
        self.subtitle = subtitle
        self.status = status
        self.meta = meta
    }
}

public struct EmptyStateCopy: Codable, Sendable, Equatable, Hashable {
    public var title: String
    public var body: String
    public var action: String

    public init(title: String, body: String, action: String) {
        self.title = title
        self.body = body
        self.action = action
    }
}

public struct ErrorStateCopy: Codable, Sendable, Equatable, Hashable {
    public var title: String
    public var body: String
    public var retryLabel: String

    public init(title: String, body: String, retryLabel: String) {
        self.title = title
        self.body = body
        self.retryLabel = retryLabel
    }
}

public struct SceneSubjectSpec: Codable, Sendable, Equatable, Hashable {
    public var name: String
    public var caption: String
    /// `hardware-synth` | `spatial-instrument` | `architectural-object`
    public var presetKind: String

    public init(name: String, caption: String, presetKind: String) {
        self.name = name
        self.caption = caption
        self.presetKind = presetKind
    }
}

public struct RealServiceContent: Codable, Sendable, Equatable, Hashable {
    public var appTitle: String
    public var primaryAction: String
    public var secondaryAction: String
    public var navItems: [String]
    public var metrics: [ServiceMetric]
    public var workspaceTitle: String
    public var workspaceItems: [WorkspaceItem]
    public var longStringSample: String
    public var emptyState: EmptyStateCopy
    public var errorState: ErrorStateCopy
    public var sceneSubject: SceneSubjectSpec?

    public init(
        appTitle: String, primaryAction: String, secondaryAction: String, navItems: [String],
        metrics: [ServiceMetric], workspaceTitle: String, workspaceItems: [WorkspaceItem],
        longStringSample: String, emptyState: EmptyStateCopy, errorState: ErrorStateCopy,
        sceneSubject: SceneSubjectSpec? = nil
    ) {
        self.appTitle = appTitle
        self.primaryAction = primaryAction
        self.secondaryAction = secondaryAction
        self.navItems = navItems
        self.metrics = metrics
        self.workspaceTitle = workspaceTitle
        self.workspaceItems = workspaceItems
        self.longStringSample = longStringSample
        self.emptyState = emptyState
        self.errorState = errorState
        self.sceneSubject = sceneSubject
    }
}

// MARK: - Session, feedback, decisions

public struct SessionProjectInfo: Codable, Sendable, Equatable, Hashable {
    public var name: String
    public var slug: String
    public var oneLiner: String
    public var audience: String
    public var platforms: [PlatformTarget]
    public var references: [String]
    public var constraints: [String]

    public init(
        name: String, slug: String, oneLiner: String, audience: String,
        platforms: [PlatformTarget], references: [String], constraints: [String]
    ) {
        self.name = name
        self.slug = slug
        self.oneLiner = oneLiner
        self.audience = audience
        self.platforms = platforms
        self.references = references
        self.constraints = constraints
    }
}

public struct SessionDraftSpec: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String
    public var label: String
    /// Project-relative path to an HTML file or static bundle directory.
    public var path: String
    public var candidateId: String?
    /// Entry HTML relative path when `path` points to a directory.
    public var entryPoint: String?

    public init(id: String, label: String, path: String, candidateId: String? = nil, entryPoint: String? = nil) {
        self.id = id
        self.label = label
        self.path = path
        self.candidateId = candidateId
        self.entryPoint = entryPoint
    }
}

public struct SessionSpec: Codable, Sendable, Equatable {
    public var version: Int
    public var round: Int
    public var project: SessionProjectInfo
    public var realContent: RealServiceContent
    public var candidates: [CandidateDirection]
    public var drafts: [SessionDraftSpec]?

    public init(
        version: Int = 1, round: Int, project: SessionProjectInfo, realContent: RealServiceContent,
        candidates: [CandidateDirection], drafts: [SessionDraftSpec]? = nil
    ) {
        self.version = version
        self.round = round
        self.project = project
        self.realContent = realContent
        self.candidates = candidates
        self.drafts = drafts
    }
}

public struct FeedbackSpec: Codable, Sendable, Equatable {
    public var version: Int
    public var round: Int
    public var timestamp: String
    public var selectedCandidateId: String
    public var dials: DialSettings
    public var dials3D: Dial3DSettings?
    public var rejectedPatterns: [String]
    public var notes: String
    public var decision: FeedbackDecisionIntent?

    public init(
        version: Int = 1, round: Int, timestamp: String, selectedCandidateId: String,
        dials: DialSettings, dials3D: Dial3DSettings? = nil, rejectedPatterns: [String],
        notes: String, decision: FeedbackDecisionIntent? = nil
    ) {
        self.version = version
        self.round = round
        self.timestamp = timestamp
        self.selectedCandidateId = selectedCandidateId
        self.dials = dials
        self.dials3D = dials3D
        self.rejectedPatterns = rejectedPatterns
        self.notes = notes
        self.decision = decision
    }
}

public struct DecisionsSpec: Codable, Sendable, Equatable {
    public var version: Int
    public var lockedAt: String
    public var project: SessionProjectInfo
    public var selectedCandidate: CandidateDirection
    public var dials: DialSettings
    public var dials3D: Dial3DSettings?
    public var rejectedPatterns: [String]
    public var notes: String
    public var realContent: RealServiceContent

    public init(
        version: Int = 1, lockedAt: String, project: SessionProjectInfo,
        selectedCandidate: CandidateDirection, dials: DialSettings, dials3D: Dial3DSettings? = nil,
        rejectedPatterns: [String], notes: String, realContent: RealServiceContent
    ) {
        self.version = version
        self.lockedAt = lockedAt
        self.project = project
        self.selectedCandidate = selectedCandidate
        self.dials = dials
        self.dials3D = dials3D
        self.rejectedPatterns = rejectedPatterns
        self.notes = notes
        self.realContent = realContent
    }
}

// MARK: - DTCG tokens

public struct DtcgTokenLeaf<Value: Codable & Sendable & Equatable>: Codable, Sendable, Equatable {
    public var value: Value
    public var type: String
    public var description: String?

    enum CodingKeys: String, CodingKey {
        case value = "$value"
        case type = "$type"
        case description = "$description"
    }

    public init(_ value: Value, _ type: String, _ description: String? = nil) {
        self.value = value
        self.type = type
        self.description = description
    }
}

public typealias StringLeaf = DtcgTokenLeaf<String>
public typealias NumberLeaf = DtcgTokenLeaf<Double>
public typealias BoolLeaf = DtcgTokenLeaf<Bool>
public typealias Vec3Leaf = DtcgTokenLeaf<[Double]>

public struct DtcgColorScheme: Codable, Sendable, Equatable {
    public var canvas: StringLeaf
    public var surface: StringLeaf
    public var surfaceElevated: StringLeaf
    public var textPrimary: StringLeaf
    public var textSecondary: StringLeaf
    public var border: StringLeaf
    public var borderStrong: StringLeaf
    public var accent: StringLeaf
    public var accentForeground: StringLeaf
    public var danger: StringLeaf
    public var success: StringLeaf
    public var warning: StringLeaf

    public subscript(key: SemanticColorKey) -> StringLeaf {
        switch key {
        case .canvas: canvas
        case .surface: surface
        case .surfaceElevated: surfaceElevated
        case .textPrimary: textPrimary
        case .textSecondary: textSecondary
        case .border: border
        case .borderStrong: borderStrong
        case .accent: accent
        case .accentForeground: accentForeground
        case .danger: danger
        case .success: success
        case .warning: warning
        }
    }
}

public struct DtcgTokens: Codable, Sendable, Equatable {
    public struct Meta: Codable, Sendable, Equatable {
        public var project: String
        public var slug: String
        public var directionId: String
        public var directionName: String
        public var platforms: [PlatformTarget]
    }

    public struct Colors: Codable, Sendable, Equatable {
        public var light: DtcgColorScheme
        public var dark: DtcgColorScheme
        public var highContrastLight: DtcgColorScheme
        public var highContrastDark: DtcgColorScheme
    }

    public struct Typography: Codable, Sendable, Equatable {
        public struct FontFamily: Codable, Sendable, Equatable {
            public var display: StringLeaf
            public var body: StringLeaf
            public var mono: StringLeaf
        }

        public struct Size: Codable, Sendable, Equatable {
            public var caption: StringLeaf
            public var body: StringLeaf
            public var callout: StringLeaf
            public var headline: StringLeaf
            public var title: StringLeaf
            public var display: StringLeaf
        }

        public struct LineHeight: Codable, Sendable, Equatable {
            public var tight: NumberLeaf
            public var normal: NumberLeaf
            public var relaxed: NumberLeaf
        }

        public var fontFamily: FontFamily
        public var appleDesign: StringLeaf
        public var size: Size
        public var lineHeight: LineHeight
    }

    public struct Spacing: Codable, Sendable, Equatable {
        public var xs: StringLeaf
        public var sm: StringLeaf
        public var md: StringLeaf
        public var lg: StringLeaf
        public var xl: StringLeaf
        public var xxl: StringLeaf
        public var panelPadding: StringLeaf
        public var rowGap: StringLeaf
    }

    public struct Radius: Codable, Sendable, Equatable {
        public var none: StringLeaf
        public var sm: StringLeaf
        public var md: StringLeaf
        public var lg: StringLeaf
        public var pill: StringLeaf
    }

    public struct Border: Codable, Sendable, Equatable {
        public var width: StringLeaf
        public var strongWidth: StringLeaf
        public var focusRingWidth: StringLeaf
    }

    public struct Motion: Codable, Sendable, Equatable {
        public var durationFast: StringLeaf
        public var durationBase: StringLeaf
        public var durationSlow: StringLeaf
        public var easing: StringLeaf
        public var springResponse: NumberLeaf
        public var springDamping: NumberLeaf
        public var reducedMotionPolicy: StringLeaf
    }

    public var schema: String?
    public var meta: Meta
    public var color: Colors
    public var typography: Typography
    public var spacing: Spacing
    public var radius: Radius
    public var border: Border
    public var motion: Motion

    enum CodingKeys: String, CodingKey {
        case schema = "$schema"
        case meta, color, typography, spacing, radius, border, motion
    }
}

public struct PbrMaterialToken: Codable, Sendable, Equatable {
    public var color: StringLeaf
    public var roughness: NumberLeaf
    public var metalness: NumberLeaf
    public var ior: NumberLeaf
    public var envIntensity: NumberLeaf
    public var transmission: NumberLeaf
    public var clearcoat: NumberLeaf
    public var wireframe: BoolLeaf
    public var emissive: StringLeaf
    public var emissiveIntensity: NumberLeaf
}

public struct LightRigToken: Codable, Sendable, Equatable {
    public var color: StringLeaf
    public var intensity: NumberLeaf
    public var position: Vec3Leaf
    public var castShadow: BoolLeaf
}

public struct Tokens3D: Codable, Sendable, Equatable {
    public struct Meta: Codable, Sendable, Equatable {
        public var project: String
        public var slug: String
        public var directionId: String
        public var lightingMood: LightingMood
        public var materialFeel: MaterialFeel
        public var cameraPerspective: CameraPerspective
        public var motionBudget: MotionBudget3D
    }

    public struct Lighting: Codable, Sendable, Equatable {
        public var ambientIntensity: NumberLeaf
        public var envMapIntensity: NumberLeaf
        public var maxShadowCastingLights: NumberLeaf
        public var key: LightRigToken
        public var fill: LightRigToken
        public var rim: LightRigToken
    }

    public struct Materials: Codable, Sendable, Equatable {
        public var primary: PbrMaterialToken
        public var secondary: PbrMaterialToken
        public var accent: PbrMaterialToken
        public var ground: PbrMaterialToken
    }

    public struct Camera: Codable, Sendable, Equatable {
        /// `perspective` | `orthographic`
        public var projection: StringLeaf
        public var fovDeg: NumberLeaf
        public var near: NumberLeaf
        public var far: NumberLeaf
        public var position: Vec3Leaf
        public var target: Vec3Leaf
    }

    public struct Environment: Codable, Sendable, Equatable {
        public var backdropLight: StringLeaf
        public var backdropDark: StringLeaf
        public var fogEnabled: BoolLeaf
        public var fogNear: NumberLeaf
        public var fogFar: NumberLeaf
        public var groundGridVisible: BoolLeaf
    }

    public struct Budgets: Codable, Sendable, Equatable {
        public var targetFps: NumberLeaf
        public var idleFps: NumberLeaf
        public var maxDrawCalls: NumberLeaf
        public var maxTriangles: NumberLeaf
        public var maxTextureMemoryMb: NumberLeaf
        /// `static-keyframe` | `instant-snap`
        public var reducedMotionFallback: StringLeaf
    }

    public var schema: String?
    public var meta: Meta
    public var lighting: Lighting
    public var materials: Materials
    public var camera: Camera
    public var environment: Environment
    public var budgets: Budgets

    enum CodingKeys: String, CodingKey {
        case schema = "$schema"
        case meta, lighting, materials, camera, environment, budgets
    }
}

// MARK: - Allowlist

public struct AllowlistEntry: Codable, Sendable, Equatable, Hashable {
    public var ruleId: String
    public var path: String
    public var reason: String

    public init(ruleId: String, path: String, reason: String) {
        self.ruleId = ruleId
        self.path = path
        self.reason = reason
    }
}

public struct AllowlistSpec: Codable, Sendable, Equatable {
    public var version: Int
    public var entries: [AllowlistEntry]

    public init(version: Int = 1, entries: [AllowlistEntry]) {
        self.version = version
        self.entries = entries
    }
}
