import CoreGraphics
import Foundation

// MARK: - Fundamental Value Geometry & Colors

struct CanvasPoint: Codable, Sendable, Equatable, Hashable {
    var x: Double
    var y: Double

    static let zero = CanvasPoint(x: 0, y: 0)

    var cgPoint: CGPoint { CGPoint(x: x, y: y) }

    init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    init(_ point: CGPoint) {
        self.x = Double(point.x)
        self.y = Double(point.y)
    }

    static func + (lhs: CanvasPoint, rhs: CanvasPoint) -> CanvasPoint {
        CanvasPoint(x: lhs.x + rhs.x, y: lhs.y + rhs.y)
    }

    static func - (lhs: CanvasPoint, rhs: CanvasPoint) -> CanvasPoint {
        CanvasPoint(x: lhs.x - rhs.x, y: lhs.y - rhs.y)
    }

    static func * (lhs: CanvasPoint, rhs: Double) -> CanvasPoint {
        CanvasPoint(x: lhs.x * rhs, y: lhs.y * rhs)
    }

    func distance(to other: CanvasPoint) -> Double {
        hypot(other.x - x, other.y - y)
    }
}

struct CanvasSize: Codable, Sendable, Equatable, Hashable {
    var width: Double
    var height: Double

    var cgSize: CGSize { CGSize(width: width, height: height) }
}

struct CanvasRect: Codable, Sendable, Equatable, Hashable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    static let zero = CanvasRect(x: 0, y: 0, width: 0, height: 0)

    init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    init(_ rect: CGRect) {
        self.x = Double(rect.origin.x)
        self.y = Double(rect.origin.y)
        self.width = Double(rect.size.width)
        self.height = Double(rect.size.height)
    }

    var cgRect: CGRect { CGRect(x: x, y: y, width: width, height: height) }
    var origin: CanvasPoint { CanvasPoint(x: x, y: y) }
    var size: CanvasSize { CanvasSize(width: width, height: height) }
    var minX: Double { x }
    var midX: Double { x + width / 2.0 }
    var maxX: Double { x + width }
    var minY: Double { y }
    var midY: Double { y + height / 2.0 }
    var maxY: Double { y + height }

    var standardized: CanvasRect {
        CanvasRect(cgRect.standardized)
    }

    func contains(_ point: CanvasPoint) -> Bool {
        point.x >= minX && point.x <= maxX && point.y >= minY && point.y <= maxY
    }

    func intersects(_ other: CanvasRect) -> Bool {
        maxX >= other.minX && minX <= other.maxX && maxY >= other.minY && minY <= other.maxY
    }
}

struct CanvasRGBA: Codable, Sendable, Equatable, Hashable {
    var r: Double
    var g: Double
    var b: Double
    var a: Double

    static let sRGBColorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    static let black = CanvasRGBA(r: 0, g: 0, b: 0, a: 1)
    static let white = CanvasRGBA(r: 1, g: 1, b: 1, a: 1)
    static let clear = CanvasRGBA(r: 0, g: 0, b: 0, a: 0)

    init(r: Double, g: Double, b: Double, a: Double = 1.0) {
        self.r = max(0, min(1, r))
        self.g = max(0, min(1, g))
        self.b = max(0, min(1, b))
        self.a = max(0, min(1, a))
    }

    init?(hex: String, alpha: Double = 1.0) {
        var clean = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.hasPrefix("#") { clean.removeFirst() }
        if clean.count == 3 {
            let chars = Array(clean)
            clean = "\(chars[0])\(chars[0])\(chars[1])\(chars[1])\(chars[2])\(chars[2])"
        }
        if clean.count == 6, let val = UInt32(clean, radix: 16) {
            self.r = Double((val >> 16) & 0xFF) / 255.0
            self.g = Double((val >> 8) & 0xFF) / 255.0
            self.b = Double(val & 0xFF) / 255.0
            self.a = max(0, min(1, alpha))
        } else if clean.count == 8, let val = UInt32(clean, radix: 16) {
            self.r = Double((val >> 24) & 0xFF) / 255.0
            self.g = Double((val >> 16) & 0xFF) / 255.0
            self.b = Double((val >> 8) & 0xFF) / 255.0
            self.a = Double(val & 0xFF) / 255.0 * max(0, min(1, alpha))
        } else {
            return nil
        }
    }

    var hexString: String {
        let ir = Int((max(0, min(1, r)) * 255).rounded())
        let ig = Int((max(0, min(1, g)) * 255).rounded())
        let ib = Int((max(0, min(1, b)) * 255).rounded())
        return String(format: "#%02X%02X%02X", ir, ig, ib)
    }

    func withAlpha(_ opacity: Double) -> CanvasRGBA {
        CanvasRGBA(r: r, g: g, b: b, a: a * max(0, min(1, opacity)))
    }

    var cgColor: CGColor {
        CGColor(colorSpace: Self.sRGBColorSpace, components: [r, g, b, a])!
    }
}

struct CornerRadii: Codable, Sendable, Equatable, Hashable {
    var topLeft: Double
    var topRight: Double
    var bottomRight: Double
    var bottomLeft: Double

    static let zero = CornerRadii(topLeft: 0, topRight: 0, bottomRight: 0, bottomLeft: 0)

