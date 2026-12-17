#if os(macOS)
import AppKit
import Foundation
import Swiftal
import Testing
@testable import DesignWorkbenchStudio

/// Wave 3 cutover: the macOS window is assembled only from pure-Metal Swiftal / AppKit panes.
@Suite("Pure-Metal window integration")
@MainActor
struct PureMetalWindowIntegrationTests {
    private func makeWindow() -> (StudioAppStore, StudioViewStateBridge, StudioWindowController) {
        let store = StudioAppStore()
        let bridge = StudioViewStateBridge(store: store)
        let actions = MacStudioActions(store: store)
        let controller = StudioWindowController(store: store, bridge: bridge, actions: actions)
        return (store, bridge, controller)
    }

    /// Every view class name in the window's content tree.
    private func viewClassNames(_ controller: StudioWindowController) -> [String] {
        guard let root = controller.window?.contentView else { return [] }
        var names: [String] = []
        var stack: [NSView] = [root]
        while let view = stack.popLast() {
            names.append(NSStringFromClass(type(of: view)))
            names.append(view.description)
            stack.append(contentsOf: view.subviews)
        }
        return names
    }

    private func expectNoSwiftUI(_ controller: StudioWindowController, _ stage: String) {
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        let hosting = viewClassNames(controller).filter { $0.contains("NSHosting") || $0.contains("SwiftUI") }
        #expect(hosting.isEmpty, "SwiftUI hosting views found on \(stage): \(hosting)")
    }

    /// Each container shows exactly one child view, pinned to its bounds.
    private func expectSingleChild(_ container: StudioPaneContainerViewController) {
        #expect(container.view.subviews.count == 1)
        #expect(container.children.count == 1)
        if let child = container.current {
            #expect(child.parent === container)
            #expect(child.view.superview === container.view)
        }
    }

    @Test("Window switches across every stage with only pure-Metal panes")
    func switchesAcrossStages() throws {
        let (store, bridge, controller) = makeWindow()

        // Project browser (no session, no standalone canvas).
        #expect(controller.centerContent == .projectBrowser)
        #expect(controller.centerContainer.current is SwiftalProjectBrowserViewController)
        #expect(controller.sidebarContainer.current is SwiftalProjectSidebarViewController)
        #expect(controller.inspectorContent == .empty)
        expectNoSwiftUI(controller, "projectBrowser")

        store.loadSamplePreview()
        let expectations: [(CenterStageMode, StudioWindowController.CenterContent, StudioWindowController.InspectorContent)] = [
            (.draw, .canvas, .canvas),
            (.specimen, .specimen, .stage),
            (.draft, .draft, .stage),
            (.scene3D, .scene3D, .stage),
            (.draw, .canvas, .canvas),
            (.specimen, .specimen, .stage),
        ]
        for (stage, center, inspector) in expectations {
            store.centerStageMode = stage
            bridge.refreshNow()
            #expect(controller.centerContent == center, "stage \(stage)")
            #expect(controller.inspectorContent == inspector, "stage \(stage)")
            #expect(controller.sidebarContent == (stage == .draw ? .layers : .projects), "stage \(stage)")
            switch center {
            case .canvas: #expect(controller.centerContainer.current is SwiftalCanvasStageViewController)
            case .specimen: #expect(controller.centerContainer.current is SwiftalSpecimenViewController)
            case .draft: #expect(controller.centerContainer.current is SwiftalDraftStageViewController)
            case .scene3D: #expect(controller.centerContainer.current is Scene3DMetalViewController)
            case .nativePreview: Issue.record("unexpected native preview for sample")
            case .projectBrowser: Issue.record("unexpected project browser")
            }
            for container in [controller.sidebarContainer, controller.centerContainer, controller.inspectorContainer] {
                expectSingleChild(container)
            }
            expectNoSwiftUI(controller, "\(stage)")
        }

        // Back to the project browser.
        store.returnToProjectList()
        bridge.refreshNow()
        #expect(controller.centerContent == .projectBrowser)
        #expect(controller.inspectorContent == .empty)
        expectNoSwiftUI(controller, "projectBrowser (return)")
    }

