#if os(macOS)
import AppKit
import CoreGraphics
import Foundation
import Observation
import Swiftal
import UniformTypeIdentifiers

// ┌──────────────────────────────────────────────────────────────────────────────────────────────┐
// │ Pure-Metal Figma canvas stage (Swiftal v0.7.0). Replaces `FigmaCanvasView`,                     │
// │ `CanvasToolbarView`, `CanvasInteractionOverlay` and `MacCanvasEventCaptureView` on macOS.      │
// │                                                                                                │
// │ Hybrid tile + GPU overlay architecture:                                                        │
// │  • `CanvasTileRasterizer` renders the active page through `CanvasRenderer` into a Retina        │
// │    `CGImage` off the main thread; it is uploaded to the shared `SwiftalTextureRegistry`         │
// │    (double-buffered A/B keys, so a new tile never shows at the old tile's rect).               │
// │  • The tile quad, dot grid and every world-space overlay live inside the                       │
// │    `canvas.viewport` GPU transform group: pan / pinch only call `setTransform` (zero layout     │
// │    passes) and the editor viewport is committed once the gesture settles.                      │
// │  • Screen-space chrome (rulers, badges, toolbar, zoom pill) is re-laid out on settle.           │
// └──────────────────────────────────────────────────────────────────────────────────────────────┘

// MARK: - Shared palette & helpers (also used by the Layers sidebar and Canvas Inspector panes)

enum SwiftalStudioPalette {
    static let stageChrome = ColorRGBA(hex: 0x1B1C20)
    static let panel = ColorRGBA(hex: 0x1F2024)
    static let surface = ColorRGBA(hex: 0x2A2B30)
    static let surfaceRaised = ColorRGBA(hex: 0x34353B)
    static let border = ColorRGBA(hex: 0x3C3D44)
    static let text = ColorRGBA(hex: 0xE9EAEE)
    static let secondaryText = ColorRGBA(hex: 0x9C9FA8)
    static let selection = ColorRGBA(r: 0.141, g: 0.341, b: 0.839)
    static let component = ColorRGBA(r: 0.59, g: 0.28, b: 1.0)
    static let guide = ColorRGBA(r: 0.92, g: 0.16, b: 0.52)
    static let measurement = ColorRGBA(r: 0.93, g: 0.23, b: 0.2)
    static let accent = ColorRGBA(hex: 0x3B82F6)
    static let danger = ColorRGBA(hex: 0xEF4444)
}

extension CanvasRGBA {
    /// Straight sRGB → Swiftal colour.
    var swiftalColor: ColorRGBA {
        ColorRGBA(r: Float(r), g: Float(g), b: Float(b), a: Float(a))
    }

    /// Rec. 601 luma, matching `CanvasRenderer`'s grid contrast heuristic.
    var swiftalLuma: Double { r * 0.299 + g * 0.587 + b * 0.114 }

    /// Grayscale silhouette of this colour (alpha preserved).
    var swiftalGrayscaled: CanvasRGBA {
        let l = swiftalLuma
        return CanvasRGBA(r: l, g: l, b: l, a: a)
    }
}

/// Compact number formatting for inspector fields and badges.
func swiftalFormatNumber(_ value: Double) -> String {
    guard value.isFinite else { return "0" }
    let rounded = (value * 10).rounded() / 10
    if rounded == rounded.rounded() { return String(Int(rounded)) }
    return String(format: "%.1f", rounded)
}

/// SF Symbol glyphs rasterised once into white RGBA textures (tinted per use by `ImageView`).
enum SwiftalSymbolTextures {
    /// Texture key for `name`; safe to call from the background layout queue.
    static func key(_ name: String) -> TextureKey {
        TextureKey("sf.symbol.\(name)")
    }

    @MainActor private static var registered: [ObjectIdentifier: Set<String>] = [:]

    /// White, 2x rasterisation of an SF Symbol (nil when the symbol does not exist).
    @MainActor
    static func image(for name: String, pointSize: CGFloat = 13, scale: CGFloat = 2) -> CGImage? {
        guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return nil }
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .medium)
            .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
        let symbol = base.withSymbolConfiguration(config) ?? base
        let size = symbol.size
        let width = max(1, Int((size.width * scale).rounded(.up)))
        let height = max(1, Int((size.height * scale).rounded(.up)))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        symbol.draw(in: NSRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }

    /// Uploads every not-yet-registered symbol of `names` into `registry` (shared per `SwiftalMetalContext`).
    @MainActor
    static func ensure<S: Sequence>(_ names: S, in registry: SwiftalTextureRegistry) where S.Element == String {
        let id = ObjectIdentifier(registry)
        var done = registered[id] ?? []
        for name in names where !done.contains(name) {
            done.insert(name)
            guard let image = image(for: name) else { continue }
            _ = try? registry.register(image, for: key(name))
        }
        registered[id] = done
    }

    /// Symbol images keyed for `SwiftalSnapshot.render(textures:)`.
    @MainActor
    static func images<S: Sequence>(for names: S) -> [TextureKey: CGImage] where S.Element == String {
        var result: [TextureKey: CGImage] = [:]
        for name in names {
            if let image = image(for: name) { result[key(name)] = image }
        }
        return result
    }
}

/// `NSMenuItem` running a closure (context menus of the Swiftal panes).
@MainActor
final class SwiftalClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, enabled: Bool = true, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
        isEnabled = enabled
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    @objc private func fire() { handler() }
}

/// Native export flow: format picker (`NSAlert` accessory) → `NSSavePanel` → write.
@MainActor
enum SwiftalCanvasExportFlow {
    struct Payload {
        var data: Data
        var filename: String
        var contentType: UTType
    }

    static func makePayload(
        format: CanvasExporters.ExportFormat,
        pngScale: Double,
        nodeIds: Set<UUID>?,
        page: CanvasPage,
        theme: ResolvedStudioTheme?
    ) throws -> Payload {
        let base = page.name.replacingOccurrences(of: " ", with: "-").lowercased()
        switch format {
        case .svg:
            let svg = CanvasExporters.exportSVG(page: page, nodeIds: nodeIds, theme: theme)
            return Payload(data: Data(svg.utf8), filename: "\(base).svg", contentType: .svg)
        case .png:
            let data = try CanvasExporters.exportPNG(page: page, nodeIds: nodeIds, theme: theme, scale: pngScale)
            return Payload(data: data, filename: "\(base)@\(Int(pngScale))x.png", contentType: .png)
        case .pdf:
            let data = try CanvasExporters.exportPDF(page: page, nodeIds: nodeIds, theme: theme)
            return Payload(data: data, filename: "\(base).pdf", contentType: .pdf)
        case .swiftUI:
            let code = CanvasExporters.exportSwiftUI(page: page, nodeIds: nodeIds, theme: theme)
            return Payload(data: Data(code.utf8), filename: "GeneratedCanvasView.swift", contentType: .swiftSource)
        case .css:
            let out = CanvasExporters.exportCSS(page: page, nodeIds: nodeIds, theme: theme)
            let html = "<!-- HTML -->\n\(out.html)\n<style>\n\(out.css)\n</style>\n"
            return Payload(data: Data(html.utf8), filename: "\(base).html", contentType: .html)
        }
    }

    /// Runs the modal export flow for the editor's active page (or its selection).
    static func present(editor: CanvasEditorStore, theme: ResolvedStudioTheme?) {
        let formats = CanvasExporters.ExportFormat.allCases
        let alert = NSAlert()
        alert.messageText = "내보내기"
        alert.informativeText = "현재 페이지(또는 선택한 레이어)를 SVG · PNG · PDF · SwiftUI · CSS 형식으로 저장합니다."

        let formatPopup = NSPopUpButton(frame: NSRect(x: 0, y: 58, width: 260, height: 26), pullsDown: false)
        formatPopup.addItems(withTitles: formats.map(\.rawValue))
        let scalePopup = NSPopUpButton(frame: NSRect(x: 0, y: 29, width: 260, height: 26), pullsDown: false)
        scalePopup.addItems(withTitles: ["PNG 1x", "PNG 2x", "PNG 3x"])
        scalePopup.selectItem(at: 1)
        let selectionCount = editor.selectedNodeIds.count
        let selectionOnly = NSButton(checkboxWithTitle: "선택한 레이어만 내보내기 (\(selectionCount)개)", target: nil, action: nil)
        selectionOnly.frame = NSRect(x: 0, y: 0, width: 260, height: 22)
        selectionOnly.isEnabled = selectionCount > 0
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: 86))
        accessory.addSubview(formatPopup)
        accessory.addSubview(scalePopup)
        accessory.addSubview(selectionOnly)
        alert.accessoryView = accessory
        alert.addButton(withTitle: "내보내기…")
        alert.addButton(withTitle: "취소")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let format = formats[max(0, min(formats.count - 1, formatPopup.indexOfSelectedItem))]
        let scale = Double(max(0, scalePopup.indexOfSelectedItem) + 1)
        let ids: Set<UUID>? = (selectionOnly.state == .on && selectionCount > 0) ? editor.selectedNodeIds : nil
        do {
            let payload = try makePayload(format: format, pngScale: scale, nodeIds: ids, page: editor.activePage, theme: theme)
            let panel = NSSavePanel()
            panel.canCreateDirectories = true
            panel.nameFieldStringValue = payload.filename
            panel.allowedContentTypes = [payload.contentType]
            guard panel.runModal() == .OK, let url = panel.url else { return }
            try payload.data.write(to: url, options: .atomic)
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}

