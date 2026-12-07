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
        .sheet(isPresented: $showQRScanner) {
            QRScannerSheet { scanned in
                store.connect(rawInput: scanned)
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
                            if store.drafts.count > 1 {
                                draftPickerBar
                            }
                            DraftWebView(
                                draftURL: draftURL,
                                token: store.activeTarget?.token,
                                reloadNonce: store.draftReloadNonce
                            )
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

    private var draftPickerBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(store.drafts) { draft in
                    let active = draft.id == store.activeDraft?.id
                    Button(draft.label) {
                        store.activeDraftId = draft.id
                    }
                    .buttonStyle(.bordered)
                    .tint(active ? .accentColor : .secondary)
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .background(.bar)
    }

    @ViewBuilder
    private var statusBanners: some View {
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
        ScrollView {
            VStack(spacing: 20) {
                VStack(spacing: 10) {
                    Image(systemName: "slider.horizontal.below.square.and.square.filled")
                        .font(.system(size: 44))
                        .foregroundStyle(.tint)
                    Text("Design Workbench Studio")
                        .font(.title2.weight(.semibold))
                    Text("Connect to a tokenized design-workbench review server over Swiftail, Cloudflare, or LAN for real-time dial sync and draft inspection.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.top, 24)

                GroupBox("Quick Connect") {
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

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        if store.session != nil {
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
                    Button("Connection Settings...") {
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
            ToolbarItem(placement: .primaryAction) {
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
