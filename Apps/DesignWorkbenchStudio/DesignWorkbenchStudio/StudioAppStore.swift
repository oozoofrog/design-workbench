import DesignWorkbenchSwiftailKit
import Foundation
import Observation

/// UI-framework-neutral app lifecycle phase. SwiftUI's `ScenePhase` is mapped at the iOS edge
/// (see `SwiftUIHelpers.swift`); the macOS AppKit shell maps `NSApplication` activation notifications.
enum StudioLifecyclePhase: Sendable, Equatable {
    case active
    case inactive
    case background
}

enum CenterStageMode: String, CaseIterable, Identifiable, Sendable {
    case draw
    case specimen
    case draft
    case scene3D
    #if os(macOS)
    case nativePreview
    #endif

    var id: String { rawValue }

    var title: String {
        switch self {
        case .draw: "Canvas"
        case .specimen: "Specimen"
        case .draft: "Draft HTML"
        case .scene3D: "3D Scene"
        #if os(macOS)
        case .nativePreview: "앱 시연"
        #endif
        }
    }

    var systemImage: String {
        switch self {
        case .draw: "pencil.and.ruler"
        case .specimen: "square.grid.2x2"
        case .draft: "safari"
        case .scene3D: "cube.transparent"
        #if os(macOS)
        case .nativePreview: "macwindow"
        #endif
        }
    }
}

enum PreviewAppearanceMode: String, CaseIterable, Identifiable, Sendable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: "Auto"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
}

enum SpecimenStressState: String, CaseIterable, Identifiable, Sendable {
    case normal
    case longCopy
    case empty
    case error

    var id: String { rawValue }

    var title: String {
        switch self {
        case .normal: "Normal"
        case .longCopy: "Long Copy"
        case .empty: "Empty"
        case .error: "Error"
        }
    }
}

enum ConnectionPhase: Equatable, Sendable {
    case disconnected
    case connecting
    case connected
    case reconnecting(attempt: Int)
    case failed(String)

    var isLive: Bool {
        if case .connected = self { return true }
        return false
    }

    var statusLabel: String {
        switch self {
        case .disconnected: "Offline"
        case .connecting: "Connecting..."
        case .connected: "Live"
        case let .reconnecting(attempt): "Reconnecting (\(attempt))"
        case .failed: "Connection Error"
        }
    }
}

@MainActor
@Observable
final class StudioAppStore {
    let clientId: String = "studio-app-\(UUID().uuidString.prefix(8))"

    private let defaultClient: StudioServerClient
    private var client: StudioServerClient

    var connectionPhase: ConnectionPhase = .disconnected
    var isSamplePreview: Bool = false
    var activeTarget: StudioConnectionTarget?

    var hubHostName: String = ""
    var hubModeEnabled: Bool = false
    var hubProjects: [HubProjectSummary] = []
    var focusedProjectId: String?
    var unseenLiveAnnouncement: HubProjectSummary?
    var userBrowsingProjectList: Bool = false
    #if os(iOS)
    var liveRelayOffer: LiveRelayOffer?
    #endif
    var showPairingSheet: Bool = false
    /// Window-chrome visibility owned by the macOS AppKit shell (`StudioWindowController`).
    /// The iOS `ContentView` keeps equivalent local `@State` and ignores these.
    var isInspectorVisible: Bool = true
    var isLayersSidebarVisible: Bool = true
    var activeDraftSchemeLoader: DraftSchemeHandler.Loader?
    var onRemoteCanvasUpdated: ((StudioSSECanvasUpdated) -> Void)?
    let canvasEditor = CanvasEditorStore()
    private var lastFocusedActivity: HubProjectActivityState?
    private var dismissedAnnouncementIds: Set<String> = []
    private var pendingFocusedProjectId: String?

    #if os(macOS)
    var macHub: MacStudioHub?
    private var localEventTask: Task<Void, Never>?
    private var subscribedLocalEngineInfo: (projectId: String, subId: UUID)?
    /// Established only by a successful Mac workspace open. Session JSON and live updates cannot opt in.
    private var nativePreviewProject: (id: String, directory: String)?

    private var canPreviewNativeApp: Bool {
        guard let project = nativePreviewProject, project.id == focusedProjectId,
              session != nil, !isSamplePreview, !canvasEditor.isStandaloneMode else { return false }
        return hubProjects.contains { $0.projectId == project.id && $0.projectDir == project.directory }
    }
    #endif
    #if os(iOS)
    var iosHubClient: IOSPairedHubClient?
    #endif

    var session: SessionSpec?
    var feedback: FeedbackSpec?
    var drafts: [MountedDraftInfo] = []
    var reviewStatus: ReviewStatusSnapshot?
    var liveState: StudioLiveState?

    var selectedCandidateId: String = "" {
        didSet {
            guard !isApplyingRemoteState, oldValue != selectedCandidateId else { return }
            syncCandidateDefaultsIfNeeded(for: selectedCandidateId)
            scheduleLiveStatePush()
        }
    }

    var dials: DialSettings = DialSettings(
        density: 45,
        warmth: 45,
        borderClarity: 55,
        roundness: 50,
        motion: 45
    ) {
        didSet {
            guard !isApplyingRemoteState, oldValue != dials else { return }
            scheduleLiveStatePush()
        }
    }

    var dials3D: Dial3DSettings? {
        didSet {
            guard !isApplyingRemoteState, oldValue != dials3D else { return }
            scheduleLiveStatePush()
        }
    }

