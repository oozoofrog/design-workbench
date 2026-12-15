#if os(macOS)
import AppKit

/// Main window: native toolbar + `NSSplitViewController` (Sidebar | Center Stage | Inspector).
/// Pane contents come from `MacStranglerPanes` (temporary SwiftUI hosts); the chrome here is pure AppKit and is
/// driven by `StudioShellSnapshot`s from `StudioViewStateBridge`.
@MainActor
final class StudioWindowController: NSWindowController, NSToolbarDelegate, NSWindowDelegate, NSMenuDelegate {
    private enum Item {
        static let projectBrowser = NSToolbarItem.Identifier("studio.projectBrowser")
        static let stage = NSToolbarItem.Identifier("studio.stage")
        static let grayscale = NSToolbarItem.Identifier("studio.grayscale")
        static let status = NSToolbarItem.Identifier("studio.status")
        static let inspector = NSToolbarItem.Identifier("studio.inspector")
    }

    private static let stages: [CenterStageMode] = [.draw, .specimen, .draft, .scene3D]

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

    init(store: StudioAppStore, bridge: StudioViewStateBridge, actions: MacStudioActions) {
        self.store = store
        self.bridge = bridge
        self.actions = actions

        let sidebarVC = MacStranglerPanes.makeSidebar(store: store)
        let centerVC = MacStranglerPanes.makeCenterStage(store: store)
        let inspectorVC = MacStranglerPanes.makeInspector(store: store)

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
            self?.centerItem.viewController.view.bounds.size ?? .zero
        }
        apply(bridge.shell)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// Mirrors a shell snapshot into the toolbar, title and split-view collapse state.
    func apply(_ shell: StudioShellSnapshot) {
        lastShell = shell
        window?.title = shell.windowTitle
        window?.subtitle = shell.activeProjectName == nil ? "" : (shell.activeProjectDir ?? "")

        if let stageGroup {
            let hasWorkspace = shell.hasSession
            if let index = Self.stages.firstIndex(of: shell.stage), stageGroup.selectedIndex != index {
                stageGroup.selectedIndex = index
            }
            for (index, stage) in Self.stages.enumerated() where index < stageGroup.subitems.count {
                stageGroup.subitems[index].isEnabled = hasWorkspace && shell.availableStages.contains(stage)
            }
            stageGroup.isEnabled = hasWorkspace
        }
        projectBrowserItem?.isEnabled = !shell.isProjectBrowser
        grayscaleItem?.isEnabled = shell.hasSession && shell.stage != .scene3D
        grayscaleItem?.image = symbol(
            shell.grayscaleSilhouette ? "circle.lefthalf.filled.inverse" : "circle.lefthalf.filled",
            "흑백 실루엣"
        )
        grayscaleItem?.toolTip = "흑백 와이어프레임 실루엣 테스트: 색상·서체를 제거해 구조 차이만 비교"
        statusItem?.title = shell.connectionLabel
        statusItem?.image = symbol(Self.connectionSymbol(for: shell), shell.connectionLabel)
        inspectorToolbarItem?.isEnabled = !shell.isProjectBrowser

        let showChrome = !shell.isProjectBrowser
        setCollapsed(sidebarItem, !(showChrome && shell.isLayersSidebarVisible))
        setCollapsed(inspectorItem, !(showChrome && shell.isInspectorVisible))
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
        if store.isInspectorVisible != inspectorVisible { store.isInspectorVisible = inspectorVisible }
    }

    // MARK: Toolbar actions

    @objc private func stageChanged(_ sender: NSToolbarItemGroup) {
        guard Self.stages.indices.contains(sender.selectedIndex) else { return }
        let stage = Self.stages[sender.selectedIndex]
        if store.availableStages.contains(stage) {
            store.centerStageMode = stage
        } else if let current = Self.stages.firstIndex(of: store.centerStageMode) {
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
            let group = NSToolbarItemGroup(
                itemIdentifier: identifier,
                images: Self.stages.map { symbol($0.systemImage, $0.title) ?? NSImage() },
                selectionMode: .selectOne,
                labels: Self.stages.map(\.title),
                target: self,
                action: #selector(stageChanged(_:))
            )
            group.controlRepresentation = .expanded
            group.label = "Stage"
            stageGroup = group
            return group

        case Item.grayscale:
            let item = NSToolbarItem(itemIdentifier: identifier)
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
        let pairing = NSMenuItem(title: "기기 페어링…", action: #selector(MacStudioActions.showPairing(_:)), keyEquivalent: "")
        pairing.target = actions
        menu.addItem(pairing)
        if store.activeTarget != nil || store.isSamplePreview {
            let disconnect = NSMenuItem(title: "Disconnect", action: #selector(disconnectProject(_:)), keyEquivalent: "")
            disconnect.target = self
            menu.addItem(disconnect)
        }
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
