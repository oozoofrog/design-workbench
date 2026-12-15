#if os(macOS)
import AppKit
import Foundation
import Observation
import Swiftal

// Pure-Metal Layers sidebar (Swiftal v0.7.0): Pages, Components and the Layers tree. Replaces
// `LayersSidebarView` on macOS. Rendered by a `SwiftalHostView` on the shared `SwiftalMetalContext`.

// MARK: - Model

struct LayersSidebarModel: Sendable, Equatable {
    struct PageRow: Sendable, Equatable, Identifiable {
        var id: UUID
        var name: String
        var isActive: Bool
    }

    var documentName: String
    var pages: [PageRow]
    var components: [CanvasPageSummary]
    var layers: [CanvasLayerRow]
    var selectedNodeIds: Set<UUID>

    static let empty = LayersSidebarModel(documentName: "", pages: [], components: [], layers: [], selectedNodeIds: [])

    static func make(chrome: CanvasChromeSnapshot) -> LayersSidebarModel {
        LayersSidebarModel(
            documentName: chrome.documentName,
            pages: chrome.pages.map { PageRow(id: $0.id, name: $0.name, isActive: $0.id == chrome.activePageId) },
            components: chrome.components,
            layers: chrome.layers,
            selectedNodeIds: chrome.selectedNodeIds
        )
    }

    /// Same rows as `StudioViewStateBridge`'s chrome snapshot, read straight from the editor (observation-tracked).
    @MainActor
    static func make(editor: CanvasEditorStore) -> LayersSidebarModel {
        let document = editor.document
        let page = editor.activePage
        var rows: [CanvasLayerRow] = []
        func visit(_ ids: [UUID], depth: Int) {
            for id in ids.reversed() {
                guard let node = page.nodes[id] else { continue }
                rows.append(CanvasLayerRow(
                    id: id, name: node.name, systemImage: node.kind.systemImage, depth: depth,
                    visible: node.visible, locked: node.locked, hasChildren: !node.childIds.isEmpty
                ))
                visit(node.childIds, depth: depth + 1)
            }
        }
        visit(page.rootNodeIds, depth: 0)
        return LayersSidebarModel(
            documentName: document.name,
            pages: document.pages.map { PageRow(id: $0.id, name: $0.name, isActive: $0.id == document.activePageId) },
            components: editor.componentMasters.map { CanvasPageSummary(id: $0.id, name: $0.name) },
            layers: rows,
            selectedNodeIds: editor.selectedNodeIds
        )
    }

    /// SF Symbols this model draws (registered as textures before display).
    var symbolNames: Set<String> {
        var names: Set<String> = ["plus", "doc.plaintext", "diamond", "eye", "eye.slash", "lock.fill", "lock.open"]
        for row in layers { names.insert(row.systemImage) }
        return names
    }
}

enum LayersSidebarAction: Sendable {
    case addPage
    case selectPage(UUID)
    case pageMenu(UUID, Point2D)
    case instantiateComponent(UUID)
    case selectLayer(UUID)
    case toggleVisibility(UUID)
    case toggleLock(UUID)
}

// MARK: - View

struct SwiftalLayersSidebarView: SwiftalView {
    static let scrollID = "layers.scroll"

    let model: LayersSidebarModel
    let send: @Sendable (LayersSidebarAction) -> Void

