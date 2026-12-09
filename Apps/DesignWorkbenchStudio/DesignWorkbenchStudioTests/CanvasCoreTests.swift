import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import DesignWorkbenchStudio

@Suite(.serialized)
struct CanvasCoreTests {
    private func makeTestTheme(isDark: Bool = false) -> ResolvedStudioTheme {
        let light = SemanticColorScheme(
            canvas: "#F6F7FA",
            surface: "#FFFFFF",
            surfaceElevated: "#FAFBFD",
            textPrimary: "#111827",
            textSecondary: "#525866",
            border: "#E1E4EA",
            borderStrong: "#B5BAC6",
            accent: "#2457D6",
            accentForeground: "#FFFFFF",
            danger: "#DC2626",
            success: "#16A34A",
            warning: "#D97706"
        )
        let dark = SemanticColorScheme(
            canvas: "#0E1117",
            surface: "#161B22",
            surfaceElevated: "#1F2630",
            textPrimary: "#F0F6FC",
            textSecondary: "#8B949E",
            border: "#30363D",
            borderStrong: "#484F58",
            accent: "#58A6FF",
            accentForeground: "#0D1117",
            danger: "#F85149",
            success: "#3FB950",
            warning: "#D29922"
        )
        let candidate = CandidateDirection(
            id: "precision",
            name: "Precision",
            tagline: "Clean architectural workbench",
            rationale: "Crisp token contrast",
            referenceMetaphor: "Drafting desk",
            palette: CandidatePalette(light: light, dark: dark),
            typography: TypographySpec(
                displayFont: "SF Pro Display",
                bodyFont: "SF Pro Text",
                monoFont: "SF Mono",
                appleFontDesign: .default,
                baseSizePx: 15,
                scaleRatio: 1.2
            ),
            defaultDials: DialSettings(density: 45, warmth: 35, borderClarity: 60, roundness: 55, motion: 30),
            default3D: nil,
            appleNotes: nil,
            sceneNotes: nil
        )
        return StudioTokenMath.resolveTheme(
            candidate: candidate,
            dials: candidate.defaultDials,
            isDark: isDark,
            isHighContrast: false
        )
    }

