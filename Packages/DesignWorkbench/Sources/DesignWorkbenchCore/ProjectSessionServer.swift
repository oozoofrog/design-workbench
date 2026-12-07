#if os(macOS)
import CryptoKit
import Foundation
import Network

public struct ProjectSessionServerOptions: Sendable {
    public var projectDir: String
    /// Requested loopback port (`0` = ephemeral).
    public var port: UInt16
    public var drafts: [String]
    public var authToken: String
    public var callbackToken: String?
    public var expiresAt: String?
    /// When set, the session expires (status `expired`) after this duration.
    public var ttl: Duration?
    public var transport: ReviewTransport
    public var remotedebugMeta: RemoteDebugMeta?
    public var persistReviewSession: Bool
    public var watchInterval: Duration
    public var keepaliveInterval: Duration

    public init(
        projectDir: String, port: UInt16 = 0, drafts: [String] = [], authToken: String,
        callbackToken: String? = nil, expiresAt: String? = nil, ttl: Duration? = nil,
        transport: ReviewTransport = .local, remotedebugMeta: RemoteDebugMeta? = nil,
        persistReviewSession: Bool = true, watchInterval: Duration = .milliseconds(400),
        keepaliveInterval: Duration = .seconds(15)
    ) {
        self.projectDir = projectDir
        self.port = port
        self.drafts = drafts
        self.authToken = authToken
        self.callbackToken = callbackToken
        self.expiresAt = expiresAt
        self.ttl = ttl
        self.transport = transport
        self.remotedebugMeta = remotedebugMeta
        self.persistReviewSession = persistReviewSession
        self.watchInterval = watchInterval
        self.keepaliveInterval = keepaliveInterval
    }
}

/// Generates a 256-bit URL-safe random token.
public func generateSecureToken() -> String {
    let key = SymmetricKey(size: .bits256)
    let data = key.withUnsafeBytes { Data($0) }
    return data.base64EncodedString()
        .replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
}

/// Constant-time comparison over SHA-256 digests (`crypto.timingSafeEqual` parity).
public func constantTimeEqual(_ a: String, _ b: String) -> Bool {
    let ha = Array(SHA256.hash(data: Data(a.utf8)))
    let hb = Array(SHA256.hash(data: Data(b.utf8)))
    var diff: UInt8 = 0
    for i in 0..<ha.count { diff |= ha[i] ^ hb[i] }
    return diff == 0
}