    var rejectedPatterns: [String] = [] {
        didSet {
            guard !isApplyingRemoteState, oldValue != rejectedPatterns else { return }
            scheduleLiveStatePush()
        }
    }

    var notes: String = "" {
        didSet {
            guard !isApplyingRemoteState, oldValue != notes else { return }
            scheduleLiveStatePush()
        }
    }

    var activeDraftId: String? {
        didSet {
            guard !isApplyingRemoteState, oldValue != activeDraftId else { return }
            scheduleLiveStatePush()
        }
    }

    var centerStageMode: CenterStageMode = .specimen
    var previewAppearance: PreviewAppearanceMode = .system
    var previewHighContrast: Bool = false
    var previewGrayscaleWireframe: Bool = false
    var stressState: SpecimenStressState = .normal
    var draftReloadNonce: Int = 0
    var lastDraftUpdatedLabel: String?

    var isSubmitting: Bool = false
    var statusBanner: String?
    var actionError: String?

    private var connectTask: Task<Void, Never>?
    private var streamTask: Task<Void, Never>?
    private var pushDebounceTask: Task<Void, Never>?
    private var isApplyingRemoteState: Bool = false
    private var lastServerRevision: Int = -1
    private var lastSubmittedRevisionAt: Date?

    init(client: StudioServerClient = StudioServerClient()) {
        self.defaultClient = client
        self.client = client
        self.onRemoteCanvasUpdated = { [weak self] updated in
            guard let self, updated.clientId != self.clientId else { return }
            Task { @MainActor [weak self] in
                await self?.reloadActiveProjectCanvas()
            }
        }
    }

    var selectedCandidate: CandidateDirection? {
        guard let session else { return nil }
        return session.candidates.first(where: { $0.id == selectedCandidateId }) ?? session.candidates.first
    }

    var activeDraft: MountedDraftInfo? {
        if let activeDraftId, let match = drafts.first(where: { $0.id == activeDraftId }) {
            return match
        }
        return drafts.first
    }

    var supports3D: Bool {
        guard let session else { return false }
        return session.project.platforms.contains(.threeD) || dials3D != nil || selectedCandidate?.default3D != nil
    }

    var availableStages: [CenterStageMode] {
        var stages: [CenterStageMode] = [.draw, .specimen]
        if !drafts.isEmpty {
            stages.append(.draft)
        }
        if supports3D {
            stages.append(.scene3D)
        }
        #if os(macOS)
        if canPreviewNativeApp { stages.insert(.nativePreview, at: 0) }
        #endif
        return stages
    }

    func resolvedTheme(isSystemDark: Bool) -> ResolvedStudioTheme? {
        guard let candidate = selectedCandidate else { return nil }
        let isDark: Bool = switch previewAppearance {
        case .system: isSystemDark
        case .light: false
        case .dark: true
        }
        return StudioTokenMath.resolveTheme(
            candidate: candidate,
            dials: dials,
            isDark: isDark,
            isHighContrast: previewHighContrast
        )
    }

    func draftURL(for draft: MountedDraftInfo) -> URL? {
        if activeDraftSchemeLoader != nil {
            let scopeId = focusedProjectId ?? "local"
            let path = draft.url.hasPrefix("/") ? draft.url : "/\(draft.url)"
            return URL(string: "\(StudioHubConstants.draftScheme)://\(scopeId)\(path)")
        }
        guard let activeTarget else { return nil }
        return URL(string: draft.url, relativeTo: activeTarget.baseURL)?.absoluteURL
    }

    func bootstrapHubIntegration() async {
        #if os(macOS)
        if macHub == nil {
            let hub = MacStudioHub()
            hub.onProjectsChanged = { [weak self] projects in
                self?.processHubProjectsSnapshot(projects, hostName: Host.current().localizedName ?? "Mac")
            }
            macHub = hub
            hubHostName = Host.current().localizedName ?? "Mac"
            hubModeEnabled = true
            await hub.start()
        }
        #elseif os(iOS)
        if iosHubClient == nil {
            let client = IOSPairedHubClient()
            client.onProjectsUpdated = { [weak self] projects, hostName in
                self?.processHubProjectsSnapshot(projects, hostName: hostName)
            }
            iosHubClient = client
            hubModeEnabled = client.pairedHost != nil
            hubHostName = client.pairedHost?.name ?? ""
            await client.startIfPaired()
        }
        #endif
    }

    func handleLifecyclePhase(_ phase: StudioLifecyclePhase) {
        #if os(iOS)
        iosHubClient?.handleLifecyclePhase(phase)
        #endif
    }

    func shutdownHubIntegration() async {
        #if os(macOS)
        await macHub?.stop()
        #endif
    }

