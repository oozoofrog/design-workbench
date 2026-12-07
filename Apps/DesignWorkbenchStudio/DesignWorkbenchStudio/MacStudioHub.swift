#if os(macOS)
import AppKit
import CryptoKit
import DesignWorkbenchSwiftailKit
import Foundation
import Network
import Observation

@_silgen_name("flock")
private func dwFlock(_ fd: Int32, _ operation: Int32) -> Int32

@MainActor
@Observable
final class MacStudioHub {
    private(set) var nodeSnapshot = StudioTailnetSnapshot(state: .stopped)
    private(set) var pairedPeers: [StudioPairedPeerInfo] = []
    private(set) var openOffer: StudioOpenOfferInfo?
    private(set) var pendingApprovals: [StudioPairingApprovalRequest] = []
    private(set) var projects: [HubProjectSummary] = []
    private(set) var localPort: Int?
    private(set) var lastError: String?
    private(set) var oauthConfig: StoredTailscaleOAuthConfig?

    var onProjectSelectedFromDeepLink: ((String) -> Void)?
    var onProjectsChanged: (([HubProjectSummary]) -> Void)?

    private struct LocalProjectRecord: Sendable {
        var summary: HubProjectSummary
        var authToken: String?
        var pid: Int32
        var lastSeenAt: Date
        var cachedSnapshot: StudioSessionResponse?
        var nodeExecPath: String?
        var cliScriptPath: String?
    }

