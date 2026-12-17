#if os(macOS)
import AppKit
import Observation

/// Main window: native toolbar + `NSSplitViewController` (Sidebar | Center Stage | Inspector).
///
/// Every pane is a pure-Metal Swiftal (or plain AppKit) controller hosted in a `StudioPaneContainerViewController`
/// that swaps its single child as the shell changes. The window owns all six `StudioViewStateBridge` callbacks and
/// fans each snapshot out to the panes that render it.
@MainActor
final class StudioWindowController: NSWindowController, NSToolbarDelegate, NSWindowDelegate, NSMenuDelegate {
    private enum Item {
        static let projectBrowser = NSToolbarItem.Identifier("studio.projectBrowser")
        static let stage = NSToolbarItem.Identifier("studio.stage")
        static let grayscale = NSToolbarItem.Identifier("studio.grayscale")
        static let status = NSToolbarItem.Identifier("studio.status")
        static let inspector = NSToolbarItem.Identifier("studio.inspector")
    }

    private static let designStages: [CenterStageMode] = [.draw, .specimen, .draft, .scene3D]
    private var toolbarStages = StudioWindowController.designStages

    private let store: StudioAppStore
    private let bridge: StudioViewStateBridge
    private let actions: MacStudioActions

    private let splitController = StudioSplitViewController()
    private let sidebarItem: NSSplitViewItem
    private let centerItem: NSSplitViewItem
    private let inspectorItem: NSSplitViewItem

    private var stageGroup: NSToolbarItemGroup?
    private var projectBrowserItem: NSToolbarItem?
    private var grayscaleItem: NSToolbarItem?
    private var statusItem: NSMenuToolbarItem?
    private var inspectorToolbarItem: NSToolbarItem?
    private var lastShell: StudioShellSnapshot?
    private var windowClosed = false

    // MARK: Pane containers

    enum SidebarContent: Equatable { case layers, projects }
    enum CenterContent: Equatable {
        case projectBrowser, canvas, specimen, draft, scene3D
        case nativePreview(projectDirectory: String)
    }
    enum InspectorContent: Equatable { case canvas, stage, empty }

    let sidebarContainer = StudioPaneContainerViewController(identifier: "studio.sidebar")
    let centerContainer = StudioPaneContainerViewController(identifier: "studio.centerStage")
    let inspectorContainer = StudioPaneContainerViewController(identifier: "studio.inspector")

    private(set) var sidebarContent: SidebarContent?
    private(set) var centerContent: CenterContent?
    private(set) var inspectorContent: InspectorContent?

    // Pane controllers are created on first use and kept, so switching back preserves their state.
    private(set) var projectSidebarVC: SwiftalProjectSidebarViewController?
    private(set) var layersSidebarVC: SwiftalLayersSidebarViewController?
    private(set) var projectBrowserVC: SwiftalProjectBrowserViewController?
    private(set) var canvasStageVC: SwiftalCanvasStageViewController?
    private(set) var specimenVC: SwiftalSpecimenViewController?
    private(set) var draftStageVC: SwiftalDraftStageViewController?
    private(set) var scene3DVC: Scene3DMetalViewController?
    private(set) var canvasInspectorVC: SwiftalCanvasInspectorViewController?
    /// Inspector for the Specimen / Draft / 3D stages.
    private(set) var stageInspectorVC: SwiftalInspectorViewController?
    /// Separate instance for the Canvas inspector's `Tokens` tab, so no controller ever has two parents.
    private(set) var tokensInspectorVC: SwiftalInspectorViewController?
    private(set) var pairingSheet: SwiftalPairingSheetController?
    private lazy var emptyInspectorVC = StudioPlaceholderViewController(message: "")
    private var storeObservationGeneration = 0

    init(store: StudioAppStore, bridge: StudioViewStateBridge, actions: MacStudioActions) {
        self.store = store
        self.bridge = bridge
        self.actions = actions

        let sidebarVC = sidebarContainer
        let centerVC = centerContainer
        let inspectorVC = inspectorContainer

        sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebarVC)
        sidebarItem.minimumThickness = 200
        sidebarItem.maximumThickness = 360
        sidebarItem.canCollapse = true
        centerItem = NSSplitViewItem(viewController: centerVC)
        centerItem.minimumThickness = 420
        inspectorItem = NSSplitViewItem(inspectorWithViewController: inspectorVC)
        inspectorItem.minimumThickness = 300
        inspectorItem.maximumThickness = 400
        inspectorItem.canCollapse = true

