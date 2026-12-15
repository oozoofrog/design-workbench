#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers

struct FigmaCanvasView: View {
    @Bindable var editor: CanvasEditorStore
    var theme: ResolvedStudioTheme?

    @State private var viewportSize: CGSize = CGSize(width: 900, height: 700)
    @State private var dragStartPan: CGSize?
    @State private var dragInitialFrames: [UUID: CanvasRect] = [:]
    @State private var dragStartWorld: CanvasPoint?
    @State private var activeDragMode: DragMode = .none

    private enum DragMode {
        case none
        case pan
        case moveNodes
        case marquee
        case createShape(CanvasTool)
        case penPlace
        case pencilDraw
    }

    private var effectivePageBackground: Color {
        if let theme, let rgba = CanvasRGBA(hex: theme.scheme.canvas) {
            // Shift canvas backdrop slightly darker/muted relative to frame surfaces so artboards stand out
            let shift: Double = (rgba.r * 0.299 + rgba.g * 0.587 + rgba.b * 0.114) > 0.5 ? -0.05 : 0.04
            return CanvasRGBA(
                r: max(0, min(1, rgba.r + shift)),
                g: max(0, min(1, rgba.g + shift)),
                b: max(0, min(1, rgba.b + shift)),
                a: 1.0
            ).swiftUIColor
        }
        return editor.activePage.backgroundColor.swiftUIColor
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack(alignment: .topLeading) {
                effectivePageBackground
                    .ignoresSafeArea()

                // 1. High-DPI CoreGraphics Vector Canvas
                Canvas { context, canvasSize in
                    // Touch theme + revision so dial changes always invalidate the draw.
                    _ = (theme, editor.document.revision)
                    let topLeftWorld = editor.screenToWorld(.zero)
                    let bottomRightWorld = editor.screenToWorld(CGPoint(x: canvasSize.width, y: canvasSize.height))
                    let visibleWorld = CanvasRect(
                        x: topLeftWorld.x,
                        y: topLeftWorld.y,
                        width: bottomRightWorld.x - topLeftWorld.x,
                        height: bottomRightWorld.y - topLeftWorld.y
                    )
                    let page = editor.activePage
                    context.withCGContext { cg in
                        cg.saveGState()
                        cg.translateBy(x: editor.pan.width, y: editor.pan.height)
                        cg.scaleBy(x: CGFloat(editor.zoom), y: CGFloat(editor.zoom))
                        CanvasRenderer.renderPage(
                            page,
                            in: cg,
                            visibleWorldRect: visibleWorld,
                            zoom: editor.zoom,
                            drawGrid: editor.showGrid,
                            drawArtboardTitles: true,
                            theme: theme,
                            flippedShadowScaleY: 1.0
                        )
                        cg.restoreGState()
                    }
                }
                .contentShape(Rectangle())
                .gesture(canvasDragGesture(viewportSize: size))
                .onTapGesture(count: 2) { location in
                    handleDoubleTap(at: location)
                }
                .onTapGesture(count: 1) { location in
                    handleSingleTap(at: location)
                }
                #if os(macOS)
                .onContinuousHover { phase in
                    switch phase {
                    case let .active(loc):
                        let world = editor.screenToWorld(loc)
                        if editor.activeTool == .pen {
                            editor.activePenHoverWorld = world
                        } else if editor.activeTool == .select {
                            editor.hoveredNodeId = CanvasHitTester.topNode(at: world, in: editor.activePage, preferDirectChild: false, theme: theme)
                        } else {
                            editor.hoveredNodeId = nil
                        }
                    case .ended:
                        editor.hoveredNodeId = nil
                        editor.activePenHoverWorld = nil
                    }
                }
                #endif
                .contextMenu {
                    canvasContextMenu
                }

                // 2. Interactive Overlays (Selection Boxes, Handles, Guides, Vector Vertices, Text Edit)
                CanvasInteractionOverlay(editor: editor, viewportSize: size, theme: theme)

                // 3. Optional Rulers
                if editor.showRulers {
                    CanvasRulersOverlay(editor: editor, viewportSize: size)
                        .allowsHitTesting(false)
                }

                // 4. Platform Gesture & Shortcut Capture
                #if os(macOS)
                MacCanvasEventCaptureView(editor: editor, viewportSize: size)
                    .frame(width: size.width, height: size.height)
                #elseif os(iOS)
                Color.clear
                    .frame(width: size.width, height: size.height)
                    .allowsHitTesting(false)
                    .modifier(IOSCanvasPinchZoomModifier(editor: editor, viewportSize: size))
                #endif

                // 5. Floating Top Toolbar
                VStack(spacing: 0) {
                    CanvasToolbarView(editor: editor, viewportSize: size, theme: theme)
                        .padding(.top, editor.showRulers ? 28 : 12)
                        .padding(.horizontal, 16)
                    Spacer()
                }
                .frame(maxWidth: .infinity)

                // 6. Floating Bottom-Left Zoom & Snap Pill
                VStack {
                    Spacer()
                    HStack {
                        zoomControlBar(viewportSize: size)
                        Spacer()
                        if let label = editor.lastSavedLabel {
                            Text(label)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(.regularMaterial, in: Capsule())
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 12)
                }
            }
            .onAppear {
                viewportSize = size
                editor.currentTheme = theme
            }
            .onChange(of: size) { _, newSize in
                viewportSize = newSize
            }
            .onChange(of: theme) { _, newTheme in
                editor.currentTheme = newTheme
                editor.recomputeLayout(theme: newTheme)
            }
        }
        .fileImporter(
            isPresented: $editor.showImagePicker,
            allowedContentTypes: [.image, .png, .jpeg]
        ) { result in
            if case let .success(url) = result {
                let secured = url.startAccessingSecurityScopedResource()
                defer { if secured { url.stopAccessingSecurityScopedResource() } }
                if let data = try? Data(contentsOf: url) {
                    let placement = editor.pendingImagePlacement
                        ?? editor.screenToWorld(CGPoint(x: viewportSize.width / 2, y: viewportSize.height / 2))
                    editor.createImageNode(imageData: data, at: placement, theme: theme)
                }
            }
            editor.pendingImagePlacement = nil
            editor.activeTool = .select
        }
    }

