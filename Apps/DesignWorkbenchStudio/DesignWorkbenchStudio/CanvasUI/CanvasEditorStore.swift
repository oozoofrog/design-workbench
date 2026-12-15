import CoreGraphics
import Foundation
import Observation
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#elseif os(iOS)
import SwiftUI
#endif

extension UTType {
    static let dwCanvas = UTType(exportedAs: "dev.oozoofrog.design-workbench.canvas")
}

enum CanvasTool: String, CaseIterable, Identifiable, Sendable {
    case select
    case hand
    case frame
    case rectangle
    case ellipse
    case line
    case polygon
    case pen
    case pencil
    case text
    case image

    var id: String { rawValue }

    var title: String {
        switch self {
        case .select: "Select"
        case .hand: "Hand"
        case .frame: "Frame"
        case .rectangle: "Rectangle"
        case .ellipse: "Ellipse"
        case .line: "Line"
        case .polygon: "Polygon"
        case .pen: "Pen"
        case .pencil: "Pencil"
        case .text: "Text"
        case .image: "Image"
        }
    }

    var shortcutHint: String {
        switch self {
        case .select: "V"
        case .hand: "H"
        case .frame: "F"
        case .rectangle: "R"
        case .ellipse: "O"
        case .line: "L"
        case .polygon: "Y"
        case .pen: "P"
        case .pencil: "⇧P"
        case .text: "T"
        case .image: "I"
        }
    }

    var systemImage: String {
        switch self {
        case .select: "cursorarrow"
        case .hand: "hand.raised"
        case .frame: "number"
        case .rectangle: "rectangle"
        case .ellipse: "circle"
        case .line: "line.diagonal"
        case .polygon: "hexagon"
        case .pen: "pencil.and.outline"
        case .pencil: "scribble"
        case .text: "textformat"
        case .image: "photo"
        }
    }
}

#if os(iOS)
struct CanvasFileDocument: FileDocument {
    static var readableContentTypes: [UTType] {
        [.dwCanvas, .json, .svg, .png, .pdf, .swiftSource, .plainText]
    }
    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
#endif

@MainActor
@Observable
final class CanvasEditorStore {
    var document: CanvasDocument
    var isStandaloneMode: Bool = false
    var standaloneFileURL: URL?
    var isDirty: Bool = false
    var lastSavedLabel: String?
    var fileError: String?

    var currentTheme: ResolvedStudioTheme?
    var onSaveProjectCanvas: ((Data) -> Void)?

    // Viewport state
    var pan: CGSize = CGSize(width: 60, height: 60)
    var zoom: Double = 1.0
    var showGrid: Bool = true
    var showRulers: Bool = true
    var snapEnabled: Bool = true

    // Selection & tool state
    var activeTool: CanvasTool = .select
    var activeFramePreset: FramePreset = .iPhone17
    var activePolygonSides: Int = 5
    var activeStarInnerRatio: Double? = nil
    var selectedNodeIds: Set<UUID> = []
    var hoveredNodeId: UUID?

    // Special interactive modes
    var editingVectorNodeId: UUID?
    var selectedVectorPointId: UUID?
    var activePenPoints: [VectorPoint] = []
    var activePenHoverWorld: CanvasPoint?
    var activePencilPoints: [CanvasPoint] = []
    var editingTextNodeId: UUID?
    var marqueeWorldRect: CanvasRect?
    var creationPreviewRect: CanvasRect?
    var activeSnapGuides: [SnapGuide] = []
    var activeMeasurements: [SpacingMeasurement] = []
    var isDragging: Bool = false
    var spacebarPanActive: Bool = false

    // Dialog / sheet flags
    var showExportSheet: Bool = false
    var showImagePicker: Bool = false
    var pendingImagePlacement: CanvasPoint?

    var history = CanvasHistoryStack(maxDepth: 120)
    private var clipboardNodes: [CanvasNode] = []
    private var saveDebounceTask: Task<Void, Never>?

    init(document: CanvasDocument = CanvasDocument.makeStarter(from: nil)) {
        self.document = document
        recomputeLayout(theme: nil)
    }

    var activePage: CanvasPage {
        document.activePage
    }

    var selectedNodes: [CanvasNode] {
        let page = activePage
        return CanvasSceneOps.topLevelSelected(selectedNodeIds, in: page).compactMap { page.nodes[$0] }
    }

    var primarySelectedNode: CanvasNode? {
        let page = activePage
        if let firstId = selectedNodeIds.first(where: { page.nodes[$0] != nil }) {
            return page.nodes[firstId]
        }
        return nil
    }

    var componentMasters: [CanvasNode] {
        let page = activePage
        var masters: [CanvasNode] = []
        func visit(_ ids: [UUID]) {
            for id in ids {
                guard let n = page.nodes[id] else { continue }
                if case .componentMaster = n.kind {
                    masters.append(n)
                }
                visit(n.childIds)
            }
        }
        visit(page.rootNodeIds)
        return masters
    }

    // MARK: - Coordinate Conversion & Zoom

    func screenToWorld(_ screenPoint: CGPoint, in _: CGSize = .zero) -> CanvasPoint {
        let s = max(0.1, zoom)
        return CanvasPoint(
            x: (Double(screenPoint.x) - Double(pan.width)) / s,
            y: (Double(screenPoint.y) - Double(pan.height)) / s
        )
    }

    func worldToScreen(_ worldPoint: CanvasPoint, in _: CGSize = .zero) -> CGPoint {
        let s = max(0.1, zoom)
        return CGPoint(
            x: worldPoint.x * s + Double(pan.width),
            y: worldPoint.y * s + Double(pan.height)
        )
    }

