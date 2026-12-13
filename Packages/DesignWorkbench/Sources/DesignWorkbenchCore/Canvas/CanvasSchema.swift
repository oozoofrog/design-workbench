import Foundation

// MARK: - Cross-Target Canvas Schema Model (JSON-identical to Studio's CanvasDocument v1)

public struct CanvasPoint: Codable, Sendable, Equatable, Hashable {
    public var x: Double
    public var y: Double

    public static let zero = CanvasPoint(x: 0, y: 0)

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

public struct CanvasSize: Codable, Sendable, Equatable, Hashable {
    public var width: Double
    public var height: Double

    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }
}

public struct CanvasRect: Codable, Sendable, Equatable, Hashable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public static let zero = CanvasRect(x: 0, y: 0, width: 0, height: 0)

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

public struct CanvasRGBA: Codable, Sendable, Equatable, Hashable {
    public var r: Double
    public var g: Double
    public var b: Double
    public var a: Double

    public static let black = CanvasRGBA(r: 0, g: 0, b: 0, a: 1)
    public static let white = CanvasRGBA(r: 1, g: 1, b: 1, a: 1)

    public init(r: Double, g: Double, b: Double, a: Double = 1.0) {
        self.r = r
        self.g = g
        self.b = b
        self.a = a
    }

    public init?(hex: String, alpha: Double = 1.0) {
        var clean = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.hasPrefix("#") { clean.removeFirst() }
        if clean.count == 6, let val = UInt32(clean, radix: 16) {
            self.r = Double((val >> 16) & 0xFF) / 255.0
            self.g = Double((val >> 8) & 0xFF) / 255.0
            self.b = Double(val & 0xFF) / 255.0
            self.a = Swift.max(0, Swift.min(1, alpha))
        } else if clean.count == 8, let val = UInt32(clean, radix: 16) {
            self.r = Double((val >> 24) & 0xFF) / 255.0
            self.g = Double((val >> 16) & 0xFF) / 255.0
            self.b = Double((val >> 8) & 0xFF) / 255.0
            self.a = Double(val & 0xFF) / 255.0 * Swift.max(0, Swift.min(1, alpha))
        } else {
            return nil
        }
    }

    public var hexString: String {
        let ir = Int((Swift.max(0, Swift.min(1, r)) * 255).rounded())
        let ig = Int((Swift.max(0, Swift.min(1, g)) * 255).rounded())
        let ib = Int((Swift.max(0, Swift.min(1, b)) * 255).rounded())
        return String(format: "#%02X%02X%02X", ir, ig, ib)
    }

    public func withAlpha(_ opacity: Double) -> CanvasRGBA {
        CanvasRGBA(r: r, g: g, b: b, a: a * Swift.max(0, Swift.min(1, opacity)))
    }
}

public struct CanvasCornerRadii: Codable, Sendable, Equatable, Hashable {
    public var topLeft: Double
    public var topRight: Double
    public var bottomRight: Double
    public var bottomLeft: Double

    public static let zero = CanvasCornerRadii(topLeft: 0, topRight: 0, bottomRight: 0, bottomLeft: 0)

    public init(topLeft: Double, topRight: Double, bottomRight: Double, bottomLeft: Double) {
        self.topLeft = topLeft
        self.topRight = topRight
        self.bottomRight = bottomRight
        self.bottomLeft = bottomLeft
    }

    public static func all(_ radius: Double) -> CanvasCornerRadii {
        let r = Swift.max(0, radius)
        return CanvasCornerRadii(topLeft: r, topRight: r, bottomRight: r, bottomLeft: r)
    }
}

public enum CanvasRadiusTokenKey: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case sm, md, lg
}

public enum CanvasSpacingTokenKey: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case xs, sm, md, lg, panelPadding, rowGap
}

public enum CanvasTypographyTokenKey: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case caption, body, callout, headline, title, display
}

public enum CanvasBlendMode: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case normal, multiply, screen, overlay, darken, lighten
    case colorDodge, colorBurn, softLight, hardLight, difference, exclusion
}

public struct CanvasGradientStop: Codable, Sendable, Equatable, Hashable {
    public var position: Double
    public var color: CanvasRGBA
    public var tokenRef: SemanticColorKey?

    public init(position: Double, color: CanvasRGBA, tokenRef: SemanticColorKey? = nil) {
        self.position = position
        self.color = color
        self.tokenRef = tokenRef
    }
}

public struct CanvasLinearGradientData: Codable, Sendable, Equatable, Hashable {
    public var start: CanvasPoint
    public var end: CanvasPoint
    public var stops: [CanvasGradientStop]

    public init(start: CanvasPoint, end: CanvasPoint, stops: [CanvasGradientStop]) {
        self.start = start
        self.end = end
        self.stops = stops
    }
}

public struct CanvasRadialGradientData: Codable, Sendable, Equatable, Hashable {
    public var center: CanvasPoint
    public var radius: Double
    public var stops: [CanvasGradientStop]

    public init(center: CanvasPoint, radius: Double, stops: [CanvasGradientStop]) {
        self.center = center
        self.radius = radius
        self.stops = stops
    }
}

