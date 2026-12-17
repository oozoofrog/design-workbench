#if os(macOS) && canImport(SwiftalPreview)
import AppKit
import Swiftal
@testable import SwiftalPreview
import Testing
@testable import DesignWorkbenchStudio

@MainActor @Suite(.serialized) struct CodePreviewTests {
    @Test func standaloneSourceUsesTheHostsMetalRuntime() async throws {
        let source = """
        import AppKit
        import Swiftal
        @MainActor func makePreview() throws -> NSViewController {
            let controller = NSViewController()
            controller.view = try SwiftalHostView(root: Text("Swiftal on demand"), clearColor: .clear,
                                                   context: SwiftalMetalContext.shared())
            return controller
        }
        """
        let (text, key) = try PreviewText.encode(source: source)
        let incoming = try PreviewText.decode(text, key: key)
        #expect(incoming == source)
        let mailbox = PreviewXPC.LocalMailbox()
        defer { withExtendedLifetime(mailbox) {} }
        let transfer = try await PreviewXPC.share(source: incoming, endpoint: mailbox.endpoint)
        let document = try await PreviewXPC.receive(key: transfer, endpoint: mailbox.endpoint)
        #expect(document == source)
        let controller = try await StudioPreviewService.run(source: document)
        let host = try #require(controller.view as? SwiftalHostView)
        host.frame = .init(x: 0, y: 0, width: 320, height: 400)
        #expect(host.engine.buildSceneSync().textRuns.contains { $0.text == "Swiftal on demand" })
    }

    @Test func invalidTransportsCannotStartACompiler() async throws {
        for address in ["file:///tmp/a.swift", "http://localhost/a.swift", "https://u:p@example.com/a"] {
            await #expect(throws: (any Error).self) { try await NativePreviewSource.download(address) }
        }
        #expect(!NativePreviewStage.isConfigured(projectDirectory: "/nonexistent/preview"))
    }

    // No background window or screen capture permission is required. Both real
    // AppKit notifications and the production Metal host are used by the provider.
    private final class PreviewWindow: NSWindow {
        var exposed = false
        override var occlusionState: NSWindow.OcclusionState { exposed ? [.visible] : [] }
        func expose(_ value: Bool) {
            exposed = value
            NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: self)
        }
    }

    private func verifySettingsRoundTrip(host: SwiftalHostView, frame: Rect2D) async throws {
        let publisher = PreviewLiveSession(loopbackOnly: true)
        let receiver = PreviewLiveSession()
        let (stream, writer) = AsyncStream<(UInt16, String)>.makeStream()
        let server = Task {
            defer { writer.finish() }
            try await publisher.share(root: host, onReady: { writer.yield(($0, $1)) }, onConnect: {})
        }
        defer { server.cancel(); publisher.stop(); receiver.stop() }
        var next = stream.makeAsyncIterator()
        let invitation = await next.next()
        let (port, key) = try #require(invitation)
        var remote: LiveSurface?
        let client = Task {
            try await receiver.connect(host: "127.0.0.1", port: port, key: key) { controller in
                remote = controller.view as? LiveSurface
                remote?.frame = host.bounds
            }
        }
        defer { client.cancel() }
        let layer = try #require(host.metalView.layer as? CAMetalLayer)
        for i in 0..<100 where (remote?.received ?? 0) == 0 {
            if remote != nil && i % 8 == 0 { _ = host.metalView.renderer.render(to: layer) }
            try await Task.sleep(for: .milliseconds(30))
        }
        let view = try #require(remote)
        try #require(view.received > 0)
        let count = view.received
        let point = CGPoint(x: CGFloat(frame.x + frame.width / 2), y: CGFloat(frame.y + frame.height / 2))
        view.send(.down, location: point)
        view.send(.up, location: point)
        func reachedSettings() -> Bool {
            host.engine.latestScene?.accessibilityNodes.contains { $0.identifier == "cydeck.theme.cydeck" } == true
        }
        for i in 0..<100 {
            if reachedSettings(), view.received > count { break }
            if i % 8 == 0 { _ = host.metalView.renderer.render(to: layer) }
            try await Task.sleep(for: .milliseconds(30))
        }
        #expect(reachedSettings())
        #expect(view.received > count)
        publisher.stop()
        try await server.value
        try await client.value
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SWIFTAL_TEST_CYDECK"] != nil))
    func registeredCydeckViewLoadsAppliesRemoteSettingsTapAndDetaches() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["SWIFTAL_TEST_CYDECK"])
        #expect(NativePreviewStage.isConfigured(projectDirectory: path))
        let record = StudioPreviewService.file(path)
        let original = try Data(contentsOf: record)
        defer { try? original.write(to: record, options: .atomic) }
        _ = try await StudioPreviewService.load(path, refresh: true)
        let stage = NativePreviewStage(projectDirectory: path)
        let window = PreviewWindow(contentRect: .init(x: 0, y: 0, width: 650, height: 800),
                                   styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentViewController = stage
        window.setContentSize(NSSize(width: 650, height: 800))
        for _ in 0..<60 where stage.children.isEmpty { try await Task.sleep(for: .milliseconds(50)) }
        let preview = try #require(stage.children.first)
        window.contentView?.layoutSubtreeIfNeeded()
        func findHost(_ view: NSView) -> SwiftalHostView? {
            if let host = view as? SwiftalHostView { return host }
            for child in view.subviews {
                if let host = findHost(child) { return host }
            }
            return nil
        }
        #expect(preview.view.window === window)
        #expect(findHost(stage.view) == nil)
        window.expose(true)
        window.contentView?.layoutSubtreeIfNeeded()
        let host = try #require(findHost(stage.view))
        #expect(host.window === window)
        #expect(host.bounds.width == 380)
        #expect(!host.engine.buildSceneSync().accessibilityNodes.isEmpty)
        let button = try #require(host.engine.buildSceneSync().accessibilityNodes.first { $0.identifier == "panel.settings" })
        try await verifySettingsRoundTrip(host: host, frame: button.frame)
        window.expose(false)
        #expect(host.superview == nil)
        #expect(findHost(stage.view) == nil)
        window.expose(true)
        #expect(findHost(stage.view) != nil)
        window.contentViewController = nil
        #expect(findHost(stage.view) == nil)
    }
}
#endif
