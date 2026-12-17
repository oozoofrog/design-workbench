#if os(macOS) && canImport(SwiftalPreview)
import AppKit
import Swiftal
@testable import SwiftalPreview
import Testing
@testable import DesignWorkbenchStudio

// Only the isolated test stage replaces this literal with its private scratch directory.
private let phoneProbeRoot = "SWIFTAL_PHONE_PROBE_ROOT"

@MainActor @Suite(.serialized) struct PhonePreviewIntegrationTests {
    private final class ProbeWindow: NSWindow {
        private var exposed = false
        override var occlusionState: NSWindow.OcclusionState { exposed ? [.visible] : [] }
        func expose(_ value: Bool) {
            exposed = value
            NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: self)
        }
    }

    private func find<T: NSView>(_ type: T.Type, in view: NSView, id: String? = nil) -> T? {
        if let match = view as? T, id == nil || match.accessibilityIdentifier() == id { return match }
        for child in view.subviews {
            if let match = find(type, in: child, id: id) { return match }
        }
        return nil
    }

    private func loadSample(_ base: URL) async throws -> NSViewController {
        func directory(_ name: String) throws -> URL {
            let path = try String(contentsOf: base.appendingPathComponent(name), encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            try #require(path.hasPrefix("/"))
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        let project = try directory("project.txt")
        let adapter = try directory("adapter.txt")
        let compiler = try StudioPreviewService.compiler()
        let build = Task.detached { try compiler.compile(project: project, adapter: adapter) }
        let product = try await withTaskCancellationHandler { try await build.value } onCancel: { build.cancel() }
        return try PreviewLoader.load(bundle: product.bundle, sha256: product.sha256)
    }

    private struct Invitation: Encodable {
        let port: UInt16
        let key: String
        let x, y, width, height: CGFloat
    }

    @MainActor private final class Probe {
        let base: URL
        var invite: URL { base.appendingPathComponent("invite.json") }
        var state = ""
        var connected: ContinuousClock.Instant?
        var failure: (any Error)?
        private var credentials: (UInt16, String)?

        init(_ base: URL) { self.base = base }

        func ready(_ port: UInt16, _ key: String, host: SwiftalHostView, frame: Rect2D) throws {
            credentials = (port, key)
            try publish("ready", host: host, frame: frame)
        }

        func observe(_ host: SwiftalHostView) throws {
            guard let nodes = host.engine.latestScene?.accessibilityNodes,
                  let button = nodes.first(where: { $0.identifier == "panel.settings" }) else { return }
            if state == "ready", nodes.contains(where: { $0.identifier == "cydeck.theme.cydeck" }) {
                try publish("settings", host: host, frame: button.frame)
            } else if state == "settings", nodes.contains(where: { $0.identifier == "history.section.system" }),
                      !nodes.contains(where: { $0.identifier == "cydeck.theme.cydeck" }) {
                try publish("returned", host: host, frame: button.frame)
            }
        }

        // The settings button becomes Done and changes width. Publish the new
        // center before signaling that the next tap can be sent.
        private func publish(_ next: String, host: SwiftalHostView, frame: Rect2D) throws {
            guard let (port, key) = credentials else { throw CocoaError(.fileWriteUnknown) }
            let size = host.bounds.size
            let item = Invitation(port: port, key: key,
                                  x: CGFloat(frame.x + frame.width / 2) / size.width,
                                  y: CGFloat(frame.y + frame.height / 2) / size.height,
                                  width: size.width, height: size.height)
            let file = base.appendingPathComponent(UUID().uuidString)
            let fm = FileManager.default
            defer { try? fm.removeItem(at: file) }
            let data = try JSONEncoder().encode(item)
            guard fm.createFile(atPath: file.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
                throw CocoaError(.fileWriteUnknown)
            }
            if fm.fileExists(atPath: invite.path) {
                _ = try fm.replaceItemAt(invite, withItemAt: file, options: .usingNewMetadataOnly)
            } else {
                try fm.moveItem(at: file, to: invite)
            }
            try next.write(to: base.appendingPathComponent("state.txt"), atomically: true, encoding: .utf8)
            state = next
        }
    }

    @Test(.enabled(if: phoneProbeRoot.hasPrefix("/")))
    func cydeckSettingsRoundTrip() async throws {
        let probe = Probe(URL(fileURLWithPath: phoneProbeRoot, isDirectory: true))
        let controller = try await loadSample(probe.base)
        let size = NSSize(width: 650, height: 800)
        let window = ProbeWindow(contentRect: .init(origin: .zero, size: size),
                                 styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer {
            window.expose(false)
            window.contentViewController = nil
            window.close()
        }
        window.contentViewController = controller
        window.setContentSize(size)
        window.contentView?.layoutSubtreeIfNeeded()

        // Select the deterministic sample while occluded, before live sampling can start.
        let choices = try #require(find(NSPopUpButton.self, in: controller.view, id: "studio.source"))
        let action = try #require(choices.action)
        let target = try #require(choices.target as? NSViewController)
        try #require(choices.numberOfItems > 1 && target.responds(to: action))
        choices.selectItem(at: 1)
        if !NSApplication.shared.sendAction(action, to: target, from: choices) {
            _ = target.perform(action, with: choices)
        }
        try #require(choices.indexOfSelectedItem == 1)
        window.expose(true)
        window.contentView?.layoutSubtreeIfNeeded()
        let host = try #require(find(SwiftalHostView.self, in: controller.view))
        try #require(host.window === window && !host.visibleRect.isEmpty)
        let layer = try #require(host.metalView.layer as? CAMetalLayer)
        let nodes = host.engine.buildSceneSync().accessibilityNodes
        let button = try #require(nodes.first { $0.identifier == "panel.settings" })
        let publisher = PreviewLiveSession(loopbackOnly: true)
        let driver = Task { @MainActor in
            // The test window has no guaranteed display link. Input and scene
            // observation continue independently of drawable availability.
            while !Task.isCancelled {
                if let start = probe.connected {
                    if ContinuousClock.now >= start.advanced(by: .seconds(120)) { publisher.stop(); return }
                    _ = host.metalView.renderer.render(to: layer)
                    do { try probe.observe(host) }
                    catch { probe.failure = error; publisher.stop(); return }
                }
                do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
            }
        }
        defer {
            driver.cancel()
            publisher.stop()
            try? FileManager.default.removeItem(at: probe.invite)
        }
        try await publisher.share(root: host, onReady: { port, key in
            do { try probe.ready(port, key, host: host, frame: button.frame) }
            catch { probe.failure = error; publisher.stop() }
        }, onConnect: { probe.connected = .now })
        if let failure = probe.failure { throw failure }
        try probe.observe(host)
        #expect(probe.state == "returned")
    }
}
#endif