    private actor HubStateBackend {
        private var records: [String: LocalProjectRecord] = [:]
        private var sseSubscribers: [UUID: AsyncStream<Data>.Continuation] = [:]
        private let supportRoot: URL
        private let hostId: String
        private let hostName: String
        private var fqdn: String?
        private var pairedPeerCount: Int = 0
        private let appVersion: String

        init(supportRoot: URL, hostId: String, hostName: String, appVersion: String) {
            self.supportRoot = supportRoot
            self.hostId = hostId
            self.hostName = hostName
            self.appVersion = appVersion
        }

        private var projectsFileURL: URL {
            supportRoot.appendingPathComponent("projects.json")
        }

        func updateHostMeta(fqdn: String?, pairedPeerCount: Int) {
            self.fqdn = fqdn
            self.pairedPeerCount = pairedPeerCount
        }

        func register(_ req: HubLocalRegistrationRequest) -> [HubProjectSummary] {
            let existing = records[req.projectId]
            let now = ISO8601DateFormatter().string(from: Date())
            let summary = HubProjectSummary(
                projectId: req.projectId,
                projectName: req.projectName,
                projectSlug: req.projectSlug,
                projectDir: req.projectDir,
                transport: req.transport,
                status: req.status,
                round: req.round,
                activity: .live,
                draftCount: req.draftCount,
                updatedAt: now,
                expiresAt: req.expiresAt,
                localPort: req.port,
                lastError: nil
            )
            records[req.projectId] = LocalProjectRecord(
                summary: summary,
                authToken: req.authToken,
                pid: req.pid,
                lastSeenAt: Date(),
                cachedSnapshot: existing?.cachedSnapshot,
                nodeExecPath: existing?.nodeExecPath,
                cliScriptPath: existing?.cliScriptPath
            )
            persistCatalogToDisk()
            let list = sortedSummaries()
            broadcastSnapshot(list)
            return list
        }

        func heartbeat(_ req: HubLocalHeartbeatRequest) -> (found: Bool, list: [HubProjectSummary]) {
            guard var rec = records[req.projectId] else {
                return (false, sortedSummaries())
            }
            rec.lastSeenAt = Date()
            rec.pid = req.pid
            rec.summary.activity = .live
            rec.summary.updatedAt = ISO8601DateFormatter().string(from: Date())
            if let status = req.status { rec.summary.status = status }
            if let round = req.round { rec.summary.round = round }
            if let draftCount = req.draftCount { rec.summary.draftCount = draftCount }
            records[req.projectId] = rec
            return (true, sortedSummaries())
        }

        func unregister(_ req: HubLocalUnregisterRequest) -> [HubProjectSummary] {
            if var rec = records[req.projectId] {
                rec.summary.activity = .idle
                rec.summary.localPort = nil
                rec.summary.updatedAt = ISO8601DateFormatter().string(from: Date())
                if let finalStatus = req.finalStatus {
                    rec.summary.status = finalStatus
                }
                if let snap = req.lastSessionSnapshot {
                    rec.cachedSnapshot = snap
                    if let finalStatus = req.finalStatus {
                        var patched = snap
                        patched.reviewStatus.status = finalStatus
                        rec.cachedSnapshot = patched
                    }
                }
                rec.authToken = nil
                records[req.projectId] = rec
                persistCatalogToDisk()
            }
            let list = sortedSummaries()
            broadcastSnapshot(list)
            return list
        }

        func loadPersistedCatalogFromDisk() -> [HubProjectSummary] {
            guard let data = try? Data(contentsOf: projectsFileURL),
                  let entries = try? JSONDecoder().decode([PersistedHubProjectEntry].self, from: data) else {
                return sortedSummaries()
            }
            for entry in entries {
                let projectURL = URL(fileURLWithPath: entry.projectDir, isDirectory: true)
                let sessionURL = projectURL.appendingPathComponent(".design-env/session.json")
                guard FileManager.default.fileExists(atPath: sessionURL.path) else { continue }

                var resolvedName = entry.projectName
                var resolvedSlug = entry.projectSlug
                var resolvedRound = entry.round
                var resolvedDrafts = entry.draftCount
                if let sessionData = try? Data(contentsOf: sessionURL),
                   let session = try? JSONDecoder().decode(SessionSpec.self, from: sessionData) {
                    resolvedName = session.project.name
                    resolvedSlug = session.project.slug
                    resolvedRound = session.round
                    if let declaredDrafts = session.drafts {
                        resolvedDrafts = max(entry.draftCount, declaredDrafts.count)
                    }
                }

                var resolvedStatus = entry.status
                let reviewSessionURL = projectURL.appendingPathComponent(".design-env/review-session.json")
                if let rsData = try? Data(contentsOf: reviewSessionURL),
                   let rs = try? JSONDecoder().decode(ReviewStatusSnapshot.self, from: rsData) {
                    resolvedStatus = rs.status
                }

                if var existing = records[entry.projectId] {
                    if let n = entry.nodeExecPath { existing.nodeExecPath = n }
                    if let c = entry.cliScriptPath { existing.cliScriptPath = c }
                    if existing.summary.activity == .idle {
                        existing.summary.projectName = resolvedName
                        existing.summary.projectSlug = resolvedSlug
                        existing.summary.projectDir = entry.projectDir
                        existing.summary.round = resolvedRound
                        existing.summary.status = resolvedStatus
                        existing.summary.draftCount = resolvedDrafts
                        existing.summary.updatedAt = max(existing.summary.updatedAt, entry.updatedAt)
                    }
                    records[entry.projectId] = existing
                } else {
                    let summary = HubProjectSummary(
                        projectId: entry.projectId,
                        projectName: resolvedName,
                        projectSlug: resolvedSlug,
                        projectDir: entry.projectDir,
                        transport: .hub,
                        status: resolvedStatus,
                        round: resolvedRound,
                        activity: .idle,
                        draftCount: resolvedDrafts,
                        updatedAt: entry.updatedAt,
                        expiresAt: nil,
                        localPort: nil,
                        lastError: nil
                    )
                    records[entry.projectId] = LocalProjectRecord(
                        summary: summary,
                        authToken: nil,
                        pid: 0,
                        lastSeenAt: Date(),
                        cachedSnapshot: nil,
                        nodeExecPath: entry.nodeExecPath,
                        cliScriptPath: entry.cliScriptPath
                    )
                }
            }
            let list = sortedSummaries()
            broadcastSnapshot(list)
            return list
        }

        func registerCatalogEntry(_ entry: PersistedHubProjectEntry) -> [HubProjectSummary] {
            if var existing = records[entry.projectId] {
                if let n = entry.nodeExecPath { existing.nodeExecPath = n }
                if let c = entry.cliScriptPath { existing.cliScriptPath = c }
                if existing.summary.activity == .idle {
                    existing.summary.projectName = entry.projectName
                    existing.summary.projectSlug = entry.projectSlug
                    existing.summary.projectDir = entry.projectDir
                    existing.summary.round = entry.round
                    existing.summary.status = entry.status
                    existing.summary.draftCount = entry.draftCount
                    existing.summary.updatedAt = entry.updatedAt
                }
                records[entry.projectId] = existing
            } else {
                let summary = HubProjectSummary(
                    projectId: entry.projectId,
                    projectName: entry.projectName,
                    projectSlug: entry.projectSlug,
                    projectDir: entry.projectDir,
                    transport: .hub,
                    status: entry.status,
                    round: entry.round,
                    activity: .idle,
                    draftCount: entry.draftCount,
                    updatedAt: entry.updatedAt,
                    expiresAt: nil,
                    localPort: nil,
                    lastError: nil
                )
                records[entry.projectId] = LocalProjectRecord(
                    summary: summary,
                    authToken: nil,
                    pid: 0,
                    lastSeenAt: Date(),
                    cachedSnapshot: nil,
                    nodeExecPath: entry.nodeExecPath,
                    cliScriptPath: entry.cliScriptPath
                )
            }
            persistCatalogToDisk()
            let list = sortedSummaries()
            broadcastSnapshot(list)
            return list
        }

        private func persistCatalogToDisk() {
            var existingByID: [String: PersistedHubProjectEntry] = [:]
            if let data = try? Data(contentsOf: projectsFileURL),
               let existing = try? JSONDecoder().decode([PersistedHubProjectEntry].self, from: data) {
                for item in existing {
                    existingByID[item.projectId] = item
                }
            }
            for rec in records.values {
                let prev = existingByID[rec.summary.projectId]
                existingByID[rec.summary.projectId] = PersistedHubProjectEntry(
                    projectId: rec.summary.projectId,
                    projectName: rec.summary.projectName,
                    projectSlug: rec.summary.projectSlug,
                    projectDir: rec.summary.projectDir,
                    round: rec.summary.round,
                    status: rec.summary.status,
                    draftCount: rec.summary.draftCount,
                    updatedAt: rec.summary.updatedAt,
                    nodeExecPath: rec.nodeExecPath ?? prev?.nodeExecPath,
                    cliScriptPath: rec.cliScriptPath ?? prev?.cliScriptPath
                )
            }
            let sorted = existingByID.values.sorted { $0.updatedAt > $1.updatedAt }
            guard let data = try? JSONEncoder().encode(sorted) else { return }
            let tempURL = supportRoot.appendingPathComponent(".projects.\(UUID().uuidString).json")
            if FileManager.default.createFile(
                atPath: tempURL.path,
                contents: data,
                attributes: [.posixPermissions: 0o600]
            ) {
                _ = try? FileManager.default.replaceItemAt(projectsFileURL, withItemAt: tempURL)
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: projectsFileURL.path)
            }
        }