    static func all(_ radius: Double) -> CornerRadii {
        let r = max(0, radius)
        return CornerRadii(topLeft: r, topRight: r, bottomRight: r, bottomLeft: r)
    }

    var isUniform: Bool {
        abs(topLeft - topRight) < 0.001 &&
        abs(topLeft - bottomRight) < 0.001 &&
        abs(topLeft - bottomLeft) < 0.001
    }
}

// MARK: - Design Workbench Token References

enum SemanticColorTokenKey: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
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

    var displayName: String { rawValue }
}

enum RadiusTokenKey: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case sm
    case md
    case lg

    var displayName: String {
        switch self {
        case .sm: "Radius SM"
        case .md: "Radius MD"
        case .lg: "Radius LG"
        }
    }
}

enum SpacingTokenKey: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case xs
    case sm
    case md
    case lg
    case panelPadding
    case rowGap

    var displayName: String { rawValue }
}

enum TypographyTokenKey: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case caption
    case body
    case callout
    case headline
    case title
    case display

    var displayName: String { rawValue }
}

// MARK: - Styling Layers

enum CanvasBlendMode: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case normal
    case multiply
    case screen
    case overlay
    case darken
    case lighten
    case colorDodge
    case colorBurn
    case softLight
    case hardLight
    case difference
    case exclusion

    var cgBlendMode: CGBlendMode {
        switch self {
        case .normal: .normal
        case .multiply: .multiply
        case .screen: .screen
        case .overlay: .overlay
        case .darken: .darken
        case .lighten: .lighten
        case .colorDodge: .colorDodge
        case .colorBurn: .colorBurn
        case .softLight: .softLight
        case .hardLight: .hardLight
        case .difference: .difference
        case .exclusion: .exclusion
        }
    }
}

struct GradientStop: Codable, Sendable, Equatable, Hashable {
    var position: Double
    var color: CanvasRGBA
    var tokenRef: SemanticColorTokenKey?
}

struct LinearGradientData: Codable, Sendable, Equatable, Hashable {
    var start: CanvasPoint
    var end: CanvasPoint
    var stops: [GradientStop]
}

struct RadialGradientData: Codable, Sendable, Equatable, Hashable {
    var center: CanvasPoint
    var radius: Double
    var stops: [GradientStop]
}

enum PaintKind: Codable, Sendable, Equatable, Hashable {
    case solid(CanvasRGBA)
    case linearGradient(LinearGradientData)
    case radialGradient(RadialGradientData)
}

struct PaintLayer: Codable, Sendable, Equatable, Hashable, Identifiable {
    var id: UUID = UUID()
    var enabled: Bool = true
    var opacity: Double = 1.0
    var kind: PaintKind
    var tokenRef: SemanticColorTokenKey?

    static func solid(_ color: CanvasRGBA, token: SemanticColorTokenKey? = nil, opacity: Double = 1.0) -> PaintLayer {
        PaintLayer(id: UUID(), enabled: true, opacity: opacity, kind: .solid(color), tokenRef: token)
    }
}

enum StrokeAlign: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case center
    case inside
    case outside
}

enum StrokeCap: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case butt
    case round
    case square

    var cgLineCap: CGLineCap {
        switch self {
        case .butt: .butt
        case .round: .round
        case .square: .square
        }
    }
}

enum StrokeJoin: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case miter
    case round
    case bevel

    var cgLineJoin: CGLineJoin {
        switch self {
        case .miter: .miter
        case .round: .round
        case .bevel: .bevel
        }
    }
}

struct StrokeLayer: Codable, Sendable, Equatable, Hashable, Identifiable {
    var id: UUID = UUID()
    var enabled: Bool = true
    var paint: PaintLayer
    var width: Double = 1.0
    var align: StrokeAlign = .center
    var cap: StrokeCap = .round
    var join: StrokeJoin = .round
    var dashPattern: [Double] = []
}

struct ShadowSpec: Codable, Sendable, Equatable, Hashable {
    var offsetX: Double
    var offsetY: Double
    var blur: Double
    var spread: Double
    var color: CanvasRGBA
    var tokenRef: SemanticColorTokenKey?
}

enum EffectKind: Codable, Sendable, Equatable, Hashable {
    case dropShadow(ShadowSpec)
    case innerShadow(ShadowSpec)
    case layerBlur(radius: Double)
    case backgroundBlur(radius: Double)
}

struct EffectLayer: Codable, Sendable, Equatable, Hashable, Identifiable {
    var id: UUID = UUID()
    var enabled: Bool = true
    var kind: EffectKind
}

// MARK: - Vector, Text, Image, Layout & Component Data

enum HandleMode: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case sharp
    case mirrored
    case asymmetric
    case disconnected
}

/// A cubic Bezier anchor vertex stored in node-local coordinates (`0...frame.width`, `0...frame.height`).
/// `handleIn` and `handleOut` are stored as offsets relative to `position`.
struct VectorPoint: Codable, Sendable, Equatable, Hashable, Identifiable {
    var id: UUID = UUID()
    var position: CanvasPoint
    var handleIn: CanvasPoint?
    var handleOut: CanvasPoint?
    var handleMode: HandleMode = .sharp
}

struct VectorSubpath: Codable, Sendable, Equatable, Hashable, Identifiable {
    var id: UUID = UUID()
    var points: [VectorPoint]
    var isClosed: Bool = false
}

