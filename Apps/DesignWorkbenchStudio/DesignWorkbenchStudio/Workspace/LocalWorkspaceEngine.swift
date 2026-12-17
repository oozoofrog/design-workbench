#if os(macOS)
import CryptoKit
import Darwin
import Foundation

enum LocalWorkspaceError: LocalizedError, Equatable, Sendable {
    case unknownProject(String)
    case missingSessionFile(String)
    case invalidSessionFile(String)
    case invalidCandidate(String)
    case canvasNotFound(String)
    case invalidCanvasPayload
    case compileFailed(String)

    var errorDescription: String? {
        switch self {
        case let .unknownProject(id):
            "등록되지 않은 프로젝트입니다 (\(id))."
        case let .missingSessionFile(path):
            ".design-env/session.json 파일이 없습니다: \(path)"
        case let .invalidSessionFile(detail):
            ".design-env/session.json 형식이 올바르지 않습니다: \(detail)"
        case let .invalidCandidate(id):
            "선택된 후보 방향을 찾을 수 없습니다: \(id)"
        case let .canvasNotFound(id):
            "아직 저장된 canvas.json 이 없습니다 (\(id))."
        case .invalidCanvasPayload:
            "캔버스 JSON 데이터가 올바르지 않습니다."
        case let .compileFailed(detail):
            "디자인 토큰 컴파일 실패: \(detail)"
        }
    }
}