// MARK: - Tile rasterizer

/// Renders a `CanvasPage` through `CanvasRenderer` into a Retina `CGImage` tile.
///
/// The whole visible content is rasterised when it fits the pixel budget; otherwise only the visible world rect
/// (plus a 50% margin) is rasterised, which keeps deep zoom crisp. Thread-safe: inputs are `Sendable` values.
enum CanvasTileRasterizer {
    static let maxPixelDimension: Double = 8192
    static let maxPixelCount: Double = 16_777_216
    static let contentPadding: Double = 48
    static let titleAllowance: Double = 28

    struct Request: Sendable, Equatable {
        var page: CanvasPage
        var theme: ResolvedStudioTheme?
        var grayscale: Bool
        /// Settled editor zoom (screen points per world unit).
        var zoom: Double
        var backingScale: Double
        var visibleWorldRect: CanvasRect?
    }

    struct Plan: Sendable, Equatable {
        var worldRect: CanvasRect
        var pixelsPerUnit: Double
        var pixelWidth: Int
        var pixelHeight: Int
        var isPartial: Bool
    }

    struct Tile: @unchecked Sendable {
        let image: CGImage
        let plan: Plan
    }

    /// Union of the visible root nodes' world rects, padded for strokes, shadows and artboard titles.
    static func contentBounds(of page: CanvasPage) -> CanvasRect? {
        var minX = Double.infinity, minY = Double.infinity, maxX = -Double.infinity, maxY = -Double.infinity
        for id in page.rootNodeIds {
            guard let node = page.nodes[id], node.visible else { continue }
            let rect = CanvasSceneOps.worldRect(of: id, in: page).standardized
            minX = min(minX, rect.minX)
            minY = min(minY, rect.minY)
            maxX = max(maxX, rect.maxX)
            maxY = max(maxY, rect.maxY)
        }
        guard minX.isFinite, minY.isFinite, maxX.isFinite, maxY.isFinite else { return nil }
        let pad = contentPadding
        return CanvasRect(
            x: minX - pad,
            y: minY - pad - titleAllowance,
            width: max(1, maxX - minX) + pad * 2,
            height: max(1, maxY - minY) + pad * 2 + titleAllowance
        )
    }

    static func plan(for request: Request) -> Plan? {
        guard var rect = contentBounds(of: request.page) else { return nil }
        let desired = max(0.05, request.zoom) * max(1, request.backingScale)

        func fits(_ r: CanvasRect, _ s: Double) -> Bool {
            r.width * s <= maxPixelDimension && r.height * s <= maxPixelDimension
                && r.width * r.height * s * s <= maxPixelCount
        }

        var isPartial = false
        if !fits(rect, desired), let visible = request.visibleWorldRect?.standardized, visible.width > 0, visible.height > 0 {
            let expanded = CanvasRect(
                x: visible.x - visible.width * 0.5,
                y: visible.y - visible.height * 0.5,
                width: visible.width * 2,
                height: visible.height * 2
            )
            let x0 = max(rect.minX, expanded.minX), y0 = max(rect.minY, expanded.minY)
            let x1 = min(rect.maxX, expanded.maxX), y1 = min(rect.maxY, expanded.maxY)
            if x1 > x0, y1 > y0 {
                rect = CanvasRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
                isPartial = true
            }
        }

        var scale = desired
        if !fits(rect, scale) {
            scale = min(
                maxPixelDimension / max(1, rect.width),
                maxPixelDimension / max(1, rect.height),
                (maxPixelCount / max(1, rect.width * rect.height)).squareRoot()
            )
        }
        return Plan(
            worldRect: rect,
            pixelsPerUnit: scale,
            pixelWidth: max(1, Int((rect.width * scale).rounded(.up))),
            pixelHeight: max(1, Int((rect.height * scale).rounded(.up))),
            isPartial: isPartial
        )
    }

    /// Rasterises `request` (nil for an empty page or a failed context).
    static func rasterize(_ request: Request) -> Tile? {
        guard let plan = plan(for: request) else { return nil }
        let width = plan.pixelWidth, height = plan.pixelHeight
        guard let ctx = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CanvasRGBA.sRGBColorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        ctx.interpolationQuality = .high
        ctx.setShouldAntialias(true)
        ctx.setAllowsAntialiasing(true)
        ctx.clear(CGRect(x: 0, y: 0, width: width, height: height))

        // Same flip as `CanvasExporters.exportPNG`: (0, 0) top-left, +y down, world units.
        let s = CGFloat(plan.pixelsPerUnit)
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: s, y: -s)
        ctx.translateBy(x: CGFloat(-plan.worldRect.x), y: CGFloat(-plan.worldRect.y))

        CanvasRenderer.renderPage(
            request.page,
            in: ctx,
            visibleWorldRect: plan.worldRect,
            zoom: max(0.05, request.zoom),
            drawGrid: false,
            drawArtboardTitles: true,
            theme: request.theme,
            flippedShadowScaleY: -1.0
        )

        if request.grayscale, let data = ctx.data {
            desaturate(data.assumingMemoryBound(to: UInt8.self), width: width, height: height, bytesPerRow: ctx.bytesPerRow)
        }
        guard let image = ctx.makeImage() else { return nil }
        return Tile(image: image, plan: plan)
    }

    /// In-place luma desaturation of premultiplied RGBA8 pixels (grayscale silhouette mode).
    private static func desaturate(_ pixels: UnsafeMutablePointer<UInt8>, width: Int, height: Int, bytesPerRow: Int) {
        for y in 0..<height {
            let row = pixels + y * bytesPerRow
            for x in 0..<width {
                let p = row + x * 4
                let luma = (UInt32(p[0]) * 77 + UInt32(p[1]) * 150 + UInt32(p[2]) * 29) >> 8
                let value = UInt8(min(255, luma))
                p[0] = value
                p[1] = value
                p[2] = value
            }
        }
    }
}

// MARK: - Stage model

struct CanvasStageTile: Sendable, Equatable {
    var textureName: String
    var worldRect: CanvasRect
}

/// Immutable snapshot of everything the Metal stage draws. Built on the main actor, consumed on Swiftal's
/// background layout queue.
struct CanvasStageModel: Sendable, Equatable {
    struct Outline: Sendable, Equatable {
        var rect: CanvasRect
        var isComponent: Bool
    }

    struct Guide: Sendable, Equatable {
        var from: CanvasPoint
        var to: CanvasPoint
    }

    struct Measurement: Sendable, Equatable {
        var from: CanvasPoint
        var to: CanvasPoint
        var value: Int
    }

    struct TextEdit: Sendable, Equatable {
        var nodeId: UUID
        var worldRect: CanvasRect
        var content: String
        var fontSize: Double
    }

    var viewportSize: CanvasSize
    var zoom: Double
    var panX: Double
    var panY: Double
    var background: CanvasRGBA
    var showGrid: Bool
    var showRulers: Bool
    var activeTool: CanvasTool
    var canUndo: Bool
    var canRedo: Bool
    var tile: CanvasStageTile?
    var hover: Outline?
    var selection: [Outline]
    var selectionBounds: CanvasRect?
    var handleRect: CanvasRect?
    var handlesAreComponent: Bool
    var marquee: CanvasRect?
    var creationPreview: CanvasRect?
    var guides: [Guide]
    var measurements: [Measurement]
    var vectorAnchors: [CanvasPoint]
    var penPoints: [CanvasPoint]
    var penHover: CanvasPoint?
    var pencilPoints: [CanvasPoint]
    var textEdit: TextEdit?
    var savedLabel: String?

    static let empty = CanvasStageModel(
        viewportSize: CanvasSize(width: 900, height: 700), zoom: 1, panX: 60, panY: 60,
        background: CanvasRGBA(r: 0.945, g: 0.953, b: 0.965, a: 1), showGrid: true, showRulers: true,
        activeTool: .select, canUndo: false, canRedo: false, tile: nil, hover: nil, selection: [],
        selectionBounds: nil, handleRect: nil, handlesAreComponent: false, marquee: nil, creationPreview: nil,
        guides: [], measurements: [], vectorAnchors: [], penPoints: [], penHover: nil, pencilPoints: [],
        textEdit: nil, savedLabel: nil
    )

    /// Canvas backdrop: theme `canvas` colour shifted slightly so artboards stand out (as `FigmaCanvasView`).
    static func pageBackground(page: CanvasPage, theme: ResolvedStudioTheme?, grayscale: Bool) -> CanvasRGBA {
        var color = page.backgroundColor
        if let theme, let rgba = CanvasRGBA(hex: theme.scheme.canvas) {
            let shift: Double = rgba.swiftalLuma > 0.5 ? -0.05 : 0.04
            color = CanvasRGBA(
                r: max(0, min(1, rgba.r + shift)),
                g: max(0, min(1, rgba.g + shift)),
                b: max(0, min(1, rgba.b + shift)),
                a: 1
            )
        }
        return grayscale ? color.swiftalGrayscaled : color
    }