    var body: some SwiftalView {
        let model = self.model
        let send = self.send
        return VStack(alignment: .leading, spacing: 0) {
            Self.sectionHeader("Pages") {
                SwiftalCanvasStageView.iconButton("plus", label: "새 페이지 추가") { send(.addPage) }
            }
            VStack(alignment: .leading, spacing: 2) {
                ForEach(model.pages) { page in
                    Self.pageRow(page, send: send)
                }
            }
            .padding(EdgeInsets(top: 0, leading: 6, bottom: 8, trailing: 6))

            Self.divider()

            if !model.components.isEmpty {
                Self.sectionHeader("Components") { EmptyView() }
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(model.components) { component in
                        Self.componentRow(component, send: send)
                    }
                }
                .padding(EdgeInsets(top: 0, leading: 6, bottom: 8, trailing: 6))
                Self.divider()
            }

            Self.sectionHeader("Layers") {
                Text("\(model.layers.count)")
                    .font(FontSpec(size: 10, weight: .medium, monospacedDigits: true))
                    .foregroundColor(SwiftalStudioPalette.secondaryText)
            }
            ScrollView(.vertical, id: Self.scrollID) {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(model.layers) { row in
                        Self.layerRow(row, selected: model.selectedNodeIds.contains(row.id), send: send)
                    }
                    if model.layers.isEmpty {
                        Text("레이어가 없습니다")
                            .font(FontSpec(size: 11))
                            .foregroundColor(SwiftalStudioPalette.secondaryText)
                            .padding(horizontal: 12, vertical: 10)
                    }
                }
                .padding(EdgeInsets(top: 0, leading: 6, bottom: 12, trailing: 6))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    static func sectionHeader<Trailing: SwiftalView>(_ title: String, @ViewBuilder trailing: () -> Trailing) -> AnySwiftalView {
        AnySwiftalView(HStack(spacing: 6) {
            Text(title)
                .font(FontSpec(size: 11, weight: .semibold))
                .foregroundColor(SwiftalStudioPalette.secondaryText)
            Spacer()
            trailing()
        }
        .padding(EdgeInsets(top: 10, leading: 12, bottom: 4, trailing: 8))
        .frame(height: 36))
    }

    static func divider() -> AnySwiftalView {
        AnySwiftalView(RoundedRect(cornerRadius: 0, fill: SwiftalStudioPalette.border)
            .frame(height: 1))
    }

    static func icon(_ symbol: String, tint: ColorRGBA, size: Float = 13) -> AnySwiftalView {
        AnySwiftalView(ImageView(textureKey: SwiftalSymbolTextures.key(symbol), contentMode: .fit, tint: tint)
            .frame(width: size, height: size))
    }

    static func pageRow(_ page: LayersSidebarModel.PageRow, send: @escaping @Sendable (LayersSidebarAction) -> Void) -> AnySwiftalView {
        let id = page.id
        return AnySwiftalView(HStack(spacing: 8) {
            icon("doc.plaintext", tint: page.isActive ? SwiftalStudioPalette.accent : SwiftalStudioPalette.secondaryText)
            Text(page.name, lineLimit: 1)
                .font(FontSpec(size: 12, weight: page.isActive ? .semibold : .regular))
                .foregroundColor(SwiftalStudioPalette.text)
            Spacer()
        }
        .padding(horizontal: 8, vertical: 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(page.isActive ? SwiftalStudioPalette.accent.opacity(0.18) : .clear, cornerRadius: 6)
        .onTap { send(.selectPage(id)) }
        .onRightClick { point, _ in send(.pageMenu(id, point)) }
        .accessibility(identifier: "layers.page.\(id.uuidString)", label: page.name, isSelected: page.isActive,
                       pressAction: { send(.selectPage(id)) }))
    }

    static func componentRow(_ component: CanvasPageSummary, send: @escaping @Sendable (LayersSidebarAction) -> Void) -> AnySwiftalView {
        let id = component.id
        return AnySwiftalView(HStack(spacing: 8) {
            icon("diamond", tint: SwiftalStudioPalette.component)
            Text(component.name, lineLimit: 1)
                .font(FontSpec(size: 12))
                .foregroundColor(SwiftalStudioPalette.text)
            Spacer()
            Text("Insert")
                .font(FontSpec(size: 10, weight: .semibold))
                .foregroundColor(SwiftalStudioPalette.component)
        }
        .padding(horizontal: 8, vertical: 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SwiftalStudioPalette.component.opacity(0.08), cornerRadius: 6)
        .onTap { send(.instantiateComponent(id)) }
        .accessibility(identifier: "layers.component.\(id.uuidString)", label: "Insert \(component.name)",
                       pressAction: { send(.instantiateComponent(id)) }))
    }

    static func layerRow(_ row: CanvasLayerRow, selected: Bool, send: @escaping @Sendable (LayersSidebarAction) -> Void) -> AnySwiftalView {
        let id = row.id
        let textColor = row.visible ? SwiftalStudioPalette.text : SwiftalStudioPalette.secondaryText
        return AnySwiftalView(HStack(spacing: 4) {
            HStack(spacing: 6) {
                icon(row.systemImage, tint: selected ? .white : SwiftalStudioPalette.secondaryText, size: 12)
                Text(row.name, lineLimit: 1)
                    .font(FontSpec(size: 12, weight: row.hasChildren ? .medium : .regular))
                    .foregroundColor(textColor)
                Spacer()
            }
            .padding(EdgeInsets(top: 4, leading: 8 + Float(row.depth) * 14, bottom: 4, trailing: 4))
            .frame(maxWidth: .infinity, alignment: .leading)
            .onTap { send(.selectLayer(id)) }
            .accessibility(identifier: "layers.row.\(id.uuidString)", label: row.name, isSelected: selected,
                           pressAction: { send(.selectLayer(id)) })

            icon(row.visible ? "eye" : "eye.slash", tint: row.visible ? SwiftalStudioPalette.secondaryText : SwiftalStudioPalette.danger, size: 12)
                .frame(width: 22, height: 22)
                .onTap { send(.toggleVisibility(id)) }
                .accessibility(label: row.visible ? "Hide \(row.name)" : "Show \(row.name)",
                               pressAction: { send(.toggleVisibility(id)) })

            icon(row.locked ? "lock.fill" : "lock.open", tint: row.locked ? SwiftalStudioPalette.text : SwiftalStudioPalette.secondaryText.opacity(0.6), size: 11)
                .frame(width: 22, height: 22)
                .onTap { send(.toggleLock(id)) }
                .accessibility(label: row.locked ? "Unlock \(row.name)" : "Lock \(row.name)",
                               pressAction: { send(.toggleLock(id)) })
        }
        .padding(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 4))
        .background(selected ? SwiftalStudioPalette.selection.opacity(0.55) : .clear, cornerRadius: 5)
        .opacity(row.visible ? 1 : 0.6))
    }
}

// MARK: - View controller

/// Pure-Metal Layers sidebar (Pages · Components · Layers tree).
@MainActor
final class SwiftalLayersSidebarViewController: NSViewController {
    let store: StudioAppStore
    let bridge: StudioViewStateBridge

