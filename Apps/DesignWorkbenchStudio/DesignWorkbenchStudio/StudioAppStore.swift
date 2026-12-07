import DesignWorkbenchSwiftailKit
import Foundation
import Observation
import SwiftUI

enum CenterStageMode: String, CaseIterable, Identifiable, Sendable {
    case specimen
    case draft
    case scene3D

    var id: String { rawValue }

    var title: String {
        switch self {
        case .specimen: "Specimen"
        case .draft: "Draft HTML"
        case .scene3D: "3D Scene"
        }
    }

    var systemImage: String {
        switch self {
        case .specimen: "square.grid.2x2"
        case .draft: "safari"
        case .scene3D: "cube.transparent"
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
    private static let profilesStorageKey = "dev.oozoofrog.design-workbench.studio.profiles.v1"

    let clientId: String = "studio-app-\(UUID().uuidString.prefix(8))"

    private let defaultClient: StudioServerClient
    private var client: StudioServerClient
    private let tokenStore: any TokenStoring
    private let userDefaults: UserDefaults

    var connectionPhase: ConnectionPhase = .disconnected
    var isSamplePreview: Bool = false
    var activeTarget: StudioConnectionTarget?
    var recentProfiles: [ConnectionProfile] = []

    var hubHostName: String = ""
    var hubModeEnabled: Bool = false
    var hubProjects: [HubProjectSummary] = []
    var focusedProjectId: String?
    var unseenLiveAnnouncement: HubProjectSummary?
    var userBrowsingProjectList: Bool = false
    var showPairingSheet: Bool = false
    var activeDraftSchemeLoader: DraftSchemeHandler.Loader?
    private var lastFocusedActivity: HubProjectActivityState?
    private var dismissedAnnouncementIds: Set<String> = []
    private var pendingFocusedProjectId: String?

    #if os(macOS)
    var macHub: MacStudioHub?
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
    var stressState: SpecimenStressState = .normal
    var draftReloadNonce: Int = 0
    var lastDraftUpdatedLabel: String?

    var isSubmitting: Bool = false
    var statusBanner: String?
    var actionError: String?
    var showConnectionSheet: Bool = false
    var pendingConnectionInput: String = ""
    var lastIncomingURLString: String = ""

    private var connectTask: Task<Void, Never>?
    private var streamTask: Task<Void, Never>?
    private var pushDebounceTask: Task<Void, Never>?
    private var isApplyingRemoteState: Bool = false
    private var lastServerRevision: Int = -1
    private var lastSubmittedRevisionAt: Date?

    init(
        client: StudioServerClient = StudioServerClient(),
        tokenStore: any TokenStoring = KeychainTokenStore(),
        userDefaults: UserDefaults = .standard
    ) {
        self.defaultClient = client
        self.client = client
        self.tokenStore = tokenStore
        self.userDefaults = userDefaults
        self.recentProfiles = Self.loadProfiles(from: userDefaults)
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
        var stages: [CenterStageMode] = [.specimen]
        if !drafts.isEmpty {
            stages.append(.draft)
        }
        if supports3D {
            stages.append(.scene3D)
        }
        return stages
    }

    func resolvedTheme(systemColorScheme: ColorScheme) -> ResolvedStudioTheme? {
        guard let candidate = selectedCandidate else { return nil }
        let isDark: Bool = switch previewAppearance {
        case .system: systemColorScheme == .dark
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
        if let focusedProjectId, activeDraftSchemeLoader != nil {
            let path = draft.url.hasPrefix("/") ? draft.url : "/\(draft.url)"
            return URL(string: "\(StudioHubConstants.draftScheme)://\(focusedProjectId)\(path)")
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

    func handleScenePhase(_ phase: ScenePhase) {
        #if os(iOS)
        iosHubClient?.handleScenePhase(phase)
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
        stopBackgroundTasks()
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
        stopBackgroundTasks()
        showConnectionSheet = false
        isSamplePreview = false
        focusedProjectId = project.projectId
        lastFocusedActivity = project.activity
        unseenLiveAnnouncement = nil
        actionError = nil
        statusBanner = nil

        #if os(macOS)
        self.client = defaultClient
        self.activeDraftSchemeLoader = nil
        if project.activity == .live, let target = await macHub?.directConnectionTarget(for: project.projectId) {
            connect(target: target, preserveHubFocus: true)
            return
        }
        connectionPhase = .connecting
        statusBanner = "로컬 리뷰 서버 준비 중 (\(project.projectName))..."
        if let awakenedTarget = await macHub?.wakeAndDirectConnectionTarget(for: project.projectId) {
            connect(target: awakenedTarget, preserveHubFocus: true)
            return
        }
        if let cached = await macHub?.cachedSnapshot(for: project.projectId) {
            activeTarget = nil
            applySessionSnapshot(cached, initialLoad: session == nil)
            connectionPhase = .connected
            statusBanner = project.status == .feedbackReceived
                ? "Round 2 초안 준비 대기 중..."
                : "이전 세션 스냅샷 표시 중 (\(project.projectName))"
            return
        }
        connectionPhase = .failed("리뷰 서버를 시작할 수 없습니다. .design-env/session.json 과 Node CLI를 확인해 주세요.")
        actionError = "리뷰 서버를 시작할 수 없습니다. .design-env/session.json 과 Node CLI를 확인해 주세요."
        #elseif os(iOS)
        guard let iosHubClient else { return }
        self.client = StudioServerClient(transport: iosHubClient.makeTransport(projectId: project.projectId))
        self.activeDraftSchemeLoader = iosHubClient.makeDraftLoader()
        let syntheticTarget = StudioConnectionTarget(baseURL: URL(string: "http://127.0.0.1")!, token: nil)
        activeTarget = syntheticTarget
        lastServerRevision = -1

        if project.activity == .idle {
            connectionPhase = .connecting
            statusBanner = "Mac에서 \(project.projectName) 리뷰 세션을 여는 중..."
            connectTask = Task { [weak self] in
                guard let self else { return }
                do {
                    let response = try await self.client.fetchSession(target: syntheticTarget)
                    guard !Task.isCancelled else { return }
                    self.applySessionSnapshot(response, initialLoad: self.session == nil)
                    self.connectionPhase = .connected
                    if iosHubClient.projects.first(where: { $0.projectId == project.projectId })?.activity == .live {
                        self.lastFocusedActivity = .live
                        self.statusBanner = nil
                        self.startSSEStream(for: syntheticTarget)
                    } else {
                        try? await Task.sleep(for: .milliseconds(250))
                        guard !Task.isCancelled else { return }
                        if iosHubClient.projects.first(where: { $0.projectId == project.projectId })?.activity == .live {
                            self.lastFocusedActivity = .live
                            self.statusBanner = nil
                            self.startSSEStream(for: syntheticTarget)
                        } else {
                            self.statusBanner = project.status == .feedbackReceived
                                ? "Round 2 초안 준비 대기 중..."
                                : "이전 세션 스냅샷 표시 중 (\(project.projectName))"
                        }
                    }
                } catch is CancellationError {
                    return
                } catch {
                    guard !Task.isCancelled else { return }
                    self.connectionPhase = .failed(error.localizedDescription)
                    self.actionError = error.localizedDescription
                }
            }
            return
        }

        connect(target: syntheticTarget, preserveHubFocus: true, recordProfileEntry: false)
        #endif
    }

    func handleIncomingURL(_ url: URL) {
        handleIncomingInput(url.absoluteString)
    }

    func handleIncomingInput(_ rawInput: String) {
        switch StudioIncomingRoute.classify(rawInput) {
        case .pairingOffer(let offerLink):
            lastIncomingURLString = ""
            #if os(iOS)
            iosHubClient?.receivePairingInput(offerLink, requireUserConfirmation: true)
            showPairingSheet = true
            #elseif os(macOS)
            _ = offerLink
            showPairingSheet = true
            actionError = "iPhone 또는 iPad에서 '기기 페어링' QR을 스캔해 연결해 주세요."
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

        case .directServer(let parsed):
            lastIncomingURLString = parsed.baseURL.absoluteString
            if let token = parsed.token, !token.isEmpty {
                connect(target: parsed)
            } else if let saved = tokenStore.loadToken(for: parsed.canonicalKey) {
                connect(target: StudioConnectionTarget(baseURL: parsed.baseURL, token: saved))
            } else if parsed.isLoopbackHost {
                connect(target: parsed)
            } else {
                pendingConnectionInput = parsed.baseURL.absoluteString
                showConnectionSheet = true
            }

        case .invalid:
            lastIncomingURLString = rawInput
            pendingConnectionInput = rawInput
            showConnectionSheet = true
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

    func connect(rawInput: String, tokenOverride: String? = nil) {
        let trimmedToken = tokenOverride?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parsed = StudioConnectionTarget.parse(rawInput, fallbackToken: trimmedToken) else {
            actionError = "Enter a valid http(s) or design-workbench:// review URL."
            return
        }
        let resolvedToken = parsed.token ?? tokenStore.loadToken(for: parsed.canonicalKey)
        let finalTarget = StudioConnectionTarget(baseURL: parsed.baseURL, token: resolvedToken)
        connect(target: finalTarget)
    }

    func loadSavedProfile(_ profile: ConnectionProfile) {
        guard let baseURL = URL(string: profile.baseURLString) else {
            actionError = "Saved URL is invalid."
            return
        }
        let savedToken = tokenStore.loadToken(for: profile.baseURLString)
        connect(target: StudioConnectionTarget(baseURL: baseURL, token: savedToken))
    }

    func forgetProfile(_ profile: ConnectionProfile) {
        tokenStore.deleteToken(for: profile.baseURLString)
        recentProfiles.removeAll { $0.id == profile.id }
        saveProfiles()
        if activeTarget?.canonicalKey == profile.baseURLString {
            disconnect()
        }
    }

    func connect(
        target: StudioConnectionTarget,
        preserveHubFocus: Bool = false,
        recordProfileEntry: Bool = true
    ) {
        stopBackgroundTasks()
        showConnectionSheet = false
        isSamplePreview = false
        if !preserveHubFocus {
            client = defaultClient
            activeDraftSchemeLoader = nil
            focusedProjectId = nil
            lastFocusedActivity = nil
        }
        activeTarget = target
        lastIncomingURLString = target.baseURL.absoluteString
        lastServerRevision = -1
        actionError = nil
        statusBanner = nil
        connectionPhase = .connecting

        if let token = target.token, !token.isEmpty {
            tokenStore.saveToken(token, for: target.canonicalKey)
        }

        connectTask = Task { [weak self] in
            guard let self else { return }
            do {
                let response = try await self.client.fetchSession(target: target)
                guard !Task.isCancelled else { return }
                self.applySessionSnapshot(response, initialLoad: true)
                self.connectionPhase = .connected
                if recordProfileEntry {
                    self.recordProfile(for: response, target: target)
                }
                self.startSSEStream(for: target)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                if let urlErr = error as? URLError, urlErr.code == .cancelled {
                    return
                }
                if case StudioAPIError.unauthorized = error {
                    self.pendingConnectionInput = target.baseURL.absoluteString
                    self.showConnectionSheet = true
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
            actionError = "실행 중인 리뷰 서버에 연결된 뒤 결정을 제출할 수 있습니다."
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
            let response = try await client.postFeedback(target: activeTarget, payload: payload)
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
            actionError = "Connect to a live review server before approving."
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
            let response = try await client.postFinalize(target: activeTarget, payload: payload)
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
    }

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
            if !response.drafts.isEmpty {
                centerStageMode = .draft
            } else if response.session.project.platforms.contains(.threeD) {
                centerStageMode = .scene3D
            } else {
                centerStageMode = .specimen
            }
        } else if !availableStages.contains(centerStageMode) {
            centerStageMode = .specimen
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
        if activeDraft?.candidateId != nil,
           let matchingDraft = drafts.first(where: { $0.candidateId == candidate.id }) {
            activeDraftId = matchingDraft.id
        }
        isApplyingRemoteState = false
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
                let updated = try await self.client.postLiveState(target: activeTarget, patch: patch)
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

    private func recordProfile(for response: StudioSessionResponse, target: StudioConnectionTarget) {
        let profile = ConnectionProfile(
            id: target.canonicalKey,
            name: response.session.project.name,
            baseURLString: target.canonicalKey,
            lastConnectedAt: Date(),
            lastTransport: response.reviewStatus.transport
        )
        recentProfiles.removeAll { $0.id == profile.id }
        recentProfiles.insert(profile, at: 0)
        if recentProfiles.count > 10 {
            recentProfiles = Array(recentProfiles.prefix(10))
        }
        saveProfiles()
    }

    private func saveProfiles() {
        if let data = try? JSONEncoder().encode(recentProfiles) {
            userDefaults.set(data, forKey: Self.profilesStorageKey)
        }
    }

    private static func loadProfiles(from defaults: UserDefaults) -> [ConnectionProfile] {
        guard let data = defaults.data(forKey: profilesStorageKey),
              let decoded = try? JSONDecoder().decode([ConnectionProfile].self, from: data) else {
            return []
        }
        return decoded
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
                    appleNotes: "Native NavigationSplitView with inset grouped inspector."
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
                    appleNotes: "Tight hairline dividers and monospace numeric readouts."
                )
            ],
            drafts: nil
        )
    }
}