        splitController.addSplitViewItem(sidebarItem)
        splitController.addSplitViewItem(centerItem)
        splitController.addSplitViewItem(inspectorItem)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Design Studio"
        window.minSize = NSSize(width: 960, height: 600)
        window.isReleasedWhenClosed = false
        window.toolbarStyle = .unified
        window.contentViewController = splitController
        window.setFrameAutosaveName("DesignStudioMainWindow")
        window.center()
        super.init(window: window)

        window.delegate = self
        let toolbar = NSToolbar(identifier: "DesignStudioToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        window.toolbar = toolbar

        splitController.onDividerChange = { [weak self] in self?.syncVisibilityToStore() }
        actions.centerStageSize = { [weak self] in
            self?.centerContainer.view.bounds.size ?? .zero
        }
        actions.presentExport = { [weak self] in self?.presentExport() }
        connectBridge()
        apply(bridge.shell)
        observeStoreExtras()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func windowWillClose(_ notification: Notification) {
        windowClosed = true
        if case .nativePreview = centerContent {
            centerContainer.show(StudioPlaceholderViewController(message: ""))
            centerContent = nil
        }
    }

    override func showWindow(_ sender: Any?) {
        if windowClosed {
            windowClosed = false
            apply(bridge.shell)
        }
        super.showWindow(sender)
    }

    /// Mirrors a shell snapshot into the toolbar, title and split-view collapse state.
    func apply(_ shell: StudioShellSnapshot) {
        lastShell = shell
        window?.title = shell.windowTitle
        window?.subtitle = shell.activeProjectName == nil ? "" : (shell.activeProjectDir ?? "")

        // Keep the original icon group on ordinary projects. On code-enabled projects
        // name the available stages explicitly, including the app itself.
        let stages = shell.availableStages.contains(.nativePreview) ? shell.availableStages : Self.designStages
        if stages != toolbarStages {
            toolbarStages = stages
            if let toolbar = window?.toolbar,
               let index = toolbar.items.firstIndex(where: { $0.itemIdentifier == Item.stage }) {
                toolbar.removeItem(at: index)
                toolbar.insertItem(withItemIdentifier: Item.stage, at: index)
            }
        }
        if let stageGroup {
            let hasWorkspace = shell.hasSession
            if let index = stages.firstIndex(of: shell.stage), stageGroup.selectedIndex != index {
                stageGroup.selectedIndex = index
            }
            for (index, stage) in stages.enumerated() where index < stageGroup.subitems.count {
                stageGroup.subitems[index].isEnabled = hasWorkspace && shell.availableStages.contains(stage)
            }
            stageGroup.isEnabled = hasWorkspace
        }
        projectBrowserItem?.isEnabled = !shell.isProjectBrowser
        let isNative = shell.stage == .nativePreview
        grayscaleItem?.isEnabled = shell.hasSession && shell.stage != .scene3D && !isNative
        grayscaleItem?.image = symbol(
            shell.grayscaleSilhouette ? "circle.lefthalf.filled.inverse" : "circle.lefthalf.filled",
            "흑백 실루엣"
        )
        grayscaleItem?.toolTip = "흑백 와이어프레임 실루엣 테스트: 색상·서체를 제거해 구조 차이만 비교"
        statusItem?.title = shell.connectionLabel
        statusItem?.image = symbol(Self.connectionSymbol(for: shell), shell.connectionLabel)
        inspectorToolbarItem?.isEnabled = !shell.isProjectBrowser && !isNative

        let showChrome = !shell.isProjectBrowser
        setCollapsed(sidebarItem, !(showChrome && shell.isLayersSidebarVisible))
        setCollapsed(inspectorItem, !(showChrome && !isNative && shell.isInspectorVisible))

        swapPanes(for: shell)
        projectSidebarVC?.update(shell)
        projectBrowserVC?.update(shell)
        refreshStages()
    }

    // MARK: Pane routing

    static func sidebarContent(for shell: StudioShellSnapshot) -> SidebarContent {
        isCanvasActive(shell) ? .layers : .projects
    }

    static func centerContent(for shell: StudioShellSnapshot) -> CenterContent {
        if shell.isProjectBrowser { return .projectBrowser }
        if shell.stage == .draw || shell.isStandaloneCanvas { return .canvas }
        switch shell.stage {
        case .nativePreview:
            guard shell.hasSession, !shell.isSamplePreview, shell.availableStages.contains(.nativePreview),
                  let directory = shell.activeProjectDir else { return .specimen }
            return .nativePreview(projectDirectory: directory)
        case .specimen: return .specimen
        case .draft: return .draft
        case .scene3D: return .scene3D
        case .draw: return .canvas
        }
    }

    static func inspectorContent(for shell: StudioShellSnapshot) -> InspectorContent {
        if isCanvasActive(shell) { return .canvas }
        if shell.stage == .nativePreview { return .empty }
        return shell.hasSession ? .stage : .empty
    }

    private static func isCanvasActive(_ shell: StudioShellSnapshot) -> Bool {
        (shell.hasSession && shell.stage == .draw) || shell.isStandaloneCanvas
    }

    private func swapPanes(for shell: StudioShellSnapshot) {
        let sidebar = Self.sidebarContent(for: shell)
        if sidebar != sidebarContent {
            sidebarContent = sidebar
            switch sidebar {
            case .layers: sidebarContainer.show(makeLayersSidebar())
            case .projects: sidebarContainer.show(makeProjectSidebar())
            }
        }

        let center = Self.centerContent(for: shell)
        if center != centerContent {
            if windowClosed, case .nativePreview = center { return }
            centerContent = center
            switch center {
            case .projectBrowser: centerContainer.show(makeProjectBrowser())
            case .canvas: centerContainer.show(makeCanvasStage())
            case .specimen: centerContainer.show(makeSpecimen())
            case .draft: centerContainer.show(makeDraftStage())
            case .scene3D: centerContainer.show(makeScene3D())
            case .nativePreview(let directory):
                // The container is the only owner. Swapping projects or stages drops the live Metal host.
                centerContainer.show(NativePreviewStage(projectDirectory: directory))
            }
        }

        let inspector = Self.inspectorContent(for: shell)
        if inspector != inspectorContent {
            inspectorContent = inspector
            switch inspector {
            case .canvas: inspectorContainer.show(makeCanvasInspector())
            case .stage: inspectorContainer.show(makeStageInspector())
            case .empty: inspectorContainer.show(emptyInspectorVC)
            }
        }
    }

    // MARK: Pane factories (each seeds the new pane with the bridge's current snapshots)

    private func makeProjectSidebar() -> SwiftalProjectSidebarViewController {
        if let projectSidebarVC { return projectSidebarVC }
        let controller = SwiftalProjectSidebarViewController(store: store, bridge: bridge)
        controller.update(bridge.shell)
        projectSidebarVC = controller
        return controller
    }

    private func makeLayersSidebar() -> SwiftalLayersSidebarViewController {
        if let layersSidebarVC { return layersSidebarVC }
        let controller = SwiftalLayersSidebarViewController(store: store, bridge: bridge)
        layersSidebarVC = controller
        return controller
    }

    private func makeProjectBrowser() -> SwiftalProjectBrowserViewController {
        if let projectBrowserVC { return projectBrowserVC }
        let controller = SwiftalProjectBrowserViewController(store: store, bridge: bridge)
        controller.update(bridge.shell)
        projectBrowserVC = controller
        return controller
    }

    private func makeCanvasStage() -> SwiftalCanvasStageViewController {
        if let canvasStageVC { return canvasStageVC }
        let controller = SwiftalCanvasStageViewController(store: store, bridge: bridge)
        canvasStageVC = controller
        return controller
    }

    private func makeSpecimen() -> SwiftalSpecimenViewController {
        if let specimenVC { return specimenVC }
        let controller = SwiftalSpecimenViewController(store: store, bridge: bridge)
        controller.update(bridge.specimen)
        specimenVC = controller
        return controller
    }

    private func makeDraftStage() -> SwiftalDraftStageViewController {
        if let draftStageVC { return draftStageVC }
        let controller = SwiftalDraftStageViewController(store: store, bridge: bridge)
        draftStageVC = controller
        return controller
    }

    private func makeScene3D() -> Scene3DMetalViewController {
        if let scene3DVC { return scene3DVC }
        let controller = Scene3DMetalViewController()
        scene3DVC = controller
        return controller
    }

    private func makeCanvasInspector() -> SwiftalCanvasInspectorViewController {
        if let canvasInspectorVC { return canvasInspectorVC }
        let controller = SwiftalCanvasInspectorViewController(
            store: store,
            bridge: bridge,
            tokensContentProvider: { [weak self] in
                self?.makeTokensInspector() ?? StudioPlaceholderViewController(message: "")
            }
        )
        controller.update(bridge.canvasChrome)
        canvasInspectorVC = controller
        return controller
    }

    private func makeStageInspector() -> SwiftalInspectorViewController {
        if let stageInspectorVC { return stageInspectorVC }
        let controller = makeInspectorPane()
        stageInspectorVC = controller
        return controller
    }

    private func makeTokensInspector() -> SwiftalInspectorViewController {
        if let tokensInspectorVC { return tokensInspectorVC }
        let controller = makeInspectorPane()
        tokensInspectorVC = controller
        return controller
    }

    private func makeInspectorPane() -> SwiftalInspectorViewController {
        let controller = SwiftalInspectorViewController(store: store, bridge: bridge)
        controller.onDialsPreview = { [weak self] dials in self?.previewDials(dials) }
        controller.update(bridge.inspector)
        return controller
    }

    // MARK: Bridge fan-out

    /// Owns all six bridge callbacks. Panes never subscribe to the bridge themselves (it has one slot per channel).
    private func connectBridge() {
        bridge.onShellChange = { [weak self] shell in self?.apply(shell) }
        bridge.onInspectorChange = { [weak self] snapshot in
            guard let self else { return }
            stageInspectorVC?.update(snapshot)
            tokensInspectorVC?.update(snapshot)
            refreshStages()
        }
        bridge.onSpecimenChange = { [weak self] snapshot in self?.specimenVC?.update(snapshot) }
        bridge.onDraftBarChange = { [weak self] _ in self?.refreshDraftStage() }
        bridge.onPairingChange = { [weak self] snapshot in self?.pairingSheet?.update(snapshot) }
        bridge.onCanvasChromeChange = { [weak self] chrome in
            guard let self else { return }
            layersSidebarVC?.update(chrome)
            canvasInspectorVC?.update(chrome)
            refreshCanvasStage()
        }
    }

    /// Zero-lag dial feedback: the inspector has already committed `store.dials`, so every stage re-renders now
    /// instead of waiting for the bridge's next observation hop.
    private func previewDials(_ dials: DialSettings) {
        specimenVC?.previewDials(dials)
        refreshStages()
    }

    // MARK: Stage refresh

    /// Theme for the live store state (same resolution as the bridge snapshots).
    private var liveTheme: ResolvedStudioTheme? {
        store.resolvedTheme(isSystemDark: bridge.isSystemDark)
    }

    private var effectiveIsDark: Bool {
        switch store.previewAppearance {
        case .system: bridge.isSystemDark
        case .light: false
        case .dark: true
        }
    }

    private func refreshStages() {
        refreshCanvasStage()
        refreshDraftStage()
        refreshScene3D()
    }

    private func refreshCanvasStage() {
        guard centerContent == .canvas, let canvasStageVC else { return }
        canvasStageVC.update(chrome: bridge.canvasChrome, theme: liveTheme, grayscale: store.previewGrayscaleWireframe)
    }

    private func refreshDraftStage() {
        guard centerContent == .draft, let draftStageVC else { return }
        draftStageVC.update(
            bar: bridge.draftBar,
            theme: liveTheme,
            dials: store.dials,
            defaultDials: store.selectedCandidate?.defaultDials,
            isDark: effectiveIsDark,
            isHighContrast: store.previewHighContrast,
            grayscale: store.previewGrayscaleWireframe,
            draftURL: store.activeDraft.flatMap { store.draftURL(for: $0) },
            loader: store.activeDraftSchemeLoader,
            token: store.activeTarget?.token,
            reloadNonce: store.draftReloadNonce
        )
    }

    private func refreshScene3D() {
        guard centerContent == .scene3D, let scene3DVC else { return }
        scene3DVC.update(theme: liveTheme, dials: store.dials3D, grayscale: store.previewGrayscaleWireframe)
    }

    /// Store state no bridge snapshot carries: sheet requests and the draft page's load inputs.
    private func observeStoreExtras() {
        storeObservationGeneration &+= 1
        let token = storeObservationGeneration
        withObservationTracking {
            _ = store.showPairingSheet
            _ = store.canvasEditor.showExportSheet
            _ = store.draftReloadNonce
            _ = store.activeDraftSchemeLoader
            _ = store.activeTarget
            _ = store.previewAppearance
            _ = store.previewHighContrast
            _ = store.dials3D
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, token == self.storeObservationGeneration else { return }
                self.handleStoreExtras()
                self.observeStoreExtras()
            }
        }
    }

