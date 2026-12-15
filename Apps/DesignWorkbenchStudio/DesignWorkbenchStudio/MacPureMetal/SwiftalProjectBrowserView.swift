#if os(macOS)
import AppKit
import CoreGraphics
import DesignWorkbenchSwiftailKit
import Foundation
import Swiftal

// MARK: - State & actions

struct SwiftalProjectBrowserState: Sendable, Equatable {
    var shell: StudioShellSnapshot
    var palette: DBPPalette
    /// `true` when this Mac runs a hub that can register project folders.
    var canRegisterFolders: Bool
}

struct SwiftalProjectBrowserActions: Sendable {
    var openProject: @Sendable (HubProjectSummary) -> Void = { _ in }
    var openFolder: @Sendable () -> Void = {}
    var newCanvas: @Sendable () -> Void = {}
    var showPairing: @Sendable () -> Void = {}
    var loadSample: @Sendable () -> Void = {}
    var dismissError: @Sendable () -> Void = {}

    static let none = SwiftalProjectBrowserActions()
}

private func dbpSubtitle(_ shell: StudioShellSnapshot) -> String {
    if shell.hubEnabled {
        return "Mac 허브와 상시 연동되어 있습니다. 등록된 프로젝트를 선택하면 딥링크 없이 바로 열립니다."
    }
    return "Mac과 1회 페어링하면 이후부터 URL이나 토큰 없이 모든 프로젝트 시안이 자동으로 연동됩니다."
}

private func dbpHubStatus(_ shell: StudioShellSnapshot, palette: DBPPalette) -> (title: String, tint: ColorRGBA) {
    if shell.hubRunning {
        return ("Mac 허브 실행 중 · 페어링 기기 \(shell.hubPeerCount)대", palette.success)
    }
    if shell.hubEnabled {
        return ("Mac 허브 준비 중", palette.warning)
    }
    return ("Mac 허브 꺼짐", palette.muted)
}

private func dbpProjectDot(_ project: HubProjectSummary, palette: DBPPalette) -> ColorRGBA {
    project.activity == .live ? palette.success : palette.muted.opacity(0.55)
}

// MARK: - Project browser (center welcome / gallery)

struct SwiftalProjectCardView: SwiftalView {
    let project: HubProjectSummary
    let palette: DBPPalette
    let onOpen: @Sendable (HubProjectSummary) -> Void

    var body: some SwiftalView {
        let project = self.project
        let onOpen = self.onOpen
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Circle(fill: dbpProjectDot(project, palette: palette)).frame(width: 8, height: 8)
                Text(project.projectName, lineLimit: 1)
                    .font(FontSpec(size: 13, weight: .semibold))
                    .foregroundColor(palette.text)
                Spacer()
                DBPBadge(title: project.status.badgeTitle, tint: palette.tint(for: project.status))
            }
            Text(project.projectDir, lineLimit: 1, truncationMode: .middle)
                .font(FontSpec(size: 11, monospaced: true))
                .foregroundColor(palette.muted)
            Text("\(project.activity == .live ? "Live" : "대기") · Round \(project.round) · 시안 \(project.draftCount)개", lineLimit: 1)
                .font(FontSpec(size: 11))
                .foregroundColor(palette.muted)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.surface, cornerRadius: 10)
        .border(palette.border, width: 1, cornerRadius: 10)
        .cursor(.pointingHand)
        .onTap { onOpen(project) }
        .accessibility(
            label: "\(project.projectName), Round \(project.round), \(project.status.badgeTitle)",
            pressAction: { onOpen(project) }
        )
    }
}

/// Center welcome / project gallery shown while no project session or standalone canvas is open.
struct SwiftalProjectBrowserRootView: SwiftalView {
    static let columns = 2

    let state: SwiftalProjectBrowserState
    let actions: SwiftalProjectBrowserActions

    init(state: SwiftalProjectBrowserState, actions: SwiftalProjectBrowserActions = .none) {
        self.state = state
        self.actions = actions
    }