    // MARK: - Drag & Tap Gestures

    private func canvasDragGesture(viewportSize: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                let startWorld = dragStartWorld ?? editor.screenToWorld(value.startLocation)
                let currentWorld = editor.screenToWorld(value.location)

                if case .none = activeDragMode {
                    dragStartWorld = startWorld
                    if editor.spacebarPanActive || editor.activeTool == .hand {
                        activeDragMode = .pan
                        dragStartPan = editor.pan
                    } else if editor.activeTool == .pencil {
                        activeDragMode = .pencilDraw
                        editor.activePencilPoints = [startWorld]
                    } else if editor.activeTool == .pen {
                        activeDragMode = .penPlace
                        editor.addPenAnchor(at: startWorld)
                    } else if editor.activeTool != .select && editor.activeTool != .image {
                        activeDragMode = .createShape(editor.activeTool)
                        editor.creationPreviewRect = rectBetween(startWorld, currentWorld)
                    } else if let hitId = CanvasHitTester.topNode(at: startWorld, in: editor.activePage, preferDirectChild: false, theme: theme) {
                        if !editor.selectedNodeIds.contains(hitId) {
                            editor.selectedNodeIds = [hitId]
                        }
                        let topIds = CanvasSceneOps.topLevelSelected(editor.selectedNodeIds, in: editor.activePage)
                        var initFrames: [UUID: CanvasRect] = [:]
                        for id in topIds {
                            if let n = editor.activePage.nodes[id] { initFrames[id] = n.frame }
                        }
                        dragInitialFrames = initFrames
                        activeDragMode = .moveNodes
                    } else {
                        activeDragMode = .marquee
                        editor.marqueeWorldRect = rectBetween(startWorld, currentWorld)
                    }
                }

                switch activeDragMode {
                case .none:
                    break
                case .pan:
                    let base = dragStartPan ?? editor.pan
                    editor.pan = CGSize(width: base.width + value.translation.width, height: base.height + value.translation.height)
                case .moveNodes:
                    let s = max(0.1, editor.zoom)
                    let delta = CanvasPoint(x: Double(value.translation.width) / s, y: Double(value.translation.height) / s)
                    editor.moveSelection(fromInitialFrames: dragInitialFrames, worldDelta: delta, coalesceKey: "canvas-drag-move")
                case .marquee:
                    let box = rectBetween(startWorld, currentWorld)
                    editor.marqueeWorldRect = box
                    editor.selectedNodeIds = CanvasHitTester.nodes(intersecting: box, in: editor.activePage)
                case .createShape:
                    editor.creationPreviewRect = rectBetween(startWorld, currentWorld)
                case .penPlace:
                    let offset = currentWorld - startWorld
                    editor.updateLastPenHandle(handleOutOffset: offset)
                case .pencilDraw:
                    if let last = editor.activePencilPoints.last, last.distance(to: currentWorld) >= 2.0 / max(0.2, editor.zoom) {
                        editor.activePencilPoints.append(currentWorld)
                    }
                }
            }
            .onEnded { value in
                let startWorld = dragStartWorld ?? editor.screenToWorld(value.startLocation)
                let endWorld = editor.screenToWorld(value.location)

                switch activeDragMode {
                case .moveNodes:
                    editor.commitContinuousGesture()
                case let .createShape(tool):
                    let rect = rectBetween(startWorld, endWorld)
                    editor.creationPreviewRect = nil
                    editor.createNode(tool: tool, rect: rect, theme: theme)
                case .marquee:
                    editor.marqueeWorldRect = nil
                case .pencilDraw:
                    let pts = editor.activePencilPoints
                    editor.commitPencilStroke(rawWorldPoints: pts)
                case .pan, .penPlace, .none:
                    break
                }

                activeDragMode = .none
                dragStartPan = nil
                dragStartWorld = nil
                dragInitialFrames = [:]
            }
    }

    private func handleSingleTap(at location: CGPoint) {
        let world = editor.screenToWorld(location)
        editor.editingTextNodeId = nil

        if editor.activeTool == .pen {
            editor.addPenAnchor(at: world)
            return
        }
        if editor.activeTool == .image {
            editor.pendingImagePlacement = world
            editor.showImagePicker = true
            return
        }
        if editor.activeTool != .select && editor.activeTool != .hand {
            editor.createNode(tool: editor.activeTool, rect: CanvasRect(x: world.x, y: world.y, width: 0, height: 0), theme: theme)
            return
        }

        if let hit = CanvasHitTester.topNode(at: world, in: editor.activePage, preferDirectChild: false, theme: theme) {
            if editor.editingVectorNodeId != nil && editor.editingVectorNodeId != hit {
                editor.exitVectorEditMode()
            }
            editor.selectedNodeIds = [hit]
        } else {
            editor.exitVectorEditMode()
            editor.selectedNodeIds = []
        }
    }

    private func handleDoubleTap(at location: CGPoint) {
        let world = editor.screenToWorld(location)
        guard let hit = CanvasHitTester.topNode(at: world, in: editor.activePage, preferDirectChild: true, theme: theme),
              let node = editor.activePage.nodes[hit] else {
            return
        }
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

    private func rectBetween(_ a: CanvasPoint, _ b: CanvasPoint) -> CanvasRect {
        CanvasRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
    }

    // MARK: - Context Menu & Zoom Bar

    @ViewBuilder
    private var canvasContextMenu: some View {
        if let first = editor.primarySelectedNode {
            Button("앞으로 가져오기") { editor.reorderLayer(nodeId: first.id, delta: 1) }
            Button("뒤로 보내기") { editor.reorderLayer(nodeId: first.id, delta: -1) }
            Divider()
            Button("복제 (⌘D)") { editor.duplicateSelection() }
            Button("그룹 (⌘G)") { editor.groupSelection() }
            if case .group = first.kind {
                Button("그룹 해제 (⇧⌘G)") { editor.ungroupSelection() }
            }
            Button("Auto Layout (⇧A)") { editor.wrapSelectionInAutoLayout() }
            Divider()
            Button("벡터로 Flatten (⌘E)") { editor.flattenSelection() }
            Button("컴포넌트 만들기 (⌥⌘K)") { editor.createComponentFromSelection() }
            if case .componentInstance = first.kind {
                Button("인스턴스 분리 (Detach)") { editor.detachSelectedInstance() }
                Button("오버라이드 초기화") { editor.resetSelectedInstanceOverrides() }
            }
            Divider()
            Button("삭제", role: .destructive) { editor.deleteSelection() }
        } else {
            Button("붙여넣기 (⌘V)") { editor.pasteClipboard() }
            Button("전체 화면 맞추기 (⌘1)") { editor.zoomToFit(viewportSize: viewportSize) }
            Button("100% 보기 (⌘0)") { editor.zoomTo100() }
        }
    }

    private func zoomControlBar(viewportSize: CGSize) -> some View {
        HStack(spacing: 4) {
            Button {
                editor.zoomBy(factor: 0.8, around: CGPoint(x: viewportSize.width / 2, y: viewportSize.height / 2))
            } label: {
                Image(systemName: "minus")
                    .font(.caption)
            }
            .buttonStyle(.plain)

            Menu {
                Button("100% (⌘0)") { editor.zoomTo100() }
                Button("화면에 맞추기 (⌘1)") { editor.zoomToFit(viewportSize: viewportSize) }
                Divider()
                Toggle("그리드 점 표시", isOn: $editor.showGrid)
                Toggle("눈금자 표시", isOn: $editor.showRulers)
                Toggle("스마트 스냅", isOn: $editor.snapEnabled)
            } label: {
                Text("\(Int((editor.zoom * 100).rounded()))%")
                    .font(.caption.monospacedDigit().weight(.medium))
                    .frame(minWidth: 44)
            }
            .menuStyle(.borderlessButton)

            Button {
                editor.zoomBy(factor: 1.25, around: CGPoint(x: viewportSize.width / 2, y: viewportSize.height / 2))
            } label: {
                Image(systemName: "plus")
                    .font(.caption)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.quaternary, lineWidth: 1))
        .shadow(color: .black.opacity(0.08), radius: 6, y: 2)
    }
}

