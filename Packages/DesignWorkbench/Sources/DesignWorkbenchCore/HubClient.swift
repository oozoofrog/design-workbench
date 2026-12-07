#if os(macOS)
import CryptoKit
import Foundation

public struct MacHubConnection: Sendable, Equatable {
    public var stateDir: String
    public var discovery: HubDiscoveryFile
    public var status: HubDiscoveryFile
}

public struct HubHeartbeatState: Sendable, Equatable {
    public var status: ReviewStatus
    public var round: Int
    public var draftCount: Int

    public init(status: ReviewStatus, round: Int, draftCount: Int) {
        self.status = status
        self.round = round
        self.draftCount = draftCount
    }
}

public struct HubMeta: Codable, Sendable, Equatable {
    public var projectId: String
    public var hostName: String
    public var pairedPeerCount: Int
    public var nodeState: String
}

public struct WakeMacHubProjectResult: Sendable, Equatable {
    public var port: Int
    public var pid: Int32?
    public var alreadyLive: Bool
}

/// Live registration with the Mac Studio Hub (15s heartbeat + unregister on teardown).
public actor HubRegistrationHandle {
    public nonisolated let projectId: String
    public nonisolated let hostName: String
    public nonisolated let pairedPeerCount: Int
    public nonisolated let nodeState: String
    let connection: MacHubConnection
    let registration: HubLocalRegistrationRequest
    private var heartbeatTask: Task<Void, Never>?
    private var closed = false

    init(connection: MacHubConnection, registration: HubLocalRegistrationRequest) {
        self.connection = connection
        self.registration = registration
        projectId = registration.projectId
        hostName = connection.status.hostName
        pairedPeerCount = connection.status.pairedPeerCount
        nodeState = connection.status.nodeState
    }

    public var meta: HubMeta {
        HubMeta(projectId: projectId, hostName: hostName, pairedPeerCount: pairedPeerCount, nodeState: nodeState)
    }

    func startHeartbeat(
        interval: Duration, state: @escaping @Sendable () async -> HubHeartbeatState?
    ) {
        let conn = connection
        let base = registration
        heartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                if Task.isCancelled { return }
                guard let self, await !self.isClosed else { return }
                let latest = await state() ?? HubHeartbeatState(status: base.status, round: base.round, draftCount: base.draftCount)
                let hb = HubLocalHeartbeatRequest(
                    projectId: base.projectId, pid: base.pid, status: latest.status, round: latest.round,
                    draftCount: latest.draftCount)
                let reply = await HubClient.localHubRequest(
                    conn, method: "POST", path: "/v1/local/sessions/heartbeat", json: hb)
                if reply?.statusCode == 404, await !self.isClosed {
                    var again = base
                    again.status = latest.status
                    again.round = latest.round
                    again.draftCount = latest.draftCount
                    _ = await HubClient.localHubRequest(conn, method: "POST", path: "/v1/local/sessions", json: again)
                }
            }
        }
    }

    var isClosed: Bool { closed }

    /// Unregisters once; later calls are no-ops.
    public func unregister(finalStatus: ReviewStatus, lastSessionSnapshot: StudioSessionResponse?) async {
        guard !closed else { return }
        closed = true
        heartbeatTask?.cancel()
        heartbeatTask = nil
        let body = HubLocalUnregisterRequest(
            projectId: projectId, finalStatus: finalStatus, lastSessionSnapshot: lastSessionSnapshot)
        _ = await HubClient.localHubRequest(connection, method: "POST", path: "/v1/local/sessions/unregister", json: body)
    }
}

/// Mac Studio Hub local client (`src/studio/hub-client.ts`).
public enum HubClient {
    public static let studioAppPath = "/Applications/Design Studio.app"
    public static let studioBundleId = "dev.oozoofrog.DesignWorkbenchStudio"

    // MARK: Identity

    public static func computeHubProjectId(_ projectDir: String) -> String {
        let resolved = DWPath.resolve(projectDir)
        let canonical = DWPath.realpath(resolved) ?? resolved
        let digest = SHA256.hash(data: Data(canonical.utf8)).map { String(format: "%02x", $0) }.joined()
        return "p_" + digest.prefix(12)
    }