    @MainActor
    static func make(
        editor: CanvasEditorStore,
        theme: ResolvedStudioTheme?,
        grayscale: Bool,
        viewportSize: CanvasSize,
        zoom: Double,
        pan: CGSize,
        tile: CanvasStageTile?
    ) -> CanvasStageModel {
        let page = editor.activePage
        let selectedIds = editor.selectedNodeIds.filter { page.nodes[$0] != nil }
            .sorted { $0.uuidString < $1.uuidString }
        let vectorEditing = editor.editingVectorNodeId != nil

        var hover: Outline?
        if let id = editor.hoveredNodeId, !editor.selectedNodeIds.contains(id), let node = page.nodes[id] {
            hover = Outline(rect: CanvasSceneOps.worldRect(of: id, in: page), isComponent: node.kind.isComponent)
        }

        var selection: [Outline] = []
        var bounds: CanvasRect?
        if !vectorEditing, !selectedIds.isEmpty {
            selection = selectedIds.compactMap { id in
                page.nodes[id].map { Outline(rect: CanvasSceneOps.worldRect(of: id, in: page), isComponent: $0.kind.isComponent) }
            }
            bounds = CanvasSceneOps.selectionBoundingRect(for: Set(selectedIds), in: page)
        }

        var handleRect: CanvasRect?
        var handlesAreComponent = false
        if !vectorEditing, editor.editingTextNodeId == nil, selectedIds.count == 1, let id = selectedIds.first,
           let node = page.nodes[id] {
            handleRect = CanvasSceneOps.worldRect(of: id, in: page)
            handlesAreComponent = node.kind.isComponent
        }

        var anchors: [CanvasPoint] = []
        if let vId = editor.editingVectorNodeId, let node = page.nodes[vId], case let .vector(vec) = node.kind {
            let origin = CanvasSceneOps.worldRect(of: vId, in: page).origin
            anchors = vec.subpaths.flatMap { $0.points.map { origin + $0.position } }
        }

        var textEdit: TextEdit?
        if let tId = editor.editingTextNodeId, let node = page.nodes[tId], case let .text(data) = node.kind {
            textEdit = TextEdit(nodeId: tId, worldRect: CanvasSceneOps.worldRect(of: tId, in: page),
                                content: data.content, fontSize: data.fontSize)
        }

        let guides = editor.activeSnapGuides.map { guide in
            guide.isHorizontal
                ? Guide(from: CanvasPoint(x: guide.start, y: guide.position), to: CanvasPoint(x: guide.end, y: guide.position))
                : Guide(from: CanvasPoint(x: guide.position, y: guide.start), to: CanvasPoint(x: guide.position, y: guide.end))
        }

        return CanvasStageModel(
            viewportSize: viewportSize,
            zoom: max(0.1, zoom),
            panX: Double(pan.width),
            panY: Double(pan.height),
            background: pageBackground(page: page, theme: theme, grayscale: grayscale),
            showGrid: editor.showGrid,
            showRulers: editor.showRulers,
            activeTool: editor.activeTool,
            canUndo: editor.history.canUndo,
            canRedo: editor.history.canRedo,
            tile: tile,
            hover: hover,
            selection: selection,
            selectionBounds: bounds,
            handleRect: handleRect,
            handlesAreComponent: handlesAreComponent,
            marquee: editor.marqueeWorldRect,
            creationPreview: editor.creationPreviewRect,
            guides: guides,
            measurements: editor.activeMeasurements.map { Measurement(from: $0.from, to: $0.to, value: $0.value) },
            vectorAnchors: anchors,
            penPoints: editor.activePenPoints.map(\.position),
            penHover: editor.activePenHoverWorld,
            pencilPoints: editor.activePencilPoints,
            textEdit: textEdit,
            savedLabel: editor.lastSavedLabel
        )
    }

    // Screen (stage-local) ↔ world, using this model's declared viewport.
    func screenPoint(_ world: CanvasPoint) -> Point2D {
        Point2D(x: Float(world.x * zoom + panX), y: Float(world.y * zoom + panY))
    }

    func screenRect(_ world: CanvasRect) -> Rect2D {
        let o = screenPoint(world.origin)
        return Rect2D(x: o.x, y: o.y, width: Float(world.width * zoom), height: Float(world.height * zoom))
    }

    func worldPoint(_ screen: Point2D) -> CanvasPoint {
        CanvasPoint(x: (Double(screen.x) - panX) / zoom, y: (Double(screen.y) - panY) / zoom)
    }
}

// MARK: - Stage view (Swiftal DSL)

/// Input callbacks of the stage. Invoked on the main thread by `SwiftalHostView`.
struct CanvasStageActions: Sendable {
    var pointer: @Sendable (PointerEvent) -> Void = { _ in }
    var rightClick: @Sendable (Point2D, KeyModifiers) -> Void = { _, _ in }
    var scroll: @Sendable (ScrollEvent) -> Void = { _ in }
    var magnify: @Sendable (MagnifyEvent) -> Void = { _ in }
    var selectTool: @Sendable (CanvasTool) -> Void = { _ in }
    var undo: @Sendable () -> Void = {}
    var redo: @Sendable () -> Void = {}
    var export: @Sendable () -> Void = {}
    var zoomIn: @Sendable () -> Void = {}
    var zoomOut: @Sendable () -> Void = {}
    var zoomTo100: @Sendable () -> Void = {}
    var zoomToFit: @Sendable () -> Void = {}
    var textChanged: @Sendable (String) -> Void = { _ in }
    var textCommitted: @Sendable (String) -> Void = { _ in }

    static let inert = CanvasStageActions()
}

struct SwiftalCanvasStageView: SwiftalView {
    static let viewportGroupID = "canvas.viewport"
    static let textEditID = "canvas.textEdit"
    static let toolOrder: [CanvasTool] = [.select, .hand, .frame, .rectangle, .ellipse, .line, .polygon, .pen, .pencil, .text, .image]
    static let chromeSymbols: [String] = toolOrder.map(\.systemImage) + [
        "arrow.uturn.backward", "arrow.uturn.forward", "square.and.arrow.up", "minus", "plus",
    ]

    let model: CanvasStageModel
    let actions: CanvasStageActions

    var body: some SwiftalView {
        let model = self.model
        let actions = self.actions
        return ZStack(alignment: .topLeading) {
            AnySwiftalView(
            Canvas { frame, out in
                SwiftalCanvasStageView.drawStage(model, frame: frame, into: &out)
            }
            .onPointer(actions.pointer)
            .onRightClick(actions.rightClick)
            .onScroll(actions.scroll)
            .onMagnify(actions.magnify)
            .cursor(Self.cursor(for: model.activeTool))
            )

            AnySwiftalView(
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    Spacer()
                    Self.toolbar(model: model, actions: actions)
                    Spacer()
                }
                .padding(EdgeInsets(top: model.showRulers ? 28 : 12, leading: 16, bottom: 0, trailing: 16))
                Spacer()
                HStack(spacing: 8) {
                    Self.zoomPill(model: model, actions: actions)
                    Spacer()
                    if let label = model.savedLabel {
                        Text(label)
                            .font(FontSpec(size: 10, weight: .medium))
                            .foregroundColor(SwiftalStudioPalette.secondaryText)
                            .padding(horizontal: 8, vertical: 4)
                            .background(SwiftalStudioPalette.panel.opacity(0.92), cornerRadius: 10)
                    }
                }
                .padding(EdgeInsets(top: 0, leading: model.showRulers ? 30 : 14, bottom: 12, trailing: 14))
            }
            )