private struct CanvasRulersOverlay: View {
    var editor: CanvasEditorStore
    var viewportSize: CGSize

    var body: some View {
        Canvas { context, size in
            let stepWorld: Double = editor.zoom >= 1.5 ? 25 : (editor.zoom >= 0.6 ? 50 : 100)
            let thickness: CGFloat = 18

            // Top ruler bar
            context.fill(Path(CGRect(x: 0, y: 0, width: size.width, height: thickness)), with: .color(Color.black.opacity(0.05)))
            // Left ruler bar
            context.fill(Path(CGRect(x: 0, y: thickness, width: thickness, height: size.height - thickness)), with: .color(Color.black.opacity(0.05)))

            let startWorldX = floor(editor.screenToWorld(CGPoint(x: thickness, y: 0)).x / stepWorld) * stepWorld
            let endWorldX = ceil(editor.screenToWorld(CGPoint(x: size.width, y: 0)).x / stepWorld) * stepWorld
            var wx = startWorldX
            var guardCount = 0
            while wx <= endWorldX && guardCount < 160 {
                let sx = editor.worldToScreen(CanvasPoint(x: wx, y: 0)).x
                if sx >= thickness {
                    var tick = Path()
                    tick.move(to: CGPoint(x: sx, y: thickness - 5))
                    tick.addLine(to: CGPoint(x: sx, y: thickness))
                    context.stroke(tick, with: .color(.secondary.opacity(0.5)), lineWidth: 0.75)
                    context.draw(
                        Text("\(Int(wx))").font(.system(size: 8, design: .monospaced)).foregroundStyle(.secondary),
                        at: CGPoint(x: sx + 2, y: 6),
                        anchor: .leading
                    )
                }
                wx += stepWorld
                guardCount += 1
            }

            let startWorldY = floor(editor.screenToWorld(CGPoint(x: 0, y: thickness)).y / stepWorld) * stepWorld
            let endWorldY = ceil(editor.screenToWorld(CGPoint(x: 0, y: size.height)).y / stepWorld) * stepWorld
            var wy = startWorldY
            guardCount = 0
            while wy <= endWorldY && guardCount < 160 {
                let sy = editor.worldToScreen(CanvasPoint(x: 0, y: wy)).y
                if sy >= thickness {
                    var tick = Path()
                    tick.move(to: CGPoint(x: thickness - 5, y: sy))
                    tick.addLine(to: CGPoint(x: thickness, y: sy))
                    context.stroke(tick, with: .color(.secondary.opacity(0.5)), lineWidth: 0.75)
                }
                wy += stepWorld
                guardCount += 1
            }
        }
        .frame(width: viewportSize.width, height: viewportSize.height)
    }
}
#endif