public enum CanvasPaintKind: Codable, Sendable, Equatable, Hashable {
    case solid(CanvasRGBA)
    case linearGradient(CanvasLinearGradientData)
    case radialGradient(CanvasRadialGradientData)
}

public struct CanvasPaintLayer: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: UUID
    public var enabled: Bool
    public var opacity: Double
    public var kind: CanvasPaintKind
    public var tokenRef: SemanticColorKey?

    public init(
        id: UUID = UUID(),
        enabled: Bool = true,
        opacity: Double = 1.0,
        kind: CanvasPaintKind,
        tokenRef: SemanticColorKey? = nil
    ) {
        self.id = id
        self.enabled = enabled
        self.opacity = opacity
        self.kind = kind
        self.tokenRef = tokenRef
    }

    public static func solid(_ color: CanvasRGBA, token: SemanticColorKey? = nil, opacity: Double = 1.0) -> CanvasPaintLayer {
        CanvasPaintLayer(enabled: true, opacity: opacity, kind: .solid(color), tokenRef: token)
    }
}

public enum CanvasStrokeAlign: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case center, inside, outside
}

public enum CanvasStrokeCap: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case butt, round, square
}

public enum CanvasStrokeJoin: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case miter, round, bevel
}

public struct CanvasStrokeLayer: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: UUID
    public var enabled: Bool
    public var paint: CanvasPaintLayer
    public var width: Double
    public var align: CanvasStrokeAlign
    public var cap: CanvasStrokeCap
    public var join: CanvasStrokeJoin
    public var dashPattern: [Double]

    public init(
        id: UUID = UUID(),
        enabled: Bool = true,
        paint: CanvasPaintLayer,
        width: Double = 1.0,
        align: CanvasStrokeAlign = .center,
        cap: CanvasStrokeCap = .round,
        join: CanvasStrokeJoin = .round,
        dashPattern: [Double] = []
    ) {
        self.id = id
        self.enabled = enabled
        self.paint = paint
        self.width = width
        self.align = align
        self.cap = cap
        self.join = join
        self.dashPattern = dashPattern
    }
}

public struct CanvasShadowSpec: Codable, Sendable, Equatable, Hashable {
    public var offsetX: Double
    public var offsetY: Double
    public var blur: Double
    public var spread: Double
    public var color: CanvasRGBA
    public var tokenRef: SemanticColorKey?

    public init(offsetX: Double, offsetY: Double, blur: Double, spread: Double, color: CanvasRGBA, tokenRef: SemanticColorKey? = nil) {
        self.offsetX = offsetX
        self.offsetY = offsetY
        self.blur = blur
        self.spread = spread
        self.color = color
        self.tokenRef = tokenRef
    }
}

public enum CanvasEffectKind: Codable, Sendable, Equatable, Hashable {
    case dropShadow(CanvasShadowSpec)
    case innerShadow(CanvasShadowSpec)
    case layerBlur(radius: Double)
    case backgroundBlur(radius: Double)
}

public struct CanvasEffectLayer: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: UUID
    public var enabled: Bool
    public var kind: CanvasEffectKind

    public init(id: UUID = UUID(), enabled: Bool = true, kind: CanvasEffectKind) {
        self.id = id
        self.enabled = enabled
        self.kind = kind
    }
}

public enum CanvasHandleMode: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case sharp, mirrored, asymmetric, disconnected
}

public struct CanvasVectorPoint: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: UUID
    public var position: CanvasPoint
    public var handleIn: CanvasPoint?
    public var handleOut: CanvasPoint?
    public var handleMode: CanvasHandleMode

    public init(
        id: UUID = UUID(),
        position: CanvasPoint,
        handleIn: CanvasPoint? = nil,
        handleOut: CanvasPoint? = nil,
        handleMode: CanvasHandleMode = .sharp
    ) {
        self.id = id
        self.position = position
        self.handleIn = handleIn
        self.handleOut = handleOut
        self.handleMode = handleMode
    }
}

public struct CanvasVectorSubpath: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: UUID
    public var points: [CanvasVectorPoint]
    public var isClosed: Bool

    public init(id: UUID = UUID(), points: [CanvasVectorPoint], isClosed: Bool = false) {
        self.id = id
        self.points = points
        self.isClosed = isClosed
    }
}

public enum CanvasVectorFillRule: String, Codable, Sendable, Equatable, Hashable {
    case nonZero, evenOdd
}

public struct CanvasVectorPathData: Codable, Sendable, Equatable, Hashable {
    public var subpaths: [CanvasVectorSubpath]
    public var fillRule: CanvasVectorFillRule

    public init(subpaths: [CanvasVectorSubpath], fillRule: CanvasVectorFillRule = .nonZero) {
        self.subpaths = subpaths
        self.fillRule = fillRule
    }
}

public enum CanvasBooleanOpKind: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case union, subtract, intersect, exclude
}

public enum CanvasTextHorizontalAlign: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case leading, center, trailing
}

public enum CanvasTextVerticalAlign: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case top, center, bottom
}

public enum CanvasTextFontWeight: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case regular, medium, semibold, bold
}

