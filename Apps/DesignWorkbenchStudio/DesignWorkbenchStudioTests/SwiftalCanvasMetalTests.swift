#if os(macOS)
import AppKit
import CoreGraphics
import Foundation
import Metal
import Swiftal
import Testing
@testable import DesignWorkbenchStudio

/// RGBA8 copy of a `CGImage` for pixel assertions.
private struct PixelBuffer {
    let width: Int
    let height: Int
    private let bytes: [UInt8]

    init(_ image: CGImage) {
        let w = image.width
        let h = image.height
        var data = [UInt8](repeating: 0, count: w * h * 4)
        data.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(
                data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        width = w
        height = h
        bytes = data
    }

    /// Top-left origin.
    func pixel(_ x: Int, _ y: Int) -> (r: Int, g: Int, b: Int, a: Int) {
        let i = (y * width + x) * 4
        return (Int(bytes[i]), Int(bytes[i + 1]), Int(bytes[i + 2]), Int(bytes[i + 3]))
    }

    func count(where predicate: (Int, Int, Int, Int) -> Bool) -> Int {
        var total = 0
        for i in stride(from: 0, to: bytes.count, by: 4)
        where predicate(Int(bytes[i]), Int(bytes[i + 1]), Int(bytes[i + 2]), Int(bytes[i + 3])) {
            total += 1
        }
        return total
    }

    /// Mean position of matching pixels (nil when none match).
    func centroid(where predicate: (Int, Int, Int, Int) -> Bool) -> (x: Double, y: Double, count: Int)? {
        var sx = 0.0, sy = 0.0, n = 0
        for y in 0..<height {
            for x in 0..<width {
                let p = pixel(x, y)
                if predicate(p.r, p.g, p.b, p.a) {
                    sx += Double(x)
                    sy += Double(y)
                    n += 1
                }
            }
        }
        return n == 0 ? nil : (sx / Double(n), sy / Double(n), n)
    }

    /// Pixels visibly different from `color` (straight RGB, 0...255).
    func countDiffering(from color: (Int, Int, Int), tolerance: Int = 12) -> Int {
        count { r, g, b, _ in abs(r - color.0) > tolerance || abs(g - color.1) > tolerance || abs(b - color.2) > tolerance }
    }
}

private let hasGPU = MTLCreateSystemDefaultDevice() != nil

@MainActor
@Suite("Swiftal Metal Canvas Stage, Layers & Inspector", .serialized)
struct SwiftalCanvasMetalTests {
    private func makeEditor() -> CanvasEditorStore {
        CanvasEditorStore(document: CanvasDocument.makeStarter(from: nil))
    }

