import DesignWorkbenchSwiftailKit
import SwiftUI

#if os(macOS)
import AppKit
import ServiceManagement

@MainActor
final class StudioMacAppDelegate: NSObject, NSApplicationDelegate {
    var onWillTerminate: (@MainActor () async -> Void)?

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        let handler = onWillTerminate
        onWillTerminate = nil
        if let handler {
            Task { @MainActor in
                await handler()
            }
        }
    }
}
#endif

@main
struct DesignWorkbenchStudioApp: App {
    private static let isRunningTests: Bool = {
        let env = ProcessInfo.processInfo.environment
        return env["XCTestConfigurationFilePath"] != nil || env["XCTestSessionIdentifier"] != nil
    }()

    @State private var store = StudioAppStore()
    @Environment(\.scenePhase) private var scenePhase

    #if os(macOS)
    @NSApplicationDelegateAdaptor(StudioMacAppDelegate.self) private var appDelegate
    #endif

    var body: some Scene {
        #if os(macOS)
        Window("Design Studio", id: "main") {
            rootContent
        }

        MenuBarExtra("Design Studio", systemImage: "slider.horizontal.below.square.and.square.filled") {
            StudioMenuBarContent(store: store)
        }
        #else
        WindowGroup {
            rootContent
        }
        #endif
    }

    private var rootContent: some View {
        ContentView(store: store)
            .onOpenURL { url in
                store.handleIncomingURL(url)
            }
            .task {
                guard !Self.isRunningTests else { return }
                #if os(macOS)
                let activeStore = store
                appDelegate.onWillTerminate = { [weak activeStore] in
                    await activeStore?.shutdownHubIntegration()
                }
                #endif
                await store.bootstrapHubIntegration()
            }
            .onChange(of: scenePhase) { _, newPhase in
                guard !Self.isRunningTests else { return }
                store.handleScenePhase(newPhase)
            }
    }
}

#if os(macOS)
private struct StudioMenuBarContent: View {
    @Environment(\.openWindow) private var openWindow
    @Bindable var store: StudioAppStore
    @State private var opensAtLogin = (SMAppService.mainApp.status == .enabled)

    var body: some View {
        if let hub = store.macHub {
            let liveCount = hub.projects.filter { $0.activity == .live }.count
            Text("허브 실행 중 · 라이브 \(liveCount)개 · 페어링 \(hub.pairedPeers.count)대")
            if !hub.pendingApprovals.isEmpty {
                Button("페어링 승인 요청 \(hub.pendingApprovals.count)건...") {
                    openMainWindow()
                    store.showPairingSheet = true
                }
            }
            if !hub.projects.isEmpty {
                Divider()
                ForEach(hub.projects) { proj in
                    Button("\(proj.activity == .live ? "●" : "○") \(proj.projectName) (R\(proj.round))") {
                        openMainWindow()
                        store.switchToHubProject(proj)
                    }
                }
            }
        } else {
            Text("허브 초기화 중...")
        }

        Divider()

        Button("프로젝트 폴더 추가...") {
            openMainWindow()
            store.macHub?.promptAndRegisterProjectFolder()
        }

        Button("기기 페어링...") {
            openMainWindow()
            store.showPairingSheet = true
        }

        Button("Design Studio 창 열기") {
            openMainWindow()
        }

        Divider()

        Toggle("로그인할 때 열기", isOn: Binding(
            get: { opensAtLogin },
            set: { enabled in
                do {
                    if enabled {
                        try SMAppService.mainApp.register()
                    } else {
                        try SMAppService.mainApp.unregister()
                    }
                } catch {
                    store.actionError = "로그인 항목 설정 실패: \(error.localizedDescription)"
                }
                opensAtLogin = (SMAppService.mainApp.status == .enabled)
            }
        ))

        Button("Design Studio 종료") {
            Task { @MainActor in
                await store.shutdownHubIntegration()
                NSApp.terminate(nil)
            }
        }
        .keyboardShortcut("q")
    }

    private func openMainWindow() {
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }
}
#endif