    @discardableResult
    func applyHubProjectsUpdate(_ projects: [HubProjectSummary], hostName: String = "") -> HubProjectSummary? {
        hubProjects = projects
        if !hostName.isEmpty {
            hubHostName = hostName
        }

        if let pendingId = pendingFocusedProjectId,
           let pendingMatch = projects.first(where: { $0.projectId == pendingId }) {
            pendingFocusedProjectId = nil
            userBrowsingProjectList = false
            focusedProjectId = pendingMatch.projectId
            lastFocusedActivity = pendingMatch.activity
            unseenLiveAnnouncement = nil
            return pendingMatch
        }

        if let ann = unseenLiveAnnouncement,
           !projects.contains(where: { $0.projectId == ann.projectId && $0.activity == .live }) {
            unseenLiveAnnouncement = nil
        }

        guard !isSamplePreview else {
            return nil
        }

        if userBrowsingProjectList {
            if let liveCandidate = projects.first(where: {
                $0.activity == .live && !dismissedAnnouncementIds.contains($0.projectId)
            }) {
                unseenLiveAnnouncement = liveCandidate
            }
            return nil
        }

        if let focusedProjectId, let current = projects.first(where: { $0.projectId == focusedProjectId }) {
            let prevActivity = lastFocusedActivity
            lastFocusedActivity = current.activity

            // Hot-upgrade in place when the focused project returns from Round 1 feedback to Round 2 live.
            if prevActivity == .idle && current.activity == .live {
                if unseenLiveAnnouncement?.projectId == current.projectId {
                    unseenLiveAnnouncement = nil
                }
                return current
            }

            // Show non-blocking waiting banner if focused project exited right after Round 2 feedback.
            if prevActivity == .live && current.activity == .idle {
                if current.status == .feedbackReceived {
                    statusBanner = "Round 2 초안 준비 대기 중..."
                    actionError = nil
                }
                if let otherLive = projects.first(where: {
                    $0.projectId != current.projectId &&
                    $0.activity == .live &&
                    !dismissedAnnouncementIds.contains($0.projectId)
                }) {
                    if current.status == .finalized || current.status == .expired {
                        self.focusedProjectId = otherLive.projectId
                        self.lastFocusedActivity = otherLive.activity
                        self.unseenLiveAnnouncement = nil
                        return otherLive
                    }
                    unseenLiveAnnouncement = otherLive
                }
                return nil
            }

            if current.activity == .live {
                if let otherLive = projects.first(where: {
                    $0.projectId != current.projectId &&
                    $0.activity == .live &&
                    !dismissedAnnouncementIds.contains($0.projectId)
                }) {
                    unseenLiveAnnouncement = otherLive
                }
                return nil
            }

            if (current.status == .finalized || current.status == .expired),
               let otherLive = projects.first(where: { $0.activity == .live }) {
                self.focusedProjectId = otherLive.projectId
                self.lastFocusedActivity = otherLive.activity
                self.unseenLiveAnnouncement = nil
                return otherLive
            }

            return nil
        }

        if let preferred = projects.first(where: { $0.activity == .live }) {
            focusedProjectId = preferred.projectId
            lastFocusedActivity = preferred.activity
            unseenLiveAnnouncement = nil
            return preferred
        }

        return nil
    }

    func returnToProjectList() {
        #if os(macOS)
        let closingId = focusedProjectId
        let engine = macHub?.workspaceEngine
        #endif
        stopBackgroundTasks()
        canvasEditor.onSaveProjectCanvas = nil
        canvasEditor.closeStandalone()
        #if os(macOS)
        if let engine, let closingId {
            Task { await engine.closeProjectSession(projectId: closingId) }
        }
        #endif
        userBrowsingProjectList = true
        isSamplePreview = false
        focusedProjectId = nil
        lastFocusedActivity = nil
        unseenLiveAnnouncement = nil
        activeTarget = nil
        activeDraftSchemeLoader = nil
        client = defaultClient
        session = nil
        feedback = nil
        drafts = []
        reviewStatus = nil
        liveState = nil
        lastServerRevision = -1
        statusBanner = nil
        actionError = nil
        connectionPhase = .disconnected
    }

    func dismissUnseenAnnouncement() {
        if let ann = unseenLiveAnnouncement {
            dismissedAnnouncementIds.insert(ann.projectId)
            unseenLiveAnnouncement = nil
        }
    }

    func switchToHubProject(_ project: HubProjectSummary) {
        dismissedAnnouncementIds.remove(project.projectId)
        userBrowsingProjectList = false
        focusedProjectId = project.projectId
        lastFocusedActivity = project.activity
        unseenLiveAnnouncement = nil
        Task {
            await connectToHubProject(project)
        }
    }

    private func processHubProjectsSnapshot(_ projects: [HubProjectSummary], hostName: String) {
        #if os(iOS)
        hubModeEnabled = (iosHubClient?.pairedHost != nil)
        #elseif os(macOS)
        hubModeEnabled = (macHub != nil)
        #endif
        if let targetProject = applyHubProjectsUpdate(projects, hostName: hostName) {
            Task {
                await connectToHubProject(targetProject)
            }
        }
    }

    private func connectToHubProject(_ project: HubProjectSummary) async {
        #if os(macOS)
        guard project.projectId == focusedProjectId else { return }
        let prevClosingId = subscribedLocalEngineInfo?.projectId
        let prevEngine = macHub?.workspaceEngine
        #endif
        stopBackgroundTasks()
        #if os(macOS)
        if let prevEngine, let prevClosingId, prevClosingId != project.projectId {
            await prevEngine.closeProjectSession(projectId: prevClosingId)
            guard focusedProjectId == project.projectId else { return }
        }
        #endif

        isSamplePreview = false
        focusedProjectId = project.projectId
        lastFocusedActivity = project.activity
        unseenLiveAnnouncement = nil
        actionError = nil
        statusBanner = nil

        #if os(macOS)
        guard let engine = macHub?.workspaceEngine else { return }
        self.client = defaultClient
        self.activeDraftSchemeLoader = engine.makeLocalDraftLoader(projectId: project.projectId)
        let localTarget = StudioConnectionTarget(
            baseURL: URL(string: "https://design-studio.workspace/\(project.projectId)")!,
            token: nil
        )
        activeTarget = localTarget
        lastServerRevision = -1
        connectionPhase = .connecting

        do {
            let response = try await engine.openProjectSession(projectId: project.projectId)
            guard focusedProjectId == project.projectId, activeTarget == localTarget else { return }
            if NativePreviewStage.supports(projectDirectory: project.projectDir) {
                nativePreviewProject = (project.projectId, project.projectDir)
            }
            applySessionSnapshot(response, initialLoad: true)
            await loadProjectCanvas(projectId: project.projectId, target: localTarget)
            guard focusedProjectId == project.projectId, activeTarget == localTarget else { return }
            connectionPhase = .connected
            startLocalEngineEventStream(engine: engine, projectId: project.projectId)
        } catch {
            connectionPhase = .failed(error.localizedDescription)
            actionError = error.localizedDescription
        }
        #elseif os(iOS)
        guard let iosHubClient else { return }
        self.client = StudioServerClient(transport: iosHubClient.makeTransport(projectId: project.projectId))
        self.activeDraftSchemeLoader = iosHubClient.makeDraftLoader()
        let tailnetTarget = StudioConnectionTarget(
            baseURL: URL(string: "https://design-studio.tailnet")!,
            token: nil
        )
        connect(target: tailnetTarget, preserveHubFocus: true)
        #endif
    }