    @Test func canvasDocumentStarterAndCodableRoundTripAllNodeKinds() throws {
        var doc = CanvasDocument.makeStarter(from: nil)
        #expect(doc.schemaVersion == 1)
        #expect(doc.pages.count == 1)
        #expect(!doc.activePage.rootNodeIds.isEmpty)

        // Add all remaining node kinds so every Codable discriminator round-trips cleanly.
        let groupId = UUID()
        let rectId = UUID()
        let lineId = UUID()
        let polyId = UUID()
        let vecId = UUID()
        let imgId = UUID()
        let boolId = UUID()

        let rectA = CanvasNode(
            id: rectId,
            name: "Gradient Box",
            kind: .rectangle,
            frame: CanvasRect(x: 10, y: 10, width: 100, height: 80),
            fills: [
                PaintLayer(
                    kind: .linearGradient(LinearGradientData(
                        start: CanvasPoint(x: 0, y: 0),
                        end: CanvasPoint(x: 1, y: 1),
                        stops: [
                            GradientStop(position: 0, color: .black, tokenRef: .accent),
                            GradientStop(position: 1, color: .white, tokenRef: .surface),
                        ]
                    ))
                ),
            ],
            strokes: [StrokeLayer(paint: .solid(.black, token: .border), width: 2, align: .outside, dashPattern: [4, 2])],
            effects: [
                EffectLayer(kind: .innerShadow(ShadowSpec(offsetX: 0, offsetY: 2, blur: 4, spread: 0, color: CanvasRGBA(r: 0, g: 0, b: 0, a: 0.25), tokenRef: nil))),
                EffectLayer(kind: .layerBlur(radius: 2)),
            ],
            cornerRadius: CornerRadii(topLeft: 8, topRight: 16, bottomRight: 8, bottomLeft: 16),
            radiusTokenRef: .md
        )
        let lineNode = CanvasNode(id: lineId, name: "Divider", kind: .line, frame: CanvasRect(x: 0, y: 0, width: 120, height: 0), strokes: [StrokeLayer(paint: .solid(.black), width: 1)])
        let polyNode = CanvasNode(id: polyId, name: "Star", kind: .polygon(sides: 5, starInnerRatio: 0.45), frame: CanvasRect(x: 40, y: 40, width: 64, height: 64), fills: [.solid(.black)])
        let vecNode = CanvasNode(
            id: vecId,
            name: "Curve",
            kind: .vector(VectorPathData(
                subpaths: [VectorSubpath(
                    points: [
                        VectorPoint(position: CanvasPoint(x: 0, y: 40), handleOut: CanvasPoint(x: 20, y: -30), handleMode: .disconnected),
                        VectorPoint(position: CanvasPoint(x: 80, y: 40), handleIn: CanvasPoint(x: -20, y: -30), handleMode: .disconnected),
                    ],
                    isClosed: true
                )],
                fillRule: .evenOdd
            )),
            frame: CanvasRect(x: 0, y: 0, width: 80, height: 40),
            fills: [.solid(.black)]
        )
        let imgNode = CanvasNode(id: imgId, name: "Bitmap", kind: .image(ImageNodeData(relativePath: "hero.png", scaleMode: .fit)), frame: CanvasRect(x: 0, y: 0, width: 120, height: 80))
        let grpNode = CanvasNode(id: groupId, name: "Group", kind: .group, childIds: [lineId, polyId], frame: CanvasRect(x: 0, y: 0, width: 120, height: 100))
        var lineMut = lineNode
        lineMut.parentId = groupId
        var polyMut = polyNode
        polyMut.parentId = groupId
        let boolNode = CanvasNode(id: boolId, name: "Cutout", kind: .boolean(.subtract), frame: CanvasRect(x: 0, y: 0, width: 80, height: 80))

        var page = doc.activePage
        for n in [rectA, lineMut, polyMut, vecNode, imgNode, grpNode, boolNode] {
            page.nodes[n.id] = n
        }
        page.rootNodeIds.append(contentsOf: [rectId, groupId, vecId, imgId, boolId])
        doc.activePage = page

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(doc)

        // Verify JSON object serialization for `nodes` & `overrides` (not Swift array-of-pairs).
        let jsonObject = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let pagesJSON = jsonObject?["pages"] as? [[String: Any]]
        #expect(pagesJSON?.first?["nodes"] is [String: Any])

        let decoded = try JSONDecoder().decode(CanvasDocument.self, from: data)
        #expect(decoded == doc)
    }

    @Test func tokenBindingUpdatesWhenThemeSwitchesLightToDark() {
        let light = makeTestTheme(isDark: false)
        let dark = makeTestTheme(isDark: true)

        let surfaceNode = CanvasNode(
            name: "Surface Card",
            kind: .rectangle,
            frame: CanvasRect(x: 0, y: 0, width: 200, height: 120),
            fills: [.solid(CanvasRGBA(hex: "#123456")!, token: .accent)],
            radiusTokenRef: .lg
        )

        let lightFill = CanvasRenderer.firstColor(of: CanvasTokenBinding.resolvedFills(for: surfaceNode, theme: light)[0])
        let darkFill = CanvasRenderer.firstColor(of: CanvasTokenBinding.resolvedFills(for: surfaceNode, theme: dark)[0])
        let fallbackFill = CanvasRenderer.firstColor(of: CanvasTokenBinding.resolvedFills(for: surfaceNode, theme: nil)[0])

        #expect(lightFill.hexString == "#2457D6")
        #expect(darkFill.hexString == "#58A6FF")
        #expect(fallbackFill.hexString == "#123456")

        let boundRadii = CanvasTokenBinding.resolvedCornerRadii(for: surfaceNode, theme: light)
        #expect(abs(boundRadii.topLeft - Double(light.radiusLG)) < 0.01)

        let textNode = TextNodeData(content: "Header", fontSize: 12, textStyleTokenRef: .title)
        let resolvedText = CanvasTokenBinding.resolvedTypography(for: textNode, theme: light)
        #expect(abs(resolvedText.fontSize - Double(light.titleSize)) < 0.01)
    }