    func worldRectToScreen(_ rect: CanvasRect) -> CGRect {
        let tl = worldToScreen(rect.origin)
        let s = max(0.1, zoom)
        return CGRect(x: tl.x, y: tl.y, width: CGFloat(rect.width * s), height: CGFloat(rect.height * s))
    }

    func zoomTo100() {
        zoom = 1.0
    }

    func zoomToFit(viewportSize: CGSize) {
        let page = activePage
        let targets: Set<UUID> = selectedNodeIds.isEmpty ? Set(page.rootNodeIds) : selectedNodeIds
        guard let box = CanvasSceneOps.selectionBoundingRect(for: targets, in: page),
              viewportSize.width > 40, viewportSize.height > 40 else {
            zoom = 1.0
            pan = CGSize(width: 60, height: 60)
            return
        }
        let pad: Double = 64
        let availW = max(100, Double(viewportSize.width) - pad * 2)
        let availH = max(100, Double(viewportSize.height) - pad * 2)
        let newZoom = max(0.15, min(2.0, min(availW / max(1, box.width), availH / max(1, box.height))))
        zoom = newZoom
        let scaledW = box.width * newZoom
        let scaledH = box.height * newZoom
        pan = CGSize(
            width: (Double(viewportSize.width) - scaledW) / 2.0 - box.x * newZoom,
            height: (Double(viewportSize.height) - scaledH) / 2.0 - box.y * newZoom
        )
    }

    func zoomBy(factor: Double, around anchorScreen: CGPoint, viewportSize: CGSize = .zero) {
        let oldWorld = screenToWorld(anchorScreen, in: viewportSize)
        let nextZoom = max(0.1, min(16.0, zoom * factor))
        zoom = nextZoom
        pan = CGSize(
            width: Double(anchorScreen.x) - oldWorld.x * nextZoom,
            height: Double(anchorScreen.y) - oldWorld.y * nextZoom
        )
    }

    // MARK: - Project & Standalone File Loading / Saving

    func loadProjectCanvasData(_ data: Data?, fallbackSession: SessionSpec?, theme: ResolvedStudioTheme? = nil) {
        isStandaloneMode = false
        standaloneFileURL = nil
        fileError = nil
        if let theme { currentTheme = theme }

        if let data, let decoded = try? JSONDecoder().decode(CanvasDocument.self, from: data), !decoded.pages.isEmpty {
            document = decoded
        } else {
            document = CanvasDocument.makeStarter(from: fallbackSession)
        }
        selectedNodeIds = []
        hoveredNodeId = nil
        editingVectorNodeId = nil
        editingTextNodeId = nil
        activePenPoints = []
        activePencilPoints = []
        history.reset()
        recomputeLayout(theme: currentTheme)
        isDirty = false
        lastSavedLabel = nil
    }

    func applyRemoteDocument(_ remote: CanvasDocument) {
        guard !isDragging, editingTextNodeId == nil, editingVectorNodeId == nil else { return }
        guard remote.revision > document.revision else { return }
        document = remote
        recomputeLayout(theme: currentTheme)
        // Prune vanished node ids from selection
        let page = activePage
        selectedNodeIds = selectedNodeIds.filter { page.nodes[$0] != nil }
        isDirty = false
    }

    func newStandaloneCanvas() {
        history.reset()
        document = CanvasDocument.makeStarter(from: nil)
        isStandaloneMode = true
        standaloneFileURL = nil
        selectedNodeIds = []
        editingVectorNodeId = nil
        editingTextNodeId = nil
        activePenPoints = []
        activePencilPoints = []
        fileError = nil
        isDirty = false
        lastSavedLabel = "새 문서"
        recomputeLayout(theme: currentTheme)
    }

    func openStandaloneFile(url: URL) throws {
        let needsAccess = url.startAccessingSecurityScopedResource()
        defer {
            if needsAccess { url.stopAccessingSecurityScopedResource() }
        }
        let data = try Data(contentsOf: url)
        let decoded = try JSONDecoder().decode(CanvasDocument.self, from: data)
        guard !decoded.pages.isEmpty else {
            throw NSError(domain: "DesignWorkbenchStudio.Canvas", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "캔버스 파일에 페이지가 없습니다.",
            ])
        }
        history.reset()
        document = decoded
        isStandaloneMode = true
        standaloneFileURL = url
        selectedNodeIds = []
        editingVectorNodeId = nil
        editingTextNodeId = nil
        fileError = nil
        isDirty = false
        lastSavedLabel = url.lastPathComponent
        recomputeLayout(theme: currentTheme)
    }