public struct CanvasTextNodeData: Codable, Sendable, Equatable, Hashable {
    public var content: String
    public var fontFamily: String
    public var fontWeight: CanvasTextFontWeight
    public var fontSize: Double
    public var lineHeightMultiple: Double
    public var letterSpacing: Double
    public var horizontalAlign: CanvasTextHorizontalAlign
    public var verticalAlign: CanvasTextVerticalAlign
    public var textStyleTokenRef: CanvasTypographyTokenKey?

    public init(
        content: String,
        fontFamily: String = "SF Pro Text",
        fontWeight: CanvasTextFontWeight = .regular,
        fontSize: Double = 15,
        lineHeightMultiple: Double = 1.3,
        letterSpacing: Double = 0,
        horizontalAlign: CanvasTextHorizontalAlign = .leading,
        verticalAlign: CanvasTextVerticalAlign = .top,
        textStyleTokenRef: CanvasTypographyTokenKey? = nil
    ) {
        self.content = content
        self.fontFamily = fontFamily
        self.fontWeight = fontWeight
        self.fontSize = fontSize
        self.lineHeightMultiple = lineHeightMultiple
        self.letterSpacing = letterSpacing
        self.horizontalAlign = horizontalAlign
        self.verticalAlign = verticalAlign
        self.textStyleTokenRef = textStyleTokenRef
    }
}

public enum CanvasImageScaleMode: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case fill, fit, stretch
}

public struct CanvasImageNodeData: Codable, Sendable, Equatable, Hashable {
    public var base64Data: String?
    public var relativePath: String?
    public var scaleMode: CanvasImageScaleMode

    public init(base64Data: String? = nil, relativePath: String? = nil, scaleMode: CanvasImageScaleMode = .fill) {
        self.base64Data = base64Data
        self.relativePath = relativePath
        self.scaleMode = scaleMode
    }
}

public enum CanvasFramePreset: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case iPhone17 = "iphone-17"
    case iPadPro11 = "ipad-pro-11"
    case desktopWeb = "desktop-web"
    case cardComponent = "card-component"
    case custom
}

public struct CanvasNodeOverride: Codable, Sendable, Equatable, Hashable {
    public var name: String?
    public var visible: Bool?
    public var opacity: Double?
    public var textContent: String?
    public var fills: [CanvasPaintLayer]?
    public var strokes: [CanvasStrokeLayer]?

    public init(
        name: String? = nil,
        visible: Bool? = nil,
        opacity: Double? = nil,
        textContent: String? = nil,
        fills: [CanvasPaintLayer]? = nil,
        strokes: [CanvasStrokeLayer]? = nil
    ) {
        self.name = name
        self.visible = visible
        self.opacity = opacity
        self.textContent = textContent
        self.fills = fills
        self.strokes = strokes
    }
}

public struct CanvasComponentInstanceData: Codable, Sendable, Equatable, Hashable {
    public var masterId: UUID
    public var overrides: [UUID: CanvasNodeOverride]

    enum CodingKeys: String, CodingKey {
        case masterId, overrides
    }

    public init(masterId: UUID, overrides: [UUID: CanvasNodeOverride] = [:]) {
        self.masterId = masterId
        self.overrides = overrides
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        masterId = try c.decode(UUID.self, forKey: .masterId)
        let rawMap = try c.decodeIfPresent([String: CanvasNodeOverride].self, forKey: .overrides) ?? [:]
        var decoded: [UUID: CanvasNodeOverride] = [:]
        for (k, v) in rawMap {
            if let uuid = UUID(uuidString: k) {
                decoded[uuid] = v
            }
        }
        overrides = decoded
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(masterId, forKey: .masterId)
        var rawMap: [String: CanvasNodeOverride] = [:]
        for (k, v) in overrides {
            rawMap[k.uuidString] = v
        }
        try c.encode(rawMap, forKey: .overrides)
    }
}

public enum CanvasHorizontalConstraint: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case min, max, center, scale, minMax
}

public enum CanvasVerticalConstraint: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case min, max, center, scale, minMax
}

public struct CanvasLayoutConstraints: Codable, Sendable, Equatable, Hashable {
    public var horizontal: CanvasHorizontalConstraint
    public var vertical: CanvasVerticalConstraint

    public init(horizontal: CanvasHorizontalConstraint = .min, vertical: CanvasVerticalConstraint = .min) {
        self.horizontal = horizontal
        self.vertical = vertical
    }
}

public enum CanvasAutoLayoutAxis: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case horizontal, vertical
}

public enum CanvasPrimaryAxisAlignment: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case start, center, end, spaceBetween
}

public enum CanvasCrossAxisAlignment: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case start, center, end, stretch
}

public enum CanvasAxisSizingMode: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case fixed, hug, fill
}

public struct CanvasLayoutSizing: Codable, Sendable, Equatable, Hashable {
    public var horizontal: CanvasAxisSizingMode
    public var vertical: CanvasAxisSizingMode

    public init(horizontal: CanvasAxisSizingMode = .fixed, vertical: CanvasAxisSizingMode = .fixed) {
        self.horizontal = horizontal
        self.vertical = vertical
    }
}

public struct CanvasEdgeInsetsData: Codable, Sendable, Equatable, Hashable {
    public var top: Double
    public var right: Double
    public var bottom: Double
    public var left: Double

