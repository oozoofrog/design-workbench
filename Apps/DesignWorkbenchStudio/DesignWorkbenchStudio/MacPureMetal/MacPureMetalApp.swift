#if os(macOS)
import AppKit

/// Pure-AppKit macOS entry point (replaces the SwiftUI `App` / `Window` / `MenuBarExtra` / `.commands` lifecycle).
@main
enum MacPureMetalEntryPoint {
    /// Parity with the previous SwiftUI `isRunningTests` guard: under XCTest the delegate stays inert
    /// (no hub, no windows, no status item).
    static let isRunningTests: Bool = {
        let env = ProcessInfo.processInfo.environment
        return env["XCTestConfigurationFilePath"] != nil || env["XCTestSessionIdentifier"] != nil
    }()

    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = MacStudioAppDelegate(isRunningTests: isRunningTests)
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
        // `NSApplication.delegate` is weak; keep the delegate alive for the lifetime of `run()`.
        withExtendedLifetime(delegate) {}
    }
}

@MainActor
final class MacStudioAppDelegate: NSObject, NSApplicationDelegate {
    private let isRunningTests: Bool

    private var store: StudioAppStore?
    private var bridge: StudioViewStateBridge?
    private var actions: MacStudioActions?
    private var windowController: StudioWindowController?
    private var statusBar: MacStatusBarController?
    private var observers: [NSObjectProtocol] = []
    private var didBoot = false
    private var didShutdown = false

    init(isRunningTests: Bool) {
        self.isRunningTests = isRunningTests
        super.init()
    }

    // MARK: NSApplicationDelegate

    func applicationDidFinishLaunching(_ notification: Notification) {
        bootIfNeeded()
        showMainWindow()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// Reopen the main window from the Dock when every window is closed.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { showMainWindow() }
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard bootIfNeeded(), let store else { return }
        for url in urls {
            store.handleIncomingURL(url)
        }
        showMainWindow()
    }

    /// Lets the async hub shutdown finish before the process exits (bounded by a short timeout).
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard didBoot, !didShutdown, let store else { return .terminateNow }
        didShutdown = true
        var replied = false
        let reply = {
            guard !replied else { return }
            replied = true
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        Task { @MainActor in
            await store.shutdownHubIntegration()
            reply()
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(5))
            reply()
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        bridge?.stop()
        statusBar?.uninstall()
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        // Normal quits already shut the hub down in `applicationShouldTerminate`; this covers forced exits.
        guard didBoot, !didShutdown, let store else { return }
        didShutdown = true
        Task { @MainActor in
            await store.shutdownHubIntegration()
        }
    }

    // MARK: Boot

    /// Builds the whole shell once. Returns `false` (and does nothing) under XCTest.
    @discardableResult
    private func bootIfNeeded() -> Bool {
        guard !isRunningTests else { return false }
        if didBoot { return true }
        didBoot = true

        let store = StudioAppStore()
        let actions = MacStudioActions(store: store)
        let bridge = StudioViewStateBridge(store: store, isSystemDark: Self.systemIsDark())
        self.store = store
        self.actions = actions
        self.bridge = bridge

        actions.showMainWindow = { [weak self] in self?.showMainWindow() }
        actions.requestQuit = { NSApp.terminate(nil) }

        MacMainMenuBuilder.install(actions: actions)

        // The window wires all six bridge callbacks (shell, inspector, specimen, draft bar, pairing, canvas chrome)
        // to its pure-Metal panes before observation starts, so `start()`'s initial emit seeds every pane.
        let windowController = StudioWindowController(store: store, bridge: bridge, actions: actions)
        self.windowController = windowController
        bridge.start()

        let statusBar = MacStatusBarController(store: store, actions: actions)
        statusBar.install()
        self.statusBar = statusBar

        observeLifecycle(store: store, bridge: bridge)

        Task { @MainActor in
            await store.bootstrapHubIntegration()
        }
        return true
    }

    private func observeLifecycle(store: StudioAppStore, bridge: StudioViewStateBridge) {
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                store.handleLifecyclePhase(.active)
                bridge.isSystemDark = Self.systemIsDark()
            }
        })
        observers.append(center.addObserver(
            forName: NSApplication.didResignActiveNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                store.handleLifecyclePhase(.inactive)
            }
        })
    }

    private func showMainWindow() {
        guard let windowController else { return }
        windowController.showWindow(nil)
        windowController.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private static func systemIsDark() -> Bool {
        NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }
}
#endif