        func sweepStale(now: Date = Date()) -> (changed: Bool, list: [HubProjectSummary]) {
            var changed = false
            for (id, var rec) in records where rec.summary.activity == .live {
                let staleHeartbeat = now.timeIntervalSince(rec.lastSeenAt) > 45
                let deadPID = !Self.isProcessAlive(rec.pid)
                if staleHeartbeat || deadPID {
                    rec.summary.activity = .idle
                    rec.summary.localPort = nil
                    rec.authToken = nil
                    rec.summary.updatedAt = ISO8601DateFormatter().string(from: now)
                    records[id] = rec
                    changed = true
                }
            }
            let list = sortedSummaries()
            if changed {
                broadcastSnapshot(list)
            }
            return (changed, list)
        }

        func sortedSummaries() -> [HubProjectSummary] {
            records.values.map(\.summary).sorted { lhs, rhs in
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

        func snapshotEventData(projects: [HubProjectSummary]? = nil) -> Data {
            let envelope = HubSSESnapshotEnvelope(
                hostId: hostId,
                hostName: hostName,
                projects: projects ?? sortedSummaries()
            )
            let jsonData = (try? JSONEncoder().encode(envelope)) ?? Data("{}".utf8)
            let json = String(decoding: jsonData, as: UTF8.self)
            return Data("event: hub_snapshot\ndata: \(json)\n\n".utf8)
        }

        func subscribe() -> (UUID, AsyncStream<Data>) {
            let id = UUID()
            var capturedCont: AsyncStream<Data>.Continuation?
            let stream = AsyncStream<Data> { continuation in
                capturedCont = continuation
            }
            if let cont = capturedCont {
                sseSubscribers[id] = cont
                cont.yield(snapshotEventData())
            }
            return (id, stream)
        }

        func unsubscribe(_ id: UUID) {
            sseSubscribers.removeValue(forKey: id)?.finish()
        }

        func record(for projectId: String) -> LocalProjectRecord? {
            records[projectId]
        }

        private func broadcastSnapshot(_ list: [HubProjectSummary]) {
            let payload = snapshotEventData(projects: list)
            for cont in sseSubscribers.values {
                cont.yield(payload)
            }
        }

        private static func isProcessAlive(_ pid: Int32) -> Bool {
            guard pid > 1 else { return false }
            if Darwin.kill(pid, 0) == 0 { return true }
            return errno == EPERM
        }
    }

    private actor OnDemandWakeCoordinator {
        private var inflight: [String: Task<Int?, Never>] = [:]
        private var processes: [String: Process] = [:]

        func ensureLivePort(
            projectId: String,
            backend: HubStateBackend,
            supportRoot: URL
        ) async -> Int? {
            if let rec = await backend.record(for: projectId),
               rec.summary.activity == .live,
               let port = rec.summary.localPort {
                return port
            }
            if let task = inflight[projectId] {
                return await task.value
            }

            let task = Task<Int?, Never> {
                await self.launchAndAwait(
                    projectId: projectId,
                    backend: backend,
                    supportRoot: supportRoot
                )
            }
            inflight[projectId] = task
            let port = await task.value
            inflight[projectId] = nil
            return port
        }

        func terminateAll() {
            for (_, proc) in processes where proc.isRunning {
                proc.terminate()
            }
            processes.removeAll()
            for (_, task) in inflight {
                task.cancel()
            }
            inflight.removeAll()
        }

        private func launchAndAwait(
            projectId: String,
            backend: HubStateBackend,
            supportRoot: URL
        ) async -> Int? {
            guard let rec = await backend.record(for: projectId) else {
                return nil
            }
            if rec.summary.activity == .live, let port = rec.summary.localPort {
                return port
            }

            let projectDir = rec.summary.projectDir
            let sessionURL = URL(fileURLWithPath: projectDir, isDirectory: true)
                .appendingPathComponent(".design-env/session.json")
            guard FileManager.default.fileExists(atPath: sessionURL.path) else {
                return nil
            }

            let nodeCandidates = [
                rec.nodeExecPath,
                "/opt/homebrew/bin/node",
                "/usr/local/bin/node",
                "/usr/bin/node"
            ].compactMap { $0 }
            guard let nodeExec = nodeCandidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
                return nil
            }

            let cliCandidates = [
                rec.cliScriptPath,
                "/Volumes/eyedisk/develop/plugins/design-workbench/dist/cli.js"
            ].compactMap { $0 }
            guard let cliScript = cliCandidates.first(where: { FileManager.default.fileExists(atPath: $0) }) else {
                return nil
            }

            if let existing = processes[projectId], existing.isRunning {
                existing.terminate()
            }

            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: nodeExec)
            proc.arguments = [cliScript, "review", "--project", projectDir, "--transport", "local", "--ttl", "120"]
            proc.currentDirectoryURL = URL(fileURLWithPath: projectDir, isDirectory: true)
            proc.standardInput = FileHandle.nullDevice
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
            var env = ProcessInfo.processInfo.environment
            env["DESIGN_WORKBENCH_HUB_DIR"] = supportRoot.path
            proc.environment = env

            do {
                try proc.run()
            } catch {
                return nil
            }
            processes[projectId] = proc

            for _ in 0..<60 {
                try? await Task.sleep(for: .milliseconds(100))
                if Task.isCancelled { return nil }
                if let latest = await backend.record(for: projectId),
                   latest.summary.activity == .live,
                   let port = latest.summary.localPort {
                    return port
                }
                if !proc.isRunning {
                    break
                }
            }
            return nil
        }
    }

    private let supportRoot: URL
    private let hubToken: String
    private let hostId: String
    private let hostName: String
    private let hostname: String
    private var lockFileDescriptor: Int32 = -1
    private var localListener: NWListener?
    private var sweepTask: Task<Void, Never>?
    private var wakeObserver: NSObjectProtocol?
    private let queue = DispatchQueue(label: "dev.oozoofrog.design-workbench.mac-hub")
    private let backend: HubStateBackend
    private let wakeCoordinator = OnDemandWakeCoordinator()
    private var hostService: StudioTailnetHostService?
    private var started = false

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.supportRoot = appSupport.appendingPathComponent("design-workbench", isDirectory: true)
        try? FileManager.default.createDirectory(
            at: supportRoot,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )

        self.hubToken = Self.generateRandomBase64URL(byteCount: 32)
        self.hostId = Self.loadOrCreateStableValue(
            at: supportRoot.appendingPathComponent("host-id.txt"),
            prefix: "h_",
            bytes: 4
        )
        self.hostname = Self.loadOrCreateStableValue(
            at: supportRoot.appendingPathComponent("host-hostname.txt"),
            prefix: "design-studio-mac-",
            bytes: 4
        )
        self.hostName = Host.current().localizedName ?? "Mac"
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0"
        self.backend = HubStateBackend(supportRoot: supportRoot, hostId: hostId, hostName: hostName, appVersion: version)
        self.oauthConfig = OAuthClientKeychainStore.load()
    }

    func start() async {
        guard !started else { return }
        guard acquireHubLock() else {
            lastError = "Another Design Studio Hub instance is already holding hub.lock."
            return
        }
        started = true

        do {
            let port = try await startLocalListener()
            self.localPort = Int(port)
        } catch {
            lastError = "Local Hub listener failed: \(error.localizedDescription)"
        }

        let catalog = await backend.loadPersistedCatalogFromDisk()
        self.projects = catalog
        onProjectsChanged?(catalog)

        let service = StudioTailnetHostService(
            nodeDirectory: supportRoot.appendingPathComponent("swiftail/node", isDirectory: true),
            pairingDirectory: supportRoot.appendingPathComponent("swiftail/pairing", isDirectory: true),
            hostname: hostname,
            pairingPort: StudioHubConstants.pairingPort,
            hubPort: StudioHubConstants.hubTailnetPort,
            onSnapshotChange: { [weak self] snapshot in
                Task { @MainActor in
                    self?.handleNodeSnapshot(snapshot)
                }
            },
            onPeersChange: { [weak self] peers in
                Task { @MainActor in
                    self?.handlePeersChanged(peers)
                }
            },
            onApprovalAdded: { [weak self] request in
                Task { @MainActor in
                    guard let self else { return }
                    if !self.pendingApprovals.contains(where: { $0.id == request.id }) {
                        self.pendingApprovals.append(request)
                    }
                }
            },
            onApprovalRemoved: { [weak self] id in
                Task { @MainActor in
                    self?.pendingApprovals.removeAll { $0.id == id }
                }
            },
            onOfferClosed: { [weak self] in
                Task { @MainActor in
                    self?.openOffer = nil
                }
            },
            onHubConnection: { [weak self] conn, peer in
                guard let self else {
                    await conn.abort()
                    return
                }
                await self.handleTailnetConnection(conn, from: peer)
            }
        )
        self.hostService = service
        await service.start(authKey: nil)

        writeDiscoveryFile()
        startSweepLoop()
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.hostService?.refreshDefaultInterface()
                let swept = await self.backend.sweepStale()
                if swept.changed {
                    self.projects = swept.list
                    self.onProjectsChanged?(swept.list)
                }
            }
        }
    }

    func stop() async {
        guard started else { return }
        started = false
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        sweepTask?.cancel()
        sweepTask = nil
        localListener?.cancel()
        localListener = nil
        await wakeCoordinator.terminateAll()
        await hostService?.stop()
        hostService = nil
        try? FileManager.default.removeItem(at: discoveryFileURL)
        releaseHubLock()
    }

    func openKeylessOffer() async {
        guard let hostService else { return }
        lastError = nil
        do {
            openOffer = try await hostService.openKeylessOffer(baseURL: StudioHubConstants.pairLinkBase, lifetimeSeconds: 600)
        } catch {
            lastError = error.localizedDescription
        }
    }

    func openOAuthOffer() async {
        guard let hostService, let oauthConfig else {
            lastError = "Save Tailscale OAuth credentials first."
            return
        }
        lastError = nil
        do {
            openOffer = try await hostService.openOAuthOffer(
                clientID: oauthConfig.id,
                clientSecret: oauthConfig.secret,
                tags: oauthConfig.tags,
                baseURL: StudioHubConstants.pairLinkBase,
                lifetimeSeconds: 600
            )
        } catch {
            lastError = error.localizedDescription
        }
    }

    func closeOffer() async {
        await hostService?.closeOffer()
        openOffer = nil
    }

    func approvePairing(_ id: UUID, approve: Bool) async {
        await hostService?.respondToApproval(id: id, approve: approve)
        pendingApprovals.removeAll { $0.id == id }
    }

    func removePairedPeer(stableID: String) async {
        do {
            try await hostService?.removePairedPeer(stableID: stableID)
        } catch {
            lastError = error.localizedDescription
        }
    }

    func saveOAuthConfig(id: String, secret: String, tagsRaw: String) {
        let tags = tagsRaw
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let config = StoredTailscaleOAuthConfig(
            id: id.trimmingCharacters(in: .whitespacesAndNewlines),
            secret: secret.trimmingCharacters(in: .whitespacesAndNewlines),
            tags: tags
        )
        if OAuthClientKeychainStore.save(config) {
            oauthConfig = config
            lastError = nil
        } else {
            lastError = "Failed to save OAuth configuration to Keychain."
        }
    }

    func clearOAuthConfig() {
        OAuthClientKeychainStore.remove()
        oauthConfig = nil
    }

    func logOutTailnet() async {
        do {
            try await hostService?.logOutAndReset()
            await hostService?.start(authKey: nil)
        } catch {
            lastError = error.localizedDescription
        }
    }

    func directConnectionTarget(for projectId: String) async -> StudioConnectionTarget? {
        guard let rec = await backend.record(for: projectId),
              rec.summary.activity == .live,
              let port = rec.summary.localPort,
              let url = URL(string: "http://127.0.0.1:\(port)") else {
            return nil
        }
        return StudioConnectionTarget(baseURL: url, token: rec.authToken)
    }

    func wakeAndDirectConnectionTarget(for projectId: String) async -> StudioConnectionTarget? {
        guard await wakeCoordinator.ensureLivePort(
            projectId: projectId,
            backend: backend,
            supportRoot: supportRoot
        ) != nil else {
            return nil
        }
        let updated = await backend.sortedSummaries()
        self.projects = updated
        onProjectsChanged?(updated)
        return await directConnectionTarget(for: projectId)
    }

    func promptAndRegisterProjectFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "프로젝트 등록"
        panel.message = ".design-env/session.json 이 있는 프로젝트 폴더를 선택하세요."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            await registerProjectDirectory(url)
        }
    }

    func registerProjectDirectory(_ dirURL: URL) async {
        let canonicalPath = dirURL.resolvingSymlinksInPath().standardizedFileURL.path
        let projectDirURL = URL(fileURLWithPath: canonicalPath, isDirectory: true)
        let sessionURL = projectDirURL.appendingPathComponent(".design-env/session.json")
        guard FileManager.default.fileExists(atPath: sessionURL.path) else {
            lastError = "선택한 폴더에 .design-env/session.json 이 없습니다."
            return
        }
        do {
            let sessionData = try Data(contentsOf: sessionURL)
            let session = try JSONDecoder().decode(SessionSpec.self, from: sessionData)
            let digest = SHA256.hash(data: Data(canonicalPath.utf8))
            let projectId = "p_" + digest.prefix(6).map { String(format: "%02x", $0) }.joined()
            var reviewStatus: ReviewStatus = .pending
            let reviewSessionURL = projectDirURL.appendingPathComponent(".design-env/review-session.json")
            if let rsData = try? Data(contentsOf: reviewSessionURL),
               let rs = try? JSONDecoder().decode(ReviewStatusSnapshot.self, from: rsData) {
                reviewStatus = rs.status
            }
            let entry = PersistedHubProjectEntry(
                projectId: projectId,
                projectName: session.project.name,
                projectSlug: session.project.slug,
                projectDir: canonicalPath,
                round: session.round,
                status: reviewStatus,
                draftCount: session.drafts?.count ?? 0,
                updatedAt: ISO8601DateFormatter().string(from: Date()),
                nodeExecPath: nil,
                cliScriptPath: nil
            )
            let updated = await backend.registerCatalogEntry(entry)
            self.projects = updated
            onProjectsChanged?(updated)
            lastError = nil
        } catch {
            lastError = "프로젝트 등록 실패: \(error.localizedDescription)"
        }
    }

    func cachedSnapshot(for projectId: String) async -> StudioSessionResponse? {
        await backend.record(for: projectId)?.cachedSnapshot
    }

    // MARK: Internal Hub Coordination

    private func handleNodeSnapshot(_ snapshot: StudioTailnetSnapshot) {
        nodeSnapshot = snapshot
        Task {
            await backend.updateHostMeta(fqdn: snapshot.fqdn, pairedPeerCount: pairedPeers.count)
            writeDiscoveryFile()
        }
    }

    private func handlePeersChanged(_ peers: [StudioPairedPeerInfo]) {
        pairedPeers = peers
        Task {
            await backend.updateHostMeta(fqdn: nodeSnapshot.fqdn, pairedPeerCount: peers.count)
            writeDiscoveryFile()
        }
    }

    private var discoveryFileURL: URL {
        supportRoot.appendingPathComponent("hub.json")
    }

    private func writeDiscoveryFile() {
        guard let localPort else { return }
        let file = HubDiscoveryFile(
            version: 1,
            pid: ProcessInfo.processInfo.processIdentifier,
            port: localPort,
            hubToken: hubToken,
            hostId: hostId,
            hostName: hostName,
            fqdn: nodeSnapshot.fqdn,
            nodeState: nodeSnapshot.state.statusCode,
            pairedPeerCount: pairedPeers.count,
            tailnetLockSignCommand: nodeSnapshot.tailnetLockSignCommand,
            updatedAt: ISO8601DateFormatter().string(from: Date())
        )
        guard let data = try? JSONEncoder().encode(file) else { return }
        let targetURL = discoveryFileURL
        let tempURL = supportRoot.appendingPathComponent(".hub.json.\(UUID().uuidString)")
        if FileManager.default.createFile(
            atPath: tempURL.path,
            contents: data,
            attributes: [.posixPermissions: 0o600]
        ) {
            _ = try? FileManager.default.replaceItemAt(targetURL, withItemAt: tempURL)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: targetURL.path)
        }
    }

    private func acquireHubLock() -> Bool {
        let lockPath = supportRoot.appendingPathComponent("hub.lock").path
        let fd = Darwin.open(lockPath, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return false }
        if dwFlock(fd, LOCK_EX | LOCK_NB) != 0 {
            Darwin.close(fd)
            return false
        }
        lockFileDescriptor = fd
        return true
    }

    private func releaseHubLock() {
        if lockFileDescriptor >= 0 {
            _ = dwFlock(lockFileDescriptor, LOCK_UN)
            Darwin.close(lockFileDescriptor)
            lockFileDescriptor = -1
        }
    }

    private func startSweepLoop() {
        sweepTask?.cancel()
        sweepTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(20))
                guard !Task.isCancelled, let self else { break }
                let result = await self.backend.sweepStale()
                if result.changed {
                    self.projects = result.list
                    self.onProjectsChanged?(result.list)
                }
            }
        }
    }

    // MARK: Local Loopback Listener (for CLI Registration)

    private func startLocalListener() async throws -> UInt16 {
        do {
            return try await bindLoopbackListener(port: NWEndpoint.Port(rawValue: StudioHubConstants.defaultLocalHubPort)!)
        } catch {
            return try await bindLoopbackListener(port: .any)
        }
    }

    private func bindLoopbackListener(port: NWEndpoint.Port) async throws -> UInt16 {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let params = NWParameters(tls: nil, tcp: tcp)
        params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: port)
        params.allowLocalEndpointReuse = true

        let listener = try NWListener(using: params)
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else {
                connection.cancel()
                return
            }
            connection.start(queue: self.queue)
            Task {
                await self.handleLocalNWConnection(connection)
            }
        }

        let boundPort: UInt16 = try await withCheckedThrowingContinuation { cont in
            nonisolated(unsafe) var settled = false
            listener.stateUpdateHandler = { state in
                guard !settled else { return }
                switch state {
                case .ready:
                    settled = true
                    cont.resume(returning: listener.port?.rawValue ?? 0)
                case .failed(let err):
                    settled = true
                    listener.cancel()
                    cont.resume(throwing: err)
                case .cancelled:
                    settled = true
                    cont.resume(throwing: TailnetHTTPError.connectionClosed)
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
        self.localListener = listener
        return boundPort
    }

    private nonisolated func handleLocalNWConnection(_ connection: NWConnection) async {
        let stream = NWByteStreamAdapter(connection: connection, queue: queue)
        do {
            let (head, body) = try await TailnetHTTPCodec.readRequest(from: stream)

            // Reject browser-originated requests cleanly (CSRF + DNS rebinding guard).
            if head.headerValue("Origin") != nil || head.headerValue("Sec-Fetch-Site") != nil {
                let forbidden = TailnetHTTPCodec.makeTextResponse(statusCode: 403, reason: "Forbidden", body: "Cross-origin access denied")
                try await stream.write(Array(forbidden))
                await stream.close()
                return
            }

            let expectedAuth = "Bearer \(hubToken)"
            let suppliedAuth = head.headerValue("Authorization") ?? ""
            guard Self.constantTimeEqual(suppliedAuth, expectedAuth) else {
                let unauth = TailnetHTTPCodec.makeTextResponse(statusCode: 401, reason: "Unauthorized", body: "Invalid hub token")
                try await stream.write(Array(unauth))
                await stream.close()
                return
            }

            let pathOnly = head.target.split(separator: "?", maxSplits: 1).first.map(String.init) ?? head.target
            switch (head.method, pathOnly) {
            case ("GET", "/v1/local/status"):
                let info = await backend.infoPayload()
                let snap = await hostService?.currentSnapshot() ?? StudioTailnetSnapshot(state: .stopped)
                let resp = HubDiscoveryFile(
                    version: 1,
                    pid: ProcessInfo.processInfo.processIdentifier,
                    port: Int(connection.endpoint.portNumber ?? 0),
                    hubToken: "",
                    hostId: info.hostId,
                    hostName: info.hostName,
                    fqdn: snap.fqdn,
                    nodeState: snap.state.statusCode,
                    pairedPeerCount: info.pairedPeerCount,
                    tailnetLockSignCommand: snap.tailnetLockSignCommand,
                    updatedAt: ISO8601DateFormatter().string(from: Date())
                )
                try await stream.write(Array(TailnetHTTPCodec.makeJSONResponse(statusCode: 200, reason: "OK", jsonObject: resp)))

            case ("POST", "/v1/local/sessions"):
                let req = try JSONDecoder().decode(HubLocalRegistrationRequest.self, from: body)
                let list = await backend.register(req)
                await MainActor.run {
                    self.projects = list
                    self.onProjectsChanged?(list)
                }
                struct RegReply: Encodable { let ok = true; let projectId: String }
                try await stream.write(Array(TailnetHTTPCodec.makeJSONResponse(statusCode: 200, reason: "OK", jsonObject: RegReply(projectId: req.projectId))))

            case ("POST", "/v1/local/sessions/heartbeat"):
                let req = try JSONDecoder().decode(HubLocalHeartbeatRequest.self, from: body)
                let result = await backend.heartbeat(req)
                if !result.found {
                    try await stream.write(Array(TailnetHTTPCodec.makeTextResponse(statusCode: 404, reason: "Not Found", body: "Unknown project")))
                } else {
                    await MainActor.run {
                        self.projects = result.list
                        self.onProjectsChanged?(result.list)
                    }
                    struct HBReply: Encodable { let ok = true }
                    try await stream.write(Array(TailnetHTTPCodec.makeJSONResponse(statusCode: 200, reason: "OK", jsonObject: HBReply())))
                }

            case ("POST", "/v1/local/sessions/unregister"):
                let req = try JSONDecoder().decode(HubLocalUnregisterRequest.self, from: body)
                let list = await backend.unregister(req)
                await MainActor.run {
                    self.projects = list
                    self.onProjectsChanged?(list)
                }
                struct UnregReply: Encodable { let ok = true }
                try await stream.write(Array(TailnetHTTPCodec.makeJSONResponse(statusCode: 200, reason: "OK", jsonObject: UnregReply())))

            case ("POST", "/v1/local/projects/reload"):
                let list = await backend.loadPersistedCatalogFromDisk()
                await MainActor.run {
                    self.projects = list
                    self.onProjectsChanged?(list)
                }
                struct ReloadReply: Encodable { let ok = true; let count: Int }
                try await stream.write(Array(TailnetHTTPCodec.makeJSONResponse(statusCode: 200, reason: "OK", jsonObject: ReloadReply(count: list.count))))

            case ("POST", "/v1/local/projects/wake"):
                struct WakeRequest: Decodable { let projectId: String }
                let req = try JSONDecoder().decode(WakeRequest.self, from: body)
                let port = await wakeCoordinator.ensureLivePort(
                    projectId: req.projectId,
                    backend: backend,
                    supportRoot: supportRoot
                )
                let list = await backend.sortedSummaries()
                await MainActor.run {
                    self.projects = list
                    self.onProjectsChanged?(list)
                }
                if let port {
                    struct WakeReply: Encodable { let ok = true; let projectId: String; let port: Int }
                    try await stream.write(Array(TailnetHTTPCodec.makeJSONResponse(
                        statusCode: 200,
                        reason: "OK",
                        jsonObject: WakeReply(projectId: req.projectId, port: port)
                    )))
                } else {
                    struct WakeErrorReply: Encodable { let ok = false; let projectId: String }
                    try await stream.write(Array(TailnetHTTPCodec.makeJSONResponse(
                        statusCode: 503,
                        reason: "Service Unavailable",
                        jsonObject: WakeErrorReply(projectId: req.projectId)
                    )))
                }

            default:
                try await stream.write(Array(TailnetHTTPCodec.makeTextResponse(statusCode: 404, reason: "Not Found", body: "Unknown route")))
            }
            await stream.close()
        } catch {
            await stream.abort()
        }
    }

    // MARK: Tailnet Hub Connection Handler (Port 4748)

    private nonisolated func handleTailnetConnection(_ conn: any ByteStreamConnection, from peer: StudioPairedPeerInfo) async {
        do {
            let (head, body) = try await TailnetHTTPCodec.readRequest(from: conn)
            let pathOnly = head.target.split(separator: "?", maxSplits: 1).first.map(String.init) ?? head.target

            if head.method == "GET" && pathOnly == "/v1/hub/info" {
                let info = await backend.infoPayload()
                try await conn.write(Array(TailnetHTTPCodec.makeJSONResponse(statusCode: 200, reason: "OK", jsonObject: info)))
                await conn.close()
                return
            }

            if head.method == "GET" && pathOnly == "/v1/hub/events" {
                let header = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream; charset=utf-8\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\nConnection: close\r\n\r\n"
                try await conn.write(Array(header.utf8))
                let (subId, stream) = await backend.subscribe()
                let keepaliveTask = Task {
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(15))
                        if Task.isCancelled { break }
                        try await conn.write(Array(": keepalive\n\n".utf8))
                    }
                }
                for await chunk in stream {
                    try await conn.write(Array(chunk))
                }
                keepaliveTask.cancel()
                await backend.unsubscribe(subId)
                await conn.close()
                return
            }

            // Route project API / draft requests via X-DW-Project-Id (or /s/<projectId>/... fallback).
            var projectId = head.headerValue(StudioHubConstants.projectHeader)
            var forwardedTarget = head.target
            if projectId == nil, pathOnly.hasPrefix("/s/") {
                let rest = pathOnly.dropFirst(3)
                if let slash = rest.firstIndex(of: "/") {
                    projectId = String(rest[..<slash])
                    let suffixPath = String(rest[slash...])
                    let query = head.target.split(separator: "?", maxSplits: 1).dropFirst().first.map { "?\($0)" } ?? ""
                    forwardedTarget = suffixPath + query
                }
            }

            guard let projectId, !projectId.isEmpty else {
                let bad = TailnetHTTPCodec.makeTextResponse(statusCode: 400, reason: "Bad Request", body: "Missing X-DW-Project-Id")
                try await conn.write(Array(bad))
                await conn.close()
                return
            }

            guard let initialRecord = await backend.record(for: projectId) else {
                let notFound = TailnetHTTPCodec.makeTextResponse(statusCode: 404, reason: "Not Found", body: "Unknown project")
                try await conn.write(Array(notFound))
                await conn.close()
                return
            }

            var rec = initialRecord
            if rec.summary.activity == .idle {
                if let _ = await wakeCoordinator.ensureLivePort(
                    projectId: projectId,
                    backend: backend,
                    supportRoot: supportRoot
                ), let awakened = await backend.record(for: projectId) {
                    rec = awakened
                    let latestList = await backend.sortedSummaries()
                    await MainActor.run {
                        self.projects = latestList
                        self.onProjectsChanged?(latestList)
                    }
                }
            }

            if rec.summary.activity == .idle {
                if head.method == "GET",
                   (forwardedTarget == "/api/session" || forwardedTarget.hasPrefix("/api/session?")),
                   let cached = rec.cachedSnapshot {
                    try await conn.write(Array(TailnetHTTPCodec.makeJSONResponse(statusCode: 200, reason: "OK", jsonObject: cached)))
                    await conn.close()
                    return
                }
                let conflict = TailnetHTTPCodec.makeTextResponse(statusCode: 409, reason: "Conflict", body: "Project session is currently idle")
                try await conn.write(Array(conflict))
                await conn.close()
                return
            }

            guard let localPort = rec.summary.localPort, let port = NWEndpoint.Port(rawValue: UInt16(localPort)) else {
                let gone = TailnetHTTPCodec.makeTextResponse(statusCode: 503, reason: "Service Unavailable", body: "Local project port unavailable")
                try await conn.write(Array(gone))
                await conn.close()
                return
            }

            // Proxy HTTP request + body directly to local design-workbench server on 127.0.0.1:<localPort>.
            let upstream = try await connectLocalhost(port: port)
            let upstreamPayload = Self.buildUpstreamRequestBytes(
                method: head.method,
                target: forwardedTarget,
                headers: head.headers,
                body: body,
                localPort: localPort,
                projectToken: rec.authToken
            )
            try await upstream.write(Array(upstreamPayload))
            try await relayBidirectional(tailnet: conn, local: upstream)
        } catch {
            await conn.abort()
        }
    }

    private nonisolated func connectLocalhost(port: NWEndpoint.Port) async throws -> NWByteStreamAdapter {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let conn = NWConnection(host: .ipv4(.loopback), port: port, using: NWParameters(tls: nil, tcp: tcp))
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            nonisolated(unsafe) var settled = false
            conn.stateUpdateHandler = { state in
                guard !settled else { return }
                switch state {
                case .ready:
                    settled = true
                    cont.resume()
                case .failed(let err):
                    settled = true
                    conn.cancel()
                    cont.resume(throwing: err)
                case .cancelled:
                    settled = true
                    cont.resume(throwing: TailnetHTTPError.connectionClosed)
                default:
                    break
                }
            }
            conn.start(queue: queue)
        }
        return NWByteStreamAdapter(connection: conn, queue: queue)
    }

    private nonisolated func relayBidirectional(tailnet: any ByteStreamConnection, local: NWByteStreamAdapter) async throws {
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                while !Task.isCancelled {
                    guard let chunk = try? await tailnet.read(upTo: 65_536), !chunk.isEmpty else {
                        try? await local.finishWriting()
                        break
                    }
                    do {
                        try await local.write(chunk)
                    } catch {
                        break
                    }
                }
            }
            group.addTask {
                while !Task.isCancelled {
                    guard let chunk = try? await local.read(upTo: 65_536), !chunk.isEmpty else {
                        try? await tailnet.finishWriting()
                        break
                    }
                    do {
                        try await tailnet.write(chunk)
                    } catch {
                        break
                    }
                }
            }
            await group.waitForAll()
        }
        await local.close()
        await tailnet.close()
    }

    private nonisolated static func buildUpstreamRequestBytes(
        method: String,
        target: String,
        headers: [(String, String)],
        body: Data,
        localPort: Int,
        projectToken: String?
    ) -> Data {
        var lines = ["\(method) \(target) HTTP/1.1", "Host: 127.0.0.1:\(localPort)"]
        let stripped: Set<String> = [
            "host", "connection", "content-length",
            StudioHubConstants.projectHeader.lowercased(),
            "x-forwarded-proto", "x-forwarded-for", "x-forwarded-host",
            "authorization", "x-review-token",
        ]
        for (name, val) in headers {
            if stripped.contains(name.lowercased()) { continue }
            lines.append("\(name): \(val)")
        }
        if let projectToken, !projectToken.isEmpty {
            lines.append("Authorization: Bearer \(projectToken)")
            lines.append("X-Review-Token: \(projectToken)")
        }
        if !body.isEmpty || method == "POST" || method == "PUT" || method == "PATCH" {
            lines.append("Content-Length: \(body.count)")
        }
        lines.append("Connection: close")
        var data = Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
        if !body.isEmpty {
            data.append(body)
        }
        return data
    }

    private nonisolated static func constantTimeEqual(_ a: String, _ b: String) -> Bool {
        let lhs = Array(a.utf8)
        let rhs = Array(b.utf8)
        guard lhs.count == rhs.count else { return false }
        var diff: UInt8 = 0
        for (x, y) in zip(lhs, rhs) {
            diff |= x ^ y
        }
        return diff == 0
    }

    private nonisolated static func generateRandomBase64URL(byteCount: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        _ = SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes)
        return Data(bytes)
            .base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private nonisolated static func loadOrCreateStableValue(at url: URL, prefix: String, bytes: Int) -> String {
        if let raw = try? String(contentsOf: url, encoding: .utf8) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        var buf = [UInt8](repeating: 0, count: bytes)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes, &buf)
        let hex = buf.map { String(format: "%02x", $0) }.joined()
        let value = "\(prefix)\(hex)"
        _ = FileManager.default.createFile(
            atPath: url.path,
            contents: Data(value.utf8),
            attributes: [.posixPermissions: 0o600]
        )
        return value
    }
}