    public static let zero = CanvasEdgeInsetsData(top: 0, right: 0, bottom: 0, left: 0)

    public init(top: Double, right: Double, bottom: Double, left: Double) {
        self.top = top
        self.right = right
        self.bottom = bottom
        self.left = left
    }

    public static func all(_ value: Double) -> CanvasEdgeInsetsData {
        CanvasEdgeInsetsData(top: value, right: value, bottom: value, left: value)
    }
}

public struct CanvasAutoLayoutConfig: Codable, Sendable, Equatable, Hashable {
    public var axis: CanvasAutoLayoutAxis
    public var gap: Double
    public var padding: CanvasEdgeInsetsData
    public var primaryAlign: CanvasPrimaryAxisAlignment
    public var crossAlign: CanvasCrossAxisAlignment
    public var wrap: Bool
    public var spacingTokenRef: CanvasSpacingTokenKey?

    public init(
        axis: CanvasAutoLayoutAxis = .vertical,
        gap: Double = 12,
        padding: CanvasEdgeInsetsData = .all(16),
        primaryAlign: CanvasPrimaryAxisAlignment = .start,
        crossAlign: CanvasCrossAxisAlignment = .start,
        wrap: Bool = false,
        spacingTokenRef: CanvasSpacingTokenKey? = nil
    ) {
        self.axis = axis
        self.gap = gap
        self.padding = padding
        self.primaryAlign = primaryAlign
        self.crossAlign = crossAlign
        self.wrap = wrap
        self.spacingTokenRef = spacingTokenRef
    }
}

public enum CanvasNodeKind: Codable, Sendable, Equatable, Hashable {
    case frame(preset: CanvasFramePreset?)
    case group
    case rectangle
    case ellipse(startAngleDeg: Double, endAngleDeg: Double, innerRadiusRatio: Double)
    case line
    case polygon(sides: Int, starInnerRatio: Double?)
    case vector(CanvasVectorPathData)
    case boolean(CanvasBooleanOpKind)
    case text(CanvasTextNodeData)
    case image(CanvasImageNodeData)
    case componentMaster
    case componentInstance(CanvasComponentInstanceData)

    public var isContainer: Bool {
        switch self {
        case .frame, .group, .boolean, .componentMaster, .componentInstance: true
        default: false
        }
    }
}

public struct CanvasNodeModel: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var name: String
    public var kind: CanvasNodeKind
    public var parentId: UUID?
    public var childIds: [UUID]
    public var frame: CanvasRect
    public var rotation: Double
    public var visible: Bool
    public var locked: Bool
    public var clipsContent: Bool
    public var opacity: Double
    public var blendMode: CanvasBlendMode
    public var constraints: CanvasLayoutConstraints
    public var autoLayout: CanvasAutoLayoutConfig?
    public var layoutSizing: CanvasLayoutSizing
    public var fills: [CanvasPaintLayer]
    public var strokes: [CanvasStrokeLayer]
    public var effects: [CanvasEffectLayer]
    public var cornerRadius: CanvasCornerRadii
    public var radiusTokenRef: CanvasRadiusTokenKey?
    public var spacingTokenRef: CanvasSpacingTokenKey?

    public init(
        id: UUID = UUID(),
        name: String,
        kind: CanvasNodeKind,
        parentId: UUID? = nil,
        childIds: [UUID] = [],
        frame: CanvasRect,
        rotation: Double = 0,
        visible: Bool = true,
        locked: Bool = false,
        clipsContent: Bool = false,
        opacity: Double = 1.0,
        blendMode: CanvasBlendMode = .normal,
        constraints: CanvasLayoutConstraints = CanvasLayoutConstraints(),
        autoLayout: CanvasAutoLayoutConfig? = nil,
        layoutSizing: CanvasLayoutSizing = CanvasLayoutSizing(),
        fills: [CanvasPaintLayer] = [],
        strokes: [CanvasStrokeLayer] = [],
        effects: [CanvasEffectLayer] = [],
        cornerRadius: CanvasCornerRadii = .zero,
        radiusTokenRef: CanvasRadiusTokenKey? = nil,
        spacingTokenRef: CanvasSpacingTokenKey? = nil
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.parentId = parentId
        self.childIds = childIds
        self.frame = frame
        self.rotation = rotation
        self.visible = visible
        self.locked = locked
        self.clipsContent = clipsContent
        self.opacity = opacity
        self.blendMode = blendMode
        self.constraints = constraints
        self.autoLayout = autoLayout
        self.layoutSizing = layoutSizing
        self.fills = fills
        self.strokes = strokes
        self.effects = effects
        self.cornerRadius = cornerRadius
        self.radiusTokenRef = radiusTokenRef
        self.spacingTokenRef = spacingTokenRef
    }
}