    @Test func autoLayoutEngineLaysOutVerticalHorizontalFillSpaceBetweenWrapAndConstraints() {
        let parentId = UUID()
        let aId = UUID()
        let bId = UUID()
        let cId = UUID()

        var page = CanvasPage(name: "AL")
        let childA = CanvasNode(
            id: aId, name: "A", kind: .rectangle, parentId: parentId,
            frame: CanvasRect(x: 0, y: 0, width: 40, height: 24),
            layoutSizing: LayoutSizing(horizontal: .fixed, vertical: .fixed)
        )
        let childB = CanvasNode(
            id: bId, name: "B", kind: .rectangle, parentId: parentId,
            frame: CanvasRect(x: 0, y: 0, width: 20, height: 24),
            layoutSizing: LayoutSizing(horizontal: .fill, vertical: .fixed)
        )
        let childC = CanvasNode(
            id: cId, name: "C", kind: .rectangle, parentId: parentId,
            frame: CanvasRect(x: 0, y: 0, width: 60, height: 24),
            layoutSizing: LayoutSizing(horizontal: .fixed, vertical: .fixed)
        )
        let parent = CanvasNode(
            id: parentId,
            name: "HStack",
            kind: .frame(preset: nil),
            childIds: [aId, bId, cId],
            frame: CanvasRect(x: 0, y: 0, width: 320, height: 100),
            autoLayout: AutoLayoutConfig(
                axis: .horizontal,
                gap: 10,
                padding: EdgeInsetsData(top: 12, right: 20, bottom: 12, left: 20),
                primaryAlign: .start,
                crossAlign: .center
            ),
            layoutSizing: LayoutSizing(horizontal: .fixed, vertical: .hug)
        )
        for n in [childA, childB, childC, parent] { page.nodes[n.id] = n }
        page.rootNodeIds = [parentId]

        AutoLayoutEngine.layoutPage(&page, theme: nil)

        let laidOutParent = page.nodes[parentId]!
        // Vertical hug: top(12) + height(24) + bottom(12) = 48
        #expect(abs(laidOutParent.frame.height - 48) < 0.1)

        // Available inner width = 320 - 40 = 280; fixed children = 40 + 60 = 100; gaps = 20 => fill width = 160
        let laidOutA = page.nodes[aId]!
        let laidOutB = page.nodes[bId]!
        let laidOutC = page.nodes[cId]!
        #expect(abs(laidOutA.frame.x - 20) < 0.1)
        #expect(abs(laidOutB.frame.width - 160) < 0.1)
        #expect(abs(laidOutB.frame.x - 70) < 0.1)
        #expect(abs(laidOutC.frame.x - 240) < 0.1)

        // Wrap layout check
        var wrapPage = CanvasPage(name: "Wrap")
        let wrapParentId = UUID()
        let wIds = (0..<4).map { _ in UUID() }
        for (idx, wid) in wIds.enumerated() {
            wrapPage.nodes[wid] = CanvasNode(
                id: wid, name: "Item\(idx)", kind: .rectangle, parentId: wrapParentId,
                frame: CanvasRect(x: 0, y: 0, width: 90, height: 30)
            )
        }
        wrapPage.nodes[wrapParentId] = CanvasNode(
            id: wrapParentId, name: "WrapBox", kind: .frame(preset: nil), childIds: wIds,
            frame: CanvasRect(x: 0, y: 0, width: 210, height: 10),
            autoLayout: AutoLayoutConfig(axis: .horizontal, gap: 10, padding: .all(10), wrap: true),
            layoutSizing: LayoutSizing(horizontal: .fixed, vertical: .hug)
        )
        wrapPage.rootNodeIds = [wrapParentId]
        AutoLayoutEngine.layoutPage(&wrapPage, theme: nil)
        // Inner width = 190 -> 2 items per line (90 + 10 + 90 = 190) -> 2 lines -> height = 10 + 30 + 10 + 30 + 10 = 90
        #expect(abs((wrapPage.nodes[wrapParentId]?.frame.height ?? 0) - 90) < 0.5)
        #expect(abs((wrapPage.nodes[wIds[2]]?.frame.y ?? 0) - 50) < 0.5)

        // Constraint resize check
        var pinnedRight = CanvasNode(
            name: "Pinned", kind: .rectangle,
            frame: CanvasRect(x: 80, y: 20, width: 40, height: 20),
            constraints: LayoutConstraints(horizontal: .max, vertical: .minMax)
        )
        AutoLayoutEngine.applyConstraints(
            oldParentSize: CanvasSize(width: 200, height: 100),
            newParentSize: CanvasSize(width: 300, height: 150),
            to: &pinnedRight
        )
        #expect(abs(pinnedRight.frame.x - 180) < 0.1)
        #expect(abs(pinnedRight.frame.height - 70) < 0.1)
    }