private final class NWByteStreamAdapter: ByteStreamConnection, @unchecked Sendable {
    private let connection: NWConnection
    private let queue: DispatchQueue

    init(connection: NWConnection, queue: DispatchQueue) {
        self.connection = connection
        self.queue = queue
    }

    func read(upTo maximumLength: Int) async throws -> [UInt8]? {
        try await withCheckedThrowingContinuation { cont in
            connection.receive(minimumIncompleteLength: 1, maximumLength: maximumLength) { data, _, isComplete, error in
                if let error {
                    cont.resume(throwing: error)
                    return
                }
                if let data, !data.isEmpty {
                    cont.resume(returning: Array(data))
                    return
                }
                if isComplete {
                    cont.resume(returning: nil)
                    return
                }
                cont.resume(returning: [])
            }
        }
    }

    func write(_ bytes: [UInt8]) async throws {
        guard !bytes.isEmpty else { return }
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            connection.send(content: Data(bytes), completion: .contentProcessed { err in
                if let err {
                    cont.resume(throwing: err)
                } else {
                    cont.resume()
                }
            })
        }
    }

    func finishWriting() async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { err in
                if let err {
                    cont.resume(throwing: err)
                } else {
                    cont.resume()
                }
            })
        }
    }

    func close() async {
        connection.cancel()
    }

    func abort() async {
        connection.forceCancel()
    }
}

private extension NWEndpoint {
    var portNumber: UInt16? {
        switch self {
        case .hostPort(_, let port): return port.rawValue
        default: return nil
        }
    }
}
#endif