public struct CanvasPageModel: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var name: String
    public var candidateId: String?
    public var backgroundColor: CanvasRGBA
    public var rootNodeIds: [UUID]
    public var nodes: [UUID: CanvasNodeModel]

    enum CodingKeys: String, CodingKey {
        case id, name, candidateId, backgroundColor, rootNodeIds, nodes
    }

    public init(
        id: UUID = UUID(),
        name: String,
        candidateId: String? = nil,
        backgroundColor: CanvasRGBA = CanvasRGBA(r: 0.945, g: 0.953, b: 0.965, a: 1.0),
        rootNodeIds: [UUID] = [],
        nodes: [UUID: CanvasNodeModel] = [:]
    ) {
        self.id = id
        self.name = name
        self.candidateId = candidateId
        self.backgroundColor = backgroundColor
        self.rootNodeIds = rootNodeIds
        self.nodes = nodes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        candidateId = try c.decodeIfPresent(String.self, forKey: .candidateId)
        backgroundColor = try c.decodeIfPresent(CanvasRGBA.self, forKey: .backgroundColor)
            ?? CanvasRGBA(r: 0.945, g: 0.953, b: 0.965, a: 1.0)
        rootNodeIds = try c.decodeIfPresent([UUID].self, forKey: .rootNodeIds) ?? []
        let rawMap = try c.decodeIfPresent([String: CanvasNodeModel].self, forKey: .nodes) ?? [:]
        var map: [UUID: CanvasNodeModel] = [:]
        for (k, node) in rawMap {
            if let uuid = UUID(uuidString: k) {
                map[uuid] = node
            } else {
                map[node.id] = node
            }
        }
        nodes = map
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encodeIfPresent(candidateId, forKey: .candidateId)
        try c.encode(backgroundColor, forKey: .backgroundColor)
        try c.encode(rootNodeIds, forKey: .rootNodeIds)
        var rawMap: [String: CanvasNodeModel] = [:]
        for (k, node) in nodes {
            rawMap[k.uuidString] = node
        }
        try c.encode(rawMap, forKey: .nodes)
    }
}

public struct CanvasDocumentModel: Codable, Sendable, Equatable, Identifiable {
    public var schemaVersion: Int
    public var id: UUID
    public var name: String
    public var revision: Int
    public var pages: [CanvasPageModel]
    public var activePageId: UUID
    public var updatedAt: String

    public init(
        schemaVersion: Int = 1,
        id: UUID = UUID(),
        name: String,
        revision: Int = 1,
        pages: [CanvasPageModel],
        activePageId: UUID,
        updatedAt: String
    ) {
        self.schemaVersion = schemaVersion
        self.id = id
        self.name = name
        self.revision = revision
        self.pages = pages
        self.activePageId = activePageId
        self.updatedAt = updatedAt
    }

    public var activePage: CanvasPageModel {
        pages.first(where: { $0.id == activePageId }) ?? pages[0]
    }
}

// MARK: - Validator & Starter Builder

public enum CanvasValidator {
    public static func validate(_ doc: CanvasDocumentModel) -> ValidationResult<CanvasDocumentModel> {
        var errors: [String] = []
        if doc.schemaVersion != 1 {
            errors.append("schemaVersion must equal 1 (got \(doc.schemaVersion))")
        }
        if jsTrim(doc.name).isEmpty {
            errors.append("name must be a non-empty string")
        }
        if doc.pages.isEmpty {
            errors.append("pages must contain at least one page")
        } else if !doc.pages.contains(where: { $0.id == doc.activePageId }) {
            errors.append("activePageId \(doc.activePageId.uuidString) does not match any page")
        }

        for (pIdx, page) in doc.pages.enumerated() {
            let prefix = "pages[\(pIdx)]"
            if let cid = page.candidateId, jsTrim(cid).isEmpty {
                errors.append("\(prefix).candidateId must be a non-empty string when present")
            }
            for rid in page.rootNodeIds where page.nodes[rid] == nil {
                errors.append("\(prefix).rootNodeIds references missing node \(rid.uuidString)")
            }
            for (nid, node) in page.nodes {
                for cid in node.childIds where page.nodes[cid] == nil {
                    errors.append("\(prefix).nodes[\(nid.uuidString)].childIds references missing child \(cid.uuidString)")
                }
                if case let .componentInstance(inst) = node.kind, page.nodes[inst.masterId] == nil {
                    errors.append("\(prefix).nodes[\(nid.uuidString)] references missing componentMaster \(inst.masterId.uuidString)")
                }
            }
            // Detect parent-child cycles
            var visiting: Set<UUID> = []
            var visited: Set<UUID> = []
            func scanCycle(_ id: UUID) {
                if visiting.contains(id) {
                    errors.append("\(prefix) contains cycle involving node \(id.uuidString)")
                    return
                }
                if visited.contains(id) { return }
                visiting.insert(id)
                if let node = page.nodes[id] {
                    for cid in node.childIds where page.nodes[cid] != nil {
                        scanCycle(cid)
                    }
                }
                visiting.remove(id)
                visited.insert(id)
            }
            for rid in page.rootNodeIds where page.nodes[rid] != nil {
                scanCycle(rid)
            }
        }

        return errors.isEmpty ? .success(doc) : .failure(ValidationFailure(errors: errors))
    }

    public static func loadAndValidate(at path: String) throws -> ValidationResult<CanvasDocumentModel> {
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        do {
            let decoded = try JSONDecoder().decode(CanvasDocumentModel.self, from: data)
            return validate(decoded)
        } catch {
            return .failure(ValidationFailure(errors: ["Invalid canvas JSON: \(error.localizedDescription)"]))
        }
    }
}

