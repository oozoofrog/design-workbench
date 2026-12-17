import AppKit
import Swiftal
import Testing
@testable import CydeckMenu

@MainActor @Suite(.serialized) struct StudioPreviewTests {
    @Test(arguments: [320, 380])
    func walkthroughUsesTheProductHostAndReturnsToLive(_ width: Int) async throws {
        _ = NSApplication.shared
        let studio = CydeckStudioController()
        studio.view.frame = NSRect(x: 0, y: 0, width: width + 12, height: 844)
        studio.view.layoutSubtreeIfNeeded()
        defer { studio.suspend() }
        for step in CydeckStudioController.Step.allCases {
            studio.present(step)
            studio.view.layoutSubtreeIfNeeded()
            let panel = try #require(studio.panel)
            let host = try #require(panel.swiftalHostView)
            #expect(host.isDescendant(of: studio.view))
            let scene = host.engine.buildSceneSync()
            #expect(!scene.accessibilityNodes.isEmpty || !scene.textRuns.isEmpty)
            switch step {
            case .overview:
                #expect(panel.appearance == .his)
                #expect(panel.isExposed)
                #expect(host.bounds.width == CGFloat(width))
                #expect(scene.accessibilityNodes.contains { $0.identifier == "history.section.system" })
                #expect(!scene.accessibilityNodes.contains { $0.identifier == "cydeck.theme.cydeck" })
            case .history:
                #expect(panel.selectedMetric == .gpu)
                #expect(panel.inspection != nil)
            case .processes, .processList: #expect(panel.stratum == .processes)
            case .agents, .activity: #expect(panel.stratum == .agents)
            case .memory: #expect(panel.memoryPanel == .details)
            case .hud:
                #expect(panel.deck.isCompact)
                #expect(panel.deck.hud?.presentation.historyBoard != nil)
                #expect(!panel.isExposed)
                studio.setCompact(false, animated: false)
                #expect(panel.isExposed)
                #expect(!panel.deck.isCompact)
            case .pressure:
                #expect(studio.source.screen.liveMemoryPressure == .critical)
                #expect(studio.mode == .pressure)
            case .settings, .backToSettings: #expect(panel.isSettingsSheetOpen)
            case .classic:
                #expect(panel.appearance == .cydeck)
                #expect(!panel.isSettingsSheetOpen)
            case .implants: #expect(panel.anatomyMode == .implants)
            case .trace: #expect(panel.processController.state.peek().tab == .trace)
            case .restore: #expect(panel.appearance == .his)
            case .live:
                #expect(studio.mode == .live)
                #expect(studio.source.screen.sample == nil)
                for _ in 0..<60 where studio.source.screen.sample == nil {
                    try await Task.sleep(for: .milliseconds(50))
                }
                #expect(studio.source.screen.sample != nil)
                studio.suspend()
                #expect(studio.panel == nil)
                #expect(host.window == nil)
                #expect(host.superview == nil)
            }
        }
    }

    @Test func nativeInputChangesOnlySessionSettings() async throws {
        _ = NSApplication.shared
        let before = UserDefaults.standard.string(forKey: "panelAppearance")
        let studio = CydeckStudioController()
        studio.view.frame = NSRect(x: 0, y: 0, width: 640, height: 840)
        studio.use(.recorded)
        defer { studio.suspend() }
        let panel = try #require(studio.panel)
        let host = try #require(panel.swiftalHostView)
        func press(_ id: String) async throws {
            await host.engine.waitUntilIdle()
            let children = try #require(host.metalView.accessibilityChildren() as? [NSAccessibilityElement])
            let element = try #require(children.first { $0.accessibilityIdentifier() == id }, "missing \(id)")
            try #require(element.accessibilityPerformPress())
        }
        panel.chooseAppearance(.cydeck)
        #expect(panel.appearance == .his)
        try await press("panel.settings")
        for _ in 0..<40 where !panel.isSettingsSheetOpen { try await Task.sleep(for: .milliseconds(20)) }
        try await press("cydeck.theme.cydeck")
        for _ in 0..<40 where panel.appearance != .cydeck { try await Task.sleep(for: .milliseconds(20)) }
        #expect(panel.appearance == .cydeck)
        studio.use(.pressure)
        #expect(studio.panel?.appearance == .cydeck)
        #expect(UserDefaults.standard.string(forKey: "panelAppearance") == before)
    }
}