    private func handleStoreExtras() {
        if store.showPairingSheet { presentPairingSheet() }
        if store.canvasEditor.showExportSheet {
            store.canvasEditor.showExportSheet = false
            presentExport()
        }
        refreshDraftStage()
        refreshScene3D()
    }

    // MARK: Sheets

    /// Presents the pure-Metal pairing sheet on the main window (no-op while it is already up).
    func presentPairingSheet() {
        guard let window else { return }
        if !window.isVisible { showWindow(nil) }
        let sheet = pairingSheet ?? SwiftalPairingSheetController(store: store, bridge: bridge)
        pairingSheet = sheet
        sheet.update(bridge.pairing)
        sheet.present(on: window)
    }

    /// `⌘E`: native `NSAlert` format picker → `NSSavePanel` → `CanvasExporters`.
    func presentExport() {
        let editor = store.canvasEditor
        SwiftalCanvasExportFlow.present(editor: editor, theme: editor.currentTheme ?? liveTheme)
    }

    private func setCollapsed(_ item: NSSplitViewItem, _ collapsed: Bool) {
        if item.isCollapsed != collapsed { item.isCollapsed = collapsed }
    }

    /// User dragged a divider to collapse/expand a pane: write it back to the store.
    private func syncVisibilityToStore() {
        guard let shell = lastShell, !shell.isProjectBrowser else { return }
        let sidebarVisible = !sidebarItem.isCollapsed
        let inspectorVisible = !inspectorItem.isCollapsed
        if store.isLayersSidebarVisible != sidebarVisible { store.isLayersSidebarVisible = sidebarVisible }
        if shell.stage != .nativePreview, store.isInspectorVisible != inspectorVisible {
            store.isInspectorVisible = inspectorVisible
        }
    }