public enum CanvasStarterBuilder {
    public static func fromSession(_ session: SessionSpec? = nil) -> CanvasDocumentModel {
        let projectName = session?.project.name ?? "Untitled Canvas"
        let fmt = ISO8601DateFormatter()
        fmt.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        fmt.timeZone = TimeZone(identifier: "UTC")

        let pages: [CanvasPageModel]
        if let session, !session.candidates.isEmpty {
            pages = session.candidates.enumerated().map { idx, cand in
                buildCandidatePage(
                    session: session,
                    candidate: cand,
                    index: idx,
                    pageName: cand.name,
                    candidateId: cand.id
                )
            }
        } else {
            pages = [
                buildCandidatePage(
                    session: session,
                    candidate: nil,
                    index: 0,
                    pageName: "Page 1",
                    candidateId: nil
                )
            ]
        }

        return CanvasDocumentModel(
            schemaVersion: 1,
            id: UUID(),
            name: "\(projectName) Canvas",
            revision: 1,
            pages: pages,
            activePageId: pages[0].id,
            updatedAt: fmt.string(from: Date())
        )
    }

    private static func buildCandidatePage(
        session: SessionSpec?,
        candidate: CandidateDirection?,
        index: Int,
        pageName: String,
        candidateId: String?
    ) -> CanvasPageModel {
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
            if let nav = candidate?.layoutProfile?.navigation {
                return nav == .sidebarRail || nav == .splitMasterDetail
            }
            return index % 2 == 1
        }()

        var page = CanvasPageModel(name: pageName, candidateId: candidateId)