    func encodedDocumentData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        var data = try encoder.encode(document)
        data.append(0x0A)
        return data
    }

    func saveStandaloneFile(to destinationURL: URL? = nil) throws {
        guard let target = destinationURL ?? standaloneFileURL else {
            return
        }
        let needsAccess = target.startAccessingSecurityScopedResource()
        defer {
            if needsAccess { target.stopAccessingSecurityScopedResource() }
        }
        let data = try encodedDocumentData()
        try data.write(to: target, options: .atomic)
        standaloneFileURL = target
        isDirty = false
        lastSavedLabel = "저장됨 · \(target.lastPathComponent)"
        fileError = nil
    }

    func closeStandalone() {
        saveDebounceTask?.cancel()
        saveDebounceTask = nil
        isStandaloneMode = false
        standaloneFileURL = nil
        fileError = nil
    }

    #if os(macOS)
    func promptAndOpenStandaloneFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.dwCanvas, .json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.title = "Design Studio 캔버스 열기 (.dwcanvas)"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try openStandaloneFile(url: url)
        } catch {
            fileError = error.localizedDescription
        }
    }

    func promptAndSaveStandaloneFile(saveAs: Bool = false) {
        if !saveAs, let existing = standaloneFileURL {
            do {
                try saveStandaloneFile(to: existing)
            } catch {
                fileError = error.localizedDescription
            }
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.dwCanvas]
        let cleanName = document.name.replacingOccurrences(of: "/", with: "-")
        panel.nameFieldStringValue = cleanName.hasSuffix(".dwcanvas") ? cleanName : "\(cleanName).dwcanvas"
        panel.title = "캔버스 저장 (.dwcanvas)"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try saveStandaloneFile(to: url)
        } catch {
            fileError = error.localizedDescription
        }
    }
    #endif

    // MARK: - Pages

    func addPage() {
        commitMutation(label: "Add Page", theme: currentTheme) {
            let newPage = CanvasPage(name: "Page \(document.pages.count + 1)")
            document.pages.append(newPage)
            document.activePageId = newPage.id
            selectedNodeIds = []
            editingVectorNodeId = nil
            editingTextNodeId = nil
        }
    }

    func selectPage(_ id: UUID) {
        guard document.pages.contains(where: { $0.id == id }) else { return }
        document.activePageId = id
        selectedNodeIds = []
        editingVectorNodeId = nil
        editingTextNodeId = nil
    }

    func renamePage(_ id: UUID, name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let idx = document.pages.firstIndex(where: { $0.id == id }) else { return }
        commitMutation(label: "Rename Page", theme: currentTheme) {
            document.pages[idx].name = trimmed
        }
    }

    func deletePage(_ id: UUID) {
        guard document.pages.count > 1, let idx = document.pages.firstIndex(where: { $0.id == id }) else { return }
        commitMutation(label: "Delete Page", theme: currentTheme) {
            document.pages.remove(at: idx)
            if document.activePageId == id {
                document.activePageId = document.pages[max(0, idx - 1)].id
            }
            selectedNodeIds = []
        }
    }

    // MARK: - Undo / Redo

    func undo(theme: ResolvedStudioTheme? = nil) {
        guard let prev = history.undo(current: document) else { return }
        document = prev
        let page = activePage
        selectedNodeIds = selectedNodeIds.filter { page.nodes[$0] != nil }
        if let vId = editingVectorNodeId, page.nodes[vId] == nil { editingVectorNodeId = nil }
        if let tId = editingTextNodeId, page.nodes[tId] == nil { editingTextNodeId = nil }
        recomputeLayout(theme: theme ?? currentTheme)
        markDirtyAndScheduleSave()
    }

    func redo(theme: ResolvedStudioTheme? = nil) {
        guard let next = history.redo(current: document) else { return }
        document = next
        let page = activePage
        selectedNodeIds = selectedNodeIds.filter { page.nodes[$0] != nil }
        recomputeLayout(theme: theme ?? currentTheme)
        markDirtyAndScheduleSave()
    }

    func commitContinuousGesture() {
        history.clearCoalescing()
        activeSnapGuides = []
        activeMeasurements = []
        isDragging = false
    }

    // MARK: - Node Creation

    func createNode(tool: CanvasTool, rect rawRect: CanvasRect, theme: ResolvedStudioTheme? = nil) {
        let activeTheme = theme ?? currentTheme
        let rect = normalizedCreatedRect(tool: tool, rect: rawRect)
        let accent = activeTheme.flatMap { CanvasRGBA(hex: $0.scheme.accent) } ?? CanvasRGBA(hex: "#2457D6")!
        let surface = activeTheme.flatMap { CanvasRGBA(hex: $0.scheme.surface) } ?? .white
        let border = activeTheme.flatMap { CanvasRGBA(hex: $0.scheme.border) } ?? CanvasRGBA(hex: "#CBD5E1")!
        let textPrimary = activeTheme.flatMap { CanvasRGBA(hex: $0.scheme.textPrimary) } ?? CanvasRGBA(hex: "#111827")!

        let targetParent = findEnclosingContainer(for: rect, in: activePage)
        let localOrigin = toLocalOrigin(worldOrigin: rect.origin, parentId: targetParent, in: activePage)
        let localFrame = CanvasRect(x: localOrigin.x, y: localOrigin.y, width: rect.width, height: rect.height)

        var newNode: CanvasNode
        switch tool {
        case .frame:
            newNode = CanvasNode(
                name: "Frame \(activePage.nodes.count + 1)",
                kind: .frame(preset: rect.width > 300 ? activeFramePreset : nil),
                frame: localFrame,
                clipsContent: true,
                fills: [.solid(surface, token: .surface)],
                strokes: [StrokeLayer(paint: .solid(border, token: .border), width: 1, align: .inside)],
                cornerRadius: .all(12),
                radiusTokenRef: .md
            )
        case .rectangle:
            newNode = CanvasNode(
                name: "Rectangle",
                kind: .rectangle,
                frame: localFrame,
                fills: [.solid(accent.withAlpha(0.16), token: .surfaceElevated)],
                strokes: [StrokeLayer(paint: .solid(accent, token: .accent), width: 1.5, align: .inside)],
                cornerRadius: .all(8),
                radiusTokenRef: .sm
            )
        case .ellipse:
            newNode = CanvasNode(
                name: "Ellipse",
                kind: .ellipse(startAngleDeg: 0, endAngleDeg: 360, innerRadiusRatio: 0),
                frame: localFrame,
                fills: [.solid(accent.withAlpha(0.22), token: .accent)],
                strokes: [StrokeLayer(paint: .solid(accent, token: .accent), width: 1.5, align: .center)]
            )
        case .line:
            newNode = CanvasNode(
                name: "Line",
                kind: .line,
                frame: CanvasRect(x: localOrigin.x, y: localOrigin.y, width: max(20, rawRect.width), height: rawRect.height),
                strokes: [StrokeLayer(paint: .solid(textPrimary, token: .textPrimary), width: 2, align: .center)]
            )
        case .polygon:
            let kindName = activeStarInnerRatio == nil ? "Polygon" : "Star"
            newNode = CanvasNode(
                name: kindName,
                kind: .polygon(sides: activePolygonSides, starInnerRatio: activeStarInnerRatio),
                frame: localFrame,
                fills: [.solid(accent.withAlpha(0.22), token: .accent)],
                strokes: [StrokeLayer(paint: .solid(accent, token: .accent), width: 1.5, align: .center)]
            )
        case .text:
            newNode = CanvasNode(
                name: "Text",
                kind: .text(TextNodeData(
                    content: "Heading Label",
                    fontFamily: "SF Pro Text",
                    fontWeight: .semibold,
                    fontSize: 18,
                    lineHeightMultiple: 1.25,
                    letterSpacing: 0,
                    horizontalAlign: .leading,
                    verticalAlign: .top,
                    textStyleTokenRef: .headline
                )),
                frame: CanvasRect(x: localOrigin.x, y: localOrigin.y, width: max(120, rect.width), height: max(28, rect.height)),
                fills: [.solid(textPrimary, token: .textPrimary)]
            )
        case .select, .hand, .pen, .pencil, .image:
            return
        }

        commitMutation(label: "Create \(newNode.name)", theme: activeTheme) {
            var page = document.activePage
            CanvasSceneOps.insertNode(newNode, into: targetParent, at: nil, in: &page)
            document.activePage = page
            selectedNodeIds = [newNode.id]
            activeTool = .select
            if case .text = newNode.kind {
                editingTextNodeId = newNode.id
            }
        }
    }

    func createPresetFrame(_ preset: FramePreset, viewportSize: CGSize, theme: ResolvedStudioTheme? = nil) {
        let size = preset.defaultSize
        let centerWorld = screenToWorld(CGPoint(x: viewportSize.width / 2, y: viewportSize.height / 2))
        let rect = CanvasRect(
            x: centerWorld.x - size.width / 2,
            y: centerWorld.y - size.height / 2,
            width: size.width,
            height: size.height
        )
        activeFramePreset = preset
        createNode(tool: .frame, rect: rect, theme: theme)
    }

    func createImageNode(imageData: Data, at worldPoint: CanvasPoint, theme: ResolvedStudioTheme? = nil) {
        let activeTheme = theme ?? currentTheme
        let b64 = imageData.base64EncodedString()
        let border = activeTheme.flatMap { CanvasRGBA(hex: $0.scheme.border) } ?? CanvasRGBA(hex: "#CBD5E1")!
        let node = CanvasNode(
            name: "Image",
            kind: .image(ImageNodeData(base64Data: b64, relativePath: nil, scaleMode: .fill)),
            frame: CanvasRect(x: worldPoint.x - 120, y: worldPoint.y - 90, width: 240, height: 180),
            strokes: [StrokeLayer(paint: .solid(border, token: .border), width: 1, align: .inside)],
            cornerRadius: .all(10),
            radiusTokenRef: .md
        )
        commitMutation(label: "Place Image", theme: activeTheme) {
            var page = document.activePage
            CanvasSceneOps.insertNode(node, into: nil, at: nil, in: &page)
            document.activePage = page
            selectedNodeIds = [node.id]
            activeTool = .select
        }
    }

    func addPenAnchor(at worldPoint: CanvasPoint, handleOutOffset: CanvasPoint? = nil) {
        // Close path if clicking close to first point with >= 2 existing points
        if activePenPoints.count >= 2, worldPoint.distance(to: activePenPoints[0].position) <= 10.0 / max(0.1, zoom) {
            commitPenPath(closed: true)
            return
        }
        let pt = VectorPoint(
            position: worldPoint,
            handleIn: handleOutOffset.map { CanvasPoint(x: -$0.x, y: -$0.y) },
            handleOut: handleOutOffset,
            handleMode: handleOutOffset == nil ? .sharp : .mirrored
        )
        activePenPoints.append(pt)
    }

    func updateLastPenHandle(handleOutOffset: CanvasPoint) {
        guard !activePenPoints.isEmpty else { return }
        let idx = activePenPoints.count - 1
        activePenPoints[idx].handleOut = handleOutOffset
        activePenPoints[idx].handleIn = CanvasPoint(x: -handleOutOffset.x, y: -handleOutOffset.y)
        activePenPoints[idx].handleMode = .mirrored
    }

    func commitPenPath(closed: Bool) {
        let pts = activePenPoints
        activePenPoints = []
        activePenHoverWorld = nil
        guard pts.count >= 2 else {
            activeTool = .select
            return
        }
        let minX = pts.map(\.position.x).min() ?? 0
        let maxX = pts.map(\.position.x).max() ?? 10
        let minY = pts.map(\.position.y).min() ?? 0
        let maxY = pts.map(\.position.y).max() ?? 10
        let localPts = pts.map { pt -> VectorPoint in
            var copy = pt
            copy.position = CanvasPoint(x: pt.position.x - minX, y: pt.position.y - minY)
            return copy
        }
        let theme = currentTheme
        let strokeColor = theme.flatMap { CanvasRGBA(hex: $0.scheme.accent) } ?? CanvasRGBA(hex: "#2457D6")!
        let fills: [PaintLayer] = closed ? [.solid(strokeColor.withAlpha(0.16), token: .accent)] : []
        let node = CanvasNode(
            name: "Vector Path",
            kind: .vector(VectorPathData(subpaths: [VectorSubpath(points: localPts, isClosed: closed)], fillRule: .nonZero)),
            frame: CanvasRect(x: minX, y: minY, width: max(2, maxX - minX), height: max(2, maxY - minY)),
            fills: fills,
            strokes: [StrokeLayer(paint: .solid(strokeColor, token: .accent), width: 2, align: .center)]
        )
        commitMutation(label: "Draw Path", theme: theme) {
            var page = document.activePage
            CanvasSceneOps.insertNode(node, into: nil, at: nil, in: &page)
            document.activePage = page
            selectedNodeIds = [node.id]
            activeTool = .select
        }
    }

    func commitPencilStroke(rawWorldPoints: [CanvasPoint]) {
        activePencilPoints = []
        guard rawWorldPoints.count >= 2 else { return }
        let minX = rawWorldPoints.map(\.x).min() ?? 0
        let maxX = rawWorldPoints.map(\.x).max() ?? 10
        let minY = rawWorldPoints.map(\.y).min() ?? 0
        let maxY = rawWorldPoints.map(\.y).max() ?? 10
        let localRaw = rawWorldPoints.map { CanvasPoint(x: $0.x - minX, y: $0.y - minY) }
        let closed = rawWorldPoints.count >= 6 &&
            rawWorldPoints.first!.distance(to: rawWorldPoints.last!) <= 14.0 / max(0.1, zoom)
        let pathData = VectorGeometry.fitBezierPath(rawPoints: localRaw, tolerance: max(1.5, 2.5 / max(0.25, zoom)), closed: closed)
        let theme = currentTheme
        let strokeColor = theme.flatMap { CanvasRGBA(hex: $0.scheme.textPrimary) } ?? CanvasRGBA(hex: "#111827")!
        let node = CanvasNode(
            name: "Freehand Stroke",
            kind: .vector(pathData),
            frame: CanvasRect(x: minX, y: minY, width: max(2, maxX - minX), height: max(2, maxY - minY)),
            fills: closed ? [.solid(strokeColor.withAlpha(0.12))] : [],
            strokes: [StrokeLayer(paint: .solid(strokeColor, token: .textPrimary), width: 2.5, align: .center)]
        )
        commitMutation(label: "Freehand Draw", theme: theme) {
            var page = document.activePage
            CanvasSceneOps.insertNode(node, into: nil, at: nil, in: &page)
            document.activePage = page
            selectedNodeIds = [node.id]
        }
    }

    // MARK: - Selection Transform & Snap

    func moveSelection(
        fromInitialFrames initialFrames: [UUID: CanvasRect],
        worldDelta: CanvasPoint,
        coalesceKey: String
    ) {
        guard !initialFrames.isEmpty else { return }
        isDragging = true
        commitMutation(label: "Move", coalesceKey: coalesceKey, theme: currentTheme) {
            var page = document.activePage
            for (id, frame) in initialFrames {
                if var node = page.nodes[id] {
                    node.frame = frame
                    page.nodes[id] = node
                }
            }
            var finalDelta = worldDelta
            if snapEnabled, let selBox = CanvasSceneOps.selectionBoundingRect(for: Set(initialFrames.keys), in: page) {
                let movedBox = CanvasRect(x: selBox.x + worldDelta.x, y: selBox.y + worldDelta.y, width: selBox.width, height: selBox.height)
                let commonParent = initialFrames.keys.first.flatMap { page.nodes[$0]?.parentId }
                let snap = SnapEngine.snapMovingRect(movedBox, excluding: Set(initialFrames.keys), in: page, parentId: commonParent, zoom: zoom)
                finalDelta = finalDelta + snap.delta
                activeSnapGuides = snap.guides
                activeMeasurements = snap.measurements
            } else {
                activeSnapGuides = []
                activeMeasurements = []
            }
            CanvasSceneOps.moveNodes(Set(initialFrames.keys), deltaWorld: finalDelta, in: &page)
            document.activePage = page
        }
    }

    func resizeSelection(
        nodeId: UUID,
        handle: ResizeHandleKind,
        initialFrame: CanvasRect,
        worldDelta: CanvasPoint,
        preserveAspect: Bool,
        coalesceKey: String
    ) {
        isDragging = true
        var next = initialFrame
        let dx = worldDelta.x
        let dy = worldDelta.y

        switch handle {
        case .topLeft:
            next.x += dx
            next.y += dy
            next.width -= dx
            next.height -= dy
        case .top:
            next.y += dy
            next.height -= dy
        case .topRight:
            next.y += dy
            next.width += dx
            next.height -= dy
        case .left:
            next.x += dx
            next.width -= dx
        case .right:
            next.width += dx
        case .bottomLeft:
            next.x += dx
            next.width -= dx
            next.height += dy
        case .bottom:
            next.height += dy
        case .bottomRight:
            next.width += dx
            next.height += dy
        }

        if next.width < 4 {
            if handle == .topLeft || handle == .left || handle == .bottomLeft {
                next.x = initialFrame.maxX - 4
            }
            next.width = 4
        }
        if next.height < 4 {
            if handle == .topLeft || handle == .top || handle == .topRight {
                next.y = initialFrame.maxY - 4
            }
            next.height = 4
        }

        if preserveAspect, initialFrame.height > 0.5 {
            let ratio = initialFrame.width / initialFrame.height
            next.height = max(4, next.width / ratio)
        }

        commitMutation(label: "Resize", coalesceKey: coalesceKey, theme: currentTheme) {
            var page = document.activePage
            CanvasSceneOps.resizeNode(nodeId, toNewLocalFrame: next, applyChildConstraints: true, in: &page)
            document.activePage = page
        }
    }

    func nudgeSelection(dx: Double, dy: Double) {
        guard !selectedNodeIds.isEmpty else { return }
        commitMutation(label: "Nudge", theme: currentTheme) {
            var page = document.activePage
            CanvasSceneOps.moveNodes(selectedNodeIds, deltaWorld: CanvasPoint(x: dx, y: dy), in: &page)
            document.activePage = page
        }
    }

    // MARK: - Group / Auto Layout / Boolean / Components / Clipboard / Alignment

    func groupSelection() {
        guard !selectedNodeIds.isEmpty else { return }
        commitMutation(label: "Group", theme: currentTheme) {
            var page = document.activePage
            if let gid = CanvasSceneOps.groupSelection(selectedNodeIds, as: .group, name: "Group", in: &page) {
                document.activePage = page
                selectedNodeIds = [gid]
            }
        }
    }

    func ungroupSelection() {
        let targets = CanvasSceneOps.topLevelSelected(selectedNodeIds, in: activePage)
        guard !targets.isEmpty else { return }
        commitMutation(label: "Ungroup", theme: currentTheme) {
            var page = document.activePage
            var released: [UUID] = []
            for id in targets {
                released.append(contentsOf: CanvasSceneOps.ungroupNode(id, in: &page))
            }
            document.activePage = page
            selectedNodeIds = Set(released)
        }
    }

    func wrapSelectionInAutoLayout() {
        guard !selectedNodeIds.isEmpty else { return }
        commitMutation(label: "Auto Layout", theme: currentTheme) {
            var page = document.activePage
            if let fid = CanvasSceneOps.wrapInAutoLayout(selectedNodeIds, in: &page, theme: currentTheme) {
                document.activePage = page
                selectedNodeIds = [fid]
            }
        }
    }

    func applyBoolean(_ op: BooleanOpKind) {
        let top = CanvasSceneOps.topLevelSelected(selectedNodeIds, in: activePage)
        guard top.count >= 2 else { return }
        commitMutation(label: "Boolean \(op.displayTitle)", theme: currentTheme) {
            var page = document.activePage
            if let bid = CanvasSceneOps.createBooleanGroup(op, from: selectedNodeIds, in: &page, theme: currentTheme) {
                document.activePage = page
                selectedNodeIds = [bid]
            }
        }
    }

    func flattenSelection() {
        let top = CanvasSceneOps.topLevelSelected(selectedNodeIds, in: activePage)
        guard !top.isEmpty else { return }
        commitMutation(label: "Flatten Vector", theme: currentTheme) {
            var page = document.activePage
            var nextSel: Set<UUID> = []
            for id in top {
                if let fid = CanvasSceneOps.flattenToVector(id, in: &page, theme: currentTheme) {
                    nextSel.insert(fid)
                }
            }
            document.activePage = page
            selectedNodeIds = nextSel
        }
    }

    func createComponentFromSelection() {
        guard !selectedNodeIds.isEmpty else { return }
        commitMutation(label: "Create Component", theme: currentTheme) {
            var page = document.activePage
            if let mid = CanvasSceneOps.createComponentMaster(from: selectedNodeIds, in: &page) {
                document.activePage = page
                selectedNodeIds = [mid]
            }
        }
    }

    func instantiateComponent(_ masterId: UUID, at position: CanvasPoint? = nil) {
        commitMutation(label: "Insert Instance", theme: currentTheme) {
            var page = document.activePage
            let fallbackPos: CanvasPoint = {
                if let master = page.nodes[masterId] {
                    return CanvasPoint(x: master.frame.maxX + 32, y: master.frame.minY)
                }
                return CanvasPoint(x: 100, y: 100)
            }()
            if let iid = CanvasSceneOps.instantiateComponent(masterId: masterId, at: position ?? fallbackPos, in: &page) {
                document.activePage = page
                selectedNodeIds = [iid]
            }
        }
    }

    func detachSelectedInstance() {
        guard let target = primarySelectedNode, case .componentInstance = target.kind else { return }
        commitMutation(label: "Detach Instance", theme: currentTheme) {
            var page = document.activePage
            if let id = CanvasSceneOps.detachInstance(target.id, in: &page, theme: currentTheme) {
                document.activePage = page
                selectedNodeIds = [id]
            }
        }
    }

    func resetSelectedInstanceOverrides() {
        guard let target = primarySelectedNode, case .componentInstance = target.kind else { return }
        commitMutation(label: "Reset Overrides", theme: currentTheme) {
            var page = document.activePage
            CanvasSceneOps.resetInstanceOverrides(target.id, in: &page)
            document.activePage = page
        }
    }

    func alignSelection(_ alignment: NodeAlignment) {
        guard !selectedNodeIds.isEmpty else { return }
        commitMutation(label: "Align", theme: currentTheme) {
            var page = document.activePage
            CanvasSceneOps.alignNodes(selectedNodeIds, alignment: alignment, in: &page)
            document.activePage = page
        }
    }

    func distributeSelection(_ axis: AutoLayoutAxis) {
        guard selectedNodeIds.count >= 3 else { return }
        commitMutation(label: "Distribute", theme: currentTheme) {
            var page = document.activePage
            CanvasSceneOps.distributeNodes(selectedNodeIds, axis: axis, in: &page)
            document.activePage = page
        }
    }

    func deleteSelection() {
        if let vId = editingVectorNodeId, let ptId = selectedVectorPointId,
           let node = activePage.nodes[vId], case let .vector(vec) = node.kind,
           let sub = vec.subpaths.first(where: { $0.points.contains(where: { $0.id == ptId }) }) {
            commitMutation(label: "Delete Point", theme: currentTheme) {
                var page = document.activePage
                CanvasSceneOps.deleteVectorPoint(nodeId: vId, subpathId: sub.id, pointId: ptId, in: &page)
                document.activePage = page
                selectedVectorPointId = nil
            }
            return
        }
        guard !selectedNodeIds.isEmpty else { return }
        commitMutation(label: "Delete", theme: currentTheme) {
            var page = document.activePage
            CanvasSceneOps.deleteNodes(selectedNodeIds, in: &page)
            document.activePage = page
            selectedNodeIds = []
            editingVectorNodeId = nil
            editingTextNodeId = nil
        }
    }

    func duplicateSelection() {
        guard !selectedNodeIds.isEmpty else { return }
        commitMutation(label: "Duplicate", theme: currentTheme) {
            var page = document.activePage
            let created = CanvasSceneOps.duplicateNodes(selectedNodeIds, offset: CanvasPoint(x: 24, y: 24), in: &page)
            document.activePage = page
            selectedNodeIds = Set(created)
        }
    }

    func copySelection() {
        let page = activePage
        let top = CanvasSceneOps.topLevelSelected(selectedNodeIds, in: page)
        clipboardNodes = top.compactMap { page.nodes[$0] }
    }

    func pasteClipboard() {
        guard !clipboardNodes.isEmpty else { return }
        commitMutation(label: "Paste", theme: currentTheme) {
            var page = document.activePage
            var pastedIds: [UUID] = []
            for item in clipboardNodes {
                var copy = item
                copy.id = UUID()
                copy.parentId = nil
                copy.childIds = []
                copy.frame.x += 24
                copy.frame.y += 24
                CanvasSceneOps.insertNode(copy, into: nil, at: nil, in: &page)
                pastedIds.append(copy.id)
            }
            document.activePage = page
            selectedNodeIds = Set(pastedIds)
        }
    }

    // MARK: - Layer Tree & Inspector Updates

    func reorderLayer(nodeId: UUID, delta: Int) {
        commitMutation(label: "Reorder Layer", theme: currentTheme) {
            var page = document.activePage
            CanvasSceneOps.reorderLayer(nodeId: nodeId, delta: delta, in: &page)
            document.activePage = page
        }
    }

    func reparentLayer(nodeId: UUID, newParentId: UUID?, index: Int? = nil) {
        commitMutation(label: "Move Layer", theme: currentTheme) {
            var page = document.activePage
            CanvasSceneOps.reparentNodes([nodeId], to: newParentId, at: index, in: &page)
            document.activePage = page
        }
    }

    func toggleVisibility(_ id: UUID) {
        commitMutation(label: "Toggle Visibility", theme: currentTheme) {
            var page = document.activePage
            guard var node = page.nodes[id] else { return }
            node.visible.toggle()
            page.nodes[id] = node
            document.activePage = page
        }
    }

    func toggleLock(_ id: UUID) {
        commitMutation(label: "Toggle Lock", theme: currentTheme) {
            var page = document.activePage
            guard var node = page.nodes[id] else { return }
            node.locked.toggle()
            page.nodes[id] = node
            document.activePage = page
        }
    }

    func renameNode(_ id: UUID, name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        commitMutation(label: "Rename Layer", theme: currentTheme) {
            var page = document.activePage
            guard var node = page.nodes[id] else { return }
            node.name = trimmed
            page.nodes[id] = node
            document.activePage = page
        }
    }

    func updateSelectedNodes(
        _ label: String,
        coalesceKey: String? = nil,
        mutate: (inout CanvasNode) -> Void
    ) {
        guard !selectedNodeIds.isEmpty else { return }
        commitMutation(label: label, coalesceKey: coalesceKey, theme: currentTheme) {
            var page = document.activePage
            for id in selectedNodeIds {
                if var node = page.nodes[id] {
                    mutate(&node)
                    page.nodes[id] = node
                }
            }
            document.activePage = page
        }
    }

    func updateTextContent(nodeId: UUID, text: String) {
        commitMutation(label: "Edit Text", theme: currentTheme) {
            var page = document.activePage
            guard var node = page.nodes[nodeId], case var .text(data) = node.kind else { return }
            data.content = text
            node.kind = .text(data)
            page.nodes[nodeId] = node
            document.activePage = page
        }
    }

    // MARK: - Vector Node Edit Mode

    func enterVectorEditMode(_ id: UUID) {
        guard let node = activePage.nodes[id] else { return }
        switch node.kind {
        case .vector:
            editingVectorNodeId = id
            selectedNodeIds = [id]
            selectedVectorPointId = nil
        case .rectangle, .ellipse, .polygon, .line, .boolean:
            // Flatten shape transparently or let user edit after explicit flatten; here we flatten shapes on double-click into vector edit
            commitMutation(label: "Convert to Editable Vector", theme: currentTheme) {
                var page = document.activePage
                if let fid = CanvasSceneOps.flattenToVector(id, in: &page, theme: currentTheme) {
                    document.activePage = page
                    selectedNodeIds = [fid]
                    editingVectorNodeId = fid
                    selectedVectorPointId = nil
                }
            }
        default:
            break
        }
    }

    func exitVectorEditMode() {
        editingVectorNodeId = nil
        selectedVectorPointId = nil
    }

    func moveVectorPoint(nodeId: UUID, subpathId: UUID, pointId: UUID, newLocalPos: CanvasPoint, coalesceKey: String) {
        isDragging = true
        commitMutation(label: "Move Vector Point", coalesceKey: coalesceKey, theme: currentTheme) {
            var page = document.activePage
            CanvasSceneOps.updateVectorPoint(
                nodeId: nodeId,
                subpathId: subpathId,
                pointId: pointId,
                position: newLocalPos,
                in: &page
            )
            document.activePage = page
        }
    }

    func moveVectorHandle(nodeId: UUID, subpathId: UUID, pointId: UUID, isOutHandle: Bool, newOffset: CanvasPoint, coalesceKey: String) {
        isDragging = true
        commitMutation(label: "Edit Bezier Handle", coalesceKey: coalesceKey, theme: currentTheme) {
            var page = document.activePage
            if isOutHandle {
                CanvasSceneOps.updateVectorPoint(nodeId: nodeId, subpathId: subpathId, pointId: pointId, handleOut: .some(newOffset), in: &page)
            } else {
                CanvasSceneOps.updateVectorPoint(nodeId: nodeId, subpathId: subpathId, pointId: pointId, handleIn: .some(newOffset), in: &page)
            }
            document.activePage = page
        }
    }

    func insertPointOnActiveVector(subpathId: UUID, segmentIndex: Int, t: Double) {
        guard let nodeId = editingVectorNodeId else { return }
        commitMutation(label: "Insert Point", theme: currentTheme) {
            var page = document.activePage
            let newPt = CanvasSceneOps.insertPointOnSegment(nodeId: nodeId, subpathId: subpathId, segmentIndex: segmentIndex, t: t, in: &page)
            document.activePage = page
            selectedVectorPointId = newPt
        }
    }

    func setSelectedVectorHandleMode(_ mode: HandleMode) {
        guard let vId = editingVectorNodeId, let pId = selectedVectorPointId,
              let node = activePage.nodes[vId], case let .vector(vec) = node.kind,
              let sub = vec.subpaths.first(where: { $0.points.contains(where: { $0.id == pId }) }) else {
            return
        }
        commitMutation(label: "Change Handle Mode", theme: currentTheme) {
            var page = document.activePage
            if mode == .sharp {
                CanvasSceneOps.updateVectorPoint(nodeId: vId, subpathId: sub.id, pointId: pId, handleIn: .some(nil), handleOut: .some(nil), handleMode: .sharp, in: &page)
            } else {
                var hOut = sub.points.first(where: { $0.id == pId })?.handleOut
                var hIn = sub.points.first(where: { $0.id == pId })?.handleIn
                if hOut == nil && hIn == nil {
                    hOut = CanvasPoint(x: 24, y: 0)
                    hIn = CanvasPoint(x: -24, y: 0)
                } else if hOut == nil, let hin = hIn {
                    hOut = CanvasPoint(x: -hin.x, y: -hin.y)
                } else if hIn == nil, let hout = hOut {
                    hIn = CanvasPoint(x: -hout.x, y: -hout.y)
                }
                CanvasSceneOps.updateVectorPoint(nodeId: vId, subpathId: sub.id, pointId: pId, handleIn: .some(hIn), handleOut: .some(hOut), handleMode: mode, in: &page)
            }
            document.activePage = page
        }
    }

    func toggleActiveVectorClosed() {
        guard let vId = editingVectorNodeId ?? selectedNodeIds.first else { return }
        commitMutation(label: "Toggle Closed Path", theme: currentTheme) {
            var page = document.activePage
            guard var node = page.nodes[vId], case var .vector(vec) = node.kind, !vec.subpaths.isEmpty else { return }
            vec.subpaths[0].isClosed.toggle()
            node.kind = .vector(vec)
            page.nodes[vId] = node
            document.activePage = page
        }
    }

    // MARK: - Internal Pipeline

    func recomputeLayout(theme: ResolvedStudioTheme?) {
        var page = document.activePage
        AutoLayoutEngine.layoutPage(&page, theme: theme)
        document.activePage = page
    }

    private func commitMutation(
        label: String,
        coalesceKey: String? = nil,
        theme: ResolvedStudioTheme?,
        _ block: () -> Void
    ) {
        history.pushBeforeChange(document, label: label, coalesceKey: coalesceKey)
        block()
        var page = document.activePage
        AutoLayoutEngine.layoutPage(&page, theme: theme)
        document.activePage = page
        document.revision += 1
        document.updatedAt = CanvasDocument.isoNow()
        markDirtyAndScheduleSave()
    }

    private func markDirtyAndScheduleSave() {
        isDirty = true
        if !isStandaloneMode, onSaveProjectCanvas != nil {
            saveDebounceTask?.cancel()
            saveDebounceTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(260))
                guard !Task.isCancelled, let self else { return }
                if let data = try? self.encodedDocumentData() {
                    self.onSaveProjectCanvas?(data)
                    self.isDirty = false
                    self.lastSavedLabel = "동기화됨"
                }
            }
        }
    }

    private func normalizedCreatedRect(tool: CanvasTool, rect: CanvasRect) -> CanvasRect {
        let std = rect.standardized
        if std.width < 6 && std.height < 6 {
            switch tool {
            case .frame:
                let s = activeFramePreset.defaultSize
                return CanvasRect(x: std.x - s.width / 2, y: std.y - s.height / 2, width: s.width, height: s.height)
            case .text:
                return CanvasRect(x: std.x, y: std.y, width: 180, height: 32)
            case .line:
                return CanvasRect(x: std.x, y: std.y, width: 160, height: 0)
            default:
                return CanvasRect(x: std.x - 60, y: std.y - 48, width: 120, height: 96)
            }
        }
        return std
    }

    private func findEnclosingContainer(for worldRect: CanvasRect, in page: CanvasPage) -> UUID? {
        let center = CanvasPoint(x: worldRect.midX, y: worldRect.midY)
        for rootId in page.rootNodeIds.reversed() {
            guard let root = page.nodes[rootId], root.visible, !root.locked else { continue }
            switch root.kind {
            case .frame, .componentMaster:
                let wr = CanvasSceneOps.worldRect(of: rootId, in: page)
                if wr.contains(center) {
                    return rootId
                }
            default:
                break
            }
        }
        return nil
    }

    private func toLocalOrigin(worldOrigin: CanvasPoint, parentId: UUID?, in page: CanvasPage) -> CanvasPoint {
        guard let parentId else { return worldOrigin }
        let inv = CanvasSceneOps.worldTransform(of: parentId, in: page).inverted()
        return CanvasPoint(worldOrigin.cgPoint.applying(inv))
    }
}