/// Native loopback-only project review server (`src/studio/server.ts` minus the browser UI).
///
/// Binds `NWListener` exclusively to `127.0.0.1`, rejects non-loopback `Host` headers (403),
/// requires the review token via `Authorization: Bearer` or `X-Review-Token` (401), and exposes
/// the JSON + SSE API consumed by Design Studio through the Mac Studio Hub.
public actor ProjectSessionServer {
    public nonisolated let absProject: String
    public nonisolated let authToken: String
    let options: ProjectSessionServerOptions
    let queue = DispatchQueue(label: "dw.project-session-server")

    public private(set) var mountedDrafts: [MountedDraft]
    private var status: ReviewStatusSnapshot
    private var liveState: StudioLiveState
    private var listener: NWListener?
    public private(set) var port: Int = 0
    private var sseClients: [UUID: NWConnection] = [:]
    private var resolvedDecision: ReviewDecisionOutcome?
    private var waiters: [CheckedContinuation<ReviewDecisionOutcome, Never>] = []
    private var backgroundTasks: [Task<Void, Never>] = []
    private var closed = false
    private var envSignature: String?
    private var draftSignatures: [String: String] = [:]

    static let securityHeaders: [(String, String)] = [
        ("Cache-Control", "no-store"),
        ("X-Robots-Tag", "noindex, nofollow"),
        ("Referrer-Policy", "no-referrer"),
        ("X-Content-Type-Options", "nosniff"),
        ("X-Frame-Options", "SAMEORIGIN"),
    ]

    // MARK: Lifecycle

    public init(options: ProjectSessionServerOptions) throws {
        let absProject = DWPath.resolve(options.projectDir)
        self.absProject = absProject
        self.authToken = options.authToken
        self.options = options

        let session = try Self.loadSession(absProject)
        let drafts = try DraftMounting.resolveMountedDrafts(
            projectDir: absProject, sessionDrafts: session.drafts, cliDraftArgs: options.drafts)
        mountedDrafts = drafts

        let startedAt = isoTimestamp()
        status = ReviewStatusSnapshot(
            status: .pending, round: session.round, projectSlug: session.project.slug,
            transport: options.transport, startedAt: startedAt, expiresAt: options.expiresAt,
            drafts: drafts.map(\.info), remotedebug: options.remotedebugMeta, lastEvent: nil)

        let feedback = Self.loadOptionalFeedback(absProject)
        let candidate = feedback.flatMap { fb in session.candidates.first { $0.id == fb.selectedCandidateId } }
            ?? session.candidates[0]
        liveState = StudioLiveState(
            revision: 1, updatedAt: startedAt, selectedCandidateId: candidate.id,
            dials: feedback?.dials ?? candidate.defaultDials,
            dials3D: feedback?.dials3D ?? candidate.default3D,
            rejectedPatterns: feedback?.rejectedPatterns ?? [],
            notes: feedback?.notes ?? "",
            activeDraftId: drafts.first?.id)
        envSignature = Self.computeEnvSignature(absProject)
        draftSignatures = Dictionary(uniqueKeysWithValues: drafts.map { ($0.id, Self.draftSignature($0)) })
        Self.persist(status, absProject: absProject, enabled: options.persistReviewSession)
    }

    /// Starts listening on `127.0.0.1` and returns the bound port.
    @discardableResult
    public func start() async throws -> Int {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        let requested = options.port == 0 ? NWEndpoint.Port.any : (NWEndpoint.Port(rawValue: options.port) ?? .any)
        params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: requested)
        let listener = try NWListener(using: params)
        self.listener = listener

        listener.newConnectionHandler = { [weak self] connection in
            guard let self else {
                connection.cancel()
                return
            }
            Task { await self.accept(connection) }
        }

        let boundPort: Int = try await withCheckedThrowingContinuation { cont in
            let once = OnceFlag()
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if once.claim() { cont.resume(returning: Int(listener.port?.rawValue ?? 0)) }
                case .failed(let error):
                    if once.claim() { cont.resume(throwing: error) }
                case .cancelled:
                    if once.claim() { cont.resume(throwing: DesignWorkbenchError("Listener cancelled before ready")) }
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
        port = boundPort

        let watchInterval = options.watchInterval
        backgroundTasks.append(Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: watchInterval)
                guard let self, !Task.isCancelled else { return }
                await self.pollFileChanges()
            }
        })
        let keepalive = options.keepaliveInterval
        backgroundTasks.append(Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: keepalive)
                guard let self, !Task.isCancelled else { return }
                await self.writeToSSEClients(Data(": keepalive\n\n".utf8))
            }
        })
        if let ttl = options.ttl {
            backgroundTasks.append(Task { [weak self] in
                try? await Task.sleep(for: ttl)
                guard let self, !Task.isCancelled else { return }
                await self.expireNow()
            })
        }
        return boundPort
    }

    /// Resolves on `feedback_received`, `rejected`, `finalized`, or TTL `expired` (stays open on `held`).
    public func waitForDecision() async -> ReviewDecisionOutcome {
        if let resolvedDecision { return resolvedDecision }
        return await withCheckedContinuation { waiters.append($0) }
    }

    public func close() async {
        guard !closed else { return }
        closed = true
        for task in backgroundTasks { task.cancel() }
        backgroundTasks.removeAll()
        listener?.cancel()
        listener = nil
        for (_, conn) in sseClients { conn.cancel() }
        sseClients.removeAll()
        status.closedAt = isoTimestamp()
        Self.persist(status, absProject: absProject, enabled: options.persistReviewSession)
        let pendingWaiters = waiters
        waiters.removeAll()
        let fallback = resolvedDecision ?? ReviewDecisionOutcome(
            status: .expired, decision: nil, source: .ttl, at: status.closedAt ?? isoTimestamp())
        if resolvedDecision == nil {
            resolvedDecision = fallback
        }
        for waiter in pendingWaiters {
            waiter.resume(returning: fallback)
        }
    }

    public var isClosed: Bool { closed }
    public var sseClientCount: Int { sseClients.count }

    public func statusSnapshot() -> ReviewStatusSnapshot { status }
    public func currentLiveState() -> StudioLiveState { liveState }

    public func sessionSnapshot() throws -> StudioSessionResponse {
        let session = try Self.loadSession(absProject)
        let drafts = try DraftMounting.resolveMountedDrafts(
            projectDir: absProject, sessionDrafts: session.drafts, cliDraftArgs: options.drafts)
        return StudioSessionResponse(
            session: session, feedback: Self.loadOptionalFeedback(absProject), drafts: drafts.map(\.info),
            reviewStatus: status, liveState: liveState)
    }

    public func setTransport(_ transport: ReviewTransport) {
        status.transport = transport
        Self.persist(status, absProject: absProject, enabled: options.persistReviewSession)
    }

    public func setRemoteDebugMeta(_ meta: RemoteDebugMeta?) {
        status.remotedebug = meta
        Self.persist(status, absProject: absProject, enabled: options.persistReviewSession)
    }

    /// Marks the session expired (only from `pending`/`held`) and resolves `waitForDecision()`.
    public func expireNow() {
        let at = isoTimestamp()
        let outcome = ReviewDecisionOutcome(status: .expired, source: .ttl, at: at)
        if status.status == .pending || status.status == .held {
            status.status = .expired
            status.lastEvent = outcome
            Self.persist(status, absProject: absProject, enabled: options.persistReviewSession)
        }
        resolveDecision(outcome)
    }

    private func resolveDecision(_ outcome: ReviewDecisionOutcome) {
        guard resolvedDecision == nil else { return }
        resolvedDecision = outcome
        let pending = waiters
        waiters.removeAll()
        for w in pending { w.resume(returning: outcome) }
    }

    private func recordOutcome(_ outcome: ReviewDecisionOutcome) {
        status.status = outcome.status
        status.lastEvent = outcome
        Self.persist(status, absProject: absProject, enabled: options.persistReviewSession)
        broadcast("decision", DecisionEnvelope(reviewStatus: status, outcome: outcome, liveState: liveState))
        if outcome.status.isTerminalDecision {
            resolveDecision(outcome)
        }
    }

    // MARK: Static helpers

    static func loadSession(_ absProject: String) throws -> SessionSpec {
        let sessionPath = DWPath.join(absProject, ".design-env", "session.json")
        guard DWPath.exists(sessionPath) else {
            throw DesignWorkbenchError(
                "Missing \(sessionPath). Run `design-workbench init --project \(absProject) --example` or have your agent generate .design-env/session.json first.")
        }
        switch try SchemaValidator.load(sessionPath, validator: SchemaValidator.validateSessionSpec) {
        case .success(let s): return s
        case .failure(let f): throw DesignWorkbenchError("Invalid session.json:\n\(f.description)")
        }
    }

    static func loadOptionalFeedback(_ absProject: String) -> FeedbackSpec? {
        let path = DWPath.join(absProject, ".design-env", "feedback.json")
        guard DWPath.exists(path) else { return nil }
        return (try? SchemaValidator.load(path, validator: SchemaValidator.validateFeedbackSpec))?.value
    }

    static func persist(_ status: ReviewStatusSnapshot, absProject: String, enabled: Bool) {
        guard enabled else { return }
        let path = DWPath.join(absProject, ".design-env", "review-session.json")
        if let text = try? DWJSON.prettyString(status) {
            try? DWFile.writeText(path, text)
        }
    }

    static func computeEnvSignature(_ absProject: String) -> String {
        let env = DWPath.join(absProject, ".design-env")
        return [
            DWPath.modificationSignature(DWPath.join(env, "session.json")) ?? "-",
            DWPath.modificationSignature(DWPath.join(env, "feedback.json")) ?? "-",
        ].joined(separator: "|")
    }

    static func draftSignature(_ draft: MountedDraft) -> String {
        guard draft.isDirectory else { return DWPath.modificationSignature(draft.absPath) ?? "-" }
        var parts: [String] = []
        let fm = FileManager.default
        if let enumerator = fm.enumerator(atPath: draft.absPath) {
            var count = 0
            while let rel = enumerator.nextObject() as? String, count < 4096 {
                parts.append("\(rel)=\(DWPath.modificationSignature(DWPath.join(draft.absPath, rel)) ?? "-")")
                count += 1
            }
        }
        return parts.sorted().joined(separator: ";")
    }

    static func extractHostName(_ rawHost: String?) -> String? {
        guard let rawHost else { return nil }
        let trimmed = jsTrim(rawHost).lowercased()
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("[") {
            guard let end = trimmed.firstIndex(of: "]") else { return nil }
            return String(trimmed[...end])
        }
        if let colon = trimmed.firstIndex(of: ":") { return String(trimmed[..<colon]) }
        return trimmed
    }

    public static func isAllowedLoopbackHost(_ rawHost: String?) -> Bool {
        guard let host = extractHostName(rawHost) else { return false }
        return host == "127.0.0.1" || host == "localhost" || host == "::1" || host == "[::1]"
    }

    static let proxyHeaders = [
        "cf-connecting-ip", "x-forwarded-for", "x-forwarded-proto", "x-forwarded-host", "x-real-ip", "forwarded",
        "tailscale-user-login",
    ]

    static func bearerToken(_ request: HTTPRequest) -> String? {
        guard let auth = request.header("Authorization") else { return nil }
        let groups = JSRegex(#"^Bearer\s+(.+)$"#, caseInsensitive: true).firstMatchGroups(auth)
        return groups?[1].map(jsTrim)
    }

    static func jsonResponse<T: Encodable>(_ status: Int, _ body: T, extraHeaders: [(String, String)] = []) -> HTTPResponse {
        let data = (try? DWJSON.prettyData(body)) ?? Data("{}".utf8)
        return HTTPResponse(
            statusCode: status,
            headers: securityHeaders + [("Content-Type", "application/json; charset=utf-8")] + extraHeaders,
            body: data)
    }

    static func errorResponse(_ status: Int, _ message: String) -> HTTPResponse {
        jsonResponse(status, ["error": message])
    }

    static func mergedObject<T: Encodable>(_ value: T, adding extra: [String: JSONValue]) -> JSONValue {
        var obj = (try? JSONValue(encoding: value))?.objectValue ?? [:]
        for (k, v) in extra { obj[k] = v }
        return .object(obj)
    }

    // MARK: Connection handling

    nonisolated func accept(_ connection: NWConnection) async {
        connection.start(queue: queue)
        let request: HTTPRequest
        do {
            request = try await HTTPCodec.readRequest(from: connection)
        } catch HTTPCodecError.bodyTooLarge {
            await HTTPCodec.respond(connection, Self.errorResponse(413, "Request body exceeds 1MB limit"))
            return
        } catch {
            await HTTPCodec.respond(connection, Self.errorResponse(400, "Malformed HTTP request"))
            return
        }
        if let response = await route(request, connection: connection) {
            await HTTPCodec.respond(connection, response, headOnly: request.method == "HEAD")
        }
    }

    /// Routes a request; returns nil when the connection was upgraded to SSE.
    func route(_ request: HTTPRequest, connection: NWConnection) async -> HTTPResponse? {
        let method = request.method
        let path = request.path
        do {
            // 0. DNS-rebinding guard: loopback-only Host header.
            guard Self.isAllowedLoopbackHost(request.header("Host")) else {
                return Self.errorResponse(403, "Forbidden Host header on loopback listener")
            }

            // 1. RemoteDebug local-only callback (independent Bearer callback token).
            if method == "POST" && path == "/api/remotedebug-callback" {
                return try handleRemoteDebugCallback(request)
            }

            // 2. Review token guard for every other route.
            let presented = Self.bearerToken(request) ?? request.header("X-Review-Token").map(jsTrim)
            guard let presented, !presented.isEmpty, constantTimeEqual(presented, authToken) else {
                return Self.errorResponse(401, "Unauthorized: valid review token required")
            }

            // 3. Sandboxed draft prototype serving.
            if (method == "GET" || method == "HEAD") && request.rawPath.hasPrefix("/drafts/") {
                return try serveDraft(request)
            }

            switch (method, path) {
            case ("GET", "/api/health"):
                return Self.jsonResponse(200, JSONValue.object([
                    "ok": .bool(true), "projectDir": .string(absProject), "authEnabled": .bool(true),
                ]))
            case ("GET", "/api/review/status"):
                return Self.jsonResponse(200, Self.mergedObject(status, adding: ["ok": .bool(true)]))
            case ("GET", "/api/events"):
                try openEventStream(connection)
                return nil
            case ("GET", "/api/live-state"):
                return Self.jsonResponse(200, LiveStateEnvelope(ok: true, liveState: liveState))
            case ("POST", "/api/live-state"):
                return try handleLiveStatePost(request)
            case ("GET", "/api/session"):
                return Self.jsonResponse(200, try sessionSnapshot())
            case ("POST", "/api/feedback"), ("POST", "/api/reject"), ("POST", "/api/hold"):
                return try handleDecisionPost(request, path: path)
            case ("POST", "/api/finalize"):
                return try handleFinalize(request)
            default:
                return Self.errorResponse(404, "Not found: \(method) \(path)")
            }
        } catch let error as BodyError {
            return Self.errorResponse(400, error.message)
        } catch {
            return Self.errorResponse(500, (error as? LocalizedError)?.errorDescription ?? "\(error)")
        }
    }

    struct BodyError: Error {
        let message: String
    }

    static func parseBody(_ request: HTTPRequest) throws -> [String: Any] {
        if request.body.isEmpty { return [:] }
        guard let raw = try? DWJSON.parse(request.body) else { throw BodyError(message: "Invalid JSON body") }
        guard let dict = RawJSON.record(raw) else { throw BodyError(message: "JSON body must be an object") }
        return dict
    }

    func serveDraft(_ request: HTTPRequest) throws -> HTTPResponse {
        let session = try Self.loadSession(absProject)
        let drafts = try DraftMounting.resolveMountedDrafts(
            projectDir: absProject, sessionDrafts: session.drafts, cliDraftArgs: options.drafts)
        switch DraftMounting.resolveDraftAssetRequest(rawUrlPath: request.rawPath, rawSearch: request.rawSearch, drafts: drafts) {
        case .redirect(let location):
            return HTTPResponse(statusCode: 302, headers: Self.securityHeaders + [("Location", location)])
        case .error(let code, let message):
            return Self.errorResponse(code, message)
        case .file(let absPath, let contentType):
            let content = try Data(contentsOf: URL(fileURLWithPath: absPath))
            return HTTPResponse(
                statusCode: 200, headers: Self.securityHeaders + [("Content-Type", contentType)], body: content)
        }
    }

    // MARK: SSE

    struct SnapshotEnvelope: Encodable {
        let session: SessionSpec
        let feedback: FeedbackSpec?
        let drafts: [MountedDraftInfo]
        let reviewStatus: ReviewStatusSnapshot
        let liveState: StudioLiveState

        func encode(to encoder: Encoder) throws {
            try StudioSessionResponse(
                session: session, feedback: feedback, drafts: drafts, reviewStatus: reviewStatus,
                liveState: liveState
            ).encode(to: encoder)
        }
    }

    struct LiveStateEnvelope: Codable {
        var ok: Bool?
        var liveState: StudioLiveState
    }

    struct DecisionEnvelope: Encodable {
        let reviewStatus: ReviewStatusSnapshot
        let outcome: ReviewDecisionOutcome
        let liveState: StudioLiveState
    }

    struct DraftUpdatedEnvelope: Encodable {
        let draftId: String
        let updatedAt: String
    }

    static func sseFrame<T: Encodable>(_ event: String, _ payload: T) -> Data {
        let json = (try? DWJSON.compactString(payload)) ?? "{}"
        return Data("event: \(event)\ndata: \(json)\n\n".utf8)
    }

    func openEventStream(_ connection: NWConnection) throws {
        let snapshot = try sessionSnapshot()
        var head = ["HTTP/1.1 200 OK"]
        for (k, v) in Self.securityHeaders { head.append("\(k): \(v)") }
        head += [
            "Content-Type: text/event-stream; charset=utf-8", "Connection: keep-alive", "X-Accel-Buffering: no",
        ]
        var data = Data((head.joined(separator: "\r\n") + "\r\n\r\n").utf8)
        data.append(Self.sseFrame("snapshot", snapshot))
        let id = UUID()
        sseClients[id] = connection
        connection.send(content: data, completion: .contentProcessed { [weak self] error in
            if error != nil, let self { Task { await self.removeSSEClient(id) } }
        })
        monitorSSEClose(connection, id: id)
    }

    nonisolated func monitorSSEClose(_ connection: NWConnection, id: UUID) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, isComplete, error in
            if isComplete || error != nil {
                if let self { Task { await self.removeSSEClient(id) } }
            } else if data != nil {
                self?.monitorSSEClose(connection, id: id)
            }
        }
    }

    func removeSSEClient(_ id: UUID) {
        if let conn = sseClients.removeValue(forKey: id) { conn.cancel() }
    }

    func writeToSSEClients(_ data: Data) {
        for (id, conn) in sseClients {
            conn.send(content: data, completion: .contentProcessed { [weak self] error in
                if error != nil, let self { Task { await self.removeSSEClient(id) } }
            })
        }
    }

    func broadcast<T: Encodable>(_ event: String, _ payload: T) {
        guard !sseClients.isEmpty else { return }
        writeToSSEClients(Self.sseFrame(event, payload))
    }

    // MARK: File watching (400ms mtime polling)

    func pollFileChanges() {
        guard !closed else { return }
        let nextEnv = Self.computeEnvSignature(absProject)
        if nextEnv != envSignature {
            do {
                let session = try Self.loadSession(absProject)
                let feedback = Self.loadOptionalFeedback(absProject)
                let drafts = try DraftMounting.resolveMountedDrafts(
                    projectDir: absProject, sessionDrafts: session.drafts, cliDraftArgs: options.drafts)
                envSignature = nextEnv
                mountedDrafts = drafts
                status.round = session.round
                status.drafts = drafts.map(\.info)
                if !session.candidates.contains(where: { $0.id == liveState.selectedCandidateId }) {
                    let fallback = session.candidates[0]
                    liveState.selectedCandidateId = fallback.id
                    liveState.dials = fallback.defaultDials
                    if let d3 = fallback.default3D { liveState.dials3D = d3 }
                }
                liveState.revision += 1
                liveState.updatedAt = isoTimestamp()
                let currentIds = Set(drafts.map(\.id))
                draftSignatures = draftSignatures.filter { currentIds.contains($0.key) }
                for d in drafts where draftSignatures[d.id] == nil {
                    draftSignatures[d.id] = Self.draftSignature(d)
                }
                broadcast("session_updated", SnapshotEnvelope(
                    session: session, feedback: feedback, drafts: status.drafts, reviewStatus: status,
                    liveState: liveState))
            } catch {
                // Transient invalid JSON mid-write: retry on the next tick.
            }
        }

        for draft in mountedDrafts {
            let sig = Self.draftSignature(draft)
            if let previous = draftSignatures[draft.id], previous != sig {
                broadcast("draft_updated", DraftUpdatedEnvelope(draftId: draft.id, updatedAt: isoTimestamp()))
            }
            draftSignatures[draft.id] = sig
        }
    }

    // MARK: Live state

    func handleLiveStatePost(_ request: HTTPRequest) throws -> HTTPResponse {
        let session = try Self.loadSession(absProject)
        let body = try Self.parseBody(request)
        let at = isoTimestamp()
        var candidate: [String: Any] = [
            "version": 1, "round": session.round, "timestamp": at,
            "rejectedPatterns": RawJSON.array(body["rejectedPatterns"]) ?? [],
            "notes": RawJSON.string(body["notes"]) ?? "",
        ]
        for key in ["selectedCandidateId", "dials", "dials3D"] where body[key] != nil {
            candidate[key] = body[key]
        }
        let feedback: FeedbackSpec
        switch SchemaValidator.validateFeedbackSpec(candidate) {
        case .success(let f): feedback = f
        case .failure(let f): return Self.errorResponse(400, f.errors.joined(separator: "; "))
        }
        guard session.candidates.contains(where: { $0.id == feedback.selectedCandidateId }) else {
            return Self.errorResponse(400, "Unknown selectedCandidateId \"\(feedback.selectedCandidateId)\"")
        }
        let activeDraftId = RawJSON.string(body["activeDraftId"]).map(jsTrim).flatMap { $0.isEmpty ? nil : $0 }
        let clientId = RawJSON.string(body["clientId"]).map(jsTrim).flatMap { $0.isEmpty ? nil : $0 }
        liveState = StudioLiveState(
            revision: liveState.revision + 1, updatedAt: at, selectedCandidateId: feedback.selectedCandidateId,
            dials: feedback.dials, dials3D: feedback.dials3D, rejectedPatterns: feedback.rejectedPatterns,
            notes: feedback.notes, activeDraftId: activeDraftId, clientId: clientId)
        broadcast("live_state", LiveStateEnvelope(ok: nil, liveState: liveState))
        return Self.jsonResponse(200, LiveStateEnvelope(ok: true, liveState: liveState))
    }

    // MARK: Decisions (revise / reject / hold)

    func handleDecisionPost(_ request: HTTPRequest, path: String) throws -> HTTPResponse {
        let session = try Self.loadSession(absProject)
        let body = try Self.parseBody(request)
        let intent: FeedbackDecisionIntent
        if path == "/api/reject" {
            intent = .reject
        } else if path == "/api/hold" {
            intent = .hold
        } else if body["decision"] == nil {
            intent = .revise
        } else if let raw = RawJSON.string(body["decision"]), let parsed = FeedbackDecisionIntent(rawValue: raw) {
            intent = parsed
        } else {
            return Self.errorResponse(400, "Invalid decision (expected \"revise\", \"reject\", or \"hold\")")
        }

        let at = isoTimestamp()
        var candidate: [String: Any] = [
            "version": 1, "round": session.round, "timestamp": at,
            "rejectedPatterns": RawJSON.array(body["rejectedPatterns"]) ?? [],
            "notes": RawJSON.string(body["notes"]) ?? "",
            "decision": intent.rawValue,
        ]
        for key in ["selectedCandidateId", "dials", "dials3D"] where body[key] != nil {
            candidate[key] = body[key]
        }
        let feedback: FeedbackSpec
        switch SchemaValidator.validateFeedbackSpec(candidate) {
        case .success(let f): feedback = f
        case .failure(let f): return Self.errorResponse(400, f.errors.joined(separator: "; "))
        }
        guard session.candidates.contains(where: { $0.id == feedback.selectedCandidateId }) else {
            return Self.errorResponse(400, "Unknown selectedCandidateId \"\(feedback.selectedCandidateId)\"")
        }

        let savedPath = try writeFeedback(feedback)
        liveState.revision += 1
        liveState.updatedAt = at
        liveState.selectedCandidateId = feedback.selectedCandidateId
        liveState.dials = feedback.dials
        if let d3 = feedback.dials3D { liveState.dials3D = d3 }
        liveState.rejectedPatterns = feedback.rejectedPatterns
        liveState.notes = feedback.notes
        broadcast("live_state", LiveStateEnvelope(ok: nil, liveState: liveState))

        let outcomeStatus: ReviewStatus = intent == .reject ? .rejected : (intent == .hold ? .held : .feedbackReceived)
        recordOutcome(ReviewDecisionOutcome(
            status: outcomeStatus, decision: ReviewDecisionKind(rawValue: intent.rawValue), source: .studio,
            selectedCandidateId: feedback.selectedCandidateId, savedPath: savedPath, note: feedback.notes, at: at))

        return Self.jsonResponse(200, JSONValue.object([
            "ok": .bool(true),
            "status": .string(outcomeStatus.rawValue),
            "decision": .string(intent.rawValue),
            "savedPath": .string(savedPath),
            "feedback": (try? JSONValue(encoding: feedback)) ?? .null,
        ]))
    }

    func writeFeedback(_ feedback: FeedbackSpec) throws -> String {
        let feedbackPath = DWPath.join(absProject, ".design-env", "feedback.json")
        try DWFile.writeText(feedbackPath, DWJSON.prettyString(feedback))
        envSignature = Self.computeEnvSignature(absProject)
        return DWPath.relative(absProject, feedbackPath)
    }

    // MARK: Finalize

    func handleFinalize(_ request: HTTPRequest) throws -> HTTPResponse {
        let session = try Self.loadSession(absProject)
        let body = try Self.parseBody(request)
        let selectedId = RawJSON.string(body["selectedCandidateId"]) ?? ""
        guard let selected = session.candidates.first(where: { $0.id == selectedId }) else {
            return Self.errorResponse(400, "Unknown selectedCandidateId \"\(selectedId)\"")
        }

        let at = isoTimestamp()
        var raw: [String: Any] = [
            "version": 1, "lockedAt": at,
            "project": try DWJSON.rawObject(session.project),
            "selectedCandidate": try DWJSON.rawObject(selected),
            "rejectedPatterns": RawJSON.array(body["rejectedPatterns"]) ?? [],
            "notes": RawJSON.string(body["notes"]) ?? "",
            "realContent": try DWJSON.rawObject(session.realContent),
        ]
        if let dials = body["dials"] { raw["dials"] = dials }
        if let d3 = body["dials3D"], !(d3 is NSNull) {
            raw["dials3D"] = d3
        } else if let d3 = selected.default3D {
            raw["dials3D"] = try DWJSON.rawObject(d3)
        }

        let decisions: DecisionsSpec
        switch SchemaValidator.validateDecisionsSpec(raw) {
        case .success(let d): decisions = d
        case .failure(let f): return Self.errorResponse(400, f.errors.joined(separator: "; "))
        }

        let (relDecisions, writtenFiles) = try compileAndPersist(decisions)
        liveState.revision += 1
        liveState.updatedAt = at
        liveState.selectedCandidateId = selected.id
        liveState.dials = decisions.dials
        if let d3 = decisions.dials3D { liveState.dials3D = d3 }
        liveState.rejectedPatterns = decisions.rejectedPatterns
        liveState.notes = decisions.notes
        broadcast("live_state", LiveStateEnvelope(ok: nil, liveState: liveState))

        recordOutcome(ReviewDecisionOutcome(
            status: .finalized, decision: .approve, source: .studio, selectedCandidateId: selected.id,
            decisionsPath: relDecisions, writtenFiles: writtenFiles, note: decisions.notes, at: at))

        return Self.jsonResponse(200, JSONValue.object([
            "ok": .bool(true),
            "decisionsPath": .string(relDecisions),
            "writtenFiles": .array(writtenFiles.map(JSONValue.string)),
        ]))
    }

    func compileAndPersist(_ decisions: DecisionsSpec) throws -> (String, [String]) {
        let compiled = try DesignCompiler.compileDesignEnvironment(projectDir: absProject, decisionsOverride: decisions)
        let decisionsPath = DWPath.join(absProject, ".design-env", "decisions.json")
        try DWFile.writeText(decisionsPath, DWJSON.prettyString(decisions))
        let rel = DWPath.relative(absProject, decisionsPath)
        return (rel, [rel] + compiled.writtenFiles)
    }

    // MARK: RemoteDebug callback

    static func callbackDecision(_ body: [String: Any]) -> String {
        if let s = RawJSON.string(body["decision"]) { return jsTrim(s).lowercased() }
        if let rec = RawJSON.record(body["decision"]), let s = RawJSON.string(rec["decision"]) {
            return jsTrim(s).lowercased()
        }
        return ""
    }

    static func callbackCandidateId(
        _ body: [String: Any], _ session: SessionSpec, _ existing: FeedbackSpec?
    ) -> Result<String, BodyError> {
        let ids = Set(session.candidates.map(\.id))
        var explicit: String?
        if let selections = RawJSON.record(body["selections"]) {
            let candidateSel = selections["candidate"]
            if let arr = RawJSON.array(candidateSel), let first = RawJSON.string(arr.first) {
                explicit = first
            } else if let s = RawJSON.string(candidateSel) {
                explicit = s
            } else {
                for key in selections.keys.sorted() {
                    let val = selections[key]
                    if let arr = RawJSON.array(val), let first = RawJSON.string(arr.first), ids.contains(first) {
                        explicit = first
                        break
                    }
                    if let s = RawJSON.string(val), ids.contains(s) {
                        explicit = s
                        break
                    }
                }
            }
        }
        if explicit == nil {
            let direct = body["selectedCandidateId"] ?? body["selectedOptionId"] ?? body["optionId"]
            if let s = RawJSON.string(direct), !jsTrim(s).isEmpty { explicit = jsTrim(s) }
        }
        if let explicit {
            return ids.contains(explicit)
                ? .success(explicit) : .failure(BodyError(message: "Unknown selected candidate \"\(explicit)\""))
        }
        if let existing, ids.contains(existing.selectedCandidateId) {
            return .success(existing.selectedCandidateId)
        }
        return .success(session.candidates[0].id)
    }

    static func callbackNote(_ body: [String: Any]) -> String {
        let base = RawJSON.string(body["note"]) ?? RawJSON.string(body["comment"]) ?? RawJSON.string(body["notes"]) ?? ""
        var extras: [String] = []
        for item in RawJSON.array(body["annotations"]) ?? [] {
            if let rec = RawJSON.record(item) {
                let txt = RawJSON.string(rec["text"]) ?? RawJSON.string(rec["note"]) ?? RawJSON.string(rec["comment"]) ?? ""
                if !jsTrim(txt).isEmpty { extras.append(jsTrim(txt)) }
            } else if let s = RawJSON.string(item), !jsTrim(s).isEmpty {
                extras.append(jsTrim(s))
            }
        }
        if extras.isEmpty { return base }
        return ([jsTrim(base)] + extras).filter { !$0.isEmpty }.joined(separator: "\n")
    }

    func handleRemoteDebugCallback(_ request: HTTPRequest) throws -> HTTPResponse {
        guard let callbackToken = options.callbackToken else {
            return Self.errorResponse(404, "RemoteDebug callback is not enabled")
        }
        let hasProxyHeaders = Self.proxyHeaders.contains { request.hasHeader($0) }
        guard request.remoteIsLoopback, !hasProxyHeaders else {
            return Self.errorResponse(403, "RemoteDebug callback is restricted to local loopback requests")
        }
        let secFetchSite = (request.header("Sec-Fetch-Site") ?? "").lowercased()
        if request.hasHeader("Origin") || secFetchSite == "cross-site" {
            return Self.errorResponse(403, "Cross-site browser requests are forbidden on callback endpoint")
        }
        guard let presented = Self.bearerToken(request), !presented.isEmpty,
              constantTimeEqual(presented, callbackToken)
        else {
            return Self.errorResponse(401, "Unauthorized callback token")
        }

        let body = try Self.parseBody(request)
        let session = try Self.loadSession(absProject)
        let existing = Self.loadOptionalFeedback(absProject)
        let decision = Self.callbackDecision(body)
        let candidateId: String
        switch Self.callbackCandidateId(body, session, existing) {
        case .success(let id): candidateId = id
        case .failure(let e): return Self.errorResponse(400, e.message)
        }
        guard let selected = session.candidates.first(where: { $0.id == candidateId }) else {
            return Self.errorResponse(400, "Unknown selected candidate \"\(candidateId)\"")
        }
        let note = Self.callbackNote(body)
        let sameCandidate = existing?.selectedCandidateId == selected.id
        let baseDials = sameCandidate ? existing!.dials : selected.defaultDials
        let baseDials3D = (sameCandidate ? existing?.dials3D : nil) ?? selected.default3D
        let rejectedPatterns = existing?.rejectedPatterns ?? []
        let at = isoTimestamp()

        switch decision {
        case "revise", "request_changes", "reject":
            let intent: FeedbackDecisionIntent = decision == "reject" ? .reject : .revise
            let outcomeStatus: ReviewStatus = intent == .reject ? .rejected : .feedbackReceived
            let feedback = FeedbackSpec(
                round: session.round, timestamp: at, selectedCandidateId: selected.id, dials: baseDials,
                dials3D: baseDials3D, rejectedPatterns: rejectedPatterns, notes: note, decision: intent)
            if case .failure(let f) = SchemaValidator.validate(feedback) {
                return Self.errorResponse(400, f.errors.joined(separator: "; "))
            }
            let savedPath = try writeFeedback(feedback)
            recordOutcome(ReviewDecisionOutcome(
                status: outcomeStatus, decision: ReviewDecisionKind(rawValue: intent.rawValue), source: .remotedebug,
                selectedCandidateId: selected.id, savedPath: savedPath, note: note, at: at))
            return Self.jsonResponse(200, JSONValue.object([
                "ok": .bool(true),
                "action": .string(intent == .reject ? "rejected" : "feedback_saved"),
                "status": .string(outcomeStatus.rawValue),
                "decision": .string(intent.rawValue),
                "savedPath": .string(savedPath),
                "selectedCandidateId": .string(selected.id),
                "feedback": (try? JSONValue(encoding: feedback)) ?? .null,
            ]))

        case "approve":
            let decisions = DecisionsSpec(
                lockedAt: at, project: session.project, selectedCandidate: selected, dials: baseDials,
                dials3D: baseDials3D, rejectedPatterns: rejectedPatterns, notes: note,
                realContent: session.realContent)
            let (relDecisions, writtenFiles) = try compileAndPersist(decisions)
            recordOutcome(ReviewDecisionOutcome(
                status: .finalized, decision: .approve, source: .remotedebug, selectedCandidateId: selected.id,
                decisionsPath: relDecisions, writtenFiles: writtenFiles, note: note, at: at))
            return Self.jsonResponse(200, JSONValue.object([
                "ok": .bool(true),
                "action": .string("finalized"),
                "decisionsPath": .string(relDecisions),
                "selectedCandidateId": .string(selected.id),
                "writtenFiles": .array(writtenFiles.map(JSONValue.string)),
            ]))

        case "hold":
            recordOutcome(ReviewDecisionOutcome(
                status: .held, decision: .hold, source: .remotedebug, selectedCandidateId: selected.id, note: note,
                at: at))
            return Self.jsonResponse(200, JSONValue.object([
                "ok": .bool(true), "action": .string("held"), "selectedCandidateId": .string(selected.id),
            ]))

        default:
            return Self.errorResponse(400, "Unsupported RemoteDebug decision \"\(decision.isEmpty ? "(empty)" : decision)\"")
        }
    }
}

/// Thread-safe one-shot flag.
final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if claimed { return false }
        claimed = true
        return true
    }
}
#endif