enum VectorFillRule: String, Codable, Sendable, Equatable, Hashable {
    case nonZero
    case evenOdd
}

struct VectorPathData: Codable, Sendable, Equatable, Hashable {
    var subpaths: [VectorSubpath]
    var fillRule: VectorFillRule = .nonZero
}

enum BooleanOpKind: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case union
    case subtract
    case intersect
    case exclude

    var displayTitle: String {
        switch self {
        case .union: "Union"
        case .subtract: "Subtract"
        case .intersect: "Intersect"
        case .exclude: "Exclude"
        }
    }

    var systemImage: String {
        switch self {
        case .union: "square.on.square"
        case .subtract: "square.on.square.dashed"
        case .intersect: "square.on.square.intersection.dashed"
        case .exclude: "square.on.square.squareshape.controlhandles"
        }
    }
}

enum TextHorizontalAlign: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case leading
    case center
    case trailing
}

enum TextVerticalAlign: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case top
    case center
    case bottom
}

enum TextFontWeight: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case regular
    case medium
    case semibold
    case bold
}

struct TextNodeData: Codable, Sendable, Equatable, Hashable {
    var content: String
    var fontFamily: String = "SF Pro Text"
    var fontWeight: TextFontWeight = .regular
    var fontSize: Double = 15
    var lineHeightMultiple: Double = 1.3
    var letterSpacing: Double = 0
    var horizontalAlign: TextHorizontalAlign = .leading
    var verticalAlign: TextVerticalAlign = .top
    var textStyleTokenRef: TypographyTokenKey?
}

enum ImageScaleMode: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case fill
    case fit
    case stretch
}

struct ImageNodeData: Codable, Sendable, Equatable, Hashable {
    var base64Data: String?
    var relativePath: String?
    var scaleMode: ImageScaleMode = .fill
}

enum FramePreset: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case iPhone17 = "iphone-17"
    case iPadPro11 = "ipad-pro-11"
    case desktopWeb = "desktop-web"
    case cardComponent = "card-component"
    case custom

    var displayTitle: String {
        switch self {
        case .iPhone17: "iPhone (393×852)"
        case .iPadPro11: "iPad Pro 11\" (834×1194)"
        case .desktopWeb: "Desktop Web (1440×900)"
        case .cardComponent: "Component Card (360×240)"
        case .custom: "Custom Frame"
        }
    }

    var defaultSize: CanvasSize {
        switch self {
        case .iPhone17: CanvasSize(width: 393, height: 852)
        case .iPadPro11: CanvasSize(width: 834, height: 1194)
        case .desktopWeb: CanvasSize(width: 1440, height: 900)
        case .cardComponent: CanvasSize(width: 360, height: 240)
        case .custom: CanvasSize(width: 320, height: 240)
        }
    }
}

struct NodeOverride: Codable, Sendable, Equatable, Hashable {
    var name: String?
    var visible: Bool?
    var opacity: Double?
    var textContent: String?
    var fills: [PaintLayer]?
    var strokes: [StrokeLayer]?
}

struct ComponentInstanceData: Codable, Sendable, Equatable, Hashable {
    var masterId: UUID
    var overrides: [UUID: NodeOverride] = [:]

    enum CodingKeys: String, CodingKey {
        case masterId
        case overrides
    }

    init(masterId: UUID, overrides: [UUID: NodeOverride] = [:]) {
        self.masterId = masterId
        self.overrides = overrides
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        masterId = try c.decode(UUID.self, forKey: .masterId)
        let rawMap = try c.decodeIfPresent([String: NodeOverride].self, forKey: .overrides) ?? [:]
        var decoded: [UUID: NodeOverride] = [:]
        for (k, v) in rawMap {
            if let uuid = UUID(uuidString: k) {
                decoded[uuid] = v
            }
        }
        overrides = decoded
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(masterId, forKey: .masterId)
        var rawMap: [String: NodeOverride] = [:]
        for (k, v) in overrides {
            rawMap[k.uuidString] = v
        }
        try c.encode(rawMap, forKey: .overrides)
    }
}

enum HorizontalConstraint: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case min
    case max
    case center
    case scale
    case minMax
}

enum VerticalConstraint: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case min
    case max
    case center
    case scale
    case minMax
}

struct LayoutConstraints: Codable, Sendable, Equatable, Hashable {
    var horizontal: HorizontalConstraint = .min
    var vertical: VerticalConstraint = .min
}

enum AutoLayoutAxis: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case horizontal
    case vertical
}

enum PrimaryAxisAlignment: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case start
    case center
    case end
    case spaceBetween
}

enum CrossAxisAlignment: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case start
    case center
    case end
    case stretch
}

enum AxisSizingMode: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case fixed
    case hug
    case fill
}

struct LayoutSizing: Codable, Sendable, Equatable, Hashable {
    var horizontal: AxisSizingMode = .fixed
    var vertical: AxisSizingMode = .fixed
}

struct EdgeInsetsData: Codable, Sendable, Equatable, Hashable {
    var top: Double
    var right: Double
    var bottom: Double
    var left: Double

    static let zero = EdgeInsetsData(top: 0, right: 0, bottom: 0, left: 0)
    static func all(_ value: Double) -> EdgeInsetsData {
        EdgeInsetsData(top: value, right: value, bottom: value, left: value)
    }
}