    var body: some SwiftalView {
        let shell = state.shell
        let palette = state.palette
        let actions = self.actions
        let projects = shell.projects
        let hub = dbpHubStatus(shell, palette: palette)
        let rowCount = (projects.count + Self.columns - 1) / Self.columns
        return VStack(spacing: 0) {
            ScrollView(.vertical, id: "projects.browser") {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            Text("Design Studio")
                                .font(FontSpec(size: 24, weight: .bold))
                                .foregroundColor(palette.text)
                            DBPBadge(title: hub.title, tint: hub.tint)
                            Spacer()
                            if shell.pendingApprovalCount > 0 {
                                DBPButton("승인 대기 \(shell.pendingApprovalCount)건 확인", kind: .primary, palette: palette,
                                          identifier: "browser.approvals", action: actions.showPairing)
                            }
                        }
                        Text(dbpSubtitle(shell))
                            .font(FontSpec(size: 13))
                            .foregroundColor(palette.muted)
                    }

                    HStack(spacing: 8) {
                        DBPButton("프로젝트 폴더 열기", kind: .primary, enabled: state.canRegisterFolders, palette: palette,
                                  identifier: "browser.openFolder", action: actions.openFolder)
                        DBPButton("새 캔버스", palette: palette, identifier: "browser.newCanvas", action: actions.newCanvas)
                        DBPButton("페어링 설정", palette: palette, identifier: "browser.pairing", action: actions.showPairing)
                        DBPButton("샘플 시안 둘러보기", palette: palette, identifier: "browser.sample", action: actions.loadSample)
                        Spacer()
                    }

                    if let error = shell.actionError {
                        HStack(spacing: 8) {
                            Text(error, lineLimit: 2)
                                .font(FontSpec(size: 12))
                                .foregroundColor(palette.danger)
                            Spacer()
                            DBPButton("닫기", palette: palette, identifier: "browser.dismissError", action: actions.dismissError)
                        }
                        .padding(10)
                        .background(palette.danger.opacity(0.12), cornerRadius: 8)
                    } else if let banner = shell.statusBanner {
                        Text(banner, lineLimit: 2)
                            .font(FontSpec(size: 12))
                            .foregroundColor(palette.muted)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(palette.raised, cornerRadius: 8)
                    }

                    Text(projects.isEmpty ? "프로젝트" : "프로젝트 \(projects.count)개")
                        .font(FontSpec(size: 12, weight: .semibold))
                        .foregroundColor(palette.muted)

                    if projects.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("등록된 프로젝트가 없습니다")
                                .font(FontSpec(size: 13, weight: .semibold))
                                .foregroundColor(palette.text)
                            Text("터미널에서 design-workbench open --project <경로> 를 실행하거나 '프로젝트 폴더 열기'로 등록하세요.")
                                .font(FontSpec(size: 12))
                                .foregroundColor(palette.muted)
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(palette.surface, cornerRadius: 10)
                        .border(palette.border, width: 1, cornerRadius: 10)
                    } else {
                        VStack(spacing: 12) {
                            ForEach(0..<rowCount) { row in
                                HStack(alignment: .top, spacing: 12) {
                                    ForEach(0..<Self.columns) { column in
                                        let index = row * Self.columns + column
                                        if index < projects.count {
                                            SwiftalProjectCardView(project: projects[index], palette: palette,
                                                                   onOpen: actions.openProject)
                                        } else {
                                            Spacer().frame(maxWidth: .infinity)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(24)
                .frame(maxWidth: 900, alignment: .topLeading)
                .frame(maxWidth: .infinity, alignment: .top)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.ground)
    }
}

// MARK: - Sidebar project list

struct SwiftalProjectSidebarRootView: SwiftalView {
    let state: SwiftalProjectBrowserState
    let actions: SwiftalProjectBrowserActions

    init(state: SwiftalProjectBrowserState, actions: SwiftalProjectBrowserActions = .none) {
        self.state = state
        self.actions = actions
    }

    var body: some SwiftalView {
        let shell = state.shell
        let palette = state.palette
        let actions = self.actions
        let projects = shell.projects
        return VStack(alignment: .leading, spacing: 0) {
            Text("PROJECTS")
                .font(FontSpec(size: 11, weight: .semibold, tracking: 0.6))
                .foregroundColor(palette.muted)
                .padding(horizontal: 14, vertical: 12)
            ScrollView(.vertical, id: "projects.sidebar") {
                VStack(alignment: .leading, spacing: 2) {
                    if projects.isEmpty {
                        Text("등록된 프로젝트가 없습니다")
                            .font(FontSpec(size: 12))
                            .foregroundColor(palette.muted)
                            .padding(horizontal: 14, vertical: 8)
                    }
                    ForEach(0..<projects.count) { index in
                        let project = projects[index]
                        let active = project.projectId == shell.activeProjectId
                        HStack(spacing: 8) {
                            Circle(fill: dbpProjectDot(project, palette: palette)).frame(width: 8, height: 8)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(project.projectName, lineLimit: 1)
                                    .font(FontSpec(size: 13, weight: active ? .semibold : .regular))
                                    .foregroundColor(palette.text)
                                Text("Round \(project.round) · \(project.status.badgeTitle)", lineLimit: 1)
                                    .font(FontSpec(size: 11))
                                    .foregroundColor(palette.muted)
                            }
                            Spacer()
                        }
                        .padding(horizontal: 10, vertical: 7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(active ? palette.accent.opacity(0.20) : .clear, cornerRadius: 7)
                        .cursor(.pointingHand)
                        .onTap { actions.openProject(project) }
                        .accessibility(
                            label: "\(project.projectName), Round \(project.round), \(project.status.badgeTitle)",
                            isSelected: active, pressAction: { actions.openProject(project) }
                        )
                    }
                }
                .padding(horizontal: 8, vertical: 0)
            }
            DBPDivider(color: palette.border)
            HStack {
                DBPButton("+ 폴더 등록", enabled: state.canRegisterFolders, palette: palette,
                          identifier: "sidebar.registerFolder", action: actions.openFolder)
                Spacer()
            }
            .padding(10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.bar)
    }
}

// MARK: - View controllers

@MainActor
private final class SwiftalProjectPane {
    let store: StudioAppStore
    let signal: Signal<SwiftalProjectBrowserState>
    private(set) var shell: StudioShellSnapshot
    private(set) var palette = DBPPalette.dark

    init(store: StudioAppStore, shell: StudioShellSnapshot) {
        self.store = store
        self.shell = shell
        self.signal = Signal(SwiftalProjectBrowserState(shell: shell, palette: .dark, canRegisterFolders: store.macHub != nil))
    }

    func makeState() -> SwiftalProjectBrowserState {
        SwiftalProjectBrowserState(shell: shell, palette: palette, canRegisterFolders: store.macHub != nil)
    }

    func update(_ shell: StudioShellSnapshot) {
        self.shell = shell
        signal.value = makeState()
    }

    /// Returns `true` when the palette changed.
    func setPalette(_ next: DBPPalette) -> Bool {
        guard next != palette else { return false }
        palette = next
        signal.value = makeState()
        return true
    }

    func makeActions() -> SwiftalProjectBrowserActions {
        SwiftalProjectBrowserActions(
            openProject: { [weak self] project in dbpOnMain { self?.store.switchToHubProject(project) } },
            openFolder: { [weak self] in dbpOnMain { self?.openFolder() } },
            newCanvas: { [weak self] in dbpOnMain { self?.store.newStandaloneCanvas() } },
            showPairing: { [weak self] in dbpOnMain { self?.store.showPairingSheet = true } },
            loadSample: { [weak self] in dbpOnMain { self?.store.loadSamplePreview() } },
            dismissError: { [weak self] in dbpOnMain { self?.store.actionError = nil } }
        )
    }

    private func openFolder() {
        guard let hub = store.macHub else {
            store.actionError = "Mac 허브가 아직 시작되지 않아 프로젝트 폴더를 등록할 수 없습니다."
            return
        }
        hub.promptAndRegisterProjectFolder()
    }
}

/// Center project browser (`shell.isProjectBrowser == true`): header, primary actions and a project card grid.
@MainActor
final class SwiftalProjectBrowserViewController: NSViewController {
    private let pane: SwiftalProjectPane
    private(set) var hostView: SwiftalHostView?

    init(store: StudioAppStore, bridge: StudioViewStateBridge) {
        pane = SwiftalProjectPane(store: store, shell: bridge.shell)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func loadView() {
        let root = DBPAppearanceView()
        root.onAppearanceChange = { [weak self] appearance in self?.applyAppearance(appearance) }
        _ = pane.setPalette(DBPPalette.resolve(for: root.effectiveAppearance))
        let signal = pane.signal
        let actions = pane.makeActions()
        hostView = DBPHost.make(clearColor: pane.palette.ground) {
            SwiftalProjectBrowserRootView(state: signal.value, actions: actions)
        }
        if let hostView {
            hostView.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(hostView)
            NSLayoutConstraint.activate([
                hostView.topAnchor.constraint(equalTo: root.topAnchor),
                hostView.bottomAnchor.constraint(equalTo: root.bottomAnchor),
                hostView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
                hostView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            ])
        }
        view = root
    }

    func update(_ shell: StudioShellSnapshot) {
        _ = view
        pane.update(shell)
    }

    private func applyAppearance(_ appearance: NSAppearance) {
        if pane.setPalette(DBPPalette.resolve(for: appearance)) { hostView?.updateClearColor(pane.palette.ground) }
    }
}

/// Left sidebar project list (shown whenever the Canvas layers sidebar is not).
@MainActor
final class SwiftalProjectSidebarViewController: NSViewController {
    private let pane: SwiftalProjectPane
    private(set) var hostView: SwiftalHostView?

    init(store: StudioAppStore, bridge: StudioViewStateBridge) {
        pane = SwiftalProjectPane(store: store, shell: bridge.shell)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func loadView() {
        let root = DBPAppearanceView()
        root.onAppearanceChange = { [weak self] appearance in self?.applyAppearance(appearance) }
        _ = pane.setPalette(DBPPalette.resolve(for: root.effectiveAppearance))
        let signal = pane.signal
        let actions = pane.makeActions()
        hostView = DBPHost.make(clearColor: pane.palette.bar) {
            SwiftalProjectSidebarRootView(state: signal.value, actions: actions)
        }
        if let hostView {
            hostView.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(hostView)
            NSLayoutConstraint.activate([
                hostView.topAnchor.constraint(equalTo: root.topAnchor),
                hostView.bottomAnchor.constraint(equalTo: root.bottomAnchor),
                hostView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
                hostView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            ])
        }
        view = root
    }

    func update(_ shell: StudioShellSnapshot) {
        _ = view
        pane.update(shell)
    }

    private func applyAppearance(_ appearance: NSAppearance) {
        if pane.setPalette(DBPPalette.resolve(for: appearance)) { hostView?.updateClearColor(pane.palette.bar) }
    }
}
#endif