    public static func sessionDeepLink(projectId: String) -> String {
        "design-workbench://session?project=\(DraftMounting.encodeURIComponent(projectId))"
    }

    public static func defaultHubStateDir() -> String {
        if let override = ProcessInfo.processInfo.environment["DESIGN_WORKBENCH_HUB_DIR"].map(jsTrim), !override.isEmpty {
            return DWPath.resolve(override)
        }
        return DWPath.join(DWPath.homeDirectory(), "Library", "Application Support", "design-workbench")
    }

    /// Absolute realpath of the running `design-workbench` executable (for catalog + wake spawns).
    public static func resolveSelfCliPath() -> String? {
        let arg0 = CommandLine.arguments.first ?? ""
        let located = ProcessRunner.resolveExecutable(arg0) ?? Bundle.main.executablePath
        guard let located else { return nil }
        let absolute = DWPath.resolve(located)
        return DWPath.realpath(absolute) ?? absolute
    }

    static func defaultCliBin() -> String? {
        guard let path = resolveSelfCliPath(), DWPath.basename(path).hasPrefix("design-workbench") else { return nil }
        return path
    }

    static func isProcessAlive(_ pid: Int32) -> Bool {
        guard pid > 0 else { return true }
        if kill(pid, 0) == 0 { return true }
        return errno == EPERM
    }

    // MARK: Discovery

    public static func parseDiscoveryFile(_ raw: String) -> HubDiscoveryFile? {
        guard let obj = try? DWJSON.parse(raw), let rec = RawJSON.record(obj),
              let portNumber = RawJSON.number(rec["port"]), portNumber == portNumber.rounded(),
              portNumber > 0, portNumber <= 65535,
              let token = RawJSON.string(rec["hubToken"]), !jsTrim(token).isEmpty
        else { return nil }
        return HubDiscoveryFile(
            version: RawJSON.number(rec["version"]).map { Int($0) } ?? 1,
            pid: RawJSON.number(rec["pid"]).map { Int32($0) } ?? 0,
            port: Int(portNumber),
            hubToken: token,
            hostId: RawJSON.string(rec["hostId"]) ?? "",
            hostName: RawJSON.string(rec["hostName"]) ?? "Mac",
            fqdn: RawJSON.string(rec["fqdn"]),
            nodeState: RawJSON.string(rec["nodeState"]) ?? "stopped",
            pairedPeerCount: RawJSON.number(rec["pairedPeerCount"]).map { Int($0) } ?? 0,
            tailnetLockSignCommand: RawJSON.string(rec["tailnetLockSignCommand"]),
            updatedAt: RawJSON.string(rec["updatedAt"]) ?? "")
    }

    static func localHubRequest(
        port: Int, hubToken: String, method: String, path: String, body: Data?, timeout: TimeInterval = 1.5
    ) async -> HTTPResponse? {
        var headers = [("Authorization", "Bearer \(hubToken)")]
        if body != nil { headers.append(("Content-Type", "application/json")) }
        return try? await LoopbackHTTPClient.send(
            port: port, method: method, path: path, headers: headers, body: body, timeout: timeout)
    }

    static func localHubRequest<T: Encodable>(
        _ conn: MacHubConnection, method: String, path: String, json: T, timeout: TimeInterval = 1.5
    ) async -> HTTPResponse? {
        guard let body = try? DWJSON.compactEncoder().encode(json) else { return nil }
        return await localHubRequest(
            port: conn.discovery.port, hubToken: conn.discovery.hubToken, method: method, path: path, body: body,
            timeout: timeout)
    }