struct AutoLayoutConfig: Codable, Sendable, Equatable, Hashable {
    var axis: AutoLayoutAxis = .vertical
    var gap: Double = 12
    var padding: EdgeInsetsData = .all(16)
    var primaryAlign: PrimaryAxisAlignment = .start
    var crossAlign: CrossAxisAlignment = .start
    var wrap: Bool = false
    var spacingTokenRef: SpacingTokenKey?
}

// MARK: - Scene Graph Node, Page & Document

enum CanvasNodeKind: Codable, Sendable, Equatable, Hashable {
    case frame(preset: FramePreset?)
    case group
    case rectangle
    case ellipse(startAngleDeg: Double, endAngleDeg: Double, innerRadiusRatio: Double)
    case line
    case polygon(sides: Int, starInnerRatio: Double?)
    case vector(VectorPathData)
    case boolean(BooleanOpKind)
    case text(TextNodeData)
    case image(ImageNodeData)
    case componentMaster
    case componentInstance(ComponentInstanceData)

    var systemImage: String {
        switch self {
        case .frame: "number"
        case .group: "folder"
        case .rectangle: "rectangle"
        case .ellipse: "circle"
        case .line: "line.diagonal"
        case .polygon(_, let inner): inner == nil ? "hexagon" : "star"
        case .vector: "pencil.and.outline"
        case .boolean(let op): op.systemImage
        case .text: "textformat"
        case .image: "photo"
        case .componentMaster: "diamond.fill"
        case .componentInstance: "diamond"
        }
    }

    var isContainer: Bool {
        switch self {
        case .frame, .group, .boolean, .componentMaster, .componentInstance: true
        default: false
        }
    }

    var isComponent: Bool {
        switch self {
        case .componentMaster, .componentInstance: true
        default: false
        }
    }
}

struct CanvasNode: Codable, Sendable, Equatable, Identifiable {
    var id: UUID = UUID()
    var name: String
    var kind: CanvasNodeKind
    var parentId: UUID?
    var childIds: [UUID] = []
    var frame: CanvasRect
    var rotation: Double = 0
    var visible: Bool = true
    var locked: Bool = false
    var clipsContent: Bool = false
    var opacity: Double = 1.0
    var blendMode: CanvasBlendMode = .normal
    var constraints: LayoutConstraints = LayoutConstraints()
    var autoLayout: AutoLayoutConfig?
    var layoutSizing: LayoutSizing = LayoutSizing()
    var fills: [PaintLayer] = []
    var strokes: [StrokeLayer] = []
    var effects: [EffectLayer] = []
    var cornerRadius: CornerRadii = .zero
    var radiusTokenRef: RadiusTokenKey?
    var spacingTokenRef: SpacingTokenKey?
}

struct CanvasPage: Codable, Sendable, Equatable, Identifiable {
    var id: UUID = UUID()
    var name: String
    var candidateId: String? = nil
    var backgroundColor: CanvasRGBA = CanvasRGBA(r: 0.945, g: 0.953, b: 0.965, a: 1.0)
    var rootNodeIds: [UUID] = []
    var nodes: [UUID: CanvasNode] = [:]

    enum CodingKeys: String, CodingKey {
        case id, name, candidateId, backgroundColor, rootNodeIds, nodes
    }

    init(
        id: UUID = UUID(),
        name: String,
        candidateId: String? = nil,
        backgroundColor: CanvasRGBA = CanvasRGBA(r: 0.945, g: 0.953, b: 0.965, a: 1.0),
        rootNodeIds: [UUID] = [],
        nodes: [UUID: CanvasNode] = [:]
    ) {
        self.id = id
        self.name = name
        self.candidateId = candidateId
        self.backgroundColor = backgroundColor
        self.rootNodeIds = rootNodeIds
        self.nodes = nodes
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        candidateId = try c.decodeIfPresent(String.self, forKey: .candidateId)
        backgroundColor = try c.decodeIfPresent(CanvasRGBA.self, forKey: .backgroundColor)
            ?? CanvasRGBA(r: 0.945, g: 0.953, b: 0.965, a: 1.0)
        rootNodeIds = try c.decodeIfPresent([UUID].self, forKey: .rootNodeIds) ?? []
        let rawMap = try c.decodeIfPresent([String: CanvasNode].self, forKey: .nodes) ?? [:]
        var map: [UUID: CanvasNode] = [:]
        for (k, node) in rawMap {
            if let uuid = UUID(uuidString: k) {
                map[uuid] = node
            } else {
                map[node.id] = node
            }
        }
        nodes = map
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encodeIfPresent(candidateId, forKey: .candidateId)
        try c.encode(backgroundColor, forKey: .backgroundColor)
        try c.encode(rootNodeIds, forKey: .rootNodeIds)
        var rawMap: [String: CanvasNode] = [:]
        for (k, node) in nodes {
            rawMap[k.uuidString] = node
        }
        try c.encode(rawMap, forKey: .nodes)
    }

    func childNodes(of parentId: UUID?) -> [CanvasNode] {
        let ids = parentId.flatMap { nodes[$0]?.childIds } ?? rootNodeIds
        return ids.compactMap { nodes[$0] }
    }
}