    private func solidImage(_ rgb: (CGFloat, CGFloat, CGFloat), size: Int = 64) -> CGImage {
        let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))
        return ctx.makeImage()!
    }

    private func waitUntil(timeout: Duration = .seconds(10), _ condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }

    // MARK: Tile rasterizer

    @Test func tileRasterizerRendersStarterPageIntoRetinaImage() throws {
        let editor = makeEditor()
        let page = editor.activePage
        #expect(!page.rootNodeIds.isEmpty)

        let request = CanvasTileRasterizer.Request(page: page, theme: nil, grayscale: false, zoom: 1, backingScale: 2,
                                                   visibleWorldRect: nil)
        let tile = try #require(CanvasTileRasterizer.rasterize(request))
        #expect(tile.plan.pixelsPerUnit == 2)
        #expect(!tile.plan.isPartial)
        #expect(tile.image.width == Int((tile.plan.worldRect.width * 2).rounded(.up)))
        #expect(tile.image.height == Int((tile.plan.worldRect.height * 2).rounded(.up)))

        let pixels = PixelBuffer(tile.image)
        let opaque = pixels.count { _, _, _, a in a > 200 }
        #expect(opaque > (pixels.width * pixels.height) / 20, "starter frames must cover a visible share of the tile")

        // Grayscale silhouette: every visible pixel is neutral.
        var grayRequest = request
        grayRequest.grayscale = true
        let gray = PixelBuffer(try #require(CanvasTileRasterizer.rasterize(grayRequest)).image)
        let chromatic = gray.count { r, g, b, a in a > 0 && (abs(r - g) > 2 || abs(g - b) > 2) }
        #expect(chromatic == 0)
    }

    @Test func tileRasterizerFallsBackToVisibleTileAtDeepZoom() throws {
        let editor = makeEditor()
        let page = editor.activePage
        let bounds = try #require(CanvasTileRasterizer.contentBounds(of: page))
        let visible = CanvasRect(x: bounds.midX - 30, y: bounds.midY - 20, width: 60, height: 40)
        let request = CanvasTileRasterizer.Request(page: page, theme: nil, grayscale: false, zoom: 16, backingScale: 2,
                                                   visibleWorldRect: visible)
        let plan = try #require(CanvasTileRasterizer.plan(for: request))
        #expect(plan.isPartial)
        #expect(Double(plan.pixelWidth) <= CanvasTileRasterizer.maxPixelDimension)
        #expect(Double(plan.pixelHeight) <= CanvasTileRasterizer.maxPixelDimension)
        #expect(plan.worldRect.minX <= visible.minX && plan.worldRect.maxX >= visible.maxX)
        #expect(plan.worldRect.minY <= visible.minY && plan.worldRect.maxY >= visible.maxY)
        #expect(CanvasTileRasterizer.plan(for: CanvasTileRasterizer.Request(
            page: CanvasPage(name: "Empty"), theme: nil, grayscale: false, zoom: 1, backingScale: 2, visibleWorldRect: nil
        )) == nil)
    }

    // MARK: Snapshot rendering

    @Test(.enabled(if: hasGPU, "Requires Metal GPU"))
    func stageSnapshotRendersDocumentTileSelectionOverlayAndChrome() throws {
        let editor = makeEditor()
        let viewport = CGSize(width: 900, height: 700)
        editor.zoomToFit(viewportSize: viewport)
        let rootId = try #require(editor.activePage.rootNodeIds.first)

        let tile = try #require(CanvasTileRasterizer.rasterize(CanvasTileRasterizer.Request(
            page: editor.activePage, theme: nil, grayscale: false, zoom: editor.zoom, backingScale: 2, visibleWorldRect: nil)))
        let textureName = "test.canvas.tile.\(UUID().uuidString)"
        var textures = SwiftalSymbolTextures.images(for: SwiftalCanvasStageView.chromeSymbols)
        textures[TextureKey(textureName)] = tile.image

        func render(selected: Bool, withTile: Bool) throws -> (PixelBuffer, RenderScene, CanvasStageModel) {
            editor.selectedNodeIds = selected ? [rootId] : []
            let model = CanvasStageModel.make(
                editor: editor, theme: nil, grayscale: false,
                viewportSize: CanvasSize(width: Double(viewport.width), height: Double(viewport.height)),
                zoom: editor.zoom, pan: editor.pan,
                tile: withTile ? CanvasStageTile(textureName: textureName, worldRect: tile.plan.worldRect) : nil)
            let (image, scene, _) = try SwiftalSnapshot.render(
                root: SwiftalCanvasStageView(model: model, actions: .inert),
                viewport: Size2D(width: Float(viewport.width), height: Float(viewport.height)),
                scale: 1, clearColor: SwiftalStudioPalette.stageChrome, textures: textures)
            #expect(image.width == Int(viewport.width))
            return (PixelBuffer(image), scene, model)
        }

        let (plain, _, emptyModel) = try render(selected: false, withTile: false)
        let (withDocument, _, _) = try render(selected: false, withTile: true)
        let (selected, scene, model) = try render(selected: true, withTile: true)

        #expect(scene.transformRegions.contains { $0.id == SwiftalCanvasStageView.viewportGroupID })
        #expect(model.selection.count == 1)
        #expect(model.handleRect != nil)
        #expect(emptyModel.selection.isEmpty)

        let bg = model.background
        let background = (Int(bg.r * 255), Int(bg.g * 255), Int(bg.b * 255))
        #expect(plain.countDiffering(from: background) > 500, "rulers, toolbar and zoom pill must render")
        #expect(withDocument.countDiffering(from: background) > plain.countDiffering(from: background) + 2_000,
                "the registered document texture must draw")

        func isSelectionBlue(_ r: Int, _ g: Int, _ b: Int, _: Int) -> Bool {
            abs(r - 36) < 30 && abs(g - 87) < 30 && abs(b - 214) < 30
        }
        #expect(selected.count(where: isSelectionBlue) > withDocument.count(where: isSelectionBlue) + 300,
                "selection outline, 8 handles and the size badge must render in selection blue")
    }

    @Test(.enabled(if: hasGPU, "Requires Metal GPU"))
    func layersSidebarAndInspectorSnapshotsRenderContent() throws {
        let editor = makeEditor()
        let symbols = LayersSidebarModel.make(editor: editor).symbolNames.union(["square.and.arrow.up"])
        let textures = SwiftalSymbolTextures.images(for: symbols)
        let panel = (Int(SwiftalStudioPalette.panel.r * 255), Int(SwiftalStudioPalette.panel.g * 255),
                     Int(SwiftalStudioPalette.panel.b * 255))

        let layersModel = LayersSidebarModel.make(editor: editor)
        #expect(!layersModel.layers.isEmpty)
        #expect(layersModel.pages.count == editor.document.pages.count)
        let (layersImage, layersScene, _) = try SwiftalSnapshot.render(
            root: SwiftalLayersSidebarView(model: layersModel, send: { _ in }),
            viewport: Size2D(width: 260, height: 600), scale: 1, clearColor: SwiftalStudioPalette.panel, textures: textures)
        #expect(layersScene.scrollRegions.contains { $0.id == SwiftalLayersSidebarView.scrollID })
        #expect(layersScene.textRuns.contains { $0.text == "Pages" })
        #expect(PixelBuffer(layersImage).countDiffering(from: panel) > 400)

        let pageModel = CanvasInspectorModel.make(editor: editor, theme: nil)
        #expect(pageModel.node == nil)
        let (pageImage, pageScene, _) = try SwiftalSnapshot.render(
            root: SwiftalCanvasInspectorDesignView(model: pageModel, send: { _ in }),
            viewport: Size2D(width: 320, height: 640), scale: 1, clearColor: SwiftalStudioPalette.panel, textures: textures)
        #expect(pageScene.scrollRegions.contains { $0.id == SwiftalCanvasInspectorDesignView.scrollID })
        #expect(pageScene.textInputRegions.contains { $0.id == CanvasInspectorField.pageBackground })
        #expect(pageScene.textRuns.contains { $0.text == "그리드 점 표시" })
        #expect(PixelBuffer(pageImage).countDiffering(from: panel) > 400)

        editor.selectedNodeIds = [try #require(editor.activePage.rootNodeIds.first)]
        let nodeModel = CanvasInspectorModel.make(editor: editor, theme: nil)
        #expect(nodeModel.node != nil)
        let (nodeImage, nodeScene, _) = try SwiftalSnapshot.render(
            root: SwiftalCanvasInspectorDesignView(model: nodeModel, send: { _ in }),
            viewport: Size2D(width: 320, height: 900), scale: 1, clearColor: SwiftalStudioPalette.panel, textures: textures)
        for id in [CanvasInspectorField.name, CanvasInspectorField.x, CanvasInspectorField.y, CanvasInspectorField.width,
                   CanvasInspectorField.height, CanvasInspectorField.rotation] {
            #expect(nodeScene.textInputRegions.contains { $0.id == id }, "missing inspector field \(id)")
        }
        #expect(PixelBuffer(nodeImage).countDiffering(from: panel) > 800)
    }

    @Test(.enabled(if: hasGPU, "Requires Metal GPU"))
    func viewportTransformGroupPanAndZoomShiftRenderedPixels() throws {
        let textureName = "test.canvas.solid.\(UUID().uuidString)"
        var model = CanvasStageModel.empty
        model.showGrid = false
        model.showRulers = false
        model.zoom = 1
        model.panX = 100
        model.panY = 100
        model.background = CanvasRGBA(r: 1, g: 1, b: 1, a: 1)
        model.tile = CanvasStageTile(textureName: textureName, worldRect: CanvasRect(x: 0, y: 0, width: 100, height: 100))
        let textures: [TextureKey: CGImage] = [TextureKey(textureName): solidImage((1, 0, 0))]
        let viewport = Size2D(width: 640, height: 480)
        let root = SwiftalCanvasStageView(model: model, actions: .inert)
        let isRed: (Int, Int, Int, Int) -> Bool = { r, g, b, _ in r > 200 && g < 60 && b < 60 }

        func render(_ transform: GroupTransform?) throws -> (x: Double, y: Double, count: Int) {
            let transforms = transform.map { [SwiftalCanvasStageView.viewportGroupID: $0] } ?? [:]
            let (image, _, _) = try SwiftalSnapshot.render(root: root, viewport: viewport, scale: 1,
                                                           clearColor: .white, textures: textures, transforms: transforms)
            return try #require(PixelBuffer(image).centroid(where: isRed))
        }

        let base = try render(nil)
        #expect(abs(base.x - 150) < 3 && abs(base.y - 150) < 3, "declared viewport places the tile at pan + world")

        let panned = try render(GroupTransform(offset: Point2D(x: 220, y: 140), scale: 1))
        #expect(abs((panned.x - base.x) - 120) < 3)
        #expect(abs((panned.y - base.y) - 40) < 3)
        #expect(abs(panned.count - base.count) < base.count / 20)

        let zoomed = try render(GroupTransform(offset: Point2D(x: 100, y: 100), scale: 2))
        #expect(abs(zoomed.x - 200) < 4 && abs(zoomed.y - 200) < 4)
        let ratio = Double(zoomed.count) / Double(base.count)
        #expect(ratio > 3.5 && ratio < 4.5, "2x GPU zoom must quadruple the tile's pixel area (ratio \(ratio))")
    }

    // MARK: View controllers

    @Test(.enabled(if: hasGPU, "Requires Metal GPU"))
    func stageControllerRasterizesTileAndHandlesShortcuts() async throws {
        let store = StudioAppStore()
        let bridge = StudioViewStateBridge(store: store)
        let controller = SwiftalCanvasStageViewController(store: store, bridge: bridge)
        _ = controller.view
        #expect(controller.hostView != nil)
        controller.update(chrome: bridge.canvasChrome, theme: nil, grayscale: false)
        #expect(controller.lastChrome == bridge.canvasChrome)

        let rasterized = await waitUntil { controller.model.tile != nil }
        #expect(rasterized, "the active page must be rasterised into the texture registry")
        if let tile = controller.model.tile {
            #expect(controller.hostView?.textures.texture(for: TextureKey(tile.textureName)) != nil)
        }

        let editor = bridge.canvasEditor
        let key = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            characters: "r", charactersIgnoringModifiers: "r", isARepeat: false, keyCode: 15))
        #expect(controller.handleKeyDown(key))
        #expect(editor.activeTool == .rectangle)
        let escape = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        editor.selectedNodeIds = Set(editor.activePage.rootNodeIds.prefix(1))
        #expect(controller.handleKeyDown(escape))
        #expect(editor.selectedNodeIds.isEmpty)
        #expect(editor.activeTool == .select)

        editor.selectedNodeIds = Set(editor.activePage.rootNodeIds.prefix(1))
        let titles = controller.makeContextMenu().items.map(\.title)
        for title in ["Group (⌘G)", "Ungroup (⇧⌘G)", "Create Component (⌥⌘K)", "Duplicate (⌘D)", "Bring Forward",
                      "Send Backward", "Delete"] {
            #expect(titles.contains(title), "missing context menu item \(title)")
        }

        let synced = await waitUntil { controller.model.selection.count == 1 }
        #expect(synced, "selection changes must reach the stage model through observation")
    }

    @Test(.enabled(if: hasGPU, "Requires Metal GPU"))
    func layersAndInspectorControllersDriveTheEditor() async throws {
        let store = StudioAppStore()
        store.loadSamplePreview()
        let bridge = StudioViewStateBridge(store: store)
        let editor = bridge.canvasEditor

        let layers = SwiftalLayersSidebarViewController(store: store, bridge: bridge)
        _ = layers.view
        layers.update(bridge.canvasChrome)
        #expect(layers.model.layers.count == bridge.canvasChrome.layers.count)
        let pageCount = editor.document.pages.count
        layers.perform(.addPage)
        #expect(editor.document.pages.count == pageCount + 1)
        let synced = await waitUntil { layers.model.pages.count == pageCount + 1 }
        #expect(synced)
        if let firstPage = editor.document.pages.first {
            layers.perform(.selectPage(firstPage.id))
            #expect(editor.document.activePageId == firstPage.id)
        }
        let nodeId = try #require(editor.activePage.rootNodeIds.first)
        layers.perform(.selectLayer(nodeId))
        #expect(editor.selectedNodeIds == [nodeId])
        let wasVisible = try #require(editor.activePage.nodes[nodeId]).visible
        layers.perform(.toggleVisibility(nodeId))
        #expect(editor.activePage.nodes[nodeId]?.visible == !wasVisible)
        layers.perform(.toggleVisibility(nodeId))

        let tokens = NSViewController()
        tokens.view = NSView()
        let inspector = SwiftalCanvasInspectorViewController(store: store, bridge: bridge, tokensContentProvider: { tokens })
        _ = inspector.view
        inspector.update(bridge.canvasChrome)
        #expect(inspector.designHostView != nil)
        #expect(inspector.model.node?.id == nodeId)

        inspector.perform(.fieldCommitted(CanvasInspectorField.x, "123"))
        #expect(editor.activePage.nodes[nodeId]?.frame.x == 123)
        inspector.perform(.fieldCommitted(CanvasInspectorField.name, "Renamed Frame"))
        #expect(editor.activePage.nodes[nodeId]?.name == "Renamed Frame")
        inspector.perform(.setOpacity(0.5))
        #expect(editor.activePage.nodes[nodeId]?.opacity == 0.5)

        inspector.setMode(.tokens)
        #expect(inspector.mode == .tokens)
        #expect(inspector.tokensController === tokens)
        #expect(tokens.view.superview != nil)
        inspector.setMode(.design)
        #expect(tokens.view.superview == nil)

        editor.selectedNodeIds = []
        inspector.perform(.setShowGrid(false))
        #expect(editor.showGrid == false)
        inspector.perform(.fieldCommitted(CanvasInspectorField.pageBackground, "#112233"))
        #expect(editor.activePage.backgroundColor.hexString.uppercased() == "#112233")
        let cleared = await waitUntil { inspector.model.node == nil && inspector.model.showGrid == false }
        #expect(cleared)
    }
}
#endif