    public static func probeMacHub(stateDir: String? = nil, timeout: TimeInterval = 1.5) async -> MacHubConnection? {
        let dir = stateDir ?? defaultHubStateDir()
        let discoveryPath = DWPath.join(dir, "hub.json")
        guard DWPath.exists(discoveryPath), let raw = try? DWFile.readText(discoveryPath),
              let discovery = parseDiscoveryFile(raw)
        else { return nil }
        if discovery.pid > 0 && !isProcessAlive(discovery.pid) { return nil }

        guard let reply = await localHubRequest(
            port: discovery.port, hubToken: discovery.hubToken, method: "GET", path: "/v1/local/status", body: nil,
            timeout: timeout),
              reply.statusCode == 200,
              let obj = try? DWJSON.parse(reply.body), let s = RawJSON.record(obj)
        else { return nil }

        let statusPid = RawJSON.number(s["pid"]).map { Int32($0) }
        let status = HubDiscoveryFile(
            version: RawJSON.number(s["version"]).map { Int($0) } ?? discovery.version,
            pid: (statusPid ?? 0) > 0 ? statusPid! : discovery.pid,
            port: discovery.port,
            hubToken: "",
            hostId: RawJSON.string(s["hostId"]) ?? discovery.hostId,
            hostName: RawJSON.string(s["hostName"]) ?? discovery.hostName,
            fqdn: RawJSON.isDefined(s, "fqdn") ? RawJSON.string(s["fqdn"]) : discovery.fqdn,
            nodeState: RawJSON.string(s["nodeState"]) ?? discovery.nodeState,
            pairedPeerCount: RawJSON.number(s["pairedPeerCount"]).map { Int($0) } ?? discovery.pairedPeerCount,
            tailnetLockSignCommand: RawJSON.isDefined(s, "tailnetLockSignCommand")
                ? RawJSON.string(s["tailnetLockSignCommand"]) : discovery.tailnetLockSignCommand,
            updatedAt: RawJSON.string(s["updatedAt"]) ?? discovery.updatedAt)
        return MacHubConnection(stateDir: dir, discovery: discovery, status: status)
    }