    @Test func componentMasterInstanceOverridesDetachAndReset() {
        let doc = CanvasDocument.makeStarter(from: nil)
        var page = doc.activePage
        let master = page.nodes.values.first {
            if case .componentMaster = $0.kind { return true }
            return false
        }!
        let secondaryInstance = page.nodes.values.first {
            if case .componentInstance = $0.kind, $0.name == "Secondary Override" { return true }
            return false
        }!

        let expanded = ComponentResolver.resolvedChildren(for: secondaryInstance, in: page)
        #expect(!expanded.isEmpty)
        if case let .text(label) = expanded.first?.kind {
            #expect(label.content == "Compare")
        } else {
            Issue.record("Expected overridden text child on secondary component instance")
        }

        // Reset overrides falls back to master text
        CanvasSceneOps.resetInstanceOverrides(secondaryInstance.id, in: &page)
        let resetExpanded = ComponentResolver.resolvedChildren(for: page.nodes[secondaryInstance.id]!, in: page)
        if case let .text(resetLabel) = resetExpanded.first?.kind {
            #expect(resetLabel.content != "Compare")
        } else {
            Issue.record("Expected text child after reset")
        }

        // Detach converts instance into standalone editable frame with materialized children
        let detachedId = CanvasSceneOps.detachInstance(secondaryInstance.id, in: &page, theme: nil)
        #expect(detachedId == secondaryInstance.id)
        if case .frame = page.nodes[secondaryInstance.id]?.kind {
            #expect(!(page.nodes[secondaryInstance.id]?.childIds.isEmpty ?? true))
            #expect(page.nodes[master.id] != nil)
        } else {
            Issue.record("Expected detached node to become a frame")
        }
    }

    @Test func vectorGeometryCubicSplitAndFreehandBezierFitting() {
        let p0 = CanvasPoint(x: 0, y: 0)
        let c1 = CanvasPoint(x: 20, y: 80)
        let c2 = CanvasPoint(x: 80, y: 80)
        let p1 = CanvasPoint(x: 100, y: 0)

        let expectedMid = VectorGeometry.evalCubic(p0: p0, c1: c1, c2: c2, p1: p1, t: 0.4)
        let split = VectorGeometry.splitCubic(p0: p0, c1: c1, c2: c2, p1: p1, t: 0.4)
        #expect(split.midPoint.distance(to: expectedMid) < 0.001)

        // Quarter-point on left subcurve should match t = 0.2 of original curve
        let qLeft = VectorGeometry.evalCubic(p0: p0, c1: split.leftC1, c2: split.leftC2, p1: split.midPoint, t: 0.5)
        let qOrig = VectorGeometry.evalCubic(p0: p0, c1: c1, c2: c2, p1: p1, t: 0.2)
        #expect(qLeft.distance(to: qOrig) < 0.001)

        // Dense sinusoidal pencil stroke simplifies with smooth interior Bezier handles
        let dense = (0...60).map { i -> CanvasPoint in
            let x = Double(i) * 4.0
            let y = 50.0 + sin(Double(i) * 0.2) * 35.0
            return CanvasPoint(x: x, y: y)
        }
        let fitted = VectorGeometry.fitBezierPath(rawPoints: dense, tolerance: 3.0, closed: false)
        let pts = fitted.subpaths.first?.points ?? []
        #expect(pts.count >= 3 && pts.count < dense.count)
        #expect(pts[1].handleIn != nil && pts[1].handleOut != nil)
    }