        let btnMasterId = UUID()
        let btnTextId = UUID()
        let btnText = CanvasNodeModel(
            id: btnTextId,
            name: "Label",
            kind: .text(CanvasTextNodeData(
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
            layoutSizing: CanvasLayoutSizing(horizontal: .hug, vertical: .hug),
            fills: [.solid(accentFg, token: .accentForeground)]
        )
        let btnMaster = CanvasNodeModel(
            id: btnMasterId,
            name: "Primary Button",
            kind: .componentMaster,
            parentId: nil,
            childIds: [btnTextId],
            frame: CanvasRect(x: useSidebarArchetype ? 860 : 560, y: 80, width: 132, height: 40),
            autoLayout: CanvasAutoLayoutConfig(
                axis: .horizontal,
                gap: 8,
                padding: CanvasEdgeInsetsData(top: 10, right: 18, bottom: 10, left: 18),
                primaryAlign: .center,
                crossAlign: .center,
                wrap: false,
                spacingTokenRef: .sm
            ),
            layoutSizing: CanvasLayoutSizing(horizontal: .hug, vertical: .hug),
            fills: [.solid(accentColor, token: .accent)],
            cornerRadius: .all(10),
            radiusTokenRef: .md
        )
        page.nodes[btnMasterId] = btnMaster
        page.nodes[btnTextId] = btnText
        page.rootNodeIds.append(btnMasterId)

        if useSidebarArchetype {
            // Desktop 2-pane workbench artboard (left sidebar rail + right detail canvas)
            let screenId = UUID()
            let railId = UUID()
            let railTitleId = UUID()
            let railNavId = UUID()
            let mainPaneId = UUID()
            let cardId = UUID()
            let cardTitleId = UUID()
            let cardSubId = UUID()
            let btnInstId = UUID()

            let railTitle = CanvasNodeModel(
                id: railTitleId,
                name: "Sidebar Title",
                kind: .text(CanvasTextNodeData(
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
                layoutSizing: CanvasLayoutSizing(horizontal: .fill, vertical: .hug),
                fills: [.solid(textPrimary, token: .textPrimary)]
            )
            let navSummary = session?.realContent.navItems.joined(separator: "\n") ?? "Board\nHistory\nSettings"
            let railNav = CanvasNodeModel(
                id: railNavId,
                name: "Sidebar Nav",
                kind: .text(CanvasTextNodeData(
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
                layoutSizing: CanvasLayoutSizing(horizontal: .fill, vertical: .hug),
                fills: [.solid(textSecondary, token: .textSecondary)]
            )
            let railFrame = CanvasNodeModel(
                id: railId,
                name: "Sidebar Rail",
                kind: .frame(preset: nil),
                parentId: screenId,
                childIds: [railTitleId, railNavId],
                frame: CanvasRect(x: 0, y: 0, width: 196, height: 520),
                autoLayout: CanvasAutoLayoutConfig(
                    axis: .vertical,
                    gap: 14,
                    padding: .all(16),
                    primaryAlign: .start,
                    crossAlign: .stretch,
                    wrap: false,
                    spacingTokenRef: .md
                ),
                layoutSizing: CanvasLayoutSizing(horizontal: .fixed, vertical: .fill),
                fills: [.solid(surfaceColor, token: .surface)],
                strokes: [CanvasStrokeLayer(paint: .solid(borderColor, token: .border), width: 1, align: .inside)]
            )
            let cardTitle = CanvasNodeModel(
                id: cardTitleId,
                name: "Detail Heading",
                kind: .text(CanvasTextNodeData(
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
                layoutSizing: CanvasLayoutSizing(horizontal: .fill, vertical: .hug),
                fills: [.solid(textPrimary, token: .textPrimary)]
            )
            let cardSub = CanvasNodeModel(
                id: cardSubId,
                name: "Detail Body",
                kind: .text(CanvasTextNodeData(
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
                layoutSizing: CanvasLayoutSizing(horizontal: .fill, vertical: .hug),
                fills: [.solid(textSecondary, token: .textSecondary)]
            )
            let btnInst = CanvasNodeModel(
                id: btnInstId,
                name: "CTA Instance",
                kind: .componentInstance(CanvasComponentInstanceData(masterId: btnMasterId)),
                parentId: cardId,
                frame: CanvasRect(x: 18, y: 110, width: 132, height: 40),
                layoutSizing: CanvasLayoutSizing(horizontal: .hug, vertical: .hug)
            )
            let cardFrame = CanvasNodeModel(
                id: cardId,
                name: "Primary Workspace Panel",
                kind: .frame(preset: nil),
                parentId: mainPaneId,
                childIds: [cardTitleId, cardSubId, btnInstId],
                frame: CanvasRect(x: 20, y: 20, width: 460, height: 180),
                autoLayout: CanvasAutoLayoutConfig(
                    axis: .vertical,
                    gap: 12,
                    padding: .all(18),
                    primaryAlign: .start,
                    crossAlign: .start,
                    wrap: false,
                    spacingTokenRef: .md
                ),
                layoutSizing: CanvasLayoutSizing(horizontal: .fill, vertical: .hug),
                fills: [.solid(surfaceElevated, token: .surfaceElevated)],
                strokes: [CanvasStrokeLayer(paint: .solid(borderColor, token: .border), width: 1, align: .inside)],
                cornerRadius: .all(8),
                radiusTokenRef: .sm
            )
            let mainPane = CanvasNodeModel(
                id: mainPaneId,
                name: "Detail Canvas",
                kind: .frame(preset: nil),
                parentId: screenId,
                childIds: [cardId],
                frame: CanvasRect(x: 196, y: 0, width: 524, height: 520),
                autoLayout: CanvasAutoLayoutConfig(
                    axis: .vertical,
                    gap: 16,
                    padding: .all(20),
                    primaryAlign: .start,
                    crossAlign: .stretch,
                    wrap: false,
                    spacingTokenRef: .md
                ),
                layoutSizing: CanvasLayoutSizing(horizontal: .fill, vertical: .fill),
                fills: [.solid(canvasColor, token: .canvas)]
            )
            let screenFrame = CanvasNodeModel(
                id: screenId,
                name: "\(projectName) — Split Workbench",
                kind: .frame(preset: .desktopWeb),
                parentId: nil,
                childIds: [railId, mainPaneId],
                frame: CanvasRect(x: 80, y: 80, width: 720, height: 520),
                clipsContent: true,
                autoLayout: CanvasAutoLayoutConfig(
                    axis: .horizontal,
                    gap: 0,
                    padding: .zero,
                    primaryAlign: .start,
                    crossAlign: .stretch,
                    wrap: false
                ),
                fills: [.solid(canvasColor, token: .canvas)],
                strokes: [CanvasStrokeLayer(paint: .solid(borderColor, token: .border), width: 1, align: .inside)],
                cornerRadius: .all(12),
                radiusTokenRef: .md
            )
            for n in [railTitle, railNav, railFrame, cardTitle, cardSub, btnInst, cardFrame, mainPane, screenFrame] {
                page.nodes[n.id] = n
            }
            page.rootNodeIds.append(screenId)
            return page
        }

        let screenId = UUID()
        let headerRowId = UUID()
        let badgeId = UUID()
        let titleId = UUID()
        let cardId = UUID()
        let cardTitleId = UUID()
        let cardSubtitleId = UUID()
        let btnInstId = UUID()
        let heroMarkId = UUID()

        let badge = CanvasNodeModel(
            id: badgeId,
            name: "Brand Swatch",
            kind: .rectangle,
            parentId: headerRowId,
            frame: CanvasRect(x: 0, y: 0, width: 32, height: 32),
            fills: [.solid(accentColor, token: .accent)],
            cornerRadius: .all(8),
            radiusTokenRef: .sm
        )
        let titleNode = CanvasNodeModel(
            id: titleId,
            name: "App Title",
            kind: .text(CanvasTextNodeData(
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
            layoutSizing: CanvasLayoutSizing(horizontal: .fill, vertical: .hug),
            fills: [.solid(textPrimary, token: .textPrimary)]
        )
        let headerRow = CanvasNodeModel(
            id: headerRowId,
            name: "Top Bar",
            kind: .frame(preset: nil),
            parentId: screenId,
            childIds: [badgeId, titleId],
            frame: CanvasRect(x: 24, y: 24, width: 345, height: 48),
            autoLayout: CanvasAutoLayoutConfig(
                axis: .horizontal,
                gap: 12,
                padding: CanvasEdgeInsetsData(top: 8, right: 12, bottom: 8, left: 12),
                primaryAlign: .start,
                crossAlign: .center,
                wrap: false,
                spacingTokenRef: .sm
            ),
            layoutSizing: CanvasLayoutSizing(horizontal: .fill, vertical: .hug),
            fills: [.solid(surfaceElevated, token: .surfaceElevated)],
            strokes: [CanvasStrokeLayer(paint: .solid(borderColor, token: .border), width: 1, align: .inside)],
            cornerRadius: .all(12),
            radiusTokenRef: .md
        )
        let cardTitle = CanvasNodeModel(
            id: cardTitleId,
            name: "Card Heading",
            kind: .text(CanvasTextNodeData(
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
            frame: CanvasRect(x: 18, y: 18, width: 309, height: 24),
            layoutSizing: CanvasLayoutSizing(horizontal: .fill, vertical: .hug),
            fills: [.solid(textPrimary, token: .textPrimary)]
        )
        let cardSub = CanvasNodeModel(
            id: cardSubtitleId,
            name: "Card Body",
            kind: .text(CanvasTextNodeData(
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
            frame: CanvasRect(x: 18, y: 52, width: 309, height: 40),
            layoutSizing: CanvasLayoutSizing(horizontal: .fill, vertical: .hug),
            fills: [.solid(textSecondary, token: .textSecondary)]
        )
        let btnInst = CanvasNodeModel(
            id: btnInstId,
            name: "CTA Instance",
            kind: .componentInstance(CanvasComponentInstanceData(masterId: btnMasterId)),
            parentId: cardId,
            frame: CanvasRect(x: 18, y: 108, width: 132, height: 40),
            layoutSizing: CanvasLayoutSizing(horizontal: .hug, vertical: .hug)
        )
        let cardFrame = CanvasNodeModel(
            id: cardId,
            name: "Feature Card",
            kind: .frame(preset: nil),
            parentId: screenId,
            childIds: [cardTitleId, cardSubtitleId, btnInstId],
            frame: CanvasRect(x: 24, y: 92, width: 345, height: 176),
            autoLayout: CanvasAutoLayoutConfig(
                axis: .vertical,
                gap: 10,
                padding: .all(18),
                primaryAlign: .start,
                crossAlign: .start,
                wrap: false,
                spacingTokenRef: .md
            ),
            layoutSizing: CanvasLayoutSizing(horizontal: .fill, vertical: .hug),
            fills: [.solid(surfaceColor, token: .surface)],
            strokes: [CanvasStrokeLayer(paint: .solid(borderColor, token: .border), width: 1, align: .inside)],
            effects: [CanvasEffectLayer(kind: .dropShadow(CanvasShadowSpec(
                offsetX: 0, offsetY: 6, blur: 18, spread: 0,
                color: CanvasRGBA(r: 0, g: 0, b: 0, a: 0.08)
            )))],
            cornerRadius: .all(16),
            radiusTokenRef: .lg
        )
        let heroRing = CanvasNodeModel(
            id: heroMarkId,
            name: "Precision Ring",
            kind: .ellipse(startAngleDeg: 0, endAngleDeg: 360, innerRadiusRatio: 0.56),
            parentId: screenId,
            frame: CanvasRect(x: 24, y: 288, width: 96, height: 96),
            fills: [.solid(accentColor.withAlpha(0.18), token: .accent)],
            strokes: [CanvasStrokeLayer(paint: .solid(accentColor, token: .accent), width: 2, align: .center)]
        )
        let screenFrame = CanvasNodeModel(
            id: screenId,
            name: "\(projectName) — Main",
            kind: .frame(preset: .iPhone17),
            parentId: nil,
            childIds: [headerRowId, cardId, heroMarkId],
            frame: CanvasRect(x: 80, y: 80, width: 393, height: 640),
            clipsContent: true,
            autoLayout: CanvasAutoLayoutConfig(
                axis: .vertical,
                gap: 20,
                padding: .all(24),
                primaryAlign: .start,
                crossAlign: .stretch,
                wrap: false,
                spacingTokenRef: .lg
            ),
            fills: [.solid(canvasColor, token: .canvas)],
            strokes: [CanvasStrokeLayer(paint: .solid(borderColor, token: .border), width: 1, align: .inside)],
            cornerRadius: .all(24),
            radiusTokenRef: .lg
        )
        let secBtnId = UUID()
        let secBtn = CanvasNodeModel(
            id: secBtnId,
            name: "Secondary Override",
            kind: .componentInstance(CanvasComponentInstanceData(
                masterId: btnMasterId,
                overrides: [btnTextId: CanvasNodeOverride(textContent: secondaryLabel)]
            )),
            parentId: nil,
            frame: CanvasRect(x: 560, y: 152, width: 132, height: 40),
            layoutSizing: CanvasLayoutSizing(horizontal: .hug, vertical: .hug)
        )

        for n in [badge, titleNode, headerRow, cardTitle, cardSub, btnInst, cardFrame, heroRing, screenFrame, secBtn] {
            page.nodes[n.id] = n
        }
        page.rootNodeIds.append(contentsOf: [screenId, secBtnId])
        return page
    }
}