    static func launchStudioAppInBackground() -> Bool {
        let args = DWPath.exists(studioAppPath)
            ? ["-g", "-j", "-a", studioAppPath]
            : ["-g", "-j", "-b", studioBundleId]
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = args
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            return true
        } catch {
            return false
        }
    }

    /// Probes the Hub and, unless disabled (`noAutoHub` / `DESIGN_WORKBENCH_NO_AUTO_HUB=1`),
    /// launches `/Applications/Design Studio.app` in the background and waits for it.
    public static func ensureMacHubRunning(
        stateDir: String? = nil, autoLaunch: Bool = true, launchTimeout: TimeInterval = 3.5
    ) async -> MacHubConnection? {
        if let existing = await probeMacHub(stateDir: stateDir) { return existing }
        let allowAutoLaunch = autoLaunch && ProcessInfo.processInfo.environment["DESIGN_WORKBENCH_NO_AUTO_HUB"] != "1"
        guard allowAutoLaunch, launchStudioAppInBackground() else { return nil }
        let deadline = Date().addingTimeInterval(max(0.4, launchTimeout))
        while Date() < deadline {
            try? await Task.sleep(for: .milliseconds(200))
            if let ready = await probeMacHub(stateDir: stateDir, timeout: 0.8) { return ready }
        }
        return nil
    }

    // MARK: Sessions

    public static func registerWithMacHub(
        _ conn: MacHubConnection, _ registration: HubLocalRegistrationRequest,
        heartbeatInterval: Duration = .seconds(15),
        heartbeatState: @escaping @Sendable () async -> HubHeartbeatState? = { nil }
    ) async -> HubRegistrationHandle? {
        guard let reply = await localHubRequest(conn, method: "POST", path: "/v1/local/sessions", json: registration),
              reply.statusCode == 200
        else { return nil }
        let handle = HubRegistrationHandle(connection: conn, registration: registration)
        await handle.startHeartbeat(interval: heartbeatInterval, state: heartbeatState)
        return handle
    }

    public static func reloadMacHubProjects(_ conn: MacHubConnection) async -> Bool {
        let reply = await localHubRequest(conn, method: "POST", path: "/v1/local/projects/reload", json: [String: String]())
        return reply?.statusCode == 200
    }

    public static func listMacHubProjects(_ conn: MacHubConnection, timeout: TimeInterval = 1.5) async -> [HubLocalProjectSummary]? {
        guard let reply = await localHubRequest(
            port: conn.discovery.port, hubToken: conn.discovery.hubToken, method: "GET", path: "/v1/local/projects",
            body: nil, timeout: timeout),
              reply.statusCode == 200,
              let parsed = try? DWJSON.decode(JSONValue.self, from: reply.body),
              let projects = parsed["projects"]?.arrayValue
        else { return nil }
        return projects.compactMap { item in
            guard let data = try? DWJSON.compactEncoder().encode(item) else { return nil }
            return try? DWJSON.decode(HubLocalProjectSummary.self, from: data)
        }
    }

    /// Ensures a project server is live: idempotent check → detached CLI spawn → Hub `wake` fallback.
    public static func wakeMacHubProject(
        _ conn: MacHubConnection, projectId: String, projectDir: String?, cliBinPath: String? = nil,
        draftPaths: [String] = [], ttlMinutes: Double = 1440, timeout: TimeInterval = 10
    ) async -> WakeMacHubProjectResult? {
        func livePort(_ projects: [HubLocalProjectSummary]?) -> Int? {
            projects?.first { $0.projectId == projectId }?.livePort
        }

        if let port = livePort(await listMacHubProjects(conn)) {
            return WakeMacHubProjectResult(port: port, pid: nil, alreadyLive: true)
        }

        let cliBin = cliBinPath ?? defaultCliBin()
        if let projectDir, let cliBin, DWPath.isExecutableFile(cliBin) {
            var args = ["review", "--project", DWPath.resolve(projectDir), "--ttl", cleanNumber(ttlMinutes)]
            for draft in draftPaths { args += ["--draft", draft] }
            var env = ProcessInfo.processInfo.environment
            env["DESIGN_WORKBENCH_HUB_DIR"] = conn.stateDir

            let child = Process()
            child.executableURL = URL(fileURLWithPath: cliBin)
            child.arguments = args
            child.environment = env
            child.currentDirectoryURL = URL(fileURLWithPath: conn.stateDir)
            // All three stdio streams MUST be /dev/null so `$(design-workbench hub ...)` shell
            // captures and pipe readers see EOF as soon as this CLI exits.
            child.standardInput = FileHandle.nullDevice
            child.standardOutput = FileHandle.nullDevice
            child.standardError = FileHandle.nullDevice

            var spawnedPid: Int32?
            do {
                try child.run()
                spawnedPid = child.processIdentifier
            } catch {
                spawnedPid = nil
            }

            if let spawnedPid {
                let deadline = Date().addingTimeInterval(timeout)
                while Date() < deadline {
                    if let port = livePort(await listMacHubProjects(conn)) {
                        return WakeMacHubProjectResult(port: port, pid: spawnedPid, alreadyLive: false)
                    }
                    try? await Task.sleep(for: .milliseconds(100))
                }
                kill(spawnedPid, SIGTERM)
            }
        }

        guard let reply = await localHubRequest(
            conn, method: "POST", path: "/v1/local/projects/wake", json: ["projectId": projectId], timeout: timeout),
              reply.statusCode == 200,
              let parsed = try? DWJSON.decode(JSONValue.self, from: reply.body),
              parsed["ok"] == .bool(true),
              let port = parsed["port"]?.numberValue, port == port.rounded(), port > 0
        else { return nil }
        return WakeMacHubProjectResult(port: Int(port), pid: nil, alreadyLive: false)
    }

    // MARK: Persisted catalog (projects.json)

    static func catalogPath(_ stateDir: String) -> String {
        DWPath.join(stateDir, "projects.json")
    }

    static func readCatalogRaw(_ stateDir: String) -> [JSONValue] {
        let path = catalogPath(stateDir)
        guard DWPath.exists(path), let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let parsed = try? DWJSON.decode(JSONValue.self, from: data), let arr = parsed.arrayValue
        else { return [] }
        return arr.filter { $0["projectId"]?.stringValue != nil && $0["projectDir"]?.stringValue != nil }
    }

    public static func readPersistedHubProjects(stateDir: String? = nil) -> [PersistedHubProjectEntry] {
        readCatalogRaw(stateDir ?? defaultHubStateDir()).compactMap { item in
            guard let data = try? DWJSON.compactEncoder().encode(item) else { return nil }
            return try? DWJSON.decode(PersistedHubProjectEntry.self, from: data)
        }
    }

    static func readReviewSessionStatus(_ projectDir: String) -> ReviewStatus? {
        let path = DWPath.join(projectDir, ".design-env", "review-session.json")
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let parsed = try? DWJSON.decode(JSONValue.self, from: data),
              let raw = parsed["status"]?.stringValue
        else { return nil }
        return ReviewStatus(rawValue: raw)
    }

    /// Validates the project session and atomically upserts it into `projects.json` (mode `0600`).
    @discardableResult
    public static func upsertPersistedHubProject(
        projectDir: String, stateDir: String? = nil, status: ReviewStatus? = nil, draftPaths: [String]? = nil,
        cliBinPath: String? = nil, strict: Bool = false
    ) throws -> PersistedHubProjectEntry? {
        let resolved = DWPath.resolve(projectDir)
        let canonicalDir = DWPath.realpath(resolved) ?? resolved
        let sessionPath = DWPath.join(canonicalDir, ".design-env", "session.json")
        guard DWPath.exists(sessionPath) else {
            if strict {
                throw DesignWorkbenchError(
                    "Missing \(sessionPath). Run `design-workbench init --project \(canonicalDir)` first.")
            }
            return nil
        }
        let session: SessionSpec
        switch try SchemaValidator.load(sessionPath, validator: SchemaValidator.validateSessionSpec) {
        case .success(let s): session = s
        case .failure(let f):
            if strict { throw DesignWorkbenchError("Invalid session.json:\n\(f.description)") }
            return nil
        }

        var draftCount = session.drafts?.count ?? 0
        if let mounted = try? DraftMounting.resolveMountedDrafts(
            projectDir: canonicalDir, sessionDrafts: session.drafts, cliDraftArgs: draftPaths) {
            draftCount = mounted.count
        }

        let entry = PersistedHubProjectEntry(
            projectId: computeHubProjectId(canonicalDir),
            projectName: session.project.name,
            projectSlug: session.project.slug,
            projectDir: canonicalDir,
            round: session.round,
            status: status ?? readReviewSessionStatus(canonicalDir) ?? .pending,
            draftCount: draftCount,
            updatedAt: isoTimestamp(),
            cliBinPath: cliBinPath ?? defaultCliBin())

        let dir = stateDir ?? defaultHubStateDir()
        try FileManager.default.createDirectory(
            atPath: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let existing = readCatalogRaw(dir).filter { $0["projectId"]?.stringValue != entry.projectId }
        let merged = ([try JSONValue(encoding: entry)] + existing).enumerated().sorted { a, b in
            let au = a.element["updatedAt"]?.stringValue ?? ""
            let bu = b.element["updatedAt"]?.stringValue ?? ""
            return au != bu ? au > bu : a.offset < b.offset
        }.map(\.element)

        let target = catalogPath(dir)
        let temp = DWPath.join(dir, ".projects.\(getpid()).\(Int(Date().timeIntervalSince1970 * 1000)).json")
        guard FileManager.default.createFile(
            atPath: temp, contents: Data(try DWJSON.prettyString(JSONValue.array(merged)).utf8),
            attributes: [.posixPermissions: 0o600])
        else { throw DesignWorkbenchError("Failed to write \(temp)") }
        guard rename(temp, target) == 0 else {
            try? FileManager.default.removeItem(atPath: temp)
            throw DesignWorkbenchError("Failed to replace \(target)")
        }
        chmod(target, 0o600)
        return entry
    }
}
#endif