            if let edit = model.textEdit {
                Self.textEditor(edit, model: model, actions: actions)
            }
        }
    }

    static func cursor(for tool: CanvasTool) -> PointerCursor {
        switch tool {
        case .select: .arrow
        case .hand: .openHand
        case .text: .iBeam
        case .frame, .rectangle, .ellipse, .line, .polygon, .pen, .pencil, .image: .crosshair
        }
    }

    // MARK: Chrome

    static func iconButton(
        _ symbol: String,
        label: String,
        active: Bool = false,
        enabled: Bool = true,
        action: @escaping @Sendable () -> Void
    ) -> AnySwiftalView {
        let tint: ColorRGBA = active ? .white
            : (enabled ? SwiftalStudioPalette.text : SwiftalStudioPalette.secondaryText.opacity(0.45))
        return AnySwiftalView(ImageView(textureKey: SwiftalSymbolTextures.key(symbol), contentMode: .fit, tint: tint)
            .frame(width: 16, height: 16)
            .frame(width: 28, height: 28)
            .background(active ? SwiftalStudioPalette.selection : .clear, cornerRadius: 6)
            .onTap { if enabled { action() } }
            .accessibility(label: label, isSelected: active, isEnabled: enabled, pressAction: enabled ? action : nil))
    }

    static func separator() -> AnySwiftalView {
        AnySwiftalView(RoundedRect(cornerRadius: 0, fill: SwiftalStudioPalette.border)
            .frame(width: 1, height: 18)
            .padding(horizontal: 4))
    }

    static func toolbar(model: CanvasStageModel, actions: CanvasStageActions) -> AnySwiftalView {
        AnySwiftalView(HStack(spacing: 2) {
            ForEach(toolOrder) { tool in
                iconButton(tool.systemImage, label: "\(tool.title) (\(tool.shortcutHint))",
                           active: model.activeTool == tool) { actions.selectTool(tool) }
            }
            separator()
            iconButton("arrow.uturn.backward", label: "Undo (⌘Z)", enabled: model.canUndo, action: actions.undo)
            iconButton("arrow.uturn.forward", label: "Redo (⇧⌘Z)", enabled: model.canRedo, action: actions.redo)
            separator()
            HStack(spacing: 6) {
                ImageView(textureKey: SwiftalSymbolTextures.key("square.and.arrow.up"), contentMode: .fit, tint: .white)
                    .frame(width: 14, height: 14)
                Text("Export")
                    .font(FontSpec(size: 12, weight: .semibold))
                    .foregroundColor(.white)
            }
            .padding(horizontal: 10, vertical: 6)
            .background(SwiftalStudioPalette.selection, cornerRadius: 6)
            .onTap(actions.export)
            .accessibility(label: "Export", pressAction: actions.export)
        }
        .padding(4)
        .background(SwiftalStudioPalette.panel.opacity(0.97), cornerRadius: 10)
        .border(SwiftalStudioPalette.border, width: 1, cornerRadius: 10)
        .shadow(color: ColorRGBA.black.opacity(0.28), radius: 10, offsetY: 3))
    }

    static func zoomPill(model: CanvasStageModel, actions: CanvasStageActions) -> AnySwiftalView {
        AnySwiftalView(HStack(spacing: 2) {
            iconButton("minus", label: "Zoom Out (⌘-)", action: actions.zoomOut)
            Text("\(Int((model.zoom * 100).rounded()))%")
                .font(FontSpec(size: 11, weight: .semibold, monospacedDigits: true))
                .foregroundColor(SwiftalStudioPalette.text)
                .frame(minWidth: 44)
                .onTap(actions.zoomTo100)
                .accessibility(label: "Zoom to 100% (⌘0)", value: "\(Int((model.zoom * 100).rounded()))%",
                               pressAction: actions.zoomTo100)
            iconButton("plus", label: "Zoom In (⌘=)", action: actions.zoomIn)
            Text("Fit")
                .font(FontSpec(size: 11, weight: .semibold))
                .foregroundColor(SwiftalStudioPalette.text)
                .padding(horizontal: 8, vertical: 6)
                .onTap(actions.zoomToFit)
                .accessibility(label: "Zoom to Fit (⌘1)", pressAction: actions.zoomToFit)
        }
        .padding(horizontal: 4, vertical: 2)
        .background(SwiftalStudioPalette.panel.opacity(0.97), cornerRadius: 16)
        .border(SwiftalStudioPalette.border, width: 1, cornerRadius: 16)
        .shadow(color: ColorRGBA.black.opacity(0.22), radius: 6, offsetY: 2))
    }

    static func textEditor(_ edit: CanvasStageModel.TextEdit, model: CanvasStageModel,
                           actions: CanvasStageActions) -> AnySwiftalView {
        let rect = model.screenRect(edit.worldRect)
        let fontSize = Float(max(12, min(64, edit.fontSize * model.zoom)))
        return AnySwiftalView(TextField(
            id: textEditID,
            text: edit.content,
            placeholder: "텍스트 입력",
            font: FontSpec(size: fontSize),
            textColor: ColorRGBA(hex: 0x111827),
            placeholderColor: ColorRGBA(hex: 0x6B7280),
            backgroundColor: ColorRGBA.white.opacity(0.96),
            borderColor: SwiftalStudioPalette.selection,
            cornerRadius: 4,
            onChange: actions.textChanged,
            onCommit: actions.textCommitted
        )
        .frame(width: max(140, rect.width))
        .padding(EdgeInsets(top: max(0, rect.y), leading: max(0, rect.x))))
    }

    // MARK: Canvas drawing

    /// Draws background, GPU-transformed document + overlays, and screen-space rulers / badges.
    static func drawStage(_ m: CanvasStageModel, frame: Rect2D, into out: inout PrimitiveEmitter) {
        out.roundedRect(frame, fill: m.background.swiftalColor)

        let zoom = max(0.1, m.zoom)
        let px = Float(1 / zoom)
        let originX = frame.x, originY = frame.y
        func local(_ p: CanvasPoint) -> Point2D { Point2D(x: originX + Float(p.x), y: originY + Float(p.y)) }
        func local(_ r: CanvasRect) -> Rect2D {
            let s = r.standardized
            return Rect2D(x: originX + Float(s.x), y: originY + Float(s.y), width: Float(s.width), height: Float(s.height))
        }
        let isLight = m.background.swiftalLuma > 0.5
        let blue = SwiftalStudioPalette.selection
        let purple = SwiftalStudioPalette.component

        out.transformed(id: viewportGroupID, offset: Point2D(x: Float(m.panX), y: Float(m.panY)), scale: Float(zoom),
                        clip: frame) { o in
            // 1. Dot grid (world space, covers the viewport plus a 50% margin for live pans).
            if m.showGrid, zoom >= 0.25 {
                var step = zoom >= 1.8 ? 8.0 : (zoom >= 0.75 ? 24.0 : 64.0)
                let w = m.viewportSize.width, h = m.viewportSize.height
                let minX = (-m.panX - w * 0.5) / zoom, maxX = (w * 1.5 - m.panX) / zoom
                let minY = (-m.panY - h * 0.5) / zoom, maxY = (h * 1.5 - m.panY) / zoom
                while ((maxX - minX) / step) * ((maxY - minY) / step) > 7000 { step *= 2 }
                let radius = Float(max(0.6, min(1.3, 1 / zoom)))
                let dot = isLight ? ColorRGBA(r: 0.1, g: 0.12, b: 0.18, a: 0.16) : ColorRGBA(r: 0.9, g: 0.93, b: 1, a: 0.18)
                var x = (minX / step).rounded(.down) * step
                while x <= maxX {
                    var y = (minY / step).rounded(.down) * step
                    while y <= maxY {
                        let c = local(CanvasPoint(x: x, y: y))
                        o.circle(Rect2D(x: c.x - radius, y: c.y - radius, width: radius * 2, height: radius * 2), fill: dot)
                        y += step
                    }
                    x += step
                }
            }

            // 2. Document tile (CanvasRenderer raster in the texture registry).
            if let tile = m.tile {
                o.image(rect: local(tile.worldRect), textureKey: TextureKey(tile.textureName))
            }

            func stroke(_ r: Rect2D, _ color: ColorRGBA, _ width: Float, fill: ColorRGBA = .clear) {
                o.roundedRect(r, fill: fill, border: color, borderWidth: width)
            }

            // 3. Hover outline.
            if let hover = m.hover {
                stroke(local(hover.rect), (hover.isComponent ? purple : blue).opacity(0.6), px)
            }

            // 4. Selection outlines + multi-selection bounds.
            for outline in m.selection {
                stroke(local(outline.rect), outline.isComponent ? purple : blue, 1.5 * px)
            }
            if m.selection.count > 1, let bounds = m.selectionBounds {
                stroke(local(bounds), blue.opacity(0.75), px)
            }

            // 5. Marquee & creation preview.
            if let marquee = m.marquee {
                stroke(local(marquee), blue, px, fill: blue.opacity(0.10))
            }
            if let preview = m.creationPreview {
                stroke(local(preview), blue, 1.2 * px, fill: blue.opacity(0.08))
            }

            // 6. Smart guides & spacing measurements.
            for guide in m.guides {
                o.line(from: local(guide.from), to: local(guide.to), color: SwiftalStudioPalette.guide, width: px, glow: 0)
            }
            for measurement in m.measurements {
                o.line(from: local(measurement.from), to: local(measurement.to), color: SwiftalStudioPalette.measurement,
                       width: px, glow: 0)
            }

            // 7. Pen / pencil previews and vector anchors.
            if !m.penPoints.isEmpty {
                var points = m.penPoints
                if let hover = m.penHover { points.append(hover) }
                for i in 1..<max(1, points.count) {
                    o.line(from: local(points[i - 1]), to: local(points[i]), color: blue, width: 1.5 * px, glow: 0)
                }
                for (index, point) in m.penPoints.enumerated() {
                    let c = local(point), r = 4 * px
                    o.roundedRect(Rect2D(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2),
                                  fill: index == 0 ? ColorRGBA(hex: 0xF59E0B) : .white, cornerRadius: r,
                                  border: blue, borderWidth: 1.5 * px)
                }
            }
            if m.pencilPoints.count >= 2 {
                for i in 1..<m.pencilPoints.count {
                    o.line(from: local(m.pencilPoints[i - 1]), to: local(m.pencilPoints[i]), color: blue, width: 2 * px, glow: 0)
                }
            }
            for anchor in m.vectorAnchors {
                let c = local(anchor), r = 4 * px
                o.roundedRect(Rect2D(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2), fill: .white,
                              border: blue, borderWidth: 1.5 * px)
            }

            // 8. Eight resize handles of a single selection.
            if let rect = m.handleRect {
                let accent = m.handlesAreComponent ? purple : blue
                let r = 5 * px
                for (_, point) in CanvasHitTester.resizeHandlesWorldPoints(for: rect) {
                    let c = local(point)
                    o.roundedRect(Rect2D(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2), fill: .white,
                                  cornerRadius: r, border: accent, borderWidth: 1.5 * px)
                }
            }
        }

        // Screen-space overlays (re-laid out on viewport settle).
        func screen(_ p: CanvasPoint) -> Point2D {
            let s = m.screenPoint(p)
            return Point2D(x: originX + s.x, y: originY + s.y)
        }

        if let bounds = m.selectionBounds {
            let tl = screen(bounds.origin)
            let br = screen(CanvasPoint(x: bounds.maxX, y: bounds.maxY))
            let badge = Rect2D(x: (tl.x + br.x) / 2 - 38, y: br.y + 6, width: 76, height: 18)
            out.roundedRect(badge, fill: blue, cornerRadius: 4)
            out.text("\(Int(bounds.width.rounded())) × \(Int(bounds.height.rounded()))", frame: badge,
                     font: FontSpec(size: 10, weight: .semibold, monospaced: true), color: .white, alignment: .center)
        }
        for measurement in m.measurements {
            let a = screen(measurement.from), b = screen(measurement.to)
            let pill = Rect2D(x: (a.x + b.x) / 2 - 16, y: (a.y + b.y) / 2 - 9, width: 32, height: 18)
            out.roundedRect(pill, fill: SwiftalStudioPalette.measurement, cornerRadius: 4)
            out.text("\(measurement.value)", frame: pill, font: FontSpec(size: 10, weight: .bold, monospaced: true),
                     color: .white, alignment: .center)
        }

        if m.showRulers {
            drawRulers(m, frame: frame, isLight: isLight, into: &out)
        }
    }

    private static func drawRulers(_ m: CanvasStageModel, frame: Rect2D, isLight: Bool, into out: inout PrimitiveEmitter) {
        let thickness: Float = 18
        let fill = isLight ? ColorRGBA(r: 0.97, g: 0.97, b: 0.98, a: 0.94) : ColorRGBA(hex: 0x1F2024, alpha: 0.94)
        let tick = isLight ? ColorRGBA(r: 0.35, g: 0.37, b: 0.42, a: 0.55) : ColorRGBA(r: 0.75, g: 0.77, b: 0.82, a: 0.5)
        let label = isLight ? ColorRGBA(r: 0.35, g: 0.37, b: 0.42, a: 0.9) : SwiftalStudioPalette.secondaryText
        let edge = isLight ? ColorRGBA(r: 0, g: 0, b: 0, a: 0.08) : SwiftalStudioPalette.border
        let font = FontSpec(size: 8, weight: .regular, monospaced: true)

        out.roundedRect(Rect2D(x: frame.x, y: frame.y, width: frame.width, height: thickness), fill: fill)
        out.roundedRect(Rect2D(x: frame.x, y: frame.y + thickness, width: thickness, height: max(0, frame.height - thickness)),
                        fill: fill)
        out.line(from: Point2D(x: frame.x, y: frame.y + thickness), to: Point2D(x: frame.maxX, y: frame.y + thickness),
                 color: edge, width: 1, glow: 0)
        out.line(from: Point2D(x: frame.x + thickness, y: frame.y), to: Point2D(x: frame.x + thickness, y: frame.maxY),
                 color: edge, width: 1, glow: 0)

        let step: Double = m.zoom >= 1.5 ? 25 : (m.zoom >= 0.6 ? 50 : 100)
        let startX = (m.worldPoint(Point2D(x: thickness, y: 0)).x / step).rounded(.down) * step
        let endX = (m.worldPoint(Point2D(x: frame.width, y: 0)).x / step).rounded(.up) * step
        var wx = startX
        var guardCount = 0
        while wx <= endX, guardCount < 200 {
            let sx = frame.x + m.screenPoint(CanvasPoint(x: wx, y: 0)).x
            if sx >= frame.x + thickness {
                out.line(from: Point2D(x: sx, y: frame.y + thickness - 5), to: Point2D(x: sx, y: frame.y + thickness),
                         color: tick, width: 0.75, glow: 0)
                out.text("\(Int(wx))", frame: Rect2D(x: sx + 2, y: frame.y + 1, width: 40, height: 11), font: font,
                         color: label)
            }
            wx += step
            guardCount += 1
        }

        let startY = (m.worldPoint(Point2D(x: 0, y: thickness)).y / step).rounded(.down) * step
        let endY = (m.worldPoint(Point2D(x: 0, y: frame.height)).y / step).rounded(.up) * step
        var wy = startY
        guardCount = 0
        while wy <= endY, guardCount < 200 {
            let sy = frame.y + m.screenPoint(CanvasPoint(x: 0, y: wy)).y
            if sy >= frame.y + thickness {
                out.line(from: Point2D(x: frame.x + thickness - 5, y: sy), to: Point2D(x: frame.x + thickness, y: sy),
                         color: tick, width: 0.75, glow: 0)
            }
            wy += step
            guardCount += 1
        }
        out.roundedRect(Rect2D(x: frame.x, y: frame.y, width: thickness, height: thickness), fill: fill)
    }
}

