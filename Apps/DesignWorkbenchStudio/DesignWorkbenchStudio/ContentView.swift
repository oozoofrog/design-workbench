#if os(iOS)
import DesignWorkbenchSwiftailKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    /// `.full` is the complete SwiftUI window (iOS, iPadOS). `.centerStageOnly` renders just the center stage and
    /// its sheets, for the macOS AppKit shell, which owns the toolbar, layers sidebar and inspector natively.
    enum Chrome: Equatable {
        case full
        case centerStageOnly
    }

    @Bindable var store: StudioAppStore
    private let chrome: Chrome
    @Environment(\.colorScheme) private var systemColorScheme
    @State private var showInspector: Bool = true
    @State private var showLayersSidebar: Bool = true
    @State private var showQRScanner: Bool = false
    #if canImport(SwiftalPreview)
    @State private var showLiveView = false
    #endif
    @State private var showStandaloneImporter: Bool = false
    @State private var showStandaloneExporter: Bool = false
    @State private var standaloneExportData: Data = Data()

    init(store: StudioAppStore, chrome: Chrome = .full) {
        self.store = store
        self.chrome = chrome
    }

    private var showsEmbeddedChrome: Bool { chrome == .full }

    private var activeTheme: ResolvedStudioTheme? {
        store.resolvedTheme(isSystemDark: systemColorScheme == .dark)
    }

    private var navTitle: String {
        if let session = store.session {
            return session.project.name
        }
        if store.canvasEditor.isStandaloneMode {
            return store.canvasEditor.document.name
        }
        return "Design Studio"
    }

    @ViewBuilder
    var body: some View {
        switch chrome {
        case .full:
            withSheets(
                NavigationStack {
                    workspaceGroup
                        .navigationTitle(navTitle)
                        #if os(iOS)
                        .navigationBarTitleDisplayMode(.inline)
                        #endif
                        .toolbar {
                            toolbarContent
                        }
                }
            )
        case .centerStageOnly:
            withSheets(workspaceGroup)
        }
    }

    private var workspaceGroup: some View {
        Group {
            if store.session != nil {
                studioWorkspace
            } else if store.canvasEditor.isStandaloneMode {
                standaloneCanvasWorkspace
            } else {
                disconnectedWelcomeView
            }
        }
    }

    private func withSheets<Content: View>(_ content: Content) -> some View {
        content
        .fileImporter(
            isPresented: $showStandaloneImporter,
            allowedContentTypes: [.dwCanvas, .json]
        ) { result in
            if case let .success(url) = result {
                store.openStandaloneCanvas(url: url)
            }
        }
        .fileExporter(
            isPresented: $showStandaloneExporter,
            document: CanvasFileDocument(data: standaloneExportData),
            contentType: .dwCanvas,
            defaultFilename: "\(store.canvasEditor.document.name).dwcanvas"
        ) { result in
            if case let .failure(err) = result {
                store.actionError = err.localizedDescription
            }
        }
        .sheet(isPresented: $store.showPairingSheet) {
            if let client = store.iosHubClient {
                IOSPairingSheet(client: client)
            }
        }
        .sheet(isPresented: $showQRScanner) {
            QRScannerSheet { scanned in
                store.handleIncomingInput(scanned)
            }
        }
        #if canImport(SwiftalPreview)
        .onChange(of: store.liveRelayOffer, initial: true) { _, offer in
            if offer != nil { showLiveView = true }
        }
        .fullScreenCover(isPresented: $showLiveView, onDismiss: { store.liveRelayOffer = nil }) {
            LivePreviewPhone(offer: $store.liveRelayOffer)
        }
        #endif
    }

    @ViewBuilder
    private var studioWorkspace: some View {
        VStack(spacing: 0) {
            statusBanners

            Group {
                switch store.centerStageMode {
                case .draw:
                    HStack(spacing: 0) {
                        if showsEmbeddedChrome && showLayersSidebar {
                            LayersSidebarView(editor: store.canvasEditor)
                            Divider()
                        }
                        FigmaCanvasView(editor: store.canvasEditor, theme: activeTheme)
                            .saturation(store.previewGrayscaleWireframe ? 0 : 1)
                    }
                case .specimen:
                    if let theme = activeTheme {
                        NativeSpecimenView(store: store, theme: theme)
                    }
                case .draft:
                    if let draft = store.activeDraft, let draftURL = store.draftURL(for: draft) {
                        VStack(spacing: 0) {
                            if (store.session?.candidates.count ?? 0) > 1 || store.drafts.count > 1 {
                                draftStageHeaderBar
                            }
                            DraftWebView(
                                draftURL: draftURL,
                                token: store.activeTarget?.token,
                                reloadNonce: store.draftReloadNonce,
                                schemeLoader: store.activeDraftSchemeLoader,
                                grayscaleWireframe: store.previewGrayscaleWireframe,
                                theme: activeTheme,
                                dials: store.dials,
                                defaultDials: store.selectedCandidate?.defaultDials,
                                isDark: effectiveIsDark,
                                isHighContrast: store.previewHighContrast
                            )
                            Divider()
                            DecisionActionBarView(store: store, layout: .compactBar)
                        }
                    } else {
                        ContentUnavailableView {
                            Label("No Mounted Draft", systemImage: "safari")
                        } description: {
                            Text("Specimen으로 전환하거나 design-workbench open --draft <경로> 로 시안을 연결하세요.")
                        }
                    }
                case .scene3D:
                    if let dials3D = store.dials3D ?? store.selectedCandidate?.default3D {
                        Scene3DCanvasView(
                            dials3D: dials3D,
                            subject: store.session?.realContent.sceneSubject,
                            isDark: effectiveIsDark
                        )
                    } else {
                        ContentUnavailableView {
                            Label("No 3D Dials Configured", systemImage: "cube")
                        } description: {
                            Text("This session does not specify default3D parameters.")
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .modifier(EmbeddedInspector(enabled: showsEmbeddedChrome, isPresented: $showInspector) {
            if store.centerStageMode == .draw {
                CanvasInspectorView(editor: store.canvasEditor, studioStore: store, theme: activeTheme)
                    .inspectorColumnWidth(min: 300, ideal: 340, max: 400)
            } else {
                InspectorPanelView(store: store)
                    .inspectorColumnWidth(min: 300, ideal: 340, max: 400)
            }
        })
    }

    @ViewBuilder
    private var standaloneCanvasWorkspace: some View {
        VStack(spacing: 0) {
            statusBanners
            HStack(spacing: 0) {
                if showsEmbeddedChrome && showLayersSidebar {
                    LayersSidebarView(editor: store.canvasEditor)
                    Divider()
                }
                FigmaCanvasView(editor: store.canvasEditor, theme: nil)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .modifier(EmbeddedInspector(enabled: showsEmbeddedChrome, isPresented: $showInspector) {
            CanvasInspectorView(editor: store.canvasEditor, studioStore: nil, theme: nil)
                .inspectorColumnWidth(min: 300, ideal: 340, max: 400)
        })
    }

    private var draftStageHeaderBar: some View {
        VStack(spacing: 6) {
            if let candidates = store.session?.candidates, candidates.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Text("후보")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                        ForEach(candidates) { cand in
                            let selected = cand.id == (store.selectedCandidate?.id ?? "")
                            Button {
                                store.selectedCandidateId = cand.id
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: cand.effectiveLayoutProfile.systemImage)
                                        .font(.caption2)
                                        .foregroundStyle(selected ? Color.accentColor : .secondary)
                                    Circle()
                                        .fill(Color(hex: cand.palette.light.canvas))
                                        .frame(width: 8, height: 8)
                                        .overlay(Circle().strokeBorder(.secondary.opacity(0.45), lineWidth: 0.5))
                                    Circle()
                                        .fill(Color(hex: cand.palette.light.accent))
                                        .frame(width: 8, height: 8)
                                    Text(cand.name)
                                    if selected {
                                        Image(systemName: "checkmark")
                                            .font(.caption2.weight(.bold))
                                    }
                                }
                            }
                            .buttonStyle(.bordered)
                            .tint(selected ? .accentColor : .secondary)
                            .controlSize(.small)
                        }
                    }
                    .padding(.horizontal, 12)
                }
            }

            if store.drafts.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Text("시안")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                        ForEach(store.drafts) { draft in
                            let active = draft.id == store.activeDraft?.id
                            Button(draft.label) {
                                store.selectDraft(draft)
                            }
                            .buttonStyle(.bordered)
                            .tint(active ? .accentColor : .secondary)
                            .controlSize(.small)
                        }
                    }
                    .padding(.horizontal, 12)
                }
            }
        }
        .padding(.vertical, 8)
        .background(.bar)
    }

    @ViewBuilder
    private var statusBanners: some View {
        if let announcement = store.unseenLiveAnnouncement {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .foregroundStyle(Color.accentColor)
                Text("\(announcement.projectName) 리뷰 세션이 시작되었습니다.")
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                Spacer()
                Button("전환") {
                    store.switchToHubProject(announcement)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.mini)
                Button("닫기") {
                    store.dismissUnseenAnnouncement()
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color.accentColor.opacity(0.10))
        }

        if store.connectionPhase == .connecting {
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                VStack(alignment: .leading, spacing: 2) {
                    Text("프로젝트 워크스페이스를 여는 중...")
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                }
                Spacer()
                Button("취소") {
                    store.cancelConnection()
                }
                .font(.caption.weight(.medium))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.quaternary.opacity(0.6))
        } else if let err = store.actionError {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                Text(err)
                    .font(.caption)
                    .lineLimit(2)
                Spacer()
                Button("Dismiss") {
                    store.actionError = nil
                }
                .font(.caption.weight(.medium))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.red.opacity(0.12))
        } else if let banner = store.statusBanner {
            HStack(spacing: 8) {
                Image(systemName: store.isSamplePreview ? "eye.fill" : "checkmark.circle.fill")
                    .foregroundStyle(store.isSamplePreview ? Color.secondary : Color.green)
                Text(banner)
                    .font(.caption)
                    .lineLimit(2)
                Spacer()
                if let label = store.lastDraftUpdatedLabel {
                    Text(label)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                }
                Button("Hide") {
                    store.statusBanner = nil
                }
                .font(.caption.weight(.medium))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.quaternary.opacity(0.5))
        }
    }

    private var disconnectedWelcomeView: some View {
        VStack(spacing: 0) {
            statusBanners
            ScrollView {
                VStack(spacing: 20) {
                VStack(spacing: 10) {
                    Image(systemName: "slider.horizontal.below.square.and.square.filled")
                        .font(.system(size: 44))
                        .foregroundStyle(.tint)
                    Text("Design Workbench Studio")
                        .font(.title2.weight(.semibold))
                    Text(welcomeSubtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.top, 24)

                #if canImport(SwiftalPreview)
                VStack(spacing: 6) {
                    liveButton
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                    Text("페어링 없이 Mac에서 실행 중인 앱을 조작합니다.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                #endif

                pairedHubSection

                GroupBox {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("프로젝트 연결 없이 벡터·Auto Layout·Bezier·컴포넌트 편집을 독립 `.dwcanvas` 문서로 시작할 수 있습니다.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 10) {
                            Button {
                                store.newStandaloneCanvas()
                            } label: {
                                Label("새 캔버스 만들기", systemImage: "pencil.and.ruler")
                            }
                            .buttonStyle(.borderedProminent)

                            Button {
                                #if os(macOS)
                                store.canvasEditor.promptAndOpenStandaloneFile()
                                #else
                                showStandaloneImporter = true
                                #endif
                            } label: {
                                Label(".dwcanvas 열기...", systemImage: "doc")
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                } label: {
                    Label("독립 벡터 캔버스", systemImage: "scribble.variable")
                }

                Button("샘플 시안 둘러보기") {
                    store.loadSamplePreview()
                }
                .buttonStyle(.bordered)
                }
                .padding(20)
                .frame(maxWidth: 580)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private var welcomeSubtitle: String {
        if store.hubModeEnabled {
            let label = store.hubHostName.isEmpty ? "Mac" : store.hubHostName
            return "\(label)과(와) 상시 연동되어 있습니다. 등록된 프로젝트를 선택하면 딥링크 없이 즉시 열립니다."
        }
        return "Mac과 1회 페어링하면 이후부터 URL이나 토큰 없이 모든 프로젝트 시안이 자동으로 연동됩니다."
    }

    @ViewBuilder
    private var pairedHubSection: some View {
        #if os(macOS)
        if let hub = store.macHub {
            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label(
                            hub.nodeSnapshot.state.isRunning
                                ? "Mac 허브 실행 중 · 페어링 기기 \(hub.pairedPeers.count)대"
                                : "Mac 허브 상태: \(hub.nodeSnapshot.state.statusCode)",
                            systemImage: hub.nodeSnapshot.state.isRunning ? "checkmark.circle.fill" : "antenna.radiowaves.left.and.right"
                        )
                        .foregroundStyle(hub.nodeSnapshot.state.isRunning ? .green : .secondary)
                        .font(.subheadline.weight(.medium))
                        Spacer()
                        Button("기기 페어링...") {
                            store.showPairingSheet = true
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }

                    HStack(spacing: 8) {
                        Button("프로젝트 폴더 추가...") {
                            hub.promptAndRegisterProjectFolder()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        Text("design-workbench open --project <경로> 로도 등록할 수 있습니다.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    if !hub.pendingApprovals.isEmpty {
                        Button("승인 대기 요청 \(hub.pendingApprovals.count)건 확인...") {
                            store.showPairingSheet = true
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.orange)
                    }

                    if store.hubProjects.isEmpty {
                        Text("터미널에서 design-workbench open --project <경로> 를 실행하거나 위 버튼으로 등록하세요.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(store.hubProjects) { proj in
                            hubProjectRow(proj)
                        }
                    }
                }
            } label: {
                Label("상시 연동 허브", systemImage: "macstudio")
            }
        }
        #elseif os(iOS)
        if let client = store.iosHubClient {
            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    if let paired = client.pairedHost {
                        HStack {
                            Label("\(paired.name) 연동됨", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                                .font(.subheadline.weight(.medium))
                            Spacer()
                            Button("페어링 설정") {
                                store.showPairingSheet = true
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }

                        if store.hubProjects.isEmpty {
                            Text("Mac의 Design Studio에 프로젝트를 등록하면 별도 서버 없이 즉시 동기화됩니다.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(store.hubProjects) { proj in
                                hubProjectRow(proj)
                            }
                        }
                    } else {
                        Text("Mac의 Design Studio 메뉴 막대에서 '기기 페어링...' QR을 연 뒤 스캔하세요.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack {
                            Button {
                                showQRScanner = true
                            } label: {
                                Label("Mac QR 스캔", systemImage: "qrcode.viewfinder")
                            }
                            .buttonStyle(.borderedProminent)

                            Button("페어링 상태 보기") {
                                store.showPairingSheet = true
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
            } label: {
                Label("Mac 상시 연동", systemImage: "ipad.and.iphone")
            }
        }
        #endif
    }

    private func hubProjectRow(_ proj: HubProjectSummary) -> some View {
        Button {
            store.switchToHubProject(proj)
        } label: {
            HStack(spacing: 8) {
                Circle()
                    .fill(proj.activity == .live ? Color.green : Color.secondary.opacity(0.5))
                    .frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 2) {
                    Text(proj.projectName)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                    Text("\(proj.activity == .live ? "Live" : "대기 · 탭하여 열기") · Round \(proj.round) · 시안 \(proj.draftCount)개 · \(proj.status.badgeTitle)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .padding(.vertical, 4)
        }
        .buttonStyle(.plain)
    }

    #if canImport(SwiftalPreview)
    private var liveButton: some View {
        Button { showLiveView = true } label: {
            Label("실시간 뷰", systemImage: "macbook.and.iphone")
        }
        .accessibilityIdentifier("studio.live.open")
    }
    #endif

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        #if canImport(SwiftalPreview)
        if store.session != nil || store.canvasEditor.isStandaloneMode {
            ToolbarItem(placement: .topBarLeading) { liveButton }
        }
        #endif
        if store.session != nil {
            if store.hubModeEnabled || !store.hubProjects.isEmpty {
                ToolbarItem(placement: .navigation) {
                    Button {
                        store.returnToProjectList()
                    } label: {
                        Label("프로젝트 목록", systemImage: "chevron.left")
                    }
                }
            }

            ToolbarItem(placement: .principal) {
                Picker("Stage", selection: $store.centerStageMode) {
                    ForEach(store.availableStages) { stage in
                        Label(stage.title, systemImage: stage.systemImage).tag(stage)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 420)
            }

            ToolbarItemGroup(placement: .primaryAction) {
                if store.centerStageMode == .draw {
                    Button {
                        showLayersSidebar.toggle()
                    } label: {
                        Label("레이어", systemImage: "sidebar.left")
                    }
                }
                if !store.hubProjects.isEmpty {
                    Menu {
                        Button {
                            store.returnToProjectList()
                        } label: {
                            Label("프로젝트 목록 보기", systemImage: "list.bullet.rectangle")
                        }
                        Divider()
                        ForEach(store.hubProjects) { proj in
                            Button {
                                store.switchToHubProject(proj)
                            } label: {
                                let prefix = proj.activity == .live ? "● " : "○ "
                                if proj.projectId == store.focusedProjectId {
                                    Label("\(prefix)\(proj.projectName)", systemImage: "checkmark")
                                } else {
                                    Text("\(prefix)\(proj.projectName) (R\(proj.round))")
                                }
                            }
                        }
                    } label: {
                        let liveCount = store.hubProjects.filter { $0.activity == .live }.count
                        Label("프로젝트 (\(liveCount))", systemImage: "rectangle.stack")
                    }
                }

                if store.centerStageMode != .scene3D {
                    Button {
                        store.previewGrayscaleWireframe.toggle()
                    } label: {
                        Label(
                            "흑백 실루엣",
                            systemImage: store.previewGrayscaleWireframe
                                ? "circle.lefthalf.filled.inverse"
                                : "circle.lefthalf.filled"
                        )
                    }
                    .tint(store.previewGrayscaleWireframe ? .orange : nil)
                    .help("흑백 와이어프레임 실루엣 테스트: 색상·서체를 제거해 구조 차이만 비교")
                }

                if store.centerStageMode == .draft {
                    Button {
                        store.reloadActiveDraft()
                    } label: {
                        Label("Reload Draft", systemImage: "arrow.clockwise")
                    }
                }

                Menu {
                    Picker("Appearance", selection: $store.previewAppearance) {
                        ForEach(PreviewAppearanceMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    Toggle("High Contrast", isOn: $store.previewHighContrast)
                    Toggle("흑백 와이어프레임 실루엣", isOn: $store.previewGrayscaleWireframe)
                    Divider()
                    Button("기기 페어링...") {
                        store.showPairingSheet = true
                    }
                    if store.activeTarget != nil || store.isSamplePreview {
                        Button("Disconnect", role: .destructive) {
                            store.disconnect()
                        }
                    }
                } label: {
                    Label(connectionBadgeText, systemImage: connectionBadgeIcon)
                }

                Button {
                    showInspector.toggle()
                } label: {
                    Label("Inspector", systemImage: "sidebar.right")
                }
            }
        } else if store.canvasEditor.isStandaloneMode {
            ToolbarItem(placement: .navigation) {
                Button {
                    store.canvasEditor.closeStandalone()
                } label: {
                    Label("홈", systemImage: "chevron.left")
                }
            }

            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    showLayersSidebar.toggle()
                } label: {
                    Label("레이어", systemImage: "sidebar.left")
                }

                Button {
                    #if os(macOS)
                    store.canvasEditor.promptAndSaveStandaloneFile(saveAs: false)
                    #else
                    if let data = try? store.canvasEditor.encodedDocumentData() {
                        standaloneExportData = data
                        showStandaloneExporter = true
                    }
                    #endif
                } label: {
                    Label("저장", systemImage: "square.and.arrow.down")
                }

                Button {
                    store.canvasEditor.showExportSheet = true
                } label: {
                    Label("Export", systemImage: "square.and.arrow.up")
                }

                Button {
                    showInspector.toggle()
                } label: {
                    Label("Inspector", systemImage: "sidebar.right")
                }
            }
        } else {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    store.newStandaloneCanvas()
                } label: {
                    Label("새 캔버스", systemImage: "pencil.and.ruler")
                }
                Button {
                    store.showPairingSheet = true
                } label: {
                    Label("기기 페어링", systemImage: "qrcode")
                }
            }
        }
    }

    private var effectiveIsDark: Bool {
        switch store.previewAppearance {
        case .system: systemColorScheme == .dark
        case .light: false
        case .dark: true
        }
    }

    private var connectionBadgeText: String {
        if store.isSamplePreview { return "Sample" }
        return store.connectionPhase.statusLabel
    }

    private var connectionBadgeIcon: String {
        if store.isSamplePreview { return "eye" }
        switch store.connectionPhase {
        case .connected: return "dot.radiowaves.left.and.right"
        case .connecting, .reconnecting: return "arrow.triangle.2.circlepath"
        case .failed: return "exclamationmark.triangle"
        case .disconnected: return "antenna.radiowaves.left.and.right.slash"
        }
    }
}

/// Applies `.inspector` only when the SwiftUI view owns the inspector (not when the AppKit shell does).
private struct EmbeddedInspector<InspectorContent: View>: ViewModifier {
    let enabled: Bool
    @Binding var isPresented: Bool
    @ViewBuilder let inspector: () -> InspectorContent

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content.inspector(isPresented: $isPresented) { inspector() }
        } else {
            content
        }
    }
}
#endif