    var editor: CanvasEditorStore { bridge.canvasEditor }

    private(set) var hostView: SwiftalHostView?
    private(set) var model: LayersSidebarModel = .empty
    private let modelSignal = Signal(LayersSidebarModel.empty)
    private var observationGeneration = 0

    init(store: StudioAppStore, bridge: StudioViewStateBridge) {
        self.store = store
        self.bridge = bridge
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func loadView() {
        let signal = modelSignal
        let send = makeSend()
        do {
            let host = try SwiftalHostView(clearColor: SwiftalStudioPalette.panel, context: SwiftalMetalContext.shared()) {
                SwiftalLayersSidebarView(model: signal.value, send: send)
            }
            host.acceptsFirstMouseClick = true
            host.setAccessibilityIdentifier("layers.sidebar.host")
            hostView = host
            view = host
        } catch {
            view = SwiftalCanvasStageViewController.fallbackView(message: "Metal을 사용할 수 없습니다.\n\(error.localizedDescription)")
        }
        view.frame = NSRect(x: 0, y: 0, width: 260, height: 600)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        refreshAndObserve()
    }

    /// Applies the bridge's latest chrome snapshot.
    func update(_ chrome: CanvasChromeSnapshot) {
        publish(LayersSidebarModel.make(chrome: chrome))
    }

    private func refreshAndObserve() {
        observationGeneration &+= 1
        let token = observationGeneration
        withObservationTracking {
            publish(LayersSidebarModel.make(editor: editor))
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, token == self.observationGeneration else { return }
                self.refreshAndObserve()
            }
        }
    }

    private func publish(_ next: LayersSidebarModel) {
        if let host = hostView {
            SwiftalSymbolTextures.ensure(next.symbolNames, in: host.textures)
        }
        guard next != model else { return }
        model = next
        modelSignal.value = next
    }

    private func makeSend() -> @Sendable (LayersSidebarAction) -> Void {
        { [weak self] action in
            MainActor.assumeIsolated { self?.perform(action) }
        }
    }

    /// Executes a sidebar action against the canvas editor (exposed for tests).
    func perform(_ action: LayersSidebarAction) {
        switch action {
        case .addPage:
            editor.addPage()
        case let .selectPage(id):
            editor.selectPage(id)
        case let .pageMenu(id, point):
            presentPageMenu(id, at: point)
        case let .instantiateComponent(id):
            editor.instantiateComponent(id)
        case let .selectLayer(id):
            let extend = NSEvent.modifierFlags.contains(.shift) || NSEvent.modifierFlags.contains(.command)
            if extend {
                if editor.selectedNodeIds.contains(id) {
                    editor.selectedNodeIds.remove(id)
                } else {
                    editor.selectedNodeIds.insert(id)
                }
            } else {
                editor.selectedNodeIds = [id]
            }
        case let .toggleVisibility(id):
            editor.toggleVisibility(id)
        case let .toggleLock(id):
            editor.toggleLock(id)
        }
    }

    private func presentPageMenu(_ id: UUID, at point: Point2D) {
        guard let host = hostView else { return }
        let editor = self.editor
        let menu = NSMenu(title: "Page")
        menu.autoenablesItems = false
        menu.addItem(SwiftalClosureMenuItem("Select Page") { editor.selectPage(id) })
        menu.addItem(SwiftalClosureMenuItem("Delete Page", enabled: editor.document.pages.count > 1) { editor.deletePage(id) })
        menu.popUp(positioning: nil, at: NSPoint(x: CGFloat(point.x), y: host.bounds.height - CGFloat(point.y)), in: host)
    }
}
#endif