// MARK: - View controller

/// Pure-Metal Figma canvas stage (macOS). Hosts a `SwiftalHostView` on the shared `SwiftalMetalContext`.
@MainActor
final class SwiftalCanvasStageViewController: NSViewController {
    let store: StudioAppStore
    let bridge: StudioViewStateBridge

    var editor: CanvasEditorStore { bridge.canvasEditor }

    /// Host view (nil when Metal is unavailable and a fallback label is shown instead).
    private(set) var hostView: SwiftalHostView?
    /// Last published stage model (exposed for tests / diagnostics).
    private(set) var model: CanvasStageModel = .empty
    private(set) var lastChrome: CanvasChromeSnapshot?

    private let modelSignal = Signal(CanvasStageModel.empty)
    nonisolated(unsafe) private var textureRegistryForCleanup: SwiftalTextureRegistry?

    // Appearance (explicit values from `update(chrome:theme:grayscale:)` win over the store's).
    private var hasExternalAppearance = false
    private var externalTheme: ResolvedStudioTheme?
    private var externalGrayscale = false

    // Live viewport (GPU) state; committed to the editor when a gesture settles.
    private var liveZoom: Double = 1
    private var livePan: CGSize = CGSize(width: 60, height: 60)
    private var viewportGestureActive = false
    private var pointerPanActive = false
    private var settleTask: Task<Void, Never>?

    // Tile raster state.
    private let textureNames: [String]
    private var frontTextureIndex = 0
    private var frontTile: CanvasStageTile?
    private var lastRasterRequest: CanvasTileRasterizer.Request?
    private var lastRasterPlan: CanvasTileRasterizer.Plan?
    private var rasterInFlight = false
    private var rasterPending = false
    private var textureRevision: UInt64 = 0
    /// Number of tiles uploaded so far (diagnostics / tests).
    private(set) var rasterizedTileCount = 0

    // Pointer interaction.
    private enum DragMode {
        case none
        case pan(startPan: CGSize, startLocation: Point2D)
        case move(initialFrames: [UUID: CanvasRect], startWorld: CanvasPoint)
        case resize(nodeId: UUID, handle: ResizeHandleKind, initialFrame: CanvasRect, startWorld: CanvasPoint)
        case marquee(startWorld: CanvasPoint, base: Set<UUID>)
        case create(tool: CanvasTool, startWorld: CanvasPoint)
        case penPlace(startWorld: CanvasPoint)
        case pencil
        case placeImage(world: CanvasPoint)
    }

    private var dragMode: DragMode = .none
    private var dragMoved = false
    private var pressLocation = Point2D.zero
    private var observationGeneration = 0
    private var wasEditingText = false

    init(store: StudioAppStore, bridge: StudioViewStateBridge) {
        self.store = store
        self.bridge = bridge
        let token = UUID().uuidString
        textureNames = ["canvas.stage.\(token).a", "canvas.stage.\(token).b"]
        super.init(nibName: nil, bundle: nil)
        liveZoom = bridge.canvasEditor.zoom
        livePan = bridge.canvasEditor.pan
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    deinit {
        guard let registry = textureRegistryForCleanup else { return }
        for name in textureNames { registry.remove(TextureKey(name)) }
    }

    // MARK: Lifecycle

    override func loadView() {
        let signal = modelSignal
        let actions = makeActions()
        do {
            let host = try SwiftalHostView(clearColor: SwiftalStudioPalette.stageChrome, context: SwiftalMetalContext.shared()) {
                SwiftalCanvasStageView(model: signal.value, actions: actions)
            }
            host.allowsKeyboardFocus = true
            host.acceptsFirstMouseClick = true
            host.setAccessibilityIdentifier("canvas.stage.host")
            hostView = host
            textureRegistryForCleanup = host.textures
            view = host
        } catch {
            view = Self.fallbackView(message: "Metal을 사용할 수 없어 캔버스를 표시할 수 없습니다.\n\(error.localizedDescription)")
        }
        view.frame = NSRect(x: 0, y: 0, width: 900, height: 700)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        if let host = hostView {
            SwiftalSymbolTextures.ensure(SwiftalCanvasStageView.chromeSymbols, in: host.textures)
            installHostHooks(host)
        }
        let theme = effectiveTheme
        if editor.currentTheme != theme {
            editor.currentTheme = theme
            editor.recomputeLayout(theme: theme)
        }
        refreshAndObserve()
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        refresh()
    }

    // MARK: Public surface

    /// Applies the latest chrome snapshot plus the live theme / grayscale silhouette state.
    func update(chrome: CanvasChromeSnapshot, theme: ResolvedStudioTheme?, grayscale: Bool) {
        lastChrome = chrome
        hasExternalAppearance = true
        externalTheme = theme
        externalGrayscale = grayscale
        if editor.currentTheme != theme {
            editor.currentTheme = theme
            editor.recomputeLayout(theme: theme)
        }
        refresh()
    }

    /// Current GPU viewport transform (live pan / zoom), for tests and diagnostics.
    var liveViewport: (zoom: Double, pan: CGSize) { (liveZoom, livePan) }

    // MARK: Appearance

    private var effectiveTheme: ResolvedStudioTheme? {
        hasExternalAppearance ? externalTheme : store.resolvedTheme(isSystemDark: bridge.isSystemDark)
    }

    private var effectiveGrayscale: Bool {
        hasExternalAppearance ? externalGrayscale : store.previewGrayscaleWireframe
    }

    // MARK: Observation & model

    private func refreshAndObserve() {
        observationGeneration &+= 1
        let token = observationGeneration
        withObservationTracking {
            refresh()
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, token == self.observationGeneration else { return }
                self.refreshAndObserve()
            }
        }
    }