    func handleIncomingURL(_ url: URL) {
        #if os(iOS)
        if url.scheme == "design-workbench", url.host == "cydeck-live" {
            guard let offer = LiveRelayOffer(url: url) else { actionError = "올바른 Cydeck 연결 요청이 아닙니다."; return }
            showPairingSheet = false
            liveRelayOffer = offer
            return
        }
        #endif
        if url.isFileURL && url.pathExtension.lowercased() == "dwcanvas" {
            openStandaloneCanvas(url: url)
            return
        }
        handleIncomingInput(url.absoluteString)
    }

    func openStandaloneCanvas(url: URL) {
        disconnect()
        do {
            try canvasEditor.openStandaloneFile(url: url)
        } catch {
            actionError = error.localizedDescription
        }
    }

    func newStandaloneCanvas() {
        disconnect()
        canvasEditor.newStandaloneCanvas()
    }

    func handleIncomingInput(_ rawInput: String) {
        switch StudioIncomingRoute.classify(rawInput) {
        case .pairingOffer(let offerLink):
            #if os(iOS)
            iosHubClient?.receivePairingInput(offerLink, requireUserConfirmation: true)
            showPairingSheet = true
            #elseif os(macOS)
            _ = offerLink
            showPairingSheet = true
            actionError = "iPhone 또는 iPad에서 '기기 페어링' QR을 스캔해 연결해 주세요."
            #endif

        case .remotePairRequest(let link):
            #if os(iOS)
            iosHubClient?.receiveRemotePairLink(link)
            showPairingSheet = true
            #elseif os(macOS)
            _ = link
            actionError = "원격 페어링 요청 링크는 iPhone 또는 iPad의 Design Studio에서 여세요."
            #endif

        case .hubProject(let projectId):
            if let existing = hubProjects.first(where: { $0.projectId == projectId }) {
                switchToHubProject(existing)
            } else {
                pendingFocusedProjectId = projectId
                #if os(iOS)
                if iosHubClient?.pairedHost == nil {
                    showPairingSheet = true
                    actionError = "먼저 Mac과 1회 페어링을 완료해 주세요."
                }
                #endif
            }

        case .invalid:
            actionError = "지원하지 않는 링크입니다. Mac Design Studio 페어링 QR 또는 프로젝트 링크만 사용할 수 있습니다."
        }
    }

    func selectDraft(_ draft: MountedDraftInfo) {
        let draftChanged = activeDraftId != draft.id
        var candidateChanged = false

        isApplyingRemoteState = true
        activeDraftId = draft.id
        if let candidateId = draft.candidateId,
           let candidate = session?.candidates.first(where: { $0.id == candidateId }),
           selectedCandidateId != candidate.id {
            selectedCandidateId = candidate.id
            dials = candidate.defaultDials
            dials3D = candidate.default3D
            candidateChanged = true
        }
        isApplyingRemoteState = false

        if draftChanged || candidateChanged {
            scheduleLiveStatePush()
        }
    }

    func connect(
        target: StudioConnectionTarget,
        preserveHubFocus: Bool = false
    ) {
        stopBackgroundTasks()
        isSamplePreview = false
        if !preserveHubFocus {
            client = defaultClient
            focusedProjectId = nil
            lastFocusedActivity = nil
        }
        activeTarget = target
        lastServerRevision = -1
        actionError = nil
        statusBanner = nil
        connectionPhase = .connecting

        connectTask = Task { [weak self] in
            guard let self else { return }
            do {
                let response = try await self.client.fetchSession(target: target)
                guard !Task.isCancelled else { return }
                self.applySessionSnapshot(response, initialLoad: true)
                await self.loadProjectCanvas(projectId: self.focusedProjectId, target: target)
                self.connectionPhase = .connected
                self.startSSEStream(for: target)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                if let urlErr = error as? URLError, urlErr.code == .cancelled {
                    return
                }
                self.connectionPhase = .failed(error.localizedDescription)
                self.actionError = error.localizedDescription
            }
        }
    }

    func cancelConnection() {
        connectTask?.cancel()
        connectTask = nil
        streamTask?.cancel()
        streamTask = nil
        connectionPhase = .disconnected
        actionError = nil
        statusBanner = "Connection cancelled."
    }