    // MARK: Toolbar actions

    @objc private func stageChanged(_ sender: NSToolbarItemGroup) {
        guard toolbarStages.indices.contains(sender.selectedIndex) else { return }
        let stage = toolbarStages[sender.selectedIndex]
        if store.availableStages.contains(stage) {
            store.centerStageMode = stage
        } else if let current = toolbarStages.firstIndex(of: store.centerStageMode) {
            sender.selectedIndex = current
        }
    }

    @objc private func toggleGrayscale(_ sender: Any?) {
        store.previewGrayscaleWireframe.toggle()
    }

    @objc private func toggleInspector(_ sender: Any?) {
        store.isInspectorVisible.toggle()
    }

    @objc private func setAppearance(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let mode = PreviewAppearanceMode(rawValue: raw) else { return }
        store.previewAppearance = mode
    }

    @objc private func toggleHighContrast(_ sender: Any?) {
        store.previewHighContrast.toggle()
    }

    @objc private func disconnectProject(_ sender: Any?) {
        store.disconnect()
    }

    // MARK: NSToolbarDelegate

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Item.projectBrowser, .flexibleSpace, Item.stage, .flexibleSpace, Item.grayscale, Item.status, Item.inspector]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(
        _ toolbar: NSToolbar,
        itemForItemIdentifier identifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        switch identifier {
        case Item.projectBrowser:
            let item = NSToolbarItem(itemIdentifier: identifier)
            item.label = "프로젝트"
            item.toolTip = "프로젝트 목록"
            item.image = symbol("chevron.left", "프로젝트 목록")
            item.isBordered = true
            item.target = actions
            item.action = #selector(MacStudioActions.returnToProjectBrowser(_:))
            projectBrowserItem = item
            return item

        case Item.stage:
            let labels = toolbarStages.map(\.title)
            let group: NSToolbarItemGroup
            if toolbarStages.contains(.nativePreview) {
                group = NSToolbarItemGroup(
                    itemIdentifier: identifier, titles: labels, selectionMode: .selectOne,
                    labels: labels, target: self, action: #selector(stageChanged(_:))
                )
            } else {
                group = NSToolbarItemGroup(
                    itemIdentifier: identifier, images: toolbarStages.map { symbol($0.systemImage, $0.title) ?? NSImage() },
                    selectionMode: .selectOne, labels: labels, target: self, action: #selector(stageChanged(_:))
                )
            }
            group.controlRepresentation = .expanded
            group.label = "Stage"
            stageGroup = group
            return group

        case Item.grayscale:
            let item = NSToolbarItem(itemIdentifier: identifier)
            item.autovalidates = false
            item.label = "흑백 실루엣"
            item.image = symbol("circle.lefthalf.filled", "흑백 실루엣")
            item.isBordered = true
            item.target = self
            item.action = #selector(toggleGrayscale(_:))
            grayscaleItem = item
            return item

        case Item.status:
            let item = NSMenuToolbarItem(itemIdentifier: identifier)
            item.label = "Hub"
            item.showsIndicator = true
            let menu = NSMenu(title: "Status")
            menu.delegate = self
            item.menu = menu
            statusItem = item
            return item

        case Item.inspector:
            let item = NSToolbarItem(itemIdentifier: identifier)
            item.autovalidates = false
            item.label = "Inspector"
            item.image = symbol("sidebar.right", "Inspector")
            item.isBordered = true
            item.target = self
            item.action = #selector(toggleInspector(_:))
            inspectorToolbarItem = item
            return item

        default:
            return nil
        }
    }

    // MARK: Status menu (NSMenuDelegate)

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if store.centerStageMode != .nativePreview { addPreviewControls(to: menu) }
        let pairing = NSMenuItem(title: "기기 페어링…", action: #selector(MacStudioActions.showPairing(_:)), keyEquivalent: "")
        pairing.target = actions
        menu.addItem(pairing)
        if store.activeTarget != nil || store.isSamplePreview {
            let disconnect = NSMenuItem(title: "Disconnect", action: #selector(disconnectProject(_:)), keyEquivalent: "")
            disconnect.target = self
            menu.addItem(disconnect)
        }
    }

    private func addPreviewControls(to menu: NSMenu) {
        for mode in PreviewAppearanceMode.allCases {
            let item = NSMenuItem(title: "Appearance: \(mode.title)", action: #selector(setAppearance(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mode.rawValue
            item.state = store.previewAppearance == mode ? .on : .off
            menu.addItem(item)
        }
        let contrast = NSMenuItem(title: "High Contrast", action: #selector(toggleHighContrast(_:)), keyEquivalent: "")
        contrast.target = self
        contrast.state = store.previewHighContrast ? .on : .off
        menu.addItem(contrast)
        menu.addItem(.separator())
    }

    // MARK: Helpers

    private func symbol(_ name: String, _ description: String) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: description)
    }

    private static func connectionSymbol(for shell: StudioShellSnapshot) -> String {
        if shell.isSamplePreview { return "eye" }
        if shell.isLive { return "dot.radiowaves.left.and.right" }
        if shell.connectionLabel.hasPrefix("Connecting") || shell.connectionLabel.hasPrefix("Reconnecting") {
            return "arrow.triangle.2.circlepath"
        }
        if shell.connectionLabel == "Connection Error" { return "exclamationmark.triangle" }
        return "antenna.radiowaves.left.and.right.slash"
    }
}

/// Reports divider-driven collapse/expand so the window can persist pane visibility in the store.
@MainActor
private final class StudioSplitViewController: NSSplitViewController {
    var onDividerChange: (() -> Void)?

    override func splitViewDidResizeSubviews(_ notification: Notification) {
        super.splitViewDidResizeSubviews(notification)
        onDividerChange?()
    }
}
#endif
