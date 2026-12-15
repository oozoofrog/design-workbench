#if os(macOS)
import AppKit
import ServiceManagement

/// Replaces SwiftUI `MenuBarExtra`. The menu is rebuilt from live hub/project state in `menuNeedsUpdate(_:)`.
@MainActor
final class MacStatusBarController: NSObject, NSMenuDelegate {
    private let store: StudioAppStore
    private let actions: MacStudioActions
    private var statusItem: NSStatusItem?

    init(store: StudioAppStore, actions: MacStudioActions) {
        self.store = store
        self.actions = actions
        super.init()
    }

    func install() {
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(
            systemSymbolName: "slider.horizontal.below.square.and.square.filled",
            accessibilityDescription: "Design Studio"
        )
        let menu = NSMenu(title: "Design Studio")
        menu.delegate = self
        item.menu = menu
        statusItem = item
    }

    func uninstall() {
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
        statusItem = nil
    }

    // MARK: NSMenuDelegate

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        if let hub = store.macHub {
            let liveCount = hub.projects.filter { $0.activity == .live }.count
            menu.addItem(disabled("허브 실행 중 · 라이브 \(liveCount)개"))
            menu.addItem(disabled("연결된 기기 \(hub.pairedPeers.count)대"))
            if !hub.pendingApprovals.isEmpty {
                menu.addItem(item("페어링 승인 요청 \(hub.pendingApprovals.count)건…", #selector(MacStudioActions.showPairing(_:))))
            }
            if !hub.projects.isEmpty {
                menu.addItem(.separator())
                for project in hub.projects {
                    let row = item(
                        "\(project.activity == .live ? "●" : "○") \(project.projectName) (R\(project.round))",
                        #selector(MacStudioActions.openProject(_:))
                    )
                    row.representedObject = project.projectId
                    menu.addItem(row)
                }
            }
        } else {
            menu.addItem(disabled("허브 초기화 중..."))
        }

        menu.addItem(.separator())
        menu.addItem(item("프로젝트 폴더 추가…", #selector(MacStudioActions.openProjectFolder(_:))))
        menu.addItem(item("새 독립 캔버스 (.dwcanvas)", #selector(MacStudioActions.newCanvas(_:))))
        menu.addItem(item("기기 페어링…", #selector(MacStudioActions.showPairing(_:))))
        menu.addItem(item("Design Studio 창 열기", #selector(MacStudioActions.openMainWindow(_:))))

        menu.addItem(.separator())
        menu.addItem(item("로그인할 때 열기", #selector(MacStudioActions.toggleLaunchAtLogin(_:))))

        let quit = item("Design Studio 종료", #selector(MacStudioActions.quit(_:)))
        quit.keyEquivalent = "q"
        menu.addItem(quit)
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = actions
        return item
    }

    private func disabled(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }
}
#endif
