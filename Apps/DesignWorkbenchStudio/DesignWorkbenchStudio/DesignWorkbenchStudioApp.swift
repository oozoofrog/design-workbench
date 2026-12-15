#if os(iOS)
import SwiftUI

/// iOS / iPadOS entry point. The macOS lifecycle lives in `MacPureMetal/MacPureMetalApp.swift` (pure AppKit).
@main
struct DesignWorkbenchStudioApp: App {
    private static let isRunningTests: Bool = {
        let env = ProcessInfo.processInfo.environment
        return env["XCTestConfigurationFilePath"] != nil || env["XCTestSessionIdentifier"] != nil
    }()

    @State private var store = StudioAppStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            rootContent
        }
    }

    private var rootContent: some View {
        ContentView(store: store)
            .onOpenURL { url in
                store.handleIncomingURL(url)
            }
            .task {
                guard !Self.isRunningTests else { return }
                await store.bootstrapHubIntegration()
            }
            .onChange(of: scenePhase) { _, newPhase in
                guard !Self.isRunningTests else { return }
                store.handleLifecyclePhase(StudioLifecyclePhase(newPhase))
            }
    }
}
#endif
