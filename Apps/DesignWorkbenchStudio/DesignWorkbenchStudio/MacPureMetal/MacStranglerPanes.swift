#if os(macOS)
import AppKit
import SwiftUI

// ┌──────────────────────────────────────────────────────────────────────────────────────────────┐
// │ STRANGLER FILE — the ONLY place the macOS AppKit shell touches SwiftUI pane views.            │
// │ Wave 2 deletes this file once each pane is replaced by its Swiftal view; `StudioWindowController` │
// │ then swaps `MacStranglerPanes.makeSidebar/CenterStage/Inspector` for the Swiftal-backed pane.     │
// └──────────────────────────────────────────────────────────────────────────────────────────────┘

@MainActor
enum MacStranglerPanes {
    static func makeSidebar(store: StudioAppStore) -> NSViewController {
        host(StranglerSidebarPane(store: store))
    }

    static func makeCenterStage(store: StudioAppStore) -> NSViewController {
        host(ContentView(store: store, chrome: .centerStageOnly))
    }

    static func makeInspector(store: StudioAppStore) -> NSViewController {
        host(StranglerInspectorPane(store: store))
    }

    private static func host<Content: View>(_ view: Content) -> NSViewController {
        let controller = NSHostingController(rootView: view)
        // The split view owns pane sizing; hosted SwiftUI content must not drive the window's size.
        controller.sizingOptions = []
        return controller
    }
}

private struct StranglerSidebarPane: View {
    @Bindable var store: StudioAppStore

    private var showsLayers: Bool {
        (store.session != nil && store.centerStageMode == .draw) || store.canvasEditor.isStandaloneMode
    }

    var body: some View {
        if showsLayers {
            LayersSidebarView(editor: store.canvasEditor)
        } else {
            projectList
        }
    }

    private var projectList: some View {
        List {
            Section("Projects") {
                ForEach(store.hubProjects) { project in
                    Button {
                        store.switchToHubProject(project)
                    } label: {
                        HStack(spacing: 8) {
                            Circle()
                                .fill(project.activity == .live ? Color.green : Color.secondary.opacity(0.5))
                                .frame(width: 8, height: 8)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(project.projectName)
                                    .font(.subheadline.weight(project.projectId == store.focusedProjectId ? .semibold : .regular))
                                Text("Round \(project.round) · \(project.status.badgeTitle)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .listStyle(.sidebar)
        .overlay {
            if store.hubProjects.isEmpty {
                Text("등록된 프로젝트가 없습니다")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct StranglerInspectorPane: View {
    @Bindable var store: StudioAppStore
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if store.session != nil {
            if store.centerStageMode == .draw {
                CanvasInspectorView(
                    editor: store.canvasEditor,
                    studioStore: store,
                    theme: store.resolvedTheme(isSystemDark: colorScheme == .dark)
                )
            } else {
                InspectorPanelView(store: store)
            }
        } else if store.canvasEditor.isStandaloneMode {
            CanvasInspectorView(editor: store.canvasEditor, studioStore: nil, theme: nil)
        } else {
            Color.clear
        }
    }
}
#endif