    private var viewportSize: CGSize {
        let size = view.bounds.size
        return size.width > 1 && size.height > 1 ? size : CGSize(width: 900, height: 700)
    }

    private func refresh() {
        if !viewportGestureActive {
            liveZoom = editor.zoom
            livePan = editor.pan
        }
        rebuildModel()
        scheduleRasterIfNeeded()
    }

    private func rebuildModel() {
        let size = viewportSize
        let next = CanvasStageModel.make(
            editor: editor,
            theme: effectiveTheme,
            grayscale: effectiveGrayscale,
            viewportSize: CanvasSize(width: Double(size.width), height: Double(size.height)),
            zoom: liveZoom,
            pan: livePan,
            tile: frontTile
        )
        let beganEditing = next.textEdit != nil && model.textEdit == nil
        if next != model {
            model = next
            modelSignal.value = next
        }
        if beganEditing { activateTextEditor() }
    }

    // MARK: Raster

    private var visibleWorldRect: CanvasRect {
        let size = viewportSize
        let z = max(0.1, editor.zoom)
        return CanvasRect(
            x: -Double(editor.pan.width) / z,
            y: -Double(editor.pan.height) / z,
            width: Double(size.width) / z,
            height: Double(size.height) / z
        )
    }

    private func makeRasterRequest() -> CanvasTileRasterizer.Request {
        CanvasTileRasterizer.Request(
            page: editor.activePage,
            theme: effectiveTheme,
            grayscale: effectiveGrayscale,
            zoom: editor.zoom,
            backingScale: Double(view.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2),
            visibleWorldRect: visibleWorldRect
        )
    }

    private func needsRaster(_ request: CanvasTileRasterizer.Request) -> Bool {
        guard let last = lastRasterRequest else { return true }
        if last.page != request.page || last.theme != request.theme || last.grayscale != request.grayscale {
            return true
        }
        guard let next = CanvasTileRasterizer.plan(for: request) else { return lastRasterPlan != nil }
        guard let current = lastRasterPlan else { return true }
        if abs(next.pixelsPerUnit / max(1e-6, current.pixelsPerUnit) - 1) > 0.01 { return true }
        if next.isPartial != current.isPartial { return true }
        if next.isPartial, let visible = request.visibleWorldRect {
            let w = current.worldRect
            let covered = visible.minX >= w.minX && visible.minY >= w.minY && visible.maxX <= w.maxX && visible.maxY <= w.maxY
            if !covered { return true }
        }
        return false
    }

    private static let rasterQueue = DispatchQueue(
        label: "dev.oozoofrog.DesignWorkbenchStudio.canvasRaster",
        qos: .userInitiated
    )

    private func scheduleRasterIfNeeded() {
        guard hostView != nil, !viewportGestureActive else { return }
        let request = makeRasterRequest()
        guard needsRaster(request) else { return }
        if rasterInFlight {
            rasterPending = true
            return
        }
        rasterInFlight = true
        lastRasterRequest = request
        lastRasterPlan = CanvasTileRasterizer.plan(for: request)
        // Synchronous CoreGraphics rasterization runs on a dedicated GCD queue rather than the
        // Swift Concurrency cooperative thread pool so heavy draws never starve async tasks.
        Self.rasterQueue.async { [weak self] in
            let tile = CanvasTileRasterizer.rasterize(request)
            Task { @MainActor [weak self] in
                self?.finishRaster(tile)
            }
        }
    }

    private func finishRaster(_ tile: CanvasTileRasterizer.Tile?) {
        rasterInFlight = false
        if let tile, let host = hostView {
            let backIndex = 1 - frontTextureIndex
            let name = textureNames[backIndex]
            textureRevision &+= 1
            if (try? host.registerTexture(tile.image, for: TextureKey(name, revision: textureRevision))) == true {
                frontTextureIndex = backIndex
                frontTile = CanvasStageTile(textureName: name, worldRect: tile.plan.worldRect)
                rasterizedTileCount += 1
            }
        } else if tile == nil {
            frontTile = nil
        }
        rebuildModel()
        if rasterPending {
            rasterPending = false
            scheduleRasterIfNeeded()
        }
    }

    // MARK: Host hooks

    private func installHostHooks(_ host: SwiftalHostView) {
        let previousMove = host.metalView.onPointerMove
        host.metalView.onPointerMove = { [weak self] point in
            previousMove?(point)
            self?.handleHover(point)
        }
        host.onKeyDown = { [weak self] event in self?.handleKeyDown(event) ?? false }
        host.onKeyUp = { [weak self] event in self?.handleKeyUp(event) ?? false }
        host.onFlagsChanged = { [weak self] event in self?.handleFlagsChanged(event) }
        let previousEnd = host.engine.onEndTextEditing
        host.engine.onEndTextEditing = { [weak self] id in
            previousEnd?(id)
            Task { @MainActor [weak self] in self?.textEditingEnded(id) }
        }
    }

    private func makeActions() -> CanvasStageActions {
        CanvasStageActions(
            pointer: { [weak self] event in MainActor.assumeIsolated { self?.handlePointer(event) } },
            rightClick: { [weak self] point, modifiers in
                MainActor.assumeIsolated { self?.handleRightClick(at: point, modifiers: modifiers) }
            },
            scroll: { [weak self] event in MainActor.assumeIsolated { self?.handleScroll(event) } },
            magnify: { [weak self] event in MainActor.assumeIsolated { self?.handleMagnify(event) } },
            selectTool: { [weak self] tool in MainActor.assumeIsolated { self?.selectTool(tool) } },
            undo: { [weak self] in MainActor.assumeIsolated { self?.performUndo() } },
            redo: { [weak self] in MainActor.assumeIsolated { self?.performRedo() } },
            export: { [weak self] in MainActor.assumeIsolated { self?.presentExport() } },
            zoomIn: { [weak self] in MainActor.assumeIsolated { self?.zoomStep(1.25) } },
            zoomOut: { [weak self] in MainActor.assumeIsolated { self?.zoomStep(0.8) } },
            zoomTo100: { [weak self] in MainActor.assumeIsolated { self?.editor.zoomTo100() } },
            zoomToFit: { [weak self] in MainActor.assumeIsolated { self?.zoomToFit() } },
            textChanged: { [weak self] text in MainActor.assumeIsolated { self?.inlineTextChanged(text) } },
            textCommitted: { [weak self] text in MainActor.assumeIsolated { self?.inlineTextCommitted(text) } }
        )
    }

    // MARK: Commands

    private func selectTool(_ tool: CanvasTool) {
        if tool == .image {
            editor.activeTool = .image
            presentImagePicker(at: worldAtViewportCenter)
            return
        }
        if editor.activeTool == .pen, tool != .pen, !editor.activePenPoints.isEmpty {
            editor.commitPenPath(closed: false)
        }
        editor.activeTool = tool
    }

    private func performUndo() { editor.undo(theme: effectiveTheme) }
    private func performRedo() { editor.redo(theme: effectiveTheme) }

    private func presentExport() {
        SwiftalCanvasExportFlow.present(editor: editor, theme: effectiveTheme)
    }

    private var viewportCenter: CGPoint {
        let size = viewportSize
        return CGPoint(x: size.width / 2, y: size.height / 2)
    }

    private var worldAtViewportCenter: CanvasPoint { editor.screenToWorld(viewportCenter) }

    private func zoomStep(_ factor: Double) {
        commitViewportIfNeeded()
        editor.zoomBy(factor: factor, around: viewportCenter, viewportSize: viewportSize)
    }

    private func zoomToFit() {
        commitViewportIfNeeded()
        editor.zoomToFit(viewportSize: viewportSize)
    }