    func disconnect() {
        stopBackgroundTasks()
        canvasEditor.onSaveProjectCanvas = nil
        canvasEditor.closeStandalone()
        isSamplePreview = false
        client = defaultClient
        activeDraftSchemeLoader = nil
        focusedProjectId = nil
        lastFocusedActivity = nil
        unseenLiveAnnouncement = nil
        activeTarget = nil
        session = nil
        feedback = nil
        drafts = []
        reviewStatus = nil
        liveState = nil
        lastServerRevision = -1
        statusBanner = nil
        actionError = nil
        connectionPhase = .disconnected
    }

    func loadSamplePreview() {
        stopBackgroundTasks()
        isSamplePreview = true
        activeTarget = nil
        connectionPhase = .disconnected
        actionError = nil
        statusBanner = "Loaded local sample preview. Connect a review URL to enable live sync and approval."

        let sample = Self.makeSampleSession()
        session = sample
        drafts = []
        feedback = nil
        reviewStatus = nil
        liveState = nil
        isApplyingRemoteState = true
        if let first = sample.candidates.first {
            selectedCandidateId = first.id
            dials = first.defaultDials
            dials3D = first.default3D
        }
        rejectedPatterns = []
        notes = ""
        activeDraftId = nil
        centerStageMode = .specimen
        isApplyingRemoteState = false
        canvasEditor.onSaveProjectCanvas = nil
        canvasEditor.loadProjectCanvasData(nil, fallbackSession: sample, theme: nil)
        syncCanvasPageToCandidate(selectedCandidateId)
    }

    private func loadProjectCanvas(projectId: String?, target: StudioConnectionTarget?) async {
        configureCanvasPersistence(projectId: projectId, target: target)
        var loadedData: Data?
        #if os(macOS)
        if let engine = macHub?.workspaceEngine, let projectId {
            loadedData = try? await engine.loadCanvas(projectId: projectId)
        } else if let target {
            loadedData = try? await client.fetchCanvas(target: target)
        }
        #else
        if let target {
            loadedData = try? await client.fetchCanvas(target: target)
        }
        #endif
        canvasEditor.loadProjectCanvasData(loadedData, fallbackSession: session, theme: nil)
        syncCanvasPageToCandidate(selectedCandidateId)
    }

    private func reloadActiveProjectCanvas() async {
        var loadedData: Data?
        #if os(macOS)
        if let engine = macHub?.workspaceEngine, let projectId = focusedProjectId {
            loadedData = try? await engine.loadCanvas(projectId: projectId)
        } else if let target = activeTarget {
            loadedData = try? await client.fetchCanvas(target: target)
        }
        #else
        if let target = activeTarget {
            loadedData = try? await client.fetchCanvas(target: target)
        }
        #endif
        if let loadedData, let remoteDoc = try? JSONDecoder().decode(CanvasDocument.self, from: loadedData) {
            canvasEditor.applyRemoteDocument(remoteDoc)
        }
    }

    private func configureCanvasPersistence(projectId: String?, target: StudioConnectionTarget?) {
        canvasEditor.onSaveProjectCanvas = { [weak self] data in
            guard let self else { return }
            let cid = self.clientId
            Task { @MainActor [weak self] in
                guard let self else { return }
                #if os(macOS)
                if let engine = self.macHub?.workspaceEngine, let projectId {
                    _ = try? await engine.saveCanvas(projectId: projectId, data: data, clientId: cid)
                    return
                }
                #endif
                if let target {
                    _ = try? await self.client.putCanvas(target: target, canvasData: data, clientId: cid)
                }
            }
        }
    }

    func resetDialsToCandidateDefault() {
        guard let candidate = selectedCandidate else { return }
        dials = candidate.defaultDials
        if let candidate3D = candidate.default3D {
            dials3D = candidate3D
        }
    }

    func toggleRejectedPattern(_ pattern: String) {
        let trimmed = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if rejectedPatterns.contains(trimmed) {
            rejectedPatterns.removeAll { $0 == trimmed }
        } else {
            rejectedPatterns.append(trimmed)
        }
    }

    func submitRound2Feedback() async {
        await submitDecision(.revise)
    }

    func submitDecision(_ intent: FeedbackDecisionIntent) async {
        guard !isSamplePreview, let activeTarget, !selectedCandidateId.isEmpty else {
            actionError = "프로젝트를 연 뒤 결정을 저장할 수 있습니다."
            return
        }
        isSubmitting = true
        actionError = nil
        defer { isSubmitting = false }

        do {
            let payload = StudioSubmitPayload(
                selectedCandidateId: selectedCandidateId,
                dials: dials,
                dials3D: dials3D,
                rejectedPatterns: rejectedPatterns,
                notes: notes,
                decision: intent
            )
            let response: StudioFeedbackResponse
            #if os(macOS)
            if let engine = macHub?.workspaceEngine, let projectId = focusedProjectId {
                response = try await engine.submitDecision(projectId: projectId, payload: payload)
            } else {
                response = try await client.postFeedback(target: activeTarget, payload: payload)
            }
            #else
            response = try await client.postFeedback(target: activeTarget, payload: payload)
            #endif
            feedback = response.feedback
            let resolvedStatus: ReviewStatus = response.status ?? {
                switch intent {
                case .revise: .feedbackReceived
                case .reject: .rejected
                case .hold: .held
                }
            }()
            if var currentStatus = reviewStatus {
                currentStatus.status = resolvedStatus
                reviewStatus = currentStatus
            }
            switch intent {
            case .revise:
                statusBanner = "수정 요청 저장 완료 (\(response.savedPath))"
            case .reject:
                statusBanner = "시안 반려 저장 완료 (\(response.savedPath))"
            case .hold:
                statusBanner = "검토 보류 저장 완료 (\(response.savedPath))"
            }
        } catch {
            actionError = error.localizedDescription
        }
    }

