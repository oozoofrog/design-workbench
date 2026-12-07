import DesignWorkbenchSwiftailKit
import SwiftUI

struct ContentView: View {
    @Bindable var store: StudioAppStore
    @Environment(\.colorScheme) private var systemColorScheme
    @State private var showInspector: Bool = true
    @State private var showQRScanner: Bool = false
    @State private var quickConnectURL: String = ""

    var body: some View {
        NavigationStack {
            Group {
                if store.session != nil {
                    studioWorkspace
                } else {
                    disconnectedWelcomeView
                }
            }
            .navigationTitle(store.session?.project.name ?? "Design Studio")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                toolbarContent
            }
        }
        .sheet(isPresented: $store.showConnectionSheet) {
            ConnectionSheetView(store: store)
        }
        .sheet(isPresented: $store.showPairingSheet) {
            #if os(macOS)
            if let hub = store.macHub {
                MacPairingSheet(hub: hub)
            }
            #elseif os(iOS)
            if let client = store.iosHubClient {
                IOSPairingSheet(client: client)
            }
            #endif
        }
        .sheet(isPresented: $showQRScanner) {
            QRScannerSheet { scanned in
                store.handleIncomingInput(scanned)
            }
        }
        .onChange(of: store.lastIncomingURLString) { _, newValue in
            if !newValue.isEmpty {
                quickConnectURL = newValue
            }
        }
    }

    @ViewBuilder
    private var studioWorkspace: some View {
        VStack(spacing: 0) {
            statusBanners

            Group {
                switch store.centerStageMode {
                case .specimen:
                    if let theme = store.resolvedTheme(systemColorScheme: systemColorScheme) {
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
                                schemeLoader: store.activeDraftSchemeLoader
                            )
                            Divider()
                            DecisionActionBarView(store: store, layout: .compactBar)
                        }
                    } else {
                        ContentUnavailableView {
                            Label("No Mounted Draft", systemImage: "safari")
                        } description: {
                            Text("Switch back to Specimen or pass --draft when launching design-workbench review.")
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
        .inspector(isPresented: $showInspector) {
            InspectorPanelView(store: store)
                .inspectorColumnWidth(min: 300, ideal: 340, max: 400)
        }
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
                                    Circle()
                                        .fill(Color(hex: cand.palette.light.canvas))
                                        .frame(width: 9, height: 9)
                                        .overlay(Circle().strokeBorder(.secondary.opacity(0.45), lineWidth: 0.5))
                                    Circle()
                                        .fill(Color(hex: cand.palette.light.accent))
                                        .frame(width: 9, height: 9)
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
                    Text("Connecting to \(store.activeTarget?.baseURL.absoluteString ?? "review server")...")
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                    if store.activeTarget?.isPrivateLanIP == true {
                        Text("Local Wi-Fi address. Remotely (LTE/5G), launch with --transport cloudflared.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button("Cancel") {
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

                pairedHubSection

                GroupBox("수동 URL 연결 (선택)") {
                    VStack(spacing: 12) {
                        TextField("https://.../?t=... or design-workbench://connect?url=...", text: $quickConnectURL)
                            .textFieldStyle(.roundedBorder)
                            .autocorrectionDisabled()
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            .keyboardType(.URL)
                            #endif

                        HStack {
                            #if os(iOS)
                            Button {
                                showQRScanner = true
                            } label: {
                                Label("Scan QR", systemImage: "qrcode.viewfinder")
                            }
                            .buttonStyle(.bordered)
                            #endif

                            Button("Sample Preview") {
                                store.loadSamplePreview()
                            }
                            .buttonStyle(.bordered)

                            Spacer()

                            Button("Connect") {
                                store.connect(rawInput: quickConnectURL)
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(StudioConnectionTarget.parse(quickConnectURL) == nil || store.connectionPhase == .connecting)
                        }

                        if store.connectionPhase == .connecting {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 8) {
                                    ProgressView()
                                        .controlSize(.small)
                                    Text("Connecting to \(store.activeTarget?.baseURL.absoluteString ?? quickConnectURL)...")
                                        .font(.caption.weight(.medium))
                                        .lineLimit(1)
                                    Spacer()
                                    Button("Cancel") {
                                        store.cancelConnection()
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                                }
                                if store.activeTarget?.isPrivateLanIP == true {
                                    Text("Local Wi-Fi address. If connecting remotely (LTE/5G or external Wi-Fi), run design-workbench review --transport cloudflared.")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(10)
                            .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
                        } else if case let .failed(msg) = store.connectionPhase {
                            Text(msg)
                                .font(.caption)
                                .foregroundStyle(.red)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        } else if let err = store.actionError {
                            Text(err)
                                .font(.caption)
                                .foregroundStyle(.red)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        } else if let banner = store.statusBanner {
                            Text(banner)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(.vertical, 4)
                }

                if !store.recentProfiles.isEmpty {
                    GroupBox("Recent Review Servers") {
                        VStack(spacing: 8) {
                            ForEach(store.recentProfiles) { profile in
                                HStack {
                                    Button {
                                        store.loadSavedProfile(profile)
                                    } label: {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(profile.name)
                                                .font(.subheadline.weight(.medium))
                                                .foregroundStyle(.primary)
                                            Text(profile.baseURLString)
                                                .font(.caption.monospaced())
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                    Spacer()
                                    if let transport = profile.lastTransport {
                                        Text(transport.badgeTitle)
                                            .font(.caption2)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(.quaternary, in: Capsule())
                                    }
                                    Button(role: .destructive) {
                                        store.forgetProfile(profile)
                                    } label: {
                                        Image(systemName: "trash")
                                    }
                                    .buttonStyle(.borderless)
                                }
                                if profile.id != store.recentProfiles.last?.id {
                                    Divider()
                                }
                            }
                        }
                    }
                }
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
                        Text("design-workbench hub register --project <경로> 로도 등록할 수 있습니다.")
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
                        Text("에이전트나 터미널에서 design-workbench review / studio 를 실행하면 여기에 즉시 나타납니다.")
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
                            Text("Mac에서 design-workbench review 또는 studio 가 실행되면 자동으로 연결됩니다.")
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

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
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
                .frame(maxWidth: 320)
            }

            ToolbarItemGroup(placement: .primaryAction) {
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
                    Divider()
                    Button("기기 페어링...") {
                        store.showPairingSheet = true
                    }
                    Button("수동 URL 연결...") {
                        store.showConnectionSheet = true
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
        } else {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    store.showPairingSheet = true
                } label: {
                    Label("기기 페어링", systemImage: "qrcode")
                }

                Button {
                    store.showConnectionSheet = true
                } label: {
                    Label("Connect", systemImage: "link.badge.plus")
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