    @Test func booleanOpsAndFlattenToVectorWorkAcrossOverlappingShapes() {
        var page = CanvasPage(name: "Bool")
        let leftId = UUID()
        let rightId = UUID()

        let leftRect = CanvasNode(
            id: leftId, name: "Left", kind: .rectangle,
            frame: CanvasRect(x: 0, y: 0, width: 100, height: 100),
            fills: [.solid(.black)]
        )
        let rightRect = CanvasNode(
            id: rightId, name: "Right", kind: .rectangle,
            frame: CanvasRect(x: 50, y: 0, width: 100, height: 100),
            fills: [.solid(.black)]
        )
        page.nodes[leftId] = leftRect
        page.nodes[rightId] = rightRect
        page.rootNodeIds = [leftId, rightId]

        guard let subId = CanvasSceneOps.createBooleanGroup(.subtract, from: [leftId, rightId], in: &page) else {
            Issue.record("Failed to create subtract boolean group")
            return
        }
        let subPath = BooleanOpsEngine.evaluatePath(for: page.nodes[subId]!, in: page)
        let subBox = subPath.boundingBoxOfPath
        // [0, 100] - [50, 150] = [0, 50] x [0, 100]
        #expect(abs(subBox.width - 50) < 0.5)
        #expect(abs(subBox.height - 100) < 0.5)

        // Switch boolean op to intersect => [50, 100] x [0, 100] (relative within boolean bounds)
        var boolNode = page.nodes[subId]!
        boolNode.kind = .boolean(.intersect)
        page.nodes[subId] = boolNode
        let intersectPath = BooleanOpsEngine.evaluatePath(for: boolNode, in: page)
        #expect(abs(intersectPath.boundingBoxOfPath.width - 50) < 0.5)

        // Flatten to editable vector deletes operand children and emits VectorPathData
        let flattenedId = CanvasSceneOps.flattenToVector(subId, in: &page)
        #expect(flattenedId == subId)
        if case let .vector(vec) = page.nodes[subId]?.kind {
            #expect(!vec.subpaths.isEmpty)
            #expect((page.nodes[subId]?.childIds.isEmpty) == true)
            #expect(page.nodes[leftId] == nil && page.nodes[rightId] == nil)
        } else {
            Issue.record("Expected flattened node to have .vector kind")
        }
    }

    @Test func historyStackCoalescingSnapEngineAndHitTesting() {
        var doc = CanvasDocument.makeStarter(from: nil)
        var history = CanvasHistoryStack(maxDepth: 20)
        let initialRev = doc.revision

        // Multiple drag ticks with the same coalesceKey collapse into one undo step.
        for tick in 1...4 {
            history.pushBeforeChange(doc, label: "Move", coalesceKey: "drag-box")
            doc.revision = initialRev + tick
        }
        history.clearCoalescing()
        #expect(history.undoStack.count == 1)

        if let undone = history.undo(current: doc) {
            doc = undone
            #expect(doc.revision == initialRev)
        } else {
            Issue.record("Expected undo to restore initial document")
        }
        if let redone = history.redo(current: doc) {
            doc = redone
            #expect(doc.revision == initialRev + 4)
        } else {
            Issue.record("Expected redo to restore post-drag document")
        }

        // SnapEngine aligns moving box edge within threshold to sibling and calculates spacing measurement
        var snapPage = CanvasPage(name: "Snap")
        let fixedId = UUID()
        let movingId = UUID()
        snapPage.nodes[fixedId] = CanvasNode(id: fixedId, name: "Anchor", kind: .rectangle, frame: CanvasRect(x: 100, y: 100, width: 80, height: 60), fills: [.solid(.black)])
        snapPage.nodes[movingId] = CanvasNode(id: movingId, name: "Mover", kind: .rectangle, frame: CanvasRect(x: 220, y: 102, width: 60, height: 40), fills: [.solid(.black)])
        snapPage.rootNodeIds = [fixedId, movingId]

        let snap = SnapEngine.snapMovingRect(
            snapPage.nodes[movingId]!.frame,
            excluding: [movingId],
            in: snapPage,
            parentId: nil,
            zoom: 1.0
        )
        // Top edges 100 vs 102 => snaps by delta.y = -2 and reports gap 40 between Anchor (maxX=180) and Mover (minX=220)
        #expect(abs(snap.delta.y - (-2)) < 0.01)
        #expect(!snap.guides.isEmpty)
        #expect(snap.measurements.first?.value == 40)

        // Hit tester selects visible Anchor, ignores invisible node
        #expect(CanvasHitTester.topNode(at: CanvasPoint(x: 140, y: 130), in: snapPage, preferDirectChild: false) == fixedId)
        snapPage.nodes[fixedId]?.visible = false
        #expect(CanvasHitTester.topNode(at: CanvasPoint(x: 140, y: 130), in: snapPage, preferDirectChild: false) == nil)
    }