    @Test("Only an opted-in local workspace can route to a native controller")
    func nativePreviewRouting() {
        let (store, bridge, controller) = makeWindow()
        store.loadSamplePreview()
        bridge.refreshNow()
        var shell = bridge.shell
        #expect(!store.availableStages.contains(.nativePreview))
        shell.activeProjectDir = "/tmp/code-project"
        shell.stage = .nativePreview
        shell.availableStages.insert(.nativePreview, at: 0)
        #expect(StudioWindowController.centerContent(for: shell) == .specimen)
        shell.isSamplePreview = false
        shell.availableStages = [.draw, .specimen]
        #expect(StudioWindowController.centerContent(for: shell) == .specimen)
        shell.availableStages.insert(.nativePreview, at: 0)
        #expect(StudioWindowController.centerContent(for: shell) == .nativePreview(projectDirectory: "/tmp/code-project"))
        #expect(StudioWindowController.inspectorContent(for: shell) == .empty)
        shell.activeProjectDir = "/tmp/another-project"
        #expect(StudioWindowController.centerContent(for: shell) == .nativePreview(projectDirectory: "/tmp/another-project"))
        // Rebuild the toolbar on gaining and losing the native capability, without loading any code.
        shell.stage = .specimen
        controller.apply(shell)
        let stageGroup = { controller.window?.toolbar?.items.compactMap { $0 as? NSToolbarItemGroup }.first }
        #expect(stageGroup()?.subitems.count == 3)
        #expect(stageGroup()?.selectedIndex == 2)
        controller.apply(bridge.shell)
        #expect(stageGroup()?.subitems.count == 4)
        #expect(stageGroup()?.selectedIndex == 1)
    }

    @Test("Canvas Tokens tab and stage inspector never share one controller")
    func inspectorsAreNeverDoubleAttached() throws {
        let (store, bridge, controller) = makeWindow()
        store.loadSamplePreview()
        store.centerStageMode = .draw
        bridge.refreshNow()

        let canvasInspector = try #require(controller.canvasInspectorVC)
        #expect(controller.inspectorContainer.current === canvasInspector)
        canvasInspector.setMode(.tokens)
        let tokens = try #require(controller.tokensInspectorVC)
        #expect(tokens.parent === canvasInspector)

        store.centerStageMode = .specimen
        bridge.refreshNow()
        let stageInspector = try #require(controller.stageInspectorVC)
        #expect(stageInspector !== tokens)
        #expect(stageInspector.parent === controller.inspectorContainer)
        #expect(tokens.parent === canvasInspector)
        #expect(canvasInspector.parent == nil)
    }

    @Test("Inspector dial preview reaches the specimen stage before the bridge round trip")
    func dialPreviewFansOut() throws {
        let (store, bridge, controller) = makeWindow()
        store.loadSamplePreview()
        store.centerStageMode = .specimen
        bridge.refreshNow()

        let inspector = try #require(controller.stageInspectorVC)
        let specimen = try #require(controller.specimenVC)
        var dials = store.dials
        dials.density = dials.density == 10 ? 90 : 10
        inspector.onDialsPreview?(dials)
        #expect(specimen.dialsSignal.peek() == dials)
    }

    @Test("Shell snapshots drive toolbar title and window chrome")
    func shellDrivesWindowTitle() {
        let (store, bridge, controller) = makeWindow()
        #expect(controller.window?.title == "Design Studio")
        store.loadSamplePreview()
        bridge.refreshNow()
        #expect(controller.window?.title == bridge.shell.windowTitle)
        #expect(controller.window?.title != "Design Studio")
    }

    @Test("Pairing sheet updates cleanly from PairingSnapshot")
    func pairingSheetUpdates() throws {
        let store = StudioAppStore()
        let bridge = StudioViewStateBridge(store: store)
        let sheet = SwiftalPairingSheetController(store: store, bridge: bridge)
        #expect(sheet.qrTextureKey == nil)

        var snapshot = bridge.pairing
        snapshot.hubEnabled = true
        snapshot.hubRunning = true
        snapshot.statusCode = "running"
        snapshot.offerURI = "design-workbench://pair#integration"
        snapshot.offerExpiresAt = Date().addingTimeInterval(300)
        sheet.update(snapshot)
        let key = try #require(sheet.qrTextureKey)

        snapshot.offerURI = "design-workbench://pair#integration-2"
        sheet.update(snapshot)
        let next = try #require(sheet.qrTextureKey)
        #expect(next.revision > key.revision)

        snapshot.offerURI = nil
        sheet.update(snapshot)
        #expect(sheet.window?.contentView?.subviews.contains { NSStringFromClass(type(of: $0)).contains("NSHosting") } == false)
    }
}
#endif