/// In-process file-backed workspace engine for Mac Design Studio (zero localhost HTTP servers).
///
/// Cold startup reads only `~/Library/Application Support/design-workbench/projects.json` so `/Volumes/*`
/// paths never trigger macOS Removable Volumes TCC prompts until the user explicitly opens a project.
actor LocalWorkspaceEngine {
    typealias CompileHandler = @Sendable (_ projectDir: String, _ cliBinPath: String?) async throws -> [String]

    private struct MountedDraftRecord: Sendable, Equatable {
        var info: MountedDraftInfo
        var absPath: String
        var isDirectory: Bool
        var entryPoint: String?
    }

    private struct ActiveProjectState {
        var entry: PersistedHubProjectEntry
        var session: SessionSpec?
        var drafts: [MountedDraftRecord] = []
        var liveState: StudioLiveState?
        var cachedSnapshot: StudioSessionResponse?
        var canvasRevision: Int = 0
        var lastSelfCanvasSaveAt: Date?
    }

    private struct DecisionsFilePayload: Encodable {
        var version: Int = 1
        var lockedAt: String
        var project: SessionProjectInfo
        var selectedCandidate: CandidateDirection
        var dials: DialSettings
        var dials3D: Dial3DSettings?
        var rejectedPatterns: [String]
        var notes: String
        var realContent: RealServiceContent
    }

    nonisolated let supportRoot: URL
    private let hostId: String
    private let hostName: String
    private var fqdn: String?
    private var pairedPeerCount: Int = 0
    private let appVersion: String
    private let compileHandler: CompileHandler

    private var entriesById: [String: PersistedHubProjectEntry] = [:]
    private var activeStates: [String: ActiveProjectState] = [:]
    private var activeOpenProjectIds: Set<String> = []

    private var hubSSESubscribers: [UUID: AsyncStream<Data>.Continuation] = [:]
    private var projectSSESubscribers: [String: [UUID: AsyncStream<Data>.Continuation]] = [:]
    private var localProjectSubscribers: [String: [UUID: AsyncStream<StudioSSEEvent>.Continuation]] = [:]
    private var onCatalogChanged: (@Sendable ([HubProjectSummary]) -> Void)?

    private var catalogWatcher: DirectoryEventMonitor?
    private var openProjectWatcher: (projectId: String, monitor: DirectoryEventMonitor)?

    init(
        supportRoot: URL? = nil,
        hostId: String = "h_local",
        hostName: String = Host.current().localizedName ?? "Mac",
        appVersion: String = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.3.0",
        compileHandler: CompileHandler? = nil
    ) {
        let resolvedRoot = supportRoot ?? {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            return appSupport.appendingPathComponent("design-workbench", isDirectory: true)
        }()
        self.supportRoot = resolvedRoot
        try? FileManager.default.createDirectory(
            at: resolvedRoot,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        self.hostId = hostId
        self.hostName = hostName
        self.appVersion = appVersion
        self.compileHandler = compileHandler ?? { projectDir, preferredBin in
            try await Self.invokeNativeCompileCLI(
                projectDir: projectDir,
                preferredBin: preferredBin,
                workingDirectory: resolvedRoot
            )
        }
    }

    private var projectsFileURL: URL {
        supportRoot.appendingPathComponent("projects.json")
    }

    func setCatalogChangedHandler(_ handler: (@Sendable ([HubProjectSummary]) -> Void)?) {
        self.onCatalogChanged = handler
    }

    func updateHostMeta(fqdn: String?, pairedPeerCount: Int) {
        self.fqdn = fqdn
        self.pairedPeerCount = pairedPeerCount
    }

    func startCatalogObserver() {
        guard catalogWatcher == nil else { return }
        catalogWatcher = DirectoryEventMonitor(path: supportRoot.path) { [weak self] in
            Task {
                await self?.reloadCatalogFromDisk()
            }
        }
    }

    func stopAll() {
        catalogWatcher?.cancel()
        catalogWatcher = nil
        openProjectWatcher?.monitor.cancel()
        openProjectWatcher = nil
        for (_, cont) in hubSSESubscribers { cont.finish() }
        hubSSESubscribers.removeAll()
        for (_, subs) in projectSSESubscribers {
            for (_, cont) in subs { cont.finish() }
        }
        projectSSESubscribers.removeAll()
        for (_, subs) in localProjectSubscribers {
            for (_, cont) in subs { cont.finish() }
        }
        localProjectSubscribers.removeAll()
    }

    // MARK: - Catalog Management (never probes /Volumes/* on cold startup)

    func loadCatalogFromDisk() -> [HubProjectSummary] {
        _ = reloadCatalogEntries()
        return sortedSummaries()
    }

    @discardableResult
    func reloadCatalogFromDisk() -> [HubProjectSummary] {
        let changed = reloadCatalogEntries()
        let list = sortedSummaries()
        if changed {
            broadcastHubSnapshot(list)
            onCatalogChanged?(list)
        }
        return list
    }

    private func reloadCatalogEntries() -> Bool {
        guard let data = try? Data(contentsOf: projectsFileURL),
              let rawArray = try? JSONSerialization.jsonObject(with: data) as? [Any] else {
            return false
        }
        var nextEntries: [String: PersistedHubProjectEntry] = [:]
        for item in rawArray {
            guard let itemData = try? JSONSerialization.data(withJSONObject: item),
                  let entry = try? JSONDecoder().decode(PersistedHubProjectEntry.self, from: itemData),
                  !entry.projectId.isEmpty, !entry.projectDir.isEmpty else {
                continue
            }
            nextEntries[entry.projectId] = entry
        }
        let changed = nextEntries != entriesById
        entriesById = nextEntries
        for (id, entry) in nextEntries {
            if var state = activeStates[id] {
                state.entry = entry
                activeStates[id] = state
            }
        }
        return changed
    }

    func registerProjectDirectory(_ dirURL: URL) throws -> (entry: PersistedHubProjectEntry, list: [HubProjectSummary]) {
        let canonicalPath: String
        if let resolvedPtr = Darwin.realpath(dirURL.path, nil) {
            canonicalPath = String(cString: resolvedPtr)
            free(resolvedPtr)
        } else {
            canonicalPath = dirURL.resolvingSymlinksInPath().standardizedFileURL.path
        }

        let projectDirURL = URL(fileURLWithPath: canonicalPath, isDirectory: true)
        let sessionURL = projectDirURL.appendingPathComponent(".design-env/session.json")
        guard FileManager.default.fileExists(atPath: sessionURL.path) else {
            throw LocalWorkspaceError.missingSessionFile(sessionURL.path)
        }

        let sessionData = try Data(contentsOf: sessionURL)
        let session = try JSONDecoder().decode(SessionSpec.self, from: sessionData)
        let digest = SHA256.hash(data: Data(canonicalPath.utf8))
        let projectId = "p_" + digest.prefix(6).map { String(format: "%02x", $0) }.joined()

        let inferredStatus = inferStatusOnDisk(projectDirURL: projectDirURL)
        let hasCanvas = FileManager.default.fileExists(
            atPath: projectDirURL.appendingPathComponent(".design-env/canvas.json").path
        )

        let entry = PersistedHubProjectEntry(
            projectId: projectId,
            projectName: session.project.name,
            projectSlug: session.project.slug,
            projectDir: canonicalPath,
            round: session.round,
            status: inferredStatus,
            draftCount: session.drafts?.count ?? 0,
            hasCanvas: hasCanvas,
            updatedAt: Self.isoTimestamp(),
            cliBinPath: entriesById[projectId]?.cliBinPath
        )

        upsertCatalogEntry(entry)
        let list = sortedSummaries()
        broadcastHubSnapshot(list)
        onCatalogChanged?(list)
        return (entry, list)
    }

    func sortedSummaries() -> [HubProjectSummary] {
        entriesById.values.map { entry in
            HubProjectSummary(
                projectId: entry.projectId,
                projectName: entry.projectName,
                projectSlug: entry.projectSlug,
                projectDir: entry.projectDir,
                transport: .hub,
                status: entry.status,
                round: entry.round,
                activity: activeOpenProjectIds.contains(entry.projectId) ? .live : .idle,
                draftCount: entry.draftCount,
                hasCanvas: entry.hasCanvas,
                updatedAt: entry.updatedAt,
                expiresAt: nil,
                lastError: nil
            )
        }
        .sorted { lhs, rhs in
            if lhs.activity != rhs.activity {
                return lhs.activity == .live
            }
            return lhs.updatedAt > rhs.updatedAt
        }
    }

    func infoPayload() -> HubInfoResponse {
        HubInfoResponse(
            hostId: hostId,
            hostName: hostName,
            fqdn: fqdn,
            appVersion: appVersion,
            pairedPeerCount: pairedPeerCount,
            projects: sortedSummaries()
        )
    }

    // MARK: - Project Session Operations (Direct File I/O)

    func openProjectSession(projectId: String) throws -> StudioSessionResponse {
        let entry = try requireEntry(projectId: projectId)
        activeOpenProjectIds.insert(projectId)
        let snapshot = try buildSessionSnapshot(entry: entry, preserveLiveState: true)
        installProjectDirectoryWatcher(projectId: projectId, projectDir: entry.projectDir)
        let list = sortedSummaries()
        broadcastHubSnapshot(list)
        onCatalogChanged?(list)
        return snapshot
    }

    func closeProjectSession(projectId: String) {
        activeOpenProjectIds.remove(projectId)
        if openProjectWatcher?.projectId == projectId {
            openProjectWatcher?.monitor.cancel()
            openProjectWatcher = nil
        }
        let list = sortedSummaries()
        broadcastHubSnapshot(list)
        onCatalogChanged?(list)
    }

    func applyLiveStatePatch(projectId: String, patch: StudioLiveStatePatchRequest) throws -> StudioLiveState {
        let entry = try requireEntry(projectId: projectId)
        var state = activeStates[projectId] ?? ActiveProjectState(entry: entry)
        let prevRev = state.liveState?.revision ?? 0
        let updated = StudioLiveState(
            revision: prevRev + 1,
            updatedAt: Self.isoTimestamp(),
            selectedCandidateId: patch.selectedCandidateId,
            dials: patch.dials,
            dials3D: patch.dials3D,
            rejectedPatterns: patch.rejectedPatterns,
            notes: patch.notes,
            activeDraftId: patch.activeDraftId,
            clientId: patch.clientId
        )
        state.liveState = updated
        if var snap = state.cachedSnapshot {
            snap.liveState = updated
            state.cachedSnapshot = snap
        }
        activeStates[projectId] = state
        broadcastProjectSSE(projectId: projectId, event: "live_state", encodable: StudioSSELiveStateEnvelope(liveState: updated))
        broadcastLocalProjectEvent(projectId: projectId, event: .liveState(updated))
        return updated
    }

    func loadCanvas(projectId: String) throws -> Data {
        let entry = try requireEntry(projectId: projectId)
        let canvasURL = URL(fileURLWithPath: entry.projectDir, isDirectory: true)
            .appendingPathComponent(".design-env/canvas.json")
        guard FileManager.default.fileExists(atPath: canvasURL.path) else {
            throw LocalWorkspaceError.canvasNotFound(projectId)
        }
        return try Data(contentsOf: canvasURL)
    }

    func saveCanvas(projectId: String, data: Data, clientId: String?) throws -> StudioCanvasSaveResponse {
        let entry = try requireEntry(projectId: projectId)
        guard let jsonObj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw LocalWorkspaceError.invalidCanvasPayload
        }

        let envDir = URL(fileURLWithPath: entry.projectDir, isDirectory: true).appendingPathComponent(".design-env", isDirectory: true)
        try FileManager.default.createDirectory(at: envDir, withIntermediateDirectories: true)
        let canvasURL = envDir.appendingPathComponent("canvas.json")
        try Self.writeAtomicFile(data: data, to: canvasURL, permissions: 0o644)

        var state = activeStates[projectId] ?? ActiveProjectState(entry: entry)
        let jsonRev = (jsonObj["revision"] as? NSNumber)?.intValue ?? 0
        state.canvasRevision = max(state.canvasRevision + 1, jsonRev)
        state.lastSelfCanvasSaveAt = Date()
        var updatedEntry = entry
        updatedEntry.hasCanvas = true
        updatedEntry.updatedAt = Self.isoTimestamp()
        state.entry = updatedEntry
        activeStates[projectId] = state
        upsertCatalogEntry(updatedEntry)

        let eventPayload = StudioSSECanvasUpdated(
            revision: state.canvasRevision,
            updatedAt: Self.isoTimestamp(),
            clientId: clientId
        )
        broadcastProjectSSE(projectId: projectId, event: "canvas_updated", encodable: eventPayload)
        broadcastLocalProjectEvent(projectId: projectId, event: .canvasUpdated(eventPayload))
        let list = sortedSummaries()
        broadcastHubSnapshot(list)
        onCatalogChanged?(list)

        return StudioCanvasSaveResponse(ok: true, revision: state.canvasRevision, savedPath: ".design-env/canvas.json")
    }

    func submitDecision(projectId: String, payload: StudioSubmitPayload) throws -> StudioFeedbackResponse {
        var entry = try requireEntry(projectId: projectId)
        let session = try loadSessionSpec(projectDir: entry.projectDir)
        guard session.candidates.contains(where: { $0.id == payload.selectedCandidateId }) else {
            throw LocalWorkspaceError.invalidCandidate(payload.selectedCandidateId)
        }

        let intent = payload.decision ?? .revise
        let now = Self.isoTimestamp()
        let feedback = FeedbackSpec(
            version: 1,
            round: session.round,
            timestamp: now,
            selectedCandidateId: payload.selectedCandidateId,
            dials: payload.dials,
            dials3D: payload.dials3D,
            rejectedPatterns: payload.rejectedPatterns,
            notes: payload.notes,
            decision: intent
        )
        let envDir = URL(fileURLWithPath: entry.projectDir, isDirectory: true).appendingPathComponent(".design-env", isDirectory: true)
        try FileManager.default.createDirectory(at: envDir, withIntermediateDirectories: true)
        let fbEncoder = JSONEncoder()
        fbEncoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        var fbData = try fbEncoder.encode(feedback)
        fbData.append(0x0A)
        try Self.writeAtomicFile(data: fbData, to: envDir.appendingPathComponent("feedback.json"), permissions: 0o644)

        let newStatus: ReviewStatus = switch intent {
        case .revise: .feedbackReceived
        case .reject: .rejected
        case .hold: .held
        }
        entry.status = newStatus
        entry.updatedAt = now
        upsertCatalogEntry(entry)

        let liveState = try applyStateAfterDecision(projectId: projectId, entry: entry, session: session, payload: payload, status: newStatus, feedback: feedback, decisionsPath: nil, writtenFiles: nil, decisionName: intent.rawValue, now: now)
        _ = liveState

        return StudioFeedbackResponse(
            ok: true,
            status: newStatus,
            decision: intent,
            savedPath: ".design-env/feedback.json",
            feedback: feedback
        )
    }

    func approveAndCompile(projectId: String, payload: StudioSubmitPayload) async throws -> StudioFinalizeResponse {
        var entry = try requireEntry(projectId: projectId)
        let session = try loadSessionSpec(projectDir: entry.projectDir)
        guard let selectedCandidate = session.candidates.first(where: { $0.id == payload.selectedCandidateId }) else {
            throw LocalWorkspaceError.invalidCandidate(payload.selectedCandidateId)
        }

        let now = Self.isoTimestamp()
        let decisions = DecisionsFilePayload(
            lockedAt: now,
            project: session.project,
            selectedCandidate: selectedCandidate,
            dials: payload.dials,
            dials3D: payload.dials3D ?? selectedCandidate.default3D,
            rejectedPatterns: payload.rejectedPatterns,
            notes: payload.notes,
            realContent: session.realContent
        )
        let envDir = URL(fileURLWithPath: entry.projectDir, isDirectory: true).appendingPathComponent(".design-env", isDirectory: true)
        try FileManager.default.createDirectory(at: envDir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        var decisionsData = try encoder.encode(decisions)
        decisionsData.append(0x0A)
        try Self.writeAtomicFile(data: decisionsData, to: envDir.appendingPathComponent("decisions.json"), permissions: 0o644)

        let writtenFiles = try await compileHandler(entry.projectDir, entry.cliBinPath)

        entry.status = .finalized
        entry.updatedAt = now
        upsertCatalogEntry(entry)

        _ = try applyStateAfterDecision(
            projectId: projectId,
            entry: entry,
            session: session,
            payload: payload,
            status: .finalized,
            feedback: activeStates[projectId]?.cachedSnapshot?.feedback,
            decisionsPath: ".design-env/decisions.json",
            writtenFiles: writtenFiles,
            decisionName: "approve",
            now: now
        )

        return StudioFinalizeResponse(
            ok: true,
            decisionsPath: ".design-env/decisions.json",
            writtenFiles: writtenFiles
        )
    }

    private func applyStateAfterDecision(
        projectId: String,
        entry: PersistedHubProjectEntry,
        session: SessionSpec,
        payload: StudioSubmitPayload,
        status: ReviewStatus,
        feedback: FeedbackSpec?,
        decisionsPath: String?,
        writtenFiles: [String]?,
        decisionName: String,
        now: String
    ) throws -> StudioLiveState {
        var state = activeStates[projectId] ?? ActiveProjectState(entry: entry)
        let prevRev = state.liveState?.revision ?? 1
        let liveState = StudioLiveState(
            revision: prevRev + 1,
            updatedAt: now,
            selectedCandidateId: payload.selectedCandidateId,
            dials: payload.dials,
            dials3D: payload.dials3D,
            rejectedPatterns: payload.rejectedPatterns,
            notes: payload.notes,
            activeDraftId: state.liveState?.activeDraftId,
            clientId: state.liveState?.clientId
        )
        let outcome = ReviewDecisionOutcome(
            status: status,
            decision: decisionName,
            source: "studio",
            selectedCandidateId: payload.selectedCandidateId,
            savedPath: decisionsPath ?? ".design-env/feedback.json",
            decisionsPath: decisionsPath,
            writtenFiles: writtenFiles,
            note: payload.notes.isEmpty ? nil : payload.notes,
            at: now
        )
        let draftInfos = state.drafts.map(\.info)
        let snapshot = ReviewStatusSnapshot(
            version: 1,
            status: status,
            round: session.round,
            projectSlug: session.project.slug,
            transport: .hub,
            startedAt: state.cachedSnapshot?.reviewStatus.startedAt ?? now,
            expiresAt: nil,
            closedAt: status == .finalized ? now : nil,
            drafts: draftInfos,
            remotedebug: nil,
            swiftail: nil,
            lastEvent: outcome
        )
        state.entry = entry
        state.session = session
        state.liveState = liveState
        state.cachedSnapshot = StudioSessionResponse(
            session: session,
            feedback: feedback,
            drafts: draftInfos,
            reviewStatus: snapshot,
            liveState: liveState
        )
        activeStates[projectId] = state

        let decisionEvent = StudioSSEDecision(reviewStatus: snapshot, outcome: outcome, liveState: liveState)
        broadcastProjectSSE(projectId: projectId, event: "decision", encodable: decisionEvent)
        broadcastLocalProjectEvent(projectId: projectId, event: .decision(decisionEvent))

        let list = sortedSummaries()
        broadcastHubSnapshot(list)
        onCatalogChanged?(list)
        return liveState
    }

    // MARK: - Sandboxed Draft Reading (Direct File I/O, Zero HTTP)

    nonisolated func makeLocalDraftLoader(projectId: String) -> DraftSchemeHandler.Loader {
        { request in
            guard let url = request.url else {
                throw URLError(.badURL)
            }
            let target = TailnetHTTPCodec.requestTarget(for: url)
            let method = (request.httpMethod ?? "GET").uppercased()
            let result = await self.readDraftAsset(projectId: projectId, rawTarget: target, method: method)
            var headerDict: [String: String] = [:]
            for (k, v) in result.headers {
                headerDict[k] = v
            }
            let response = HTTPURLResponse(
                url: url,
                statusCode: result.statusCode,
                httpVersion: "HTTP/1.1",
                headerFields: headerDict
            )!
            return (response, result.body)
        }
    }

    func readDraftAsset(
        projectId: String,
        rawTarget: String,
        method: String
    ) -> (statusCode: Int, reason: String, headers: [(String, String)], body: Data) {
        let upper = method.uppercased()
        guard upper == "GET" || upper == "HEAD" else {
            return (405, "Method Not Allowed", [("Content-Type", "text/plain; charset=utf-8")], Data("Method not allowed".utf8))
        }

        if activeStates[projectId]?.drafts.isEmpty ?? true {
            _ = try? openProjectSession(projectId: projectId)
        }
        guard let state = activeStates[projectId] else {
            return (404, "Not Found", [("Content-Type", "text/plain; charset=utf-8")], Data("Unknown project".utf8))
        }

        let parts = rawTarget.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        let rawPath = String(parts[0])
        let rawQuery = parts.count > 1 ? "?\(parts[1])" : ""

        let resolution = Self.resolveDraftAsset(rawUrlPath: rawPath, rawSearch: rawQuery, drafts: state.drafts)
        switch resolution {
        case let .redirect(location):
            return (302, "Found", [("Location", location), ("Cache-Control", "no-store")], Data())
        case let .error(status, message):
            let reason = status == 403 ? "Forbidden" : (status == 400 ? "Bad Request" : "Not Found")
            let body = upper == "HEAD" ? Data() : Data(message.utf8)
            return (status, reason, [("Content-Type", "text/plain; charset=utf-8"), ("Cache-Control", "no-store")], body)
        case let .file(absPath, contentType):
            guard let fileData = try? Data(contentsOf: URL(fileURLWithPath: absPath)) else {
                return (404, "Not Found", [("Content-Type", "text/plain; charset=utf-8")], Data("File unreadable".utf8))
            }
            let headers = [
                ("Content-Type", contentType),
                ("Cache-Control", "no-store"),
                ("X-Content-Type-Options", "nosniff"),
                ("Content-Length", "\(fileData.count)"),
            ]
            return (200, "OK", headers, upper == "HEAD" ? Data() : fileData)
        }
    }

    // MARK: - SSE Subscriptions (Hub + Per-Project Tailnet + In-Process Mac)

    func subscribeHubEvents() -> (UUID, AsyncStream<Data>) {
        let id = UUID()
        var cont: AsyncStream<Data>.Continuation?
        let stream = AsyncStream<Data> { cont = $0 }
        if let cont {
            hubSSESubscribers[id] = cont
            cont.yield(hubSnapshotEventData())
        }
        return (id, stream)
    }

    func unsubscribeHubEvents(_ id: UUID) {
        hubSSESubscribers.removeValue(forKey: id)?.finish()
    }

    func subscribeProjectSSE(projectId: String) async throws -> (UUID, AsyncStream<Data>) {
        let snapshot = try openProjectSession(projectId: projectId)
        let id = UUID()
        var cont: AsyncStream<Data>.Continuation?
        let stream = AsyncStream<Data> { cont = $0 }
        if let cont {
            projectSSESubscribers[projectId, default: [:]][id] = cont
            if let data = Self.sseFrame(event: "snapshot", encodable: snapshot) {
                cont.yield(data)
            }
        }
        return (id, stream)
    }

    func unsubscribeProjectSSE(projectId: String, id: UUID) {
        projectSSESubscribers[projectId]?.removeValue(forKey: id)?.finish()
        if projectSSESubscribers[projectId]?.isEmpty == true {
            projectSSESubscribers.removeValue(forKey: projectId)
        }
    }

    func subscribeLocalProjectEvents(projectId: String) -> (UUID, AsyncStream<StudioSSEEvent>) {
        let id = UUID()
        var cont: AsyncStream<StudioSSEEvent>.Continuation?
        let stream = AsyncStream<StudioSSEEvent> { cont = $0 }
        if let cont {
            localProjectSubscribers[projectId, default: [:]][id] = cont
        }
        return (id, stream)
    }

    func unsubscribeLocalProjectEvents(projectId: String, id: UUID) {
        localProjectSubscribers[projectId]?.removeValue(forKey: id)?.finish()
        if localProjectSubscribers[projectId]?.isEmpty == true {
            localProjectSubscribers.removeValue(forKey: projectId)
        }
    }

    // MARK: - Private Implementation

    private func requireEntry(projectId: String) throws -> PersistedHubProjectEntry {
        if let entry = entriesById[projectId] {
            return entry
        }
        _ = reloadCatalogEntries()
        guard let entry = entriesById[projectId] else {
            throw LocalWorkspaceError.unknownProject(projectId)
        }
        return entry
    }

    private func loadSessionSpec(projectDir: String) throws -> SessionSpec {
        let sessionURL = URL(fileURLWithPath: projectDir, isDirectory: true).appendingPathComponent(".design-env/session.json")
        guard FileManager.default.fileExists(atPath: sessionURL.path) else {
            throw LocalWorkspaceError.missingSessionFile(sessionURL.path)
        }
        let data = try Data(contentsOf: sessionURL)
        do {
            return try JSONDecoder().decode(SessionSpec.self, from: data)
        } catch {
            throw LocalWorkspaceError.invalidSessionFile(error.localizedDescription)
        }
    }

    private func buildSessionSnapshot(entry: PersistedHubProjectEntry, preserveLiveState: Bool) throws -> StudioSessionResponse {
        let session = try loadSessionSpec(projectDir: entry.projectDir)
        let projectDirURL = URL(fileURLWithPath: entry.projectDir, isDirectory: true)

        var feedback: FeedbackSpec?
        let fbURL = projectDirURL.appendingPathComponent(".design-env/feedback.json")
        if let fbData = try? Data(contentsOf: fbURL) {
            feedback = try? JSONDecoder().decode(FeedbackSpec.self, from: fbData)
        }

        let drafts = Self.resolveMountedDrafts(projectDir: entry.projectDir, sessionDrafts: session.drafts)
        let draftInfos = drafts.map(\.info)
        let now = Self.isoTimestamp()
        let prev = activeStates[entry.projectId]

        let selectedCandidate = (preserveLiveState ? prev?.liveState.flatMap { ls in
            session.candidates.first(where: { $0.id == ls.selectedCandidateId })
        } : nil)
            ?? feedback.flatMap { fb in session.candidates.first(where: { $0.id == fb.selectedCandidateId }) }
            ?? session.candidates[0]

        let liveState: StudioLiveState
        if preserveLiveState, let existingLive = prev?.liveState,
           session.candidates.contains(where: { $0.id == existingLive.selectedCandidateId }) {
            liveState = existingLive
        } else {
            liveState = StudioLiveState(
                revision: (prev?.liveState?.revision ?? 0) + 1,
                updatedAt: now,
                selectedCandidateId: selectedCandidate.id,
                dials: feedback?.dials ?? selectedCandidate.defaultDials,
                dials3D: feedback?.dials3D ?? selectedCandidate.default3D,
                rejectedPatterns: feedback?.rejectedPatterns ?? [],
                notes: feedback?.notes ?? "",
                activeDraftId: draftInfos.first(where: { $0.candidateId == selectedCandidate.id })?.id ?? draftInfos.first?.id,
                clientId: nil
            )
        }

        let status = inferStatusOnDisk(projectDirURL: projectDirURL)
        var syncedEntry = entry
        syncedEntry.round = session.round
        syncedEntry.projectName = session.project.name
        syncedEntry.projectSlug = session.project.slug
        syncedEntry.draftCount = drafts.count
        syncedEntry.hasCanvas = FileManager.default.fileExists(atPath: projectDirURL.appendingPathComponent(".design-env/canvas.json").path)
        syncedEntry.status = status
        entriesById[entry.projectId] = syncedEntry

        let reviewSnapshot = ReviewStatusSnapshot(
            version: 1,
            status: status,
            round: session.round,
            projectSlug: session.project.slug,
            transport: .hub,
            startedAt: prev?.cachedSnapshot?.reviewStatus.startedAt ?? now,
            expiresAt: nil,
            closedAt: status == .finalized ? now : nil,
            drafts: draftInfos,
            remotedebug: nil,
            swiftail: nil,
            lastEvent: prev?.cachedSnapshot?.reviewStatus.lastEvent
        )

        let response = StudioSessionResponse(
            session: session,
            feedback: feedback,
            drafts: draftInfos,
            reviewStatus: reviewSnapshot,
            liveState: liveState
        )

        var nextState = prev ?? ActiveProjectState(entry: syncedEntry)
        nextState.entry = syncedEntry
        nextState.session = session
        nextState.drafts = drafts
        nextState.liveState = liveState
        nextState.cachedSnapshot = response
        activeStates[entry.projectId] = nextState
        return response
    }

    private func installProjectDirectoryWatcher(projectId: String, projectDir: String) {
        if openProjectWatcher?.projectId == projectId { return }
        openProjectWatcher?.monitor.cancel()
        openProjectWatcher = nil

        let envPath = URL(fileURLWithPath: projectDir, isDirectory: true)
            .appendingPathComponent(".design-env", isDirectory: true).path
        guard FileManager.default.fileExists(atPath: envPath) else { return }
        let monitor = DirectoryEventMonitor(path: envPath) { [weak self] in
            Task {
                await self?.handleOpenProjectDirectoryChanged(projectId: projectId)
            }
        }
        openProjectWatcher = (projectId, monitor)
    }

    private func handleOpenProjectDirectoryChanged(projectId: String) {
        guard let state = activeStates[projectId] else { return }
        if let updated = try? buildSessionSnapshot(entry: state.entry, preserveLiveState: true) {
            broadcastProjectSSE(projectId: projectId, event: "session_updated", encodable: updated)
            broadcastLocalProjectEvent(projectId: projectId, event: .sessionUpdated(updated))
        }
        let recentlySelfSaved = state.lastSelfCanvasSaveAt.map { Date().timeIntervalSince($0) < 0.7 } ?? false
        if !recentlySelfSaved {
            let canvasPath = URL(fileURLWithPath: state.entry.projectDir, isDirectory: true)
                .appendingPathComponent(".design-env/canvas.json").path
            if FileManager.default.fileExists(atPath: canvasPath) {
                let ev = StudioSSECanvasUpdated(revision: nil, updatedAt: Self.isoTimestamp(), clientId: "external-fs")
                broadcastProjectSSE(projectId: projectId, event: "canvas_updated", encodable: ev)
                broadcastLocalProjectEvent(projectId: projectId, event: .canvasUpdated(ev))
            }
        }
    }

    private func inferStatusOnDisk(projectDirURL: URL) -> ReviewStatus {
        let envURL = projectDirURL.appendingPathComponent(".design-env", isDirectory: true)
        if FileManager.default.fileExists(atPath: envURL.appendingPathComponent("decisions.json").path) {
            return .finalized
        }
        if let fbData = try? Data(contentsOf: envURL.appendingPathComponent("feedback.json")),
           let fb = try? JSONDecoder().decode(FeedbackSpec.self, from: fbData) {
            switch fb.decision {
            case .reject: return .rejected
            case .hold: return .held
            case .revise, .none: return .feedbackReceived
            }
        }
        if let rsData = try? Data(contentsOf: envURL.appendingPathComponent("review-session.json")),
           let rs = try? JSONDecoder().decode(ReviewStatusSnapshot.self, from: rsData) {
            return rs.status
        }
        return .pending
    }

    private func upsertCatalogEntry(_ entry: PersistedHubProjectEntry) {
        entriesById[entry.projectId] = entry
        var existingByID: [String: [String: Any]] = [:]
        if let data = try? Data(contentsOf: projectsFileURL),
           let raw = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            for item in raw {
                if let id = item["projectId"] as? String {
                    existingByID[id] = item
                }
            }
        }
        if let encodedData = try? JSONEncoder().encode(entry),
           var dict = try? JSONSerialization.jsonObject(with: encodedData) as? [String: Any] {
            if let prev = existingByID[entry.projectId] {
                for (k, v) in prev where dict[k] == nil {
                    dict[k] = v
                }
            }
            existingByID[entry.projectId] = dict
        }
        let sorted = existingByID.values.sorted { ($0["updatedAt"] as? String ?? "") > ($1["updatedAt"] as? String ?? "") }
        guard var outData = try? JSONSerialization.data(withJSONObject: sorted, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else { return }
        outData.append(0x0A)
        try? Self.writeAtomicFile(data: outData, to: projectsFileURL, permissions: 0o600)
    }

    private func hubSnapshotEventData(projects: [HubProjectSummary]? = nil) -> Data {
        let envelope = HubSSESnapshotEnvelope(
            hostId: hostId,
            hostName: hostName,
            projects: projects ?? sortedSummaries()
        )
        return Self.sseFrame(event: "hub_snapshot", encodable: envelope) ?? Data()
    }

    private func broadcastHubSnapshot(_ list: [HubProjectSummary]) {
        let payload = hubSnapshotEventData(projects: list)
        for cont in hubSSESubscribers.values {
            cont.yield(payload)
        }
    }

    private func broadcastProjectSSE<T: Encodable>(projectId: String, event: String, encodable: T) {
        guard let payload = Self.sseFrame(event: event, encodable: encodable),
              let subs = projectSSESubscribers[projectId] else { return }
        for cont in subs.values {
            cont.yield(payload)
        }
    }

    private func broadcastLocalProjectEvent(projectId: String, event: StudioSSEEvent) {
        guard let subs = localProjectSubscribers[projectId] else { return }
        for cont in subs.values {
            cont.yield(event)
        }
    }

    private static func sseFrame<T: Encodable>(event: String, encodable: T) -> Data? {
        guard let jsonData = try? JSONEncoder().encode(encodable) else { return nil }
        let json = String(decoding: jsonData, as: UTF8.self)
        return Data("event: \(event)\ndata: \(json)\n\n".utf8)
    }

    private static func writeAtomicFile(data: Data, to targetURL: URL, permissions: Int) throws {
        let parent = targetURL.deletingLastPathComponent()
        let tempURL = parent.appendingPathComponent(".\(targetURL.lastPathComponent).\(UUID().uuidString).tmp")
        guard FileManager.default.createFile(
            atPath: tempURL.path,
            contents: data,
            attributes: [.posixPermissions: permissions]
        ) else {
            throw CocoaError(.fileWriteUnknown)
        }
        do {
            _ = try FileManager.default.replaceItemAt(targetURL, withItemAt: tempURL)
            try? FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: targetURL.path)
        } catch {
            try? FileManager.default.removeItem(at: tempURL)
            throw error
        }
    }

    private static func isoTimestamp(_ date: Date = Date()) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter.string(from: date)
    }

    private static func invokeNativeCompileCLI(
        projectDir: String,
        preferredBin: String?,
        workingDirectory: URL
    ) async throws -> [String] {
        let candidates = [
            preferredBin,
            "\(NSHomeDirectory())/.local/bin/design-workbench",
            "/opt/homebrew/bin/design-workbench",
            "/usr/local/bin/design-workbench",
        ].compactMap { $0 }.filter { !$0.isEmpty }

        guard let cliBin = candidates.first(where: { candidate in
            if candidate.hasPrefix("/Volumes/") { return true }
            return FileManager.default.isExecutableFile(atPath: candidate)
        }) else {
            throw LocalWorkspaceError.compileFailed("design-workbench CLI 바이너리를 찾을 수 없습니다.")
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: cliBin)
        proc.arguments = ["compile", "--project", projectDir]
        proc.currentDirectoryURL = workingDirectory
        proc.standardInput = FileHandle.nullDevice
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        return try await withCheckedThrowingContinuation { cont in
            proc.terminationHandler = { process in
                let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                let outStr = String(decoding: outData, as: UTF8.self)
                let errStr = String(decoding: errData, as: UTF8.self)
                if process.terminationStatus == 0 {
                    let files = outStr
                        .components(separatedBy: "\n")
                        .compactMap { line -> String? in
                            let trimmed = line.trimmingCharacters(in: .whitespaces)
                            guard trimmed.hasPrefix("- ") else { return nil }
                            return String(trimmed.dropFirst(2))
                        }
                    cont.resume(returning: files)
                } else {
                    let msg = errStr.trimmingCharacters(in: .whitespacesAndNewlines)
                    cont.resume(throwing: LocalWorkspaceError.compileFailed(msg.isEmpty ? "exit \(process.terminationStatus)" : msg))
                }
            }
            do {
                try proc.run()
            } catch {
                cont.resume(throwing: error)
            }
        }
    }

    // MARK: - Draft Containment & Resolution

    private enum DraftAssetLookup {
        case redirect(location: String)
        case file(absPath: String, contentType: String)
        case error(statusCode: Int, message: String)
    }

    private static let mimeTypes: [String: String] = [
        ".html": "text/html; charset=utf-8",
        ".htm": "text/html; charset=utf-8",
        ".css": "text/css; charset=utf-8",
        ".js": "text/javascript; charset=utf-8",
        ".mjs": "text/javascript; charset=utf-8",
        ".json": "application/json; charset=utf-8",
        ".svg": "image/svg+xml",
        ".png": "image/png",
        ".jpg": "image/jpeg",
        ".jpeg": "image/jpeg",
        ".webp": "image/webp",
        ".gif": "image/gif",
        ".ico": "image/x-icon",
        ".woff2": "font/woff2",
        ".woff": "font/woff",
        ".ttf": "font/ttf",
        ".txt": "text/plain; charset=utf-8",
        ".md": "text/markdown; charset=utf-8",
        ".map": "application/json; charset=utf-8",
    ]

    private static func resolveMountedDrafts(projectDir: String, sessionDrafts: [SessionDraftSpec]?) -> [MountedDraftRecord] {
        guard let sessionDrafts, !sessionDrafts.isEmpty,
              let realProject = realpathString(projectDir) else {
            return []
        }
        var results: [MountedDraftRecord] = []
        var seenIds = Set<String>()

        for spec in sessionDrafts {
            if spec.path.contains("\0") || spec.path.hasPrefix("/") || spec.path.hasPrefix("\\") { continue }
            let joined = URL(fileURLWithPath: realProject, isDirectory: true)
                .appendingPathComponent(spec.path).standardizedFileURL.path
            guard isInsideDirectory(realProject, joined),
                  let realTarget = realpathString(joined),
                  isInsideDirectory(realProject, realTarget) else {
                continue
            }
            var isDirObj: ObjCBool = false
            guard FileManager.default.fileExists(atPath: realTarget, isDirectory: &isDirObj) else { continue }
            let isDir = isDirObj.boolValue

            var entryPoint: String?
            if isDir {
                let entry = spec.entryPoint ?? "index.html"
                if entry.contains("\0") || entry.hasPrefix("/") || entry.contains("..") { continue }
                let entryJoined = URL(fileURLWithPath: realTarget, isDirectory: true).appendingPathComponent(entry).path
                guard let realEntry = realpathString(entryJoined),
                      isInsideDirectory(realTarget, realEntry) else {
                    continue
                }
                entryPoint = entry
            }

            let baseId = slugifyDraftId(spec.id)
            var uniqueId = baseId
            var suffix = 2
            while seenIds.contains(uniqueId) {
                uniqueId = "\(baseId)-\(suffix)"
                suffix += 1
            }
            seenIds.insert(uniqueId)

            let relPath = relativePath(from: realProject, to: realTarget)
            let info = MountedDraftInfo(
                id: uniqueId,
                label: spec.label,
                relativePath: relPath,
                url: "/drafts/\(encodeURIComponent(uniqueId))",
                candidateId: spec.candidateId
            )
            results.append(MountedDraftRecord(info: info, absPath: realTarget, isDirectory: isDir, entryPoint: entryPoint))
        }
        return results
    }

    private static func resolveDraftAsset(
        rawUrlPath: String,
        rawSearch: String,
        drafts: [MountedDraftRecord]
    ) -> DraftAssetLookup {
        guard rawUrlPath.hasPrefix("/drafts/") else {
            return .error(statusCode: 404, message: "Not found")
        }
        let lower = rawUrlPath.lowercased()
        if rawUrlPath.contains("\0") || rawUrlPath.contains("\\") || lower.contains("%2e%2e")
            || lower.contains("%5c") || lower.contains("%00") {
            return .error(statusCode: 403, message: "Forbidden draft path")
        }
        guard let decoded = rawUrlPath.removingPercentEncoding else {
            return .error(statusCode: 400, message: "Malformed draft URL")
        }
        if decoded.contains("\0") || decoded.contains("\\")
            || decoded.split(separator: "/", omittingEmptySubsequences: false).contains("..") {
            return .error(statusCode: 403, message: "Forbidden draft path")
        }

        let remainder = String(decoded.dropFirst("/drafts/".count))
        let slashIdx = remainder.firstIndex(of: "/")
        let draftId = slashIdx.map { String(remainder[..<$0]) } ?? remainder
        let hasSubpath = slashIdx != nil
        let rawSubpath = slashIdx.map { String(remainder[remainder.index(after: $0)...]) } ?? ""

        guard !draftId.isEmpty else { return .error(statusCode: 404, message: "Draft ID missing") }
        guard let draft = drafts.first(where: { $0.info.id == draftId }) else {
            return .error(statusCode: 404, message: "Unknown draft \"\(draftId)\"")
        }

        if !draft.isDirectory {
            let fileName = (draft.absPath as NSString).lastPathComponent
            if !rawSubpath.isEmpty && rawSubpath != fileName {
                return .error(statusCode: 404, message: "Asset not found: \(rawSubpath)")
            }
            return .file(absPath: draft.absPath, contentType: mimeType(for: draft.absPath))
        }

        if !hasSubpath {
            return .redirect(location: "/drafts/\(encodeURIComponent(draft.info.id))/\(rawSearch)")
        }

        let relAsset = rawSubpath.isEmpty ? (draft.entryPoint ?? "index.html") : rawSubpath
        let candidateFile = URL(fileURLWithPath: draft.absPath, isDirectory: true)
            .appendingPathComponent(relAsset).standardizedFileURL.path
        guard isInsideDirectory(draft.absPath, candidateFile) else {
            return .error(statusCode: 403, message: "Forbidden draft path")
        }
        guard let realFile = realpathString(candidateFile) else {
            return .error(statusCode: 404, message: "Asset not found: \(relAsset)")
        }
        guard isInsideDirectory(draft.absPath, realFile) else {
            return .error(statusCode: 403, message: "Forbidden draft symlink")
        }
        var isDirObj: ObjCBool = false
        guard FileManager.default.fileExists(atPath: realFile, isDirectory: &isDirObj), !isDirObj.boolValue else {
            return .error(statusCode: 404, message: "Not a file: \(relAsset)")
        }
        return .file(absPath: realFile, contentType: mimeType(for: realFile))
    }

    private static func realpathString(_ path: String) -> String? {
        guard let resolved = Darwin.realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    private static func relativePath(from parent: String, to target: String) -> String {
        let pParts = URL(fileURLWithPath: parent).standardizedFileURL.pathComponents
        let tParts = URL(fileURLWithPath: target).standardizedFileURL.pathComponents
        var common = 0
        while common < pParts.count, common < tParts.count, pParts[common] == tParts[common] {
            common += 1
        }
        let ups = Array(repeating: "..", count: pParts.count - common)
        return (ups + tParts[common...]).joined(separator: "/")
    }

    private static func isInsideDirectory(_ parent: String, _ target: String) -> Bool {
        let rel = relativePath(from: parent, to: target)
        return !rel.isEmpty && !rel.hasPrefix("..") && !rel.hasPrefix("/")
    }

    private static func mimeType(for path: String) -> String {
        let ext = "." + URL(fileURLWithPath: path).pathExtension.lowercased()
        return mimeTypes[ext] ?? "application/octet-stream"
    }

    private static func slugifyDraftId(_ raw: String) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789._-")
        var out = ""
        for scalar in raw.lowercased().unicodeScalars {
            out.append(allowed.contains(scalar) ? Character(scalar) : "-")
        }
        out = out.trimmingCharacters(in: CharacterSet(charactersIn: "-._"))
        return out.isEmpty ? "draft" : out
    }

    private static func encodeURIComponent(_ s: String) -> String {
        var allowed = CharacterSet.alphanumerics.intersection(CharacterSet(charactersIn: Unicode.Scalar(0)..<Unicode.Scalar(128)))
        allowed.insert(charactersIn: "-_.!~*'()")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }
}

private final class DirectoryEventMonitor: @unchecked Sendable {
    private let fd: Int32
    private var source: DispatchSourceFileSystemObject?
    private let queue = DispatchQueue(label: "dev.oozoofrog.design-workbench.dir-monitor")

    init(path: String, onChange: @escaping @Sendable () -> Void) {
        self.fd = Darwin.open(path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .extend, .attrib],
            queue: queue
        )
        src.setEventHandler(handler: onChange)
        src.setCancelHandler { [fd = self.fd] in
            Darwin.close(fd)
        }
        src.resume()
        self.source = src
    }

    func cancel() {
        source?.cancel()
        source = nil
    }

    deinit {
        source?.cancel()
    }
}
#endif