    @Test func exportersGenerateValidPNGPDFSVGSwiftUIAndCSSWithTokens() throws {
        let doc = CanvasDocument.makeStarter(from: nil)
        let theme = makeTestTheme(isDark: false)
        let page = doc.activePage

        let pngData = try CanvasExporters.exportPNG(page: page, nodeIds: nil, theme: theme, scale: 2.0)
        #expect(pngData.prefix(4) == Data([0x89, 0x50, 0x4E, 0x47]))
        let src = CGImageSourceCreateWithData(pngData as CFData, nil)
        let img = src.flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
        #expect((img?.width ?? 0) > 400)
        #expect((img?.height ?? 0) > 600)

        let pdfData = try CanvasExporters.exportPDF(page: page, nodeIds: nil, theme: theme)
        #expect(String(decoding: pdfData.prefix(5), as: UTF8.self) == "%PDF-")

        let svg = CanvasExporters.exportSVG(page: page, nodeIds: nil, theme: theme)
        #expect(svg.contains("<svg xmlns=\"http://www.w3.org/2000/svg\""))
        #expect(svg.contains("<text"))
        #expect(svg.contains("Feature Card"))

        let swiftUI = CanvasExporters.exportSwiftUI(page: page, nodeIds: nil, theme: theme)
        #expect(swiftUI.contains("struct GeneratedCanvasView: View"))
        #expect(swiftUI.contains("DesignTokens.Colors.") || swiftUI.contains("VStack("))

        let (html, css) = CanvasExporters.exportCSS(page: page, nodeIds: nil, theme: theme)
        #expect(html.contains("<div class=\"dw-canvas-root\">"))
        #expect(css.contains("var(--dw-"))
        #expect(css.contains("display: flex"))
    }

    @Test @MainActor func canvasEditorStoreToolCreationUndoPageSwitchStandaloneFileAndConflictSkip() throws {
        let editor = CanvasEditorStore()
        let initialRootCount = editor.activePage.rootNodeIds.count
        let initialNodeCount = editor.activePage.nodes.count

        // 1a. Draw on empty canvas -> adds root layer + undo/redo
        editor.createNode(tool: .rectangle, rect: CanvasRect(x: 900, y: 900, width: 140, height: 90))
        #expect(editor.activePage.rootNodeIds.count == initialRootCount + 1)
        #expect(editor.activePage.nodes.count == initialNodeCount + 1)
        #expect(editor.history.canUndo)

        editor.undo()
        #expect(editor.activePage.rootNodeIds.count == initialRootCount)
        #expect(editor.activePage.nodes.count == initialNodeCount)
        #expect(editor.history.canRedo)

        editor.redo()
        #expect(editor.activePage.rootNodeIds.count == initialRootCount + 1)

        // 1b. Draw inside existing top-level frame -> auto-parents under that frame like Figma
        editor.createNode(tool: .ellipse, rect: CanvasRect(x: 120, y: 120, width: 60, height: 60))
        #expect(editor.activePage.nodes.count == initialNodeCount + 2)
        #expect(editor.primarySelectedNode?.parentId != nil)

        // 2. Page management
        let firstPageId = editor.document.activePageId
        editor.addPage()
        #expect(editor.document.pages.count == 2)
        let secondPageId = editor.document.activePageId
        #expect(secondPageId != firstPageId)
        editor.selectPage(firstPageId)
        #expect(editor.document.activePageId == firstPageId)

        // 3. Standalone .dwcanvas round-trip on disk
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("dw-canvas-test-\(UUID().uuidString).dwcanvas")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        editor.newStandaloneCanvas()
        editor.document.name = "Standalone Smoke"
        try editor.saveStandaloneFile(to: tempURL)
        #expect(FileManager.default.fileExists(atPath: tempURL.path))

        let reloaded = CanvasEditorStore()
        try reloaded.openStandaloneFile(url: tempURL)
        #expect(reloaded.isStandaloneMode)
        #expect(reloaded.document.name == "Standalone Smoke")

        // 4. Remote update conflict guard during active drag
        var remoteDoc = reloaded.document
        remoteDoc.revision += 5
        remoteDoc.name = "Remote Updated"

        reloaded.isDragging = true
        reloaded.applyRemoteDocument(remoteDoc)
        #expect(reloaded.document.name == "Standalone Smoke")

        reloaded.isDragging = false
        reloaded.applyRemoteDocument(remoteDoc)
        #expect(reloaded.document.name == "Remote Updated")
    }
}
