#if os(macOS)
import Foundation

public struct ReviewSessionOptions: Sendable {
    public var projectDir: String
    public var drafts: [String]
    public var port: UInt16
    public var ttlMinutes: Double
    public var token: String?
    public var noHub: Bool
    public var hubStateDir: String?
    public var autoLaunchHub: Bool
    public var remotedebug: Bool
    public var rdProject: String?
    public var rdBin: String?
    public var heartbeatInterval: Duration
    /// `--transport hub`: fail fast when the Mac Studio Hub is not running.
    public var requireHub: Bool
    public var onWarning: (@Sendable (String) -> Void)?

    public init(
        projectDir: String, drafts: [String] = [], port: UInt16 = 0, ttlMinutes: Double = 120,
        token: String? = nil, noHub: Bool = false, hubStateDir: String? = nil, autoLaunchHub: Bool = true,
        remotedebug: Bool = false, rdProject: String? = nil, rdBin: String? = nil,
        heartbeatInterval: Duration = .seconds(15), requireHub: Bool = false, onWarning: (@Sendable (String) -> Void)? = nil
    ) {
        self.projectDir = projectDir
        self.drafts = drafts
        self.port = port
        self.ttlMinutes = ttlMinutes
        self.token = token
        self.noHub = noHub
        self.hubStateDir = hubStateDir
        self.autoLaunchHub = autoLaunchHub
        self.remotedebug = remotedebug
        self.rdProject = rdProject
        self.rdBin = rdBin
        self.heartbeatInterval = heartbeatInterval
        self.requireHub = requireHub
        self.onWarning = onWarning
    }
}