    func approveAndCompile() async {
        guard !isSamplePreview, let activeTarget, !selectedCandidateId.isEmpty else {
            actionError = "프로젝트를 연 뒤 승인 · 확정할 수 있습니다."
            return
        }
        isSubmitting = true
        actionError = nil
        defer { isSubmitting = false }

        do {
            let payload = StudioSubmitPayload(
                selectedCandidateId: selectedCandidateId,
                dials: dials,
                dials3D: dials3D,
                rejectedPatterns: rejectedPatterns,
                notes: notes
            )
            let response: StudioFinalizeResponse
            #if os(macOS)
            if let engine = macHub?.workspaceEngine, let projectId = focusedProjectId {
                response = try await engine.approveAndCompile(projectId: projectId, payload: payload)
            } else {
                response = try await client.postFinalize(target: activeTarget, payload: payload)
            }
            #else
            response = try await client.postFinalize(target: activeTarget, payload: payload)
            #endif
            let summaryCount = response.writtenFiles.count
            statusBanner = "Approved & compiled \(summaryCount) outputs (\(response.decisionsPath))"
        } catch {
            actionError = error.localizedDescription
        }
    }

    func reloadActiveDraft() {
        draftReloadNonce += 1
    }

    private func stopBackgroundTasks() {
        connectTask?.cancel()
        connectTask = nil
        streamTask?.cancel()
        streamTask = nil
        pushDebounceTask?.cancel()
        pushDebounceTask = nil
        #if os(macOS)
        nativePreviewProject = nil
        if centerStageMode == .nativePreview { centerStageMode = .specimen }
        localEventTask?.cancel()
        localEventTask = nil
        if let info = subscribedLocalEngineInfo, let engine = macHub?.workspaceEngine {
            subscribedLocalEngineInfo = nil
            Task { await engine.unsubscribeLocalProjectEvents(projectId: info.projectId, id: info.subId) }
        }
        #endif
    }

    #if os(macOS)
    private func startLocalEngineEventStream(engine: LocalWorkspaceEngine, projectId: String) {
        localEventTask?.cancel()
        localEventTask = Task { [weak self] in
            let (subId, stream) = await engine.subscribeLocalProjectEvents(projectId: projectId)
            await MainActor.run {
                self?.subscribedLocalEngineInfo = (projectId, subId)
            }
            for await event in stream {
                if Task.isCancelled { break }
                self?.handleSSEEvent(event)
            }
            await engine.unsubscribeLocalProjectEvents(projectId: projectId, id: subId)
        }
    }
    #endif

    private func startSSEStream(for target: StudioConnectionTarget) {
        streamTask?.cancel()
        streamTask = Task { [weak self] in
            guard let self else { return }
            var attempt = 0
            while !Task.isCancelled {
                do {
                    for try await event in self.client.streamEvents(target: target) {
                        attempt = 0
                        self.connectionPhase = .connected
                        self.handleSSEEvent(event)
                    }
                    if Task.isCancelled { break }
                    attempt += 1
                } catch is CancellationError {
                    break
                } catch let apiError as StudioAPIError {
                    if apiError == .unauthorized {
                        self.connectionPhase = .failed(apiError.localizedDescription)
                        self.actionError = apiError.localizedDescription
                        break
                    }
                    attempt += 1
                } catch {
                    attempt += 1
                }

                guard !Task.isCancelled else { break }
                self.connectionPhase = .reconnecting(attempt: attempt)
                let delaySeconds = min(10.0, pow(2.0, Double(min(attempt - 1, 3))))
                try? await Task.sleep(for: .seconds(delaySeconds))
            }
        }
    }

    private func handleSSEEvent(_ event: StudioSSEEvent) {
        switch event {
        case let .snapshot(response):
            applySessionSnapshot(response, initialLoad: false)
        case let .sessionUpdated(response):
            applySessionSnapshot(response, initialLoad: false)
            statusBanner = "Session updated from workspace"
        case let .liveState(remoteLiveState):
            applyRemoteLiveState(remoteLiveState)
        case let .draftUpdated(updated):
            draftReloadNonce += 1
            lastDraftUpdatedLabel = "Updated \(updated.draftId)"
        case let .canvasUpdated(updated):
            onRemoteCanvasUpdated?(updated)
        case let .decision(decision):
            reviewStatus = decision.reviewStatus
            applyRemoteLiveState(decision.liveState)
            switch decision.outcome.status {
            case .finalized:
                statusBanner = "승인 · 확정 및 컴파일 완료 (\(decision.outcome.source))"
            case .feedbackReceived:
                statusBanner = "수정 요청 저장 완료 (\(decision.outcome.source))"
            case .rejected:
                statusBanner = "시안 반려 저장 완료 (\(decision.outcome.source))"
            case .held:
                statusBanner = "검토 보류 저장 완료 (\(decision.outcome.source))"
            case .pending, .expired:
                break
            }
        }
    }

    private func applySessionSnapshot(_ response: StudioSessionResponse, initialLoad: Bool) {
        session = response.session
        feedback = response.feedback
        drafts = response.drafts
        reviewStatus = response.reviewStatus

        applyRemoteLiveState(response.liveState, force: initialLoad)

        if initialLoad {
            #if os(macOS)
            if canPreviewNativeApp, let directory = nativePreviewProject?.directory,
               NativePreviewStage.isConfigured(projectDirectory: directory) {
                centerStageMode = .nativePreview
                return
            }
            #endif
            if !response.drafts.isEmpty {
                centerStageMode = .draft
            } else if response.session.project.platforms.contains(.threeD) {
                centerStageMode = .scene3D
            } else {
                centerStageMode = .draw
            }
        } else if !availableStages.contains(centerStageMode) {
            centerStageMode = .draw
        }
    }

