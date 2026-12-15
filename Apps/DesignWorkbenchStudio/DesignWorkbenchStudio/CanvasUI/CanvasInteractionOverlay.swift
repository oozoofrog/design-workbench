#if os(iOS)
import SwiftUI

struct CanvasInteractionOverlay: View {
    @Bindable var editor: CanvasEditorStore
    var viewportSize: CGSize
    var theme: ResolvedStudioTheme?

    @State private var activeResizeInitialFrame: CanvasRect?
    @State private var activeVectorPointInitial: CanvasPoint?
    @State private var activeHandleInitial: CanvasPoint?
    @State private var inlineTextDraft: String = ""
    @FocusState private var inlineTextFocused: Bool

    private let figmaBlue = Color(red: 0.141, green: 0.341, blue: 0.839)
    private let componentPurple = Color(red: 0.59, green: 0.28, blue: 1.0)

    var body: some View {
        ZStack(alignment: .topLeading) {
            staticOverlaysCanvas
                .allowsHitTesting(false)

            // Interactive resize handles for single selected node (hidden in vector edit mode)
            if editor.editingVectorNodeId == nil,
               editor.editingTextNodeId == nil,
               editor.selectedNodeIds.count == 1,
               let selId = editor.selectedNodeIds.first,
               let node = editor.activePage.nodes[selId] {
                let worldBox = CanvasSceneOps.worldRect(of: selId, in: editor.activePage)
                let accent = node.kind.isComponent ? componentPurple : figmaBlue

                ForEach(CanvasHitTester.resizeHandlesWorldPoints(for: worldBox), id: \.0.rawValue) { handleKind, pt in
                    let screenPt = editor.worldToScreen(pt)
                    Circle()
                        .fill(Color.white)
                        .overlay(Circle().stroke(accent, lineWidth: 1.5))
                        .frame(width: 10, height: 10)
                        .shadow(color: .black.opacity(0.18), radius: 1, y: 1)
                        .position(screenPt)
                        .gesture(
                            DragGesture(minimumDistance: 1)
                                .onChanged { value in
                                    if activeResizeInitialFrame == nil {
                                        activeResizeInitialFrame = node.frame
                                    }
                                    let s = max(0.1, editor.zoom)
                                    let wDelta = CanvasPoint(x: Double(value.translation.width) / s, y: Double(value.translation.height) / s)
                                    editor.resizeSelection(
                                        nodeId: selId,
                                        handle: handleKind,
                                        initialFrame: activeResizeInitialFrame ?? node.frame,
                                        worldDelta: wDelta,
                                        preserveAspect: false,
                                        coalesceKey: "resize-\(selId.uuidString)-\(handleKind.rawValue)"
                                    )
                                }
                                .onEnded { _ in
                                    activeResizeInitialFrame = nil
                                    editor.commitContinuousGesture()
                                }
                        )
                }
            }

            // Vector anchor & Bezier handle controls when editing a vector node
            if let vId = editor.editingVectorNodeId,
               let node = editor.activePage.nodes[vId],
               case let .vector(vec) = node.kind {
                vectorEditHandles(node: node, vec: vec)
            }

            // Inline floating text editor overlay
            if let textId = editor.editingTextNodeId,
               let node = editor.activePage.nodes[textId],
               case let .text(textData) = node.kind {
                let wr = CanvasSceneOps.worldRect(of: textId, in: editor.activePage)
                let screenRect = editor.worldRectToScreen(wr)
                TextField("텍스트 입력", text: $inlineTextDraft, axis: .vertical)
                    .font(.system(size: max(12, CGFloat(textData.fontSize * editor.zoom))))
                    .textFieldStyle(.plain)
                    .padding(4)
                    .frame(width: max(140, screenRect.width), alignment: .leading)
                    .background(Color.white.opacity(0.94))
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(figmaBlue, lineWidth: 1.5))
                    .position(x: screenRect.minX + max(70, screenRect.width / 2), y: screenRect.midY)
                    .focused($inlineTextFocused)
                    .onAppear {
                        inlineTextDraft = textData.content
                        inlineTextFocused = true
                    }
                    .onChange(of: inlineTextDraft) { _, newValue in
                        editor.updateTextContent(nodeId: textId, text: newValue)
                    }
                    .onSubmit {
                        editor.editingTextNodeId = nil
                    }
            }
        }
    }

    private var staticOverlaysCanvas: some View {
        Canvas { context, size in
            let page = editor.activePage

            // Hover outline
            if let hoverId = editor.hoveredNodeId,
               !editor.selectedNodeIds.contains(hoverId),
               let hoverNode = page.nodes[hoverId] {
                let wr = CanvasSceneOps.worldRect(of: hoverId, in: page)
                let sr = editor.worldRectToScreen(wr)
                let color = hoverNode.kind.isComponent ? componentPurple : figmaBlue
                context.stroke(Path(sr), with: .color(color.opacity(0.55)), lineWidth: 1)
            }

            // Selection bounding boxes & dimension badge
            if editor.editingVectorNodeId == nil, !editor.selectedNodeIds.isEmpty {
                for id in editor.selectedNodeIds where page.nodes[id] != nil {
                    let isComp = page.nodes[id]?.kind.isComponent ?? false
                    let sr = editor.worldRectToScreen(CanvasSceneOps.worldRect(of: id, in: page))
                    context.stroke(Path(sr), with: .color(isComp ? componentPurple : figmaBlue), lineWidth: 1.5)
                }

                if let groupBox = CanvasSceneOps.selectionBoundingRect(for: editor.selectedNodeIds, in: page) {
                    let sr = editor.worldRectToScreen(groupBox)
                    if editor.selectedNodeIds.count > 1 {
                        context.stroke(Path(sr), with: .color(figmaBlue.opacity(0.8)), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    }
                    let dimText = Text("\(Int(groupBox.width.rounded())) × \(Int(groupBox.height.rounded()))")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white)
                    let badgeRect = CGRect(x: sr.midX - 38, y: sr.maxY + 6, width: 76, height: 18)
                    context.fill(RoundedRectangle(cornerRadius: 4).path(in: badgeRect), with: .color(figmaBlue))
                    context.draw(dimText, at: CGPoint(x: badgeRect.midX, y: badgeRect.midY))
                }
            }

            // Marquee & creation preview
            if let mq = editor.marqueeWorldRect {
                let sr = editor.worldRectToScreen(mq)
                context.fill(Path(sr), with: .color(figmaBlue.opacity(0.10)))
                context.stroke(Path(sr), with: .color(figmaBlue), lineWidth: 1)
            }
            if let cr = editor.creationPreviewRect {
                let sr = editor.worldRectToScreen(cr)
                context.fill(Path(sr), with: .color(figmaBlue.opacity(0.08)))
                context.stroke(Path(sr), with: .color(figmaBlue), style: StrokeStyle(lineWidth: 1.2, dash: [5, 3]))
            }

            // Smart Snap Guides (magenta) & spacing measurements (red)
            for guide in editor.activeSnapGuides {
                let p1 = editor.worldToScreen(guide.isHorizontal
                    ? CanvasPoint(x: guide.start, y: guide.position)
                    : CanvasPoint(x: guide.position, y: guide.start))
                let p2 = editor.worldToScreen(guide.isHorizontal
                    ? CanvasPoint(x: guide.end, y: guide.position)
                    : CanvasPoint(x: guide.position, y: guide.end))
                var p = Path()
                p.move(to: p1)
                p.addLine(to: p2)
                context.stroke(p, with: .color(Color(red: 0.92, green: 0.16, blue: 0.52)), lineWidth: 1)
            }

            for m in editor.activeMeasurements {
                let a = editor.worldToScreen(m.from)
                let b = editor.worldToScreen(m.to)
                var p = Path()
                p.move(to: a)
                p.addLine(to: b)
                context.stroke(p, with: .color(.red), lineWidth: 1)
                let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
                let pill = CGRect(x: mid.x - 16, y: mid.y - 9, width: 32, height: 18)
                context.fill(RoundedRectangle(cornerRadius: 4).path(in: pill), with: .color(.red))
                context.draw(
                    Text("\(m.value)").font(.system(size: 10, weight: .bold, design: .monospaced)).foregroundStyle(.white),
                    at: mid
                )
            }

            // Active Pen tool preview
            if !editor.activePenPoints.isEmpty {
                let pts = editor.activePenPoints
                var path = Path()
                path.move(to: editor.worldToScreen(pts[0].position))
                for i in 1..<pts.count {
                    path.addLine(to: editor.worldToScreen(pts[i].position))
                }
                if let hover = editor.activePenHoverWorld {
                    path.addLine(to: editor.worldToScreen(hover))
                }
                context.stroke(path, with: .color(figmaBlue), lineWidth: 1.5)
                for (idx, pt) in pts.enumerated() {
                    let sp = editor.worldToScreen(pt.position)
                    let r = CGRect(x: sp.x - 4, y: sp.y - 4, width: 8, height: 8)
                    context.fill(Circle().path(in: r), with: .color(idx == 0 ? .orange : .white))
                    context.stroke(Circle().path(in: r), with: .color(figmaBlue), lineWidth: 1.5)
                }
            }

            // Active Freehand Pencil preview
            if editor.activePencilPoints.count >= 2 {
                var p = Path()
                p.move(to: editor.worldToScreen(editor.activePencilPoints[0]))
                for pt in editor.activePencilPoints.dropFirst() {
                    p.addLine(to: editor.worldToScreen(pt))
                }
                context.stroke(p, with: .color(figmaBlue), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }

            _ = size
        }
    }

    @ViewBuilder
    private func vectorEditHandles(node: CanvasNode, vec: VectorPathData) -> some View {
        let originWorld = CanvasSceneOps.worldRect(of: node.id, in: editor.activePage).origin
        ForEach(vec.subpaths) { subpath in
            ForEach(subpath.points) { pt in
                let anchorWorld = originWorld + pt.position
                let anchorScreen = editor.worldToScreen(anchorWorld)
                let isSelected = editor.selectedVectorPointId == pt.id

                // Handle In/Out arms and knobs
                if let hIn = pt.handleIn {
                    let hInScreen = editor.worldToScreen(anchorWorld + hIn)
                    Path { p in p.move(to: anchorScreen); p.addLine(to: hInScreen) }
                        .stroke(figmaBlue.opacity(0.65), lineWidth: 1)
                    Circle()
                        .fill(Color.white)
                        .overlay(Circle().stroke(figmaBlue, lineWidth: 1.5))
                        .frame(width: 8, height: 8)
                        .position(hInScreen)
                        .gesture(
                            DragGesture(minimumDistance: 1)
                                .onChanged { value in
                                    if activeHandleInitial == nil { activeHandleInitial = hIn }
                                    let s = max(0.1, editor.zoom)
                                    let next = (activeHandleInitial ?? hIn) + CanvasPoint(x: Double(value.translation.width) / s, y: Double(value.translation.height) / s)
                                    editor.moveVectorHandle(nodeId: node.id, subpathId: subpath.id, pointId: pt.id, isOutHandle: false, newOffset: next, coalesceKey: "hin-\(pt.id.uuidString)")
                                }
                                .onEnded { _ in
                                    activeHandleInitial = nil
                                    editor.commitContinuousGesture()
                                }
                        )
                }

                if let hOut = pt.handleOut {
                    let hOutScreen = editor.worldToScreen(anchorWorld + hOut)
                    Path { p in p.move(to: anchorScreen); p.addLine(to: hOutScreen) }
                        .stroke(figmaBlue.opacity(0.65), lineWidth: 1)
                    Circle()
                        .fill(Color.white)
                        .overlay(Circle().stroke(figmaBlue, lineWidth: 1.5))
                        .frame(width: 8, height: 8)
                        .position(hOutScreen)
                        .gesture(
                            DragGesture(minimumDistance: 1)
                                .onChanged { value in
                                    if activeHandleInitial == nil { activeHandleInitial = hOut }
                                    let s = max(0.1, editor.zoom)
                                    let next = (activeHandleInitial ?? hOut) + CanvasPoint(x: Double(value.translation.width) / s, y: Double(value.translation.height) / s)
                                    editor.moveVectorHandle(nodeId: node.id, subpathId: subpath.id, pointId: pt.id, isOutHandle: true, newOffset: next, coalesceKey: "hout-\(pt.id.uuidString)")
                                }
                                .onEnded { _ in
                                    activeHandleInitial = nil
                                    editor.commitContinuousGesture()
                                }
                        )
                }

                // Anchor Square
                Rectangle()
                    .fill(isSelected ? figmaBlue : Color.white)
                    .overlay(Rectangle().stroke(isSelected ? Color.white : figmaBlue, lineWidth: 1.5))
                    .frame(width: 9, height: 9)
                    .position(anchorScreen)
                    .onTapGesture {
                        editor.selectedVectorPointId = pt.id
                    }
                    .gesture(
                        DragGesture(minimumDistance: 1)
                            .onChanged { value in
                                editor.selectedVectorPointId = pt.id
                                if activeVectorPointInitial == nil { activeVectorPointInitial = pt.position }
                                let s = max(0.1, editor.zoom)
                                let nextLocal = (activeVectorPointInitial ?? pt.position) + CanvasPoint(x: Double(value.translation.width) / s, y: Double(value.translation.height) / s)
                                editor.moveVectorPoint(nodeId: node.id, subpathId: subpath.id, pointId: pt.id, newLocalPos: nextLocal, coalesceKey: "vpt-\(pt.id.uuidString)")
                            }
                            .onEnded { _ in
                                activeVectorPointInitial = nil
                                editor.commitContinuousGesture()
                            }
                    )
            }
        }
    }
}
#endif