    private func presentImagePicker(at world: CanvasPoint) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image, .png, .jpeg]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) {
            editor.createImageNode(imageData: data, at: world, theme: effectiveTheme)
        }
        editor.activeTool = .select
    }

    // MARK: Coordinates

    private func world(atLocal point: Point2D) -> CanvasPoint {
        let z = max(0.1, liveZoom)
        return CanvasPoint(x: (Double(point.x) - Double(livePan.width)) / z, y: (Double(point.y) - Double(livePan.height)) / z)
    }

    private func rectBetween(_ a: CanvasPoint, _ b: CanvasPoint) -> CanvasRect {
        CanvasRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
    }

    // MARK: Live viewport (GPU transform, zero layout passes)

    private func applyLiveTransform() {
        viewportGestureActive = true
        hostView?.setTransform(
            id: SwiftalCanvasStageView.viewportGroupID,
            offset: Point2D(x: Float(livePan.width), y: Float(livePan.height)),
            scale: Float(liveZoom)
        )
        scheduleSettle()
    }

    private func scheduleSettle() {
        settleTask?.cancel()
        settleTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(140))
            guard !Task.isCancelled else { return }
            self?.settleViewport()
        }
    }

    private func settleViewport() {
        guard !pointerPanActive else {
            scheduleSettle()
            return
        }
        viewportGestureActive = false
        if editor.zoom != liveZoom { editor.zoom = liveZoom }
        if editor.pan != livePan { editor.pan = livePan }
        refresh()
    }

    /// Commits pending live pan / zoom before a discrete viewport command.
    private func commitViewportIfNeeded() {
        guard viewportGestureActive, !pointerPanActive else { return }
        settleTask?.cancel()
        settleViewport()
    }

    private func zoomLive(by factor: Double, around anchor: Point2D) {
        let world = self.world(atLocal: anchor)
        let next = max(0.1, min(16, liveZoom * factor))
        liveZoom = next
        livePan = CGSize(width: Double(anchor.x) - world.x * next, height: Double(anchor.y) - world.y * next)
        applyLiveTransform()
    }

    private func handleScroll(_ event: ScrollEvent) {
        if event.modifiers.contains(.command) || event.modifiers.contains(.option) {
            let factor = 1 + max(-0.4, min(0.4, Double(event.deltaY) * 0.01))
            zoomLive(by: factor, around: event.location)
        } else {
            livePan = CGSize(width: livePan.width + CGFloat(event.deltaX), height: livePan.height + CGFloat(event.deltaY))
            applyLiveTransform()
        }
    }

    private func handleMagnify(_ event: MagnifyEvent) {
        guard event.magnification != 0 else {
            if event.phase == .ended || event.phase == .cancelled { scheduleSettle() }
            return
        }
        zoomLive(by: 1 + Double(event.magnification), around: event.location)
    }

    // MARK: Pointer

    private func handlePointer(_ event: PointerEvent) {
        let local = event.localLocation
        let world = self.world(atLocal: local)
        switch event.phase {
        case .began: beginPress(event, local: local, world: world)
        case .changed: dragChanged(event, local: local, world: world)
        case .ended: endPress(event, world: world)
        case .cancelled: cancelPress()
        }
    }

    private func beginPress(_ event: PointerEvent, local: Point2D, world: CanvasPoint) {
        pressLocation = local
        dragMoved = false
        dragMode = .none
        if editor.editingTextNodeId != nil {
            editor.editingTextNodeId = nil
        }

        let tool = editor.activeTool
        if editor.spacebarPanActive || tool == .hand {
            pointerPanActive = true
            dragMode = .pan(startPan: livePan, startLocation: event.location)
            return
        }
        commitViewportIfNeeded()
        let page = editor.activePage
        let shift = event.modifiers.contains(.shift)

        switch tool {
        case .pen:
            editor.addPenAnchor(at: world)
            dragMode = .penPlace(startWorld: world)
        case .pencil:
            editor.activePencilPoints = [world]
            dragMode = .pencil
        case .image:
            dragMode = .placeImage(world: world)
        case .hand:
            break
        case .select:
            if event.clickCount >= 2 {
                handleDoubleClick(world)
                return
            }
            if editor.editingVectorNodeId == nil, editor.selectedNodeIds.count == 1,
               let id = editor.selectedNodeIds.first, let node = page.nodes[id] {
                let box = CanvasSceneOps.worldRect(of: id, in: page)
                if let handle = CanvasHitTester.hitTestResizeHandle(at: world, selectionRect: box, zoom: liveZoom) {
                    dragMode = .resize(nodeId: id, handle: handle, initialFrame: node.frame, startWorld: world)
                    return
                }
            }
            if let hit = CanvasHitTester.topNode(at: world, in: page, preferDirectChild: false, theme: effectiveTheme) {
                if let editing = editor.editingVectorNodeId, editing != hit {
                    editor.exitVectorEditMode()
                }
                if shift {
                    if editor.selectedNodeIds.contains(hit) {
                        editor.selectedNodeIds.remove(hit)
                        return
                    }
                    editor.selectedNodeIds.insert(hit)
                } else if !editor.selectedNodeIds.contains(hit) {
                    editor.selectedNodeIds = [hit]
                }
                var initial: [UUID: CanvasRect] = [:]
                for id in CanvasSceneOps.topLevelSelected(editor.selectedNodeIds, in: page) {
                    if let node = page.nodes[id], !node.locked { initial[id] = node.frame }
                }
                dragMode = .move(initialFrames: initial, startWorld: world)
            } else {
                if !shift {
                    if editor.editingVectorNodeId != nil { editor.exitVectorEditMode() }
                    if !editor.selectedNodeIds.isEmpty { editor.selectedNodeIds = [] }
                }
                dragMode = .marquee(startWorld: world, base: shift ? editor.selectedNodeIds : [])
            }
        case .frame, .rectangle, .ellipse, .line, .polygon, .text:
            dragMode = .create(tool: tool, startWorld: world)
        }
    }

    private func dragChanged(_ event: PointerEvent, local: Point2D, world: CanvasPoint) {
        let dx = Double(local.x - pressLocation.x), dy = Double(local.y - pressLocation.y)
        if !dragMoved {
            guard (dx * dx + dy * dy).squareRoot() >= 2 else { return }
            dragMoved = true
        }
        switch dragMode {
        case .none, .placeImage:
            break
        case let .pan(startPan, startLocation):
            livePan = CGSize(
                width: startPan.width + CGFloat(event.location.x - startLocation.x),
                height: startPan.height + CGFloat(event.location.y - startLocation.y)
            )
            applyLiveTransform()
        case let .move(initialFrames, startWorld):
            guard !initialFrames.isEmpty else { return }
            editor.moveSelection(fromInitialFrames: initialFrames, worldDelta: world - startWorld,
                                 coalesceKey: "swiftal-canvas-move")
        case let .resize(nodeId, handle, initialFrame, startWorld):
            editor.resizeSelection(
                nodeId: nodeId,
                handle: handle,
                initialFrame: initialFrame,
                worldDelta: world - startWorld,
                preserveAspect: event.modifiers.contains(.shift),
                coalesceKey: "swiftal-resize-\(nodeId.uuidString)-\(handle.rawValue)"
            )
        case let .marquee(startWorld, base):
            let box = rectBetween(startWorld, world)
            editor.marqueeWorldRect = box
            let hits = CanvasHitTester.nodes(intersecting: box, in: editor.activePage)
            let next = base.union(hits)
            if editor.selectedNodeIds != next { editor.selectedNodeIds = next }
        case let .create(_, startWorld):
            editor.creationPreviewRect = rectBetween(startWorld, world)
        case let .penPlace(startWorld):
            editor.updateLastPenHandle(handleOutOffset: world - startWorld)
        case .pencil:
            if let last = editor.activePencilPoints.last, last.distance(to: world) >= 2 / max(0.2, liveZoom) {
                editor.activePencilPoints.append(world)
            }
        }
    }

    private func endPress(_ event: PointerEvent, world: CanvasPoint) {
        let mode = dragMode
        dragMode = .none
        switch mode {
        case .none, .penPlace:
            break
        case .pan:
            pointerPanActive = false
            scheduleSettle()
        case .move, .resize:
            if dragMoved { editor.commitContinuousGesture() }
        case .marquee:
            editor.marqueeWorldRect = nil
        case let .create(tool, startWorld):
            editor.creationPreviewRect = nil
            let rect = dragMoved ? rectBetween(startWorld, world) : CanvasRect(x: world.x, y: world.y, width: 0, height: 0)
            let before = editor.selectedNodeIds
            editor.createNode(tool: tool, rect: rect, theme: effectiveTheme)
            if tool == .text, editor.selectedNodeIds != before, let created = editor.selectedNodeIds.first,
               editor.selectedNodeIds.count == 1 {
                editor.editingTextNodeId = created
            }
        case .pencil:
            editor.commitPencilStroke(rawWorldPoints: editor.activePencilPoints)
        case let .placeImage(point):
            presentImagePicker(at: point)
        }
    }

    private func cancelPress() {
        if case .pan = dragMode {
            pointerPanActive = false
            scheduleSettle()
        }
        editor.marqueeWorldRect = nil
        editor.creationPreviewRect = nil
        if case .pencil = dragMode { editor.activePencilPoints = [] }
        if dragMoved { editor.commitContinuousGesture() }
        dragMode = .none
    }

    private func handleDoubleClick(_ world: CanvasPoint) {
        let page = editor.activePage
        guard let hit = CanvasHitTester.topNode(at: world, in: page, preferDirectChild: true, theme: effectiveTheme),
              let node = page.nodes[hit] else { return }
        editor.selectedNodeIds = [hit]
        switch node.kind {
        case .text:
            editor.editingTextNodeId = hit
        case .vector, .rectangle, .ellipse, .polygon, .line, .boolean:
            editor.enterVectorEditMode(hit)
        default:
            break
        }
    }

    private func handleHover(_ point: Point2D?) {
        guard case .none = dragMode else { return }
        guard let point else {
            if editor.hoveredNodeId != nil { editor.hoveredNodeId = nil }
            if editor.activePenHoverWorld != nil { editor.activePenHoverWorld = nil }
            return
        }
        let world = self.world(atLocal: point)
        switch editor.activeTool {
        case .pen:
            if !editor.activePenPoints.isEmpty { editor.activePenHoverWorld = world }
        case .select:
            let hit = CanvasHitTester.topNode(at: world, in: editor.activePage, preferDirectChild: false, theme: effectiveTheme)
            if editor.hoveredNodeId != hit { editor.hoveredNodeId = hit }
        default:
            if editor.hoveredNodeId != nil { editor.hoveredNodeId = nil }
        }
    }

    // MARK: Inline text editing (Swiftal `TextField` portal)

    private func activateTextEditor(attempt: Int = 0) {
        guard let host = hostView, model.textEdit != nil else { return }
        if host.editingTextInputID == SwiftalCanvasStageView.textEditID { return }
        if host.engine.textInputRegion(id: SwiftalCanvasStageView.textEditID) != nil,
           host.engine.beginTextEditing(id: SwiftalCanvasStageView.textEditID) {
            wasEditingText = true
            return
        }
        guard attempt < 30 else { return }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(16))
            self?.activateTextEditor(attempt: attempt + 1)
        }
    }

    private func inlineTextChanged(_ text: String) {
        guard let id = editor.editingTextNodeId else { return }
        editor.updateTextContent(nodeId: id, text: text)
    }

    private func inlineTextCommitted(_ text: String) {
        if let id = editor.editingTextNodeId {
            editor.updateTextContent(nodeId: id, text: text)
        }
        editor.editingTextNodeId = nil
    }

    private func textEditingEnded(_ id: String) {
        guard id == SwiftalCanvasStageView.textEditID else { return }
        wasEditingText = false
        if editor.editingTextNodeId != nil { editor.editingTextNodeId = nil }
    }

    // MARK: Context menu

    private func handleRightClick(at point: Point2D, modifiers _: KeyModifiers) {
        guard let host = hostView else { return }
        let page = editor.activePage
        if let hit = CanvasHitTester.topNode(at: world(atLocal: point), in: page, preferDirectChild: false, theme: effectiveTheme),
           !editor.selectedNodeIds.contains(hit) {
            editor.selectedNodeIds = [hit]
        }
        let menu = makeContextMenu()
        menu.popUp(positioning: nil, at: NSPoint(x: CGFloat(point.x), y: host.bounds.height - CGFloat(point.y)), in: host)
    }

    /// Canvas context menu for the current selection (exposed for tests).
    func makeContextMenu() -> NSMenu {
        let menu = NSMenu(title: "Canvas")
        menu.autoenablesItems = false
        let editor = self.editor
        if let first = editor.primarySelectedNode {
            let page = editor.activePage
            let hasGroup = editor.selectedNodeIds.contains { id in
                if case .group = page.nodes[id]?.kind { return true }
                return false
            }
            menu.addItem(SwiftalClosureMenuItem("Group (⌘G)") { editor.groupSelection() })
            menu.addItem(SwiftalClosureMenuItem("Ungroup (⇧⌘G)", enabled: hasGroup) { editor.ungroupSelection() })
            menu.addItem(SwiftalClosureMenuItem("Create Component (⌥⌘K)") { editor.createComponentFromSelection() })
            menu.addItem(SwiftalClosureMenuItem("Duplicate (⌘D)") { editor.duplicateSelection() })
            menu.addItem(.separator())
            menu.addItem(SwiftalClosureMenuItem("Bring Forward") { editor.reorderLayer(nodeId: first.id, delta: 1) })
            menu.addItem(SwiftalClosureMenuItem("Send Backward") { editor.reorderLayer(nodeId: first.id, delta: -1) })
            menu.addItem(.separator())
            menu.addItem(SwiftalClosureMenuItem("Delete") { editor.deleteSelection() })
        } else {
            let size = viewportSize
            menu.addItem(SwiftalClosureMenuItem("Paste (⌘V)") { editor.pasteClipboard() })
            menu.addItem(SwiftalClosureMenuItem("Zoom to Fit (⌘1)") { editor.zoomToFit(viewportSize: size) })
            menu.addItem(SwiftalClosureMenuItem("Zoom to 100% (⌘0)") { editor.zoomTo100() })
        }
        return menu
    }

    // MARK: Keyboard

    private func handleFlagsChanged(_ event: NSEvent) {
        // Space-pan ends if the window loses the key-up (e.g. modifier chords); nothing else to track.
        _ = event
    }

    private func handleKeyUp(_ event: NSEvent) -> Bool {
        guard event.keyCode == 49 else { return false }
        if editor.spacebarPanActive { editor.spacebarPanActive = false }
        return true
    }

    /// Figma-style shortcuts (mirrors `MacCanvasEventCaptureView`). Returns true when consumed.
    func handleKeyDown(_ event: NSEvent) -> Bool {
        if editor.editingTextNodeId != nil {
            if event.keyCode == 53 {
                editor.editingTextNodeId = nil
                return true
            }
            return false
        }
        if event.keyCode == 49 {
            if !event.isARepeat, !editor.spacebarPanActive { editor.spacebarPanActive = true }
            return true
        }

        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let chars = (event.charactersIgnoringModifiers ?? "").lowercased()
        let size = viewportSize

        if mods.contains(.command) {
            switch chars {
            case "z":
                if mods.contains(.shift) { performRedo() } else { performUndo() }
            case "d": editor.duplicateSelection()
            case "c": editor.copySelection()
            case "v": editor.pasteClipboard()
            case "g":
                if mods.contains(.shift) { editor.ungroupSelection() } else { editor.groupSelection() }
            case "e": editor.flattenSelection()
            case "k" where mods.contains(.option): editor.createComponentFromSelection()
            case "0": commitViewportIfNeeded(); editor.zoomTo100()
            case "1": zoomToFit()
            case "=", "+": zoomStep(1.25)
            case "-": zoomStep(0.8)
            case "s" where editor.isStandaloneMode:
                editor.promptAndSaveStandaloneFile(saveAs: mods.contains(.shift))
            default:
                return false
            }
            return true
        }

        if mods == .shift {
            switch chars {
            case "a": editor.wrapSelectionInAutoLayout(); return true
            case "p": selectTool(.pencil); return true
            default: break
            }
        }

        if mods.isEmpty || mods == .numericPad || mods == .function || mods == [.numericPad, .function] {
            switch event.keyCode {
            case 53:
                if !editor.activePenPoints.isEmpty {
                    editor.commitPenPath(closed: false)
                } else if editor.editingVectorNodeId != nil {
                    editor.exitVectorEditMode()
                } else {
                    editor.selectedNodeIds = []
                    editor.activeTool = .select
                }
                return true
            case 36, 76:
                if !editor.activePenPoints.isEmpty {
                    editor.commitPenPath(closed: false)
                    return true
                }
                if editor.selectedNodeIds.count == 1, let first = editor.selectedNodeIds.first {
                    if case .text = editor.activePage.nodes[first]?.kind {
                        editor.editingTextNodeId = first
                    } else {
                        editor.enterVectorEditMode(first)
                    }
                    return true
                }
            case 51, 117:
                editor.deleteSelection()
                return true
            case 123: editor.nudgeSelection(dx: -1, dy: 0); return true
            case 124: editor.nudgeSelection(dx: 1, dy: 0); return true
            case 125: editor.nudgeSelection(dx: 0, dy: 1); return true
            case 126: editor.nudgeSelection(dx: 0, dy: -1); return true
            default: break
            }

            switch chars {
            case "v": selectTool(.select)
            case "h": selectTool(.hand)
            case "f": selectTool(.frame)
            case "r": selectTool(.rectangle)
            case "o": selectTool(.ellipse)
            case "l": selectTool(.line)
            case "y": selectTool(.polygon)
            case "p": selectTool(.pen)
            case "t": selectTool(.text)
            case "i": selectTool(.image)
            default: return false
            }
            return true
        }

        if mods.contains(.shift) {
            switch event.keyCode {
            case 123: editor.nudgeSelection(dx: -10, dy: 0); return true
            case 124: editor.nudgeSelection(dx: 10, dy: 0); return true
            case 125: editor.nudgeSelection(dx: 0, dy: 10); return true
            case 126: editor.nudgeSelection(dx: 0, dy: -10); return true
            default: break
            }
        }
        _ = size
        return false
    }

    // MARK: Fallback

    static func fallbackView(message: String) -> NSView {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let label = NSTextField(wrappingLabelWithString: message)
        label.alignment = .center
        label.textColor = .secondaryLabelColor
        label.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            label.widthAnchor.constraint(lessThanOrEqualTo: container.widthAnchor, constant: -40),
        ])
        return container
    }
}
#endif