    private func applyRemoteLiveState(_ remote: StudioLiveState, force: Bool = false) {
        guard force || remote.revision >= lastServerRevision else { return }
        lastServerRevision = remote.revision
        liveState = remote

        // Ignore our own echo unless this is an explicit snapshot refresh after reconnection.
        if !force,
           remote.clientId == clientId,
           let lastSent = lastSubmittedRevisionAt,
           Date().timeIntervalSince(lastSent) < 2.0 {
            return
        }

        isApplyingRemoteState = true
        selectedCandidateId = remote.selectedCandidateId
        dials = remote.dials
        if let remote3D = remote.dials3D {
            dials3D = remote3D
        } else if dials3D == nil {
            dials3D = selectedCandidate?.default3D
        }
        rejectedPatterns = remote.rejectedPatterns
        notes = remote.notes
        activeDraftId = remote.activeDraftId ?? drafts.first?.id
        isApplyingRemoteState = false
    }

    private func syncCandidateDefaultsIfNeeded(for candidateId: String) {
        guard let candidate = session?.candidates.first(where: { $0.id == candidateId }) else { return }
        isApplyingRemoteState = true
        dials = candidate.defaultDials
        if let candidate3D = candidate.default3D {
            dials3D = candidate3D
        }
        if let matchingDraft = drafts.first(where: { $0.candidateId == candidate.id }) {
            activeDraftId = matchingDraft.id
        }
        isApplyingRemoteState = false
        syncCanvasPageToCandidate(candidate.id)
    }

    func syncCanvasPageToCandidate(_ candidateId: String) {
        guard !candidateId.isEmpty,
              let matchingPage = canvasEditor.document.pages.first(where: { $0.candidateId == candidateId }),
              canvasEditor.document.activePageId != matchingPage.id
        else { return }
        canvasEditor.selectPage(matchingPage.id)
    }