/// Native review service (`src/studio/review-service.ts` minus tunnels / browser UI).
///
/// Starts the loopback `ProjectSessionServer`, persists the project into the Hub catalog,
/// registers with the Mac Studio Hub (the sole remote transport, via 1-time Swiftail pairing),
/// optionally submits a RemoteDebug review card, and unregisters with a final snapshot on close.
public actor ReviewSessionRunner {
    public nonisolated let server: ProjectSessionServer
    public nonisolated let absProject: String
    public nonisolated let projectId: String
    public nonisolated let port: Int
    public nonisolated let transport: ReviewTransport
    public nonisolated let expiresAt: String
    public nonisolated let appUrl: String
    public nonisolated let drafts: [MountedDraft]
    public nonisolated let hubDisabled: Bool
    let options: ReviewSessionOptions
    public private(set) var hubRegistration: HubRegistrationHandle?
    public private(set) var hubMeta: HubMeta?
    public private(set) var remotedebug: RemoteDebugReviewSubmission?
    private var closed = false
    private var closeWaiters: [CheckedContinuation<Void, Never>] = []
    private var ttlTask: Task<Void, Never>?

    public nonisolated var authToken: String { server.authToken }
    public nonisolated var localUrl: String { "http://127.0.0.1:\(port)" }

    init(
        server: ProjectSessionServer, absProject: String, projectId: String, port: Int, transport: ReviewTransport,
        expiresAt: String, drafts: [MountedDraft], hubDisabled: Bool, options: ReviewSessionOptions
    ) {
        self.server = server
        self.absProject = absProject
        self.projectId = projectId
        self.port = port
        self.transport = transport
        self.expiresAt = expiresAt
        self.appUrl = HubClient.sessionDeepLink(projectId: projectId)
        self.drafts = drafts
        self.hubDisabled = hubDisabled
        self.options = options
    }

    public static func start(_ options: ReviewSessionOptions) async throws -> ReviewSessionRunner {
        let absProject = DWPath.resolve(options.projectDir)
        let ttlMinutes = options.ttlMinutes
        guard ttlMinutes.isFinite, ttlMinutes > 0 else {
            throw DesignWorkbenchError("--ttl must be a positive number of minutes (got \(cleanNumber(ttlMinutes)))")
        }
        let projectId = HubClient.computeHubProjectId(absProject)
        let env = ProcessInfo.processInfo.environment
        let hubDisabled = options.noHub || env["DESIGN_WORKBENCH_NO_HUB"] == "1"
        let hubConn = hubDisabled
            ? nil
            : await HubClient.ensureMacHubRunning(stateDir: options.hubStateDir, autoLaunch: options.autoLaunchHub)
        let hubReadyForRemote = hubConn.map { $0.status.nodeState == "running" && $0.status.pairedPeerCount > 0 } ?? false
        let transport: ReviewTransport = hubReadyForRemote ? .hub : .local
        if options.requireHub && hubConn == nil {
            throw DesignWorkbenchError(
                "Transport 'hub' requested, but the Design Studio Mac Hub is not running (checked \(DWPath.join(options.hubStateDir ?? HubClient.defaultHubStateDir(), "hub.json"))). Launch Design Studio.app and complete the 1-time Swiftail pairing.")
        }

        let trimmedToken = options.token.map(jsTrim) ?? ""
        let authToken = trimmedToken.isEmpty ? generateSecureToken() : trimmedToken
        let callbackToken = generateSecureToken()
        let ttlSeconds = ttlMinutes * 60
        let expiresAt = isoTimestamp(Date().addingTimeInterval(ttlSeconds))

        let server = try ProjectSessionServer(options: ProjectSessionServerOptions(
            projectDir: absProject, port: options.port, drafts: options.drafts, authToken: authToken,
            callbackToken: callbackToken, expiresAt: expiresAt, ttl: nil, transport: transport,
            persistReviewSession: true))
        let port = try await server.start()

        let runner = ReviewSessionRunner(
            server: server, absProject: absProject, projectId: projectId, port: port, transport: transport,
            expiresAt: expiresAt, drafts: await server.mountedDrafts, hubDisabled: hubDisabled, options: options)
        do {
            try await runner.integrate(hubConn: hubConn, callbackToken: callbackToken)
        } catch {
            await runner.close()
            throw error
        }
        await runner.armTTL(.milliseconds(Int64((ttlSeconds * 1000).rounded())))
        return runner
    }

    func integrate(hubConn: MacHubConnection?, callbackToken: String) async throws {
        let session = try ProjectSessionServer.loadSession(absProject)
        if !hubDisabled {
            let status = await server.statusSnapshot().status
            do {
                try HubClient.upsertPersistedHubProject(
                    projectDir: absProject, stateDir: options.hubStateDir, status: status, draftPaths: options.drafts)
            } catch {
                options.onWarning?("[hub] Warning: could not persist project catalog entry (\(error))")
            }
        }
        if let hubConn {
            let snapshot = await server.statusSnapshot()
            let registration = HubLocalRegistrationRequest(
                projectId: projectId, projectName: session.project.name, projectSlug: session.project.slug,
                projectDir: absProject, port: port, authToken: server.authToken, transport: transport,
                status: snapshot.status, round: session.round, draftCount: drafts.count, expiresAt: expiresAt,
                pid: ProcessInfo.processInfo.processIdentifier)
            let server = self.server
            let reg = await HubClient.registerWithMacHub(
                hubConn, registration, heartbeatInterval: options.heartbeatInterval,
                heartbeatState: {
                    let st = await server.statusSnapshot()
                    return HubHeartbeatState(status: st.status, round: st.round, draftCount: st.drafts.count)
                })
            if let reg {
                hubRegistration = reg
                hubMeta = await reg.meta
            } else {
                options.onWarning?("[hub] Warning: Mac Studio Hub registration failed; session is reachable on loopback only.")
            }
        }
        if options.remotedebug {
            let submission = try await RemoteDebugBridge.submitReview(RemoteDebugReviewOptions(
                projectDir: absProject, session: session, projectId: projectId, localPort: port,
                callbackToken: callbackToken, drafts: drafts, rdBin: options.rdBin, rdProject: options.rdProject))
            remotedebug = submission
            await server.setRemoteDebugMeta(RemoteDebugMeta(
                reviewId: submission.reviewId, itemId: submission.itemId, project: submission.project))
        }
    }

    /// TTL expiry marks the session `expired`, resolves waiters, and closes the whole service.
    func armTTL(_ ttl: Duration) {
        let server = self.server
        ttlTask = Task { [weak self] in
            try? await Task.sleep(for: ttl)
            guard !Task.isCancelled, let self else { return }
            await server.expireNow()
            await self.close()
        }
    }

    /// Suspends until `close()` has completed (signal, TTL expiry, or explicit close).
    public func waitUntilClosed() async {
        if closeFinished { return }
        await withCheckedContinuation { closeWaiters.append($0) }
    }

    private var closeFinished = false

    public func waitForDecision() async -> ReviewDecisionOutcome {
        await server.waitForDecision()
    }

    public var isClosed: Bool { closed }

    /// Persists the final catalog status, unregisters (with the last session snapshot), and stops the server.
    public func close() async {
        if closed {
            if !closeFinished {
                await withCheckedContinuation { closeWaiters.append($0) }
            }
            return
        }
        closed = true
        ttlTask?.cancel()
        ttlTask = nil
        let finalStatus = await server.statusSnapshot().status
        if !hubDisabled {
            _ = try? HubClient.upsertPersistedHubProject(
                projectDir: absProject, stateDir: options.hubStateDir, status: finalStatus, draftPaths: options.drafts)
        }
        if let reg = hubRegistration {
            let snapshot = try? await server.sessionSnapshot()
            await reg.unregister(finalStatus: finalStatus, lastSessionSnapshot: snapshot)
            hubRegistration = nil
        }
        await server.close()
        closeFinished = true
        let waiters = closeWaiters
        closeWaiters.removeAll()
        for w in waiters { w.resume() }
    }

    /// Machine-readable summary (`--json`). The review token is intentionally omitted.
    public func jsonPayload() async -> JSONValue {
        let status = await server.statusSnapshot().status
        var obj: [String: JSONValue] = [
            "ok": .bool(true),
            "projectId": .string(projectId),
            "localUrl": .string(localUrl),
            "appUrl": .string(appUrl),
            "port": .number(Double(port)),
            "transport": .string(transport.rawValue),
            "expiresAt": .string(expiresAt),
            "status": .string(status.rawValue),
            "drafts": .array(drafts.map { d in
                var item: [String: JSONValue] = [
                    "id": .string(d.id),
                    "label": .string(d.label),
                    "relativePath": .string(d.relativePath),
                    "url": .string("\(localUrl)/drafts/\(DraftMounting.encodeURIComponent(d.id))"),
                ]
                if let c = d.candidateId { item["candidateId"] = .string(c) }
                return .object(item)
            }),
        ]
        if let hubMeta, let encoded = try? JSONValue(encoding: hubMeta) { obj["hub"] = encoded }
        if let rd = remotedebug {
            var meta: [String: JSONValue] = ["reviewId": .string(rd.reviewId), "itemId": .string(rd.itemId)]
            if let r = rd.revision { meta["revision"] = .number(r) }
            if let p = rd.project { meta["project"] = .string(p) }
            if let w = rd.waitCommand { meta["waitCommand"] = .string(w) }
            if let g = rd.deliveryGuidance { meta["deliveryGuidance"] = .string(g) }
            obj["reviewId"] = .string(rd.reviewId)
            obj["remotedebug"] = .object(meta)
        }
        return .object(obj)
    }

    /// Human-readable summary (stdout / stderr in `--wait` mode).
    public func summary() -> String {
        var lines = [
            "Design Workbench Review Service (\(transport.rawValue))",
            "Project:    \(absProject)",
            "Local URL:  \(localUrl) (loopback only; token-protected)",
            "Studio App: \(appUrl)",
            "Expires At: \(expiresAt)",
        ]
        if !drafts.isEmpty {
            lines.append("Mounted Drafts (\(drafts.count)):")
            lines += drafts.map { "  - \($0.label) (\($0.relativePath)) -> /drafts/\(DraftMounting.encodeURIComponent($0.id))" }
        }
        if let hubMeta {
            lines.append("Mac Studio Hub: \(hubMeta.hostName) (\(hubMeta.projectId), peers: \(hubMeta.pairedPeerCount))")
        } else if hubDisabled {
            lines.append("Mac Studio Hub: disabled (--no-hub)")
        } else {
            lines.append("Mac Studio Hub: not running (launch Design Studio.app and complete 1-time pairing)")
        }
        if let rd = remotedebug {
            lines.append("RemoteDebug Review ID: \(rd.reviewId)")
            lines.append("RemoteDebug Item ID:   \(rd.itemId)")
            if let p = rd.project { lines.append("RemoteDebug Project:   \(p)") }
        }
        return lines.joined(separator: "\n")
    }
}
#endif