struct CanvasDocument: Codable, Sendable, Equatable, Identifiable {
    var schemaVersion: Int = 1
    var id: UUID = UUID()
    var name: String
    var revision: Int = 1
    var pages: [CanvasPage]
    var activePageId: UUID
    var updatedAt: String

    var activePage: CanvasPage {
        get {
            pages.first(where: { $0.id == activePageId }) ?? pages[0]
        }
        set {
            if let idx = pages.firstIndex(where: { $0.id == activePageId }) {
                pages[idx] = newValue
            } else if !pages.isEmpty {
                pages[0] = newValue
            } else {
                pages = [newValue]
                activePageId = newValue.id
            }
        }
    }

    static func isoNow() -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        f.timeZone = TimeZone(identifier: "UTC")
        return f.string(from: Date())
    }

    /// Creates a rich multi-artboard starter canvas bound to Design Workbench tokens when a session is supplied.
    static func makeStarter(from session: SessionSpec? = nil) -> CanvasDocument {
        let projectName = session?.project.name ?? "Untitled Canvas"
        let pages: [CanvasPage]
        if let session, !session.candidates.isEmpty {
            pages = session.candidates.enumerated().map { idx, cand in
                makeStarterPage(
                    session: session,
                    candidate: cand,
                    index: idx,
                    pageName: cand.name,
                    candidateId: cand.id
                )
            }
        } else {
            pages = [
                makeStarterPage(
                    session: session,
                    candidate: nil,
                    index: 0,
                    pageName: "Page 1",
                    candidateId: nil
                )
            ]
        }

        return CanvasDocument(
            schemaVersion: 1,
            id: UUID(),
            name: "\(projectName) Canvas",
            revision: 1,
            pages: pages,
            activePageId: pages[0].id,
            updatedAt: isoNow()
        )
    }

    private static func makeStarterPage(
        session: SessionSpec?,
        candidate: CandidateDirection?,
        index: Int,
        pageName: String,
        candidateId: String?
    ) -> CanvasPage {
        let scheme = candidate?.palette.light
        let canvasColor = scheme.flatMap { CanvasRGBA(hex: $0.canvas) } ?? CanvasRGBA(hex: "#F6F7FA")!
        let surfaceColor = scheme.flatMap { CanvasRGBA(hex: $0.surface) } ?? .white
        let surfaceElevated = scheme.flatMap { CanvasRGBA(hex: $0.surfaceElevated) } ?? .white
        let accentColor = scheme.flatMap { CanvasRGBA(hex: $0.accent) } ?? CanvasRGBA(hex: "#2457D6")!
        let accentFg = scheme.flatMap { CanvasRGBA(hex: $0.accentForeground) } ?? .white
        let textPrimary = scheme.flatMap { CanvasRGBA(hex: $0.textPrimary) } ?? CanvasRGBA(hex: "#111827")!
        let textSecondary = scheme.flatMap { CanvasRGBA(hex: $0.textSecondary) } ?? CanvasRGBA(hex: "#525866")!
        let borderColor = scheme.flatMap { CanvasRGBA(hex: $0.border) } ?? CanvasRGBA(hex: "#E1E4EA")!

        let projectName = session?.project.name ?? "Untitled Canvas"
        let appTitle = session?.realContent.appTitle ?? "Studio Workspace"
        let primaryLabel = session?.realContent.primaryAction ?? "Export Kit"
        let secondaryLabel = session?.realContent.secondaryAction ?? "Compare"
        let rowTitle = session?.realContent.workspaceItems.first?.title ?? "Interactive Design System"
        let rowSub = session?.realContent.workspaceItems.first?.subtitle ?? "Token-bound frames, Auto Layout & cubic Bezier vectors"

        let useSidebarArchetype: Bool = {
            if let nav = candidate?.effectiveLayoutProfile.navigation {
                return nav == .sidebarRail || nav == .splitMasterDetail
            }
            return index % 2 == 1
        }()

        var page = CanvasPage(name: pageName, candidateId: candidateId)

        // 1) Primary Button Component Master (reusable!)
        let btnMasterId = UUID()
        let btnTextId = UUID()
        let btnText = CanvasNode(
            id: btnTextId,
            name: "Label",
            kind: .text(TextNodeData(
                content: primaryLabel,
                fontFamily: "SF Pro Text",
                fontWeight: .semibold,
                fontSize: 14,
                lineHeightMultiple: 1.2,
                letterSpacing: 0,
                horizontalAlign: .center,
                verticalAlign: .center,
                textStyleTokenRef: .callout
            )),
            parentId: btnMasterId,
            frame: CanvasRect(x: 16, y: 10, width: 92, height: 18),
            layoutSizing: LayoutSizing(horizontal: .hug, vertical: .hug),
            fills: [.solid(accentFg, token: .accentForeground)]
        )
        let btnMaster = CanvasNode(
            id: btnMasterId,
            name: "Primary Button",
            kind: .componentMaster,
            parentId: nil,
            childIds: [btnTextId],
            frame: CanvasRect(x: useSidebarArchetype ? 860 : 560, y: 80, width: 132, height: 40),
            clipsContent: false,
            autoLayout: AutoLayoutConfig(
                axis: .horizontal,
                gap: 8,
                padding: EdgeInsetsData(top: 10, right: 18, bottom: 10, left: 18),
                primaryAlign: .center,
                crossAlign: .center,
                wrap: false,
                spacingTokenRef: .sm
            ),
            layoutSizing: LayoutSizing(horizontal: .hug, vertical: .hug),
            fills: [.solid(accentColor, token: .accent)],
            cornerRadius: .all(10),
            radiusTokenRef: .md
        )
        page.nodes[btnMasterId] = btnMaster
        page.nodes[btnTextId] = btnText
        page.rootNodeIds.append(btnMasterId)

        if useSidebarArchetype {
            let screenId = UUID()
            let railId = UUID()
            let railTitleId = UUID()
            let railNavId = UUID()
            let mainPaneId = UUID()
            let cardId = UUID()
            let cardTitleId = UUID()
            let cardSubId = UUID()
            let btnInstId = UUID()

            let railTitle = CanvasNode(
                id: railTitleId,
                name: "Sidebar Title",
                kind: .text(TextNodeData(
                    content: appTitle,
                    fontFamily: "SF Pro Display",
                    fontWeight: .bold,
                    fontSize: 17,
                    lineHeightMultiple: 1.2,
                    letterSpacing: -0.2,
                    horizontalAlign: .leading,
                    verticalAlign: .top,
                    textStyleTokenRef: .headline
                )),
                parentId: railId,
                frame: CanvasRect(x: 16, y: 16, width: 164, height: 22),
                layoutSizing: LayoutSizing(horizontal: .fill, vertical: .hug),
                fills: [.solid(textPrimary, token: .textPrimary)]
            )
            let navSummary = session?.realContent.navItems.joined(separator: "\n") ?? "Board\nHistory\nSettings"
            let railNav = CanvasNode(
                id: railNavId,
                name: "Sidebar Nav",
                kind: .text(TextNodeData(
                    content: navSummary,
                    fontFamily: "SF Pro Text",
                    fontWeight: .medium,
                    fontSize: 13,
                    lineHeightMultiple: 1.7,
                    letterSpacing: 0,
                    horizontalAlign: .leading,
                    verticalAlign: .top,
                    textStyleTokenRef: .callout
                )),
                parentId: railId,
                frame: CanvasRect(x: 16, y: 52, width: 164, height: 120),
                layoutSizing: LayoutSizing(horizontal: .fill, vertical: .hug),
                fills: [.solid(textSecondary, token: .textSecondary)]
            )
            let railFrame = CanvasNode(
                id: railId,
                name: "Sidebar Rail",
                kind: .frame(preset: nil),
                parentId: screenId,
                childIds: [railTitleId, railNavId],
                frame: CanvasRect(x: 0, y: 0, width: 196, height: 520),
                autoLayout: AutoLayoutConfig(
                    axis: .vertical,
                    gap: 14,
                    padding: .all(16),
                    primaryAlign: .start,
                    crossAlign: .stretch,
                    wrap: false,
                    spacingTokenRef: .md
                ),
                layoutSizing: LayoutSizing(horizontal: .fixed, vertical: .fill),
                fills: [.solid(surfaceColor, token: .surface)],
                strokes: [StrokeLayer(paint: .solid(borderColor, token: .border), width: 1, align: .inside)]
            )
            let cardTitle = CanvasNode(
                id: cardTitleId,
                name: "Detail Heading",
                kind: .text(TextNodeData(
                    content: rowTitle,
                    fontFamily: "SF Pro Display",
                    fontWeight: .semibold,
                    fontSize: 18,
                    lineHeightMultiple: 1.25,
                    letterSpacing: 0,
                    horizontalAlign: .leading,
                    verticalAlign: .top,
                    textStyleTokenRef: .title
                )),
                parentId: cardId,
                frame: CanvasRect(x: 18, y: 18, width: 420, height: 26),
                layoutSizing: LayoutSizing(horizontal: .fill, vertical: .hug),
                fills: [.solid(textPrimary, token: .textPrimary)]
            )
            let cardSub = CanvasNode(
                id: cardSubId,
                name: "Detail Body",
                kind: .text(TextNodeData(
                    content: rowSub,
                    fontFamily: "SF Pro Text",
                    fontWeight: .regular,
                    fontSize: 14,
                    lineHeightMultiple: 1.4,
                    letterSpacing: 0,
                    horizontalAlign: .leading,
                    verticalAlign: .top,
                    textStyleTokenRef: .body
                )),
                parentId: cardId,
                frame: CanvasRect(x: 18, y: 54, width: 420, height: 40),
                layoutSizing: LayoutSizing(horizontal: .fill, vertical: .hug),
                fills: [.solid(textSecondary, token: .textSecondary)]
            )
            let btnInst = CanvasNode(
                id: btnInstId,
                name: "CTA Instance",
                kind: .componentInstance(ComponentInstanceData(masterId: btnMasterId)),
                parentId: cardId,
                frame: CanvasRect(x: 18, y: 110, width: 132, height: 40),
                layoutSizing: LayoutSizing(horizontal: .hug, vertical: .hug)
            )
            let cardFrame = CanvasNode(
                id: cardId,
                name: "Primary Workspace Panel",
                kind: .frame(preset: nil),
                parentId: mainPaneId,
                childIds: [cardTitleId, cardSubId, btnInstId],
                frame: CanvasRect(x: 20, y: 20, width: 460, height: 180),
                autoLayout: AutoLayoutConfig(
                    axis: .vertical,
                    gap: 12,
                    padding: .all(18),
                    primaryAlign: .start,
                    crossAlign: .start,
                    wrap: false,
                    spacingTokenRef: .md
                ),
                layoutSizing: LayoutSizing(horizontal: .fill, vertical: .hug),
                fills: [.solid(surfaceElevated, token: .surfaceElevated)],
                strokes: [StrokeLayer(paint: .solid(borderColor, token: .border), width: 1, align: .inside)],
                cornerRadius: .all(8),
                radiusTokenRef: .sm
            )
            let mainPane = CanvasNode(
                id: mainPaneId,
                name: "Detail Canvas",
                kind: .frame(preset: nil),
                parentId: screenId,
                childIds: [cardId],
                frame: CanvasRect(x: 196, y: 0, width: 524, height: 520),
                autoLayout: AutoLayoutConfig(
                    axis: .vertical,
                    gap: 16,
                    padding: .all(20),
                    primaryAlign: .start,
                    crossAlign: .stretch,
                    wrap: false,
                    spacingTokenRef: .md
                ),
                layoutSizing: LayoutSizing(horizontal: .fill, vertical: .fill),
                fills: [.solid(canvasColor, token: .canvas)]
            )
            let screenFrame = CanvasNode(
                id: screenId,
                name: "\(projectName) — Split Workbench",
                kind: .frame(preset: .desktopWeb),
                parentId: nil,
                childIds: [railId, mainPaneId],
                frame: CanvasRect(x: 80, y: 80, width: 720, height: 520),
                clipsContent: true,
                autoLayout: AutoLayoutConfig(
                    axis: .horizontal,
                    gap: 0,
                    padding: .zero,
                    primaryAlign: .start,
                    crossAlign: .stretch,
                    wrap: false
                ),
                layoutSizing: LayoutSizing(horizontal: .fixed, vertical: .fixed),
                fills: [.solid(canvasColor, token: .canvas)],
                strokes: [StrokeLayer(paint: .solid(borderColor, token: .border), width: 1, align: .inside)],
                cornerRadius: .all(12),
                radiusTokenRef: .md
            )
            for node in [railTitle, railNav, railFrame, cardTitle, cardSub, btnInst, cardFrame, mainPane, screenFrame] {
                page.nodes[node.id] = node
            }
            page.rootNodeIds.append(screenId)
            return page
        }

        // 2) Main Screen Artboard (Auto Layout)
        let screenId = UUID()
        let headerRowId = UUID()
        let badgeId = UUID()
        let titleId = UUID()
        let instancePrimaryId = UUID()
        let cardId = UUID()
        let cardTitleId = UUID()
        let cardSubtitleId = UUID()
        let heroMarkId = UUID()

        let badge = CanvasNode(
            id: badgeId,
            name: "Brand Swatch",
            kind: .rectangle,
            parentId: headerRowId,
            frame: CanvasRect(x: 0, y: 0, width: 32, height: 32),
            layoutSizing: LayoutSizing(horizontal: .fixed, vertical: .fixed),
            fills: [.solid(accentColor, token: .accent)],
            cornerRadius: .all(8),
            radiusTokenRef: .sm
        )
        let titleNode = CanvasNode(
            id: titleId,
            name: "App Title",
            kind: .text(TextNodeData(
                content: appTitle,
                fontFamily: "SF Pro Display",
                fontWeight: .bold,
                fontSize: 22,
                lineHeightMultiple: 1.2,
                letterSpacing: -0.3,
                horizontalAlign: .leading,
                verticalAlign: .center,
                textStyleTokenRef: .title
            )),
            parentId: headerRowId,
            frame: CanvasRect(x: 0, y: 0, width: 190, height: 28),
            layoutSizing: LayoutSizing(horizontal: .fill, vertical: .hug),
            fills: [.solid(textPrimary, token: .textPrimary)]
        )
        let headerRow = CanvasNode(
            id: headerRowId,
            name: "Top Bar",
            kind: .frame(preset: nil),
            parentId: screenId,
            childIds: [badgeId, titleId],
            frame: CanvasRect(x: 24, y: 24, width: 345, height: 48),
            autoLayout: AutoLayoutConfig(
                axis: .horizontal,
                gap: 12,
                padding: EdgeInsetsData(top: 8, right: 12, bottom: 8, left: 12),
                primaryAlign: .start,
                crossAlign: .center,
                wrap: false,
                spacingTokenRef: .sm
            ),
            layoutSizing: LayoutSizing(horizontal: .fill, vertical: .hug),
            fills: [.solid(surfaceElevated, token: .surfaceElevated)],
            strokes: [StrokeLayer(paint: .solid(borderColor, token: .border), width: 1, align: .inside)],
            cornerRadius: .all(12),
            radiusTokenRef: .md
        )

        let cardTitle = CanvasNode(
            id: cardTitleId,
            name: "Card Heading",
            kind: .text(TextNodeData(
                content: rowTitle,
                fontFamily: "SF Pro Display",
                fontWeight: .semibold,
                fontSize: 17,
                lineHeightMultiple: 1.25,
                letterSpacing: 0,
                horizontalAlign: .leading,
                verticalAlign: .top,
                textStyleTokenRef: .headline
            )),
            parentId: cardId,
            frame: CanvasRect(x: 16, y: 16, width: 313, height: 24),
            layoutSizing: LayoutSizing(horizontal: .fill, vertical: .hug),
            fills: [.solid(textPrimary, token: .textPrimary)]
        )
        let cardSub = CanvasNode(
            id: cardSubtitleId,
            name: "Card Body",
            kind: .text(TextNodeData(
                content: rowSub,
                fontFamily: "SF Pro Text",
                fontWeight: .regular,
                fontSize: 14,
                lineHeightMultiple: 1.4,
                letterSpacing: 0,
                horizontalAlign: .leading,
                verticalAlign: .top,
                textStyleTokenRef: .body
            )),
            parentId: cardId,
            frame: CanvasRect(x: 16, y: 48, width: 313, height: 44),
            layoutSizing: LayoutSizing(horizontal: .fill, vertical: .hug),
            fills: [.solid(textSecondary, token: .textSecondary)]
        )
        let btnInstance = CanvasNode(
            id: instancePrimaryId,
            name: "CTA Instance",
            kind: .componentInstance(ComponentInstanceData(masterId: btnMasterId)),
            parentId: cardId,
            frame: CanvasRect(x: 16, y: 108, width: 132, height: 40),
            layoutSizing: LayoutSizing(horizontal: .hug, vertical: .hug)
        )
        let cardFrame = CanvasNode(
            id: cardId,
            name: "Feature Card",
            kind: .frame(preset: nil),
            parentId: screenId,
            childIds: [cardTitleId, cardSubtitleId, btnInstance.id],
            frame: CanvasRect(x: 24, y: 92, width: 345, height: 176),
            autoLayout: AutoLayoutConfig(
                axis: .vertical,
                gap: 10,
                padding: .all(18),
                primaryAlign: .start,
                crossAlign: .start,
                wrap: false,
                spacingTokenRef: .md
            ),
            layoutSizing: LayoutSizing(horizontal: .fill, vertical: .hug),
            fills: [.solid(surfaceColor, token: .surface)],
            strokes: [StrokeLayer(paint: .solid(borderColor, token: .border), width: 1, align: .inside)],
            effects: [EffectLayer(kind: .dropShadow(ShadowSpec(
                offsetX: 0, offsetY: 6, blur: 18, spread: 0,
                color: CanvasRGBA(r: 0, g: 0, b: 0, a: 0.08), tokenRef: nil
            )))],
            cornerRadius: .all(16),
            radiusTokenRef: .lg
        )

        let heroVector = CanvasNode(
            id: heroMarkId,
            name: "Precision Ring",
            kind: .ellipse(startAngleDeg: 0, endAngleDeg: 360, innerRadiusRatio: 0.56),
            parentId: screenId,
            frame: CanvasRect(x: 24, y: 288, width: 96, height: 96),
            layoutSizing: LayoutSizing(horizontal: .fixed, vertical: .fixed),
            fills: [.solid(accentColor.withAlpha(0.18), token: .accent)],
            strokes: [StrokeLayer(paint: .solid(accentColor, token: .accent), width: 2, align: .center)]
        )

        let screenFrame = CanvasNode(
            id: screenId,
            name: "\(projectName) — Main",
            kind: .frame(preset: .iPhone17),
            parentId: nil,
            childIds: [headerRowId, cardId, heroMarkId],
            frame: CanvasRect(x: 80, y: 80, width: 393, height: 640),
            clipsContent: true,
            autoLayout: AutoLayoutConfig(
                axis: .vertical,
                gap: 20,
                padding: .all(24),
                primaryAlign: .start,
                crossAlign: .stretch,
                wrap: false,
                spacingTokenRef: .lg
            ),
            layoutSizing: LayoutSizing(horizontal: .fixed, vertical: .fixed),
            fills: [.solid(canvasColor, token: .canvas)],
            strokes: [StrokeLayer(paint: .solid(borderColor, token: .border), width: 1, align: .inside)],
            effects: [EffectLayer(kind: .dropShadow(ShadowSpec(
                offsetX: 0, offsetY: 16, blur: 40, spread: 0,
                color: CanvasRGBA(r: 0, g: 0, b: 0, a: 0.12), tokenRef: nil
            )))],
            cornerRadius: .all(24),
            radiusTokenRef: .lg
        )

        // 3) Secondary Instance with Text Override cleanly demonstrating Component Overrides
        let secondaryBtnId = UUID()
        let secondaryBtn = CanvasNode(
            id: secondaryBtnId,
            name: "Secondary Override",
            kind: .componentInstance(ComponentInstanceData(
                masterId: btnMasterId,
                overrides: [
                    btnTextId: NodeOverride(textContent: secondaryLabel)
                ]
            )),
            parentId: nil,
            frame: CanvasRect(x: 560, y: 152, width: 132, height: 40),
            layoutSizing: LayoutSizing(horizontal: .hug, vertical: .hug)
        )

        for node in [badge, titleNode, headerRow, cardTitle, cardSub, btnInstance, cardFrame, heroVector, screenFrame, secondaryBtn] {
            page.nodes[node.id] = node
        }
        page.rootNodeIds.append(contentsOf: [screenId, secondaryBtnId])
        return page
    }
}