    private func scheduleLiveStatePush() {
        guard !isSamplePreview, let activeTarget, !selectedCandidateId.isEmpty else { return }
        pushDebounceTask?.cancel()
        let patch = StudioLiveStatePatchRequest(
            selectedCandidateId: selectedCandidateId,
            dials: dials,
            dials3D: dials3D,
            rejectedPatterns: rejectedPatterns,
            notes: notes,
            activeDraftId: activeDraftId,
            clientId: clientId
        )
        pushDebounceTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(85))
            guard !Task.isCancelled, let self else { return }
            do {
                self.lastSubmittedRevisionAt = Date()
                let updated: StudioLiveState
                #if os(macOS)
                if let engine = self.macHub?.workspaceEngine, let projectId = self.focusedProjectId {
                    updated = try await engine.applyLiveStatePatch(projectId: projectId, patch: patch)
                } else {
                    updated = try await self.client.postLiveState(target: activeTarget, patch: patch)
                }
                #else
                updated = try await self.client.postLiveState(target: activeTarget, patch: patch)
                #endif
                self.lastServerRevision = max(self.lastServerRevision, updated.revision)
                self.liveState = updated
            } catch {
                if case StudioAPIError.unauthorized = error {
                    self.connectionPhase = .failed(error.localizedDescription)
                    self.actionError = error.localizedDescription
                }
            }
        }
    }

    private static func makeSampleSession() -> SessionSpec {
        let calmLight = SemanticColorScheme(
            canvas: "#F7F5F0",
            surface: "#FFFFFF",
            surfaceElevated: "#FFFDF9",
            textPrimary: "#181A1F",
            textSecondary: "#5A606B",
            border: "#DCD7CD",
            borderStrong: "#B5AEA0",
            accent: "#1F5E5B",
            accentForeground: "#FFFFFF",
            danger: "#B42318",
            success: "#146C43",
            warning: "#9A5B04"
        )
        let calmDark = SemanticColorScheme(
            canvas: "#121518",
            surface: "#1A1E23",
            surfaceElevated: "#232930",
            textPrimary: "#F2F4F7",
            textSecondary: "#9DA7B3",
            border: "#2E3640",
            borderStrong: "#4B5666",
            accent: "#4FB3AA",
            accentForeground: "#0B1413",
            danger: "#F97066",
            success: "#47CD89",
            warning: "#FDB022"
        )
        let studioLight = SemanticColorScheme(
            canvas: "#F4F5F7",
            surface: "#FFFFFF",
            surfaceElevated: "#FFFFFF",
            textPrimary: "#111318",
            textSecondary: "#525866",
            border: "#E1E4EA",
            borderStrong: "#9EA6B8",
            accent: "#2457D6",
            accentForeground: "#FFFFFF",
            danger: "#C62828",
            success: "#1B7A43",
            warning: "#A16207"
        )
        let studioDark = SemanticColorScheme(
            canvas: "#0E1014",
            surface: "#161920",
            surfaceElevated: "#1F242E",
            textPrimary: "#F3F5F8",
            textSecondary: "#9AA3B2",
            border: "#282E3A",
            borderStrong: "#4A5468",
            accent: "#6B95FF",
            accentForeground: "#071024",
            danger: "#FF7070",
            success: "#4CE08A",
            warning: "#FACC15"
        )

        return SessionSpec(
            version: 1,
            round: 1,
            project: SessionProjectInfo(
                name: "Sample Studio Preview",
                slug: "sample-preview",
                oneLiner: "Interactive design direction preview before live server connection.",
                audience: "Product Designers & Apple Engineers",
                platforms: [.apple, .web, .threeD],
                references: ["Linear Precision", "Things 3 Craft"],
                constraints: ["WCAG AA Contrast", "Dynamic Type safe"]
            ),
            realContent: RealServiceContent(
                appTitle: "Editorial Desk",
                primaryAction: "Publish Issue",
                secondaryAction: "Compare Tokens",
                navItems: ["Inbox", "Drafts", "Tokens", "Archive"],
                metrics: [
                    ServiceMetric(label: "Open Drafts", value: "14", delta: "+3"),
                    ServiceMetric(label: "Token Drift", value: "0", delta: "Clean"),
                    ServiceMetric(label: "Contrast", value: "7.8:1", delta: "AAA")
                ],
                workspaceTitle: "Active Review Queue",
                workspaceItems: [
                    WorkspaceItem(
                        title: "Split Folio Inspector",
                        subtitle: "Two-column iPad workspace with floating specimen ruler",
                        status: "Ready",
                        meta: "2m ago"
                    ),
                    WorkspaceItem(
                        title: "Toolbar Density Scale",
                        subtitle: "Compact button group alignment on 11-inch iPad portrait",
                        status: "Needs Check",
                        meta: "18m ago"
                    )
                ],
                longStringSample: "Long multi-line technical specification headline testing wrapping, baseline rhythm, and safe padding across compact phone and split iPad panels without clipped glyphs.",
                emptyState: EmptyStateCopy(
                    title: "No Drafts Mounted Yet",
                    body: "Pass --draft docs/design/prototype.html when launching design-workbench review.",
                    action: "Open Connection Sheet"
                ),
                errorState: ErrorStateCopy(
                    title: "Token Verification Failed",
                    body: "Semantic border token fell below 3:1 against elevated card surface.",
                    retryLabel: "Recalculate Contrast"
                ),
                sceneSubject: SceneSubjectSpec(
                    name: "Reference Hardware Console",
                    caption: "Real-time material & lighting preview controlled by 3D dials.",
                    presetKind: "hardware-synth"
                )
            ),
            candidates: [
                CandidateDirection(
                    id: "warm-folio",
                    name: "Warm Paper Folio",
                    tagline: "Editorial stone canvas with deep teal emphasis",
                    rationale: "Reduces eye strain during long iPad layout reviews while keeping borders crisp.",
                    referenceMetaphor: "Archival drafting desk",
                    palette: CandidatePalette(light: calmLight, dark: calmDark),
                    typography: TypographySpec(
                        displayFont: "New York",
                        bodyFont: "SF Pro",
                        monoFont: "SF Mono",
                        appleFontDesign: .serif,
                        baseSizePx: 15,
                        scaleRatio: 1.2
                    ),
                    defaultDials: DialSettings(
                        density: 38,
                        warmth: 68,
                        borderClarity: 52,
                        roundness: 58,
                        motion: 46
                    ),
                    default3D: Dial3DSettings(
                        lightingMood: .studioSoftbox,
                        materialFeel: .matteCeramic,
                        cameraPerspective: .productHero,
                        motionBudget: .interactive60fpsFallback,
                        baseMaterialColor: "#EAE4D9",
                        accentMaterialColor: "#1F5E5B",
                        backdropLight: "#F7F5F0",
                        backdropDark: "#121518"
                    ),
                    layoutProfile: LayoutProfile(
                        navigation: .topTabs,
                        surfaceTreatment: .tonalFlat,
                        contentLayout: .singleColumn,
                        viewportFocus: .editorialIndex
                    ),
                    appleNotes: "Editorial top-tab folio with generous tonal spacing and single-column reading focus."
                ),
                CandidateDirection(
                    id: "precision-grid",
                    name: "Precision Grid",
                    tagline: "Neutral hairline instrument with high information clarity",
                    rationale: "Maximizes tabular alignment for token & typography inspection.",
                    referenceMetaphor: "Calibrated oscilloscope",
                    palette: CandidatePalette(light: studioLight, dark: studioDark),
                    typography: TypographySpec(
                        displayFont: "SF Pro Display",
                        bodyFont: "SF Pro Text",
                        monoFont: "SF Mono",
                        appleFontDesign: .default,
                        baseSizePx: 14,
                        scaleRatio: 1.18
                    ),
                    defaultDials: DialSettings(
                        density: 64,
                        warmth: 24,
                        borderClarity: 78,
                        roundness: 32,
                        motion: 28
                    ),
                    default3D: Dial3DSettings(
                        lightingMood: .dramaticRim,
                        materialFeel: .brushedMetal,
                        cameraPerspective: .isometricPrecision,
                        motionBudget: .staticLowPower,
                        baseMaterialColor: "#CBD2DC",
                        accentMaterialColor: "#2457D6",
                        backdropLight: "#F4F5F7",
                        backdropDark: "#0E1014"
                    ),
                    layoutProfile: LayoutProfile(
                        navigation: .sidebarRail,
                        surfaceTreatment: .hairlineGrid,
                        contentLayout: .masterDetail,
                        viewportFocus: .immediateWorkspace
                    ),
                    appleNotes: "Left sidebar rail with 1px hairline master-detail table and monospace numeric readouts."
                )
            ],
            drafts: nil
        )
    }
}
