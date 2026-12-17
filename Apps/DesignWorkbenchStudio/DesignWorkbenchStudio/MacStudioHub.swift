#if os(macOS)
import AppKit
import Darwin
import DesignWorkbenchSwiftailKit
import Foundation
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
    private(set) var lastError: String?
    private(set) var oauthConfig: StoredTailscaleOAuthConfig?
    /// Opt-in BrowserHub hand-off of this Mac's Tailscale sign-in to the owner.
    let browserHubLogin = BrowserHubLoginHandoff()
    /// Opt-in remote pairing approval through RemoteSudo, and recovery-kit pairing. Off by default.
    let remotePairing: MacRemotePairingController

    var onProjectsChanged: (([HubProjectSummary]) -> Void)?

    let workspaceEngine: LocalWorkspaceEngine
    private let supportRoot: URL
    private let hostId: String
    private let hostName: String
    private let hostname: String
    private var lockFileDescriptor: Int32 = -1
    private var wakeObserver: NSObjectProtocol?
    private var hostService: StudioTailnetHostService?
    private var started = false

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let root = appSupport.appendingPathComponent("design-workbench", isDirectory: true)
        self.supportRoot = root
        try? FileManager.default.createDirectory(
            at: root,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )

        let hostId = Self.loadOrCreateStableValue(
            at: root.appendingPathComponent("host-id.txt"),
            prefix: "h_",
            bytes: 4
        )
        let hostname = Self.loadOrCreateStableValue(
            at: root.appendingPathComponent("host-hostname.txt"),
            prefix: "design-studio-mac-",
            bytes: 4
        )
        let hostName = Host.current().localizedName ?? "Mac"
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.3.0"

        self.hostId = hostId
        self.hostname = hostname
        self.hostName = hostName
        self.remotePairing = MacRemotePairingController(supportRoot: root)
        self.workspaceEngine = LocalWorkspaceEngine(
            supportRoot: root,
            hostId: hostId,
            hostName: hostName,
            appVersion: version
        )
        self.oauthConfig = OAuthClientKeychainStore.load()
    }

    func start() async {
        guard !started else { return }
        guard acquireHubLock() else {
            lastError = "Another Design Studio instance is already holding hub.lock."
            return
        }
        started = true

        await workspaceEngine.setCatalogChangedHandler { [weak self] list in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.projects = list
                self.onProjectsChanged?(list)
            }
        }
        let catalog = await workspaceEngine.loadCatalogFromDisk()
        self.projects = catalog
        onProjectsChanged?(catalog)
        await workspaceEngine.startCatalogObserver()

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
                    self?.remotePairing.offerClosed()
                }
            },
            onHubConnection: { [weak self] conn, peer in
                guard let self else {
                    await conn.abort()
                    return
                }
                await Self.handleTailnetConnection(conn, from: peer, engine: self.workspaceEngine)
            }
        )
        self.hostService = service
        await service.start(authKey: nil)
        await remotePairing.start(hub: self, service: service)

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.hostService?.refreshDefaultInterface()
                let updated = await self.workspaceEngine.reloadCatalogFromDisk()
                self.projects = updated
                self.onProjectsChanged?(updated)
            }
        }
    }

    func stop() async {
        guard started else { return }
        started = false
        browserHubLogin.cancel()
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        await workspaceEngine.stopAll()
        await remotePairing.stop()
        await hostService?.stop()
        hostService = nil
        releaseHubLock()
    }

    /// A pairing offer needs this Mac's own node to be running with an address, whatever a browser reported.
    var isNodeReadyForPairing: Bool { BrowserHubLoginHandoff.isVerifiedRunning(nodeSnapshot) }

    var hostIdentifier: String { hostId }
    var hostDisplayName: String { hostName }

    func openKeylessOffer() async {
        guard let hostService else { return }
        guard isNodeReadyForPairing else {
            lastError = "Mac Tailscale 노드가 아직 연결되지 않았습니다."
            return
        }
        lastError = nil
        // The person at the Mac wins over a remote request (design §8.6).
        await remotePairing.yieldToLocalOffer()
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
        guard isNodeReadyForPairing else {
            lastError = "Mac Tailscale 노드가 아직 연결되지 않았습니다."
            return
        }
        lastError = nil
        await remotePairing.yieldToLocalOffer()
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
        // Allow needs this Mac's Touch ID or password, so UI automation cannot press it (design §8.9).
        if approve {
            guard await remotePairing.authenticateOwner(reason: "새 기기 페어링을 허용하려면 인증하세요.") else {
                lastError = "인증하지 않아 페어링을 허용하지 않았습니다. 확인 숫자를 다시 보고 허용하세요."
                return
            }
        }
        await hostService?.respondToApproval(id: id, approve: approve)
        pendingApprovals.removeAll { $0.id == id }
    }

    func removePairedPeer(stableID: String) async {
        guard await remotePairing.authenticateOwner(reason: "페어링된 기기를 해제하려면 인증하세요.") else {
            lastError = "인증하지 않아 기기를 해제하지 않았습니다."
            return
        }
        do {
            try await hostService?.removePairedPeer(stableID: stableID)
            if let peer = pairedPeers.first(where: { $0.stableID == stableID }) {
                remotePairing.recordRevocation(peer)
            }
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
        do {
            let result = try await workspaceEngine.registerProjectDirectory(dirURL)
            self.projects = result.list
            self.onProjectsChanged?(result.list)
            lastError = nil
        } catch {
            lastError = "프로젝트 등록 실패: \(error.localizedDescription)"
        }
    }

    // MARK: Private Tailscale & Lock Helpers

    private func handleNodeSnapshot(_ snapshot: StudioTailnetSnapshot) {
        nodeSnapshot = snapshot
        browserHubLogin.noteSnapshot(snapshot)
        remotePairing.nodeChanged()
        Task {
            await workspaceEngine.updateHostMeta(fqdn: snapshot.fqdn, pairedPeerCount: pairedPeers.count)
        }
    }

    private func handlePeersChanged(_ peers: [StudioPairedPeerInfo]) {
        pairedPeers = peers
        remotePairing.peersChanged(peers)
        Task {
            await workspaceEngine.updateHostMeta(fqdn: nodeSnapshot.fqdn, pairedPeerCount: peers.count)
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

    // MARK: Tailnet Direct Dispatch (Port 4748 -> LocalWorkspaceEngine, zero localhost HTTP)

    nonisolated static func handleTailnetConnection(
        _ conn: any ByteStreamConnection,
        from peer: StudioPairedPeerInfo,
        engine: LocalWorkspaceEngine
    ) async {
        _ = peer
        do {
            let (head, body) = try await TailnetHTTPCodec.readRequest(from: conn)
            let pathOnly = head.target.split(separator: "?", maxSplits: 1).first.map(String.init) ?? head.target

            if head.method == "GET" && pathOnly == "/v1/hub/info" {
                let info = await engine.infoPayload()
                try await conn.write(Array(TailnetHTTPCodec.makeJSONResponse(statusCode: 200, reason: "OK", jsonObject: info)))
                await conn.close()
                return
            }

            if head.method == "GET" && pathOnly == "/v1/hub/events" {
                let (subId, stream) = await engine.subscribeHubEvents()
                await streamSSE(conn: conn, stream: stream) {
                    await engine.unsubscribeHubEvents(subId)
                }
                return
            }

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

            let forwardedPathOnly = forwardedTarget.split(separator: "?", maxSplits: 1).first.map(String.init) ?? forwardedTarget

            if head.method == "GET" && forwardedPathOnly == "/api/events" {
                do {
                    let (subId, stream) = try await engine.subscribeProjectSSE(projectId: projectId)
                    await streamSSE(conn: conn, stream: stream) {
                        await engine.unsubscribeProjectSSE(projectId: projectId, id: subId)
                    }
                } catch {
                    let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                    let notFound = TailnetHTTPCodec.makeTextResponse(statusCode: 404, reason: "Not Found", body: msg)
                    try? await conn.write(Array(notFound))
                    await conn.close()
                }
                return
            }

            let responseBytes = await routeProjectRequest(
                method: head.method,
                forwardedTarget: forwardedTarget,
                forwardedPathOnly: forwardedPathOnly,
                headers: head.headers,
                body: body,
                projectId: projectId,
                engine: engine
            )
            try await conn.write(Array(responseBytes))
            await conn.close()
        } catch {
            await conn.abort()
        }
    }

    private nonisolated static func routeProjectRequest(
        method: String,
        forwardedTarget: String,
        forwardedPathOnly: String,
        headers: [(String, String)],
        body: Data,
        projectId: String,
        engine: LocalWorkspaceEngine
    ) async -> Data {
        do {
            if forwardedPathOnly == "/drafts" || forwardedPathOnly.hasPrefix("/drafts/") {
                let result = await engine.readDraftAsset(projectId: projectId, rawTarget: forwardedTarget, method: method)
                var headerLines = ["HTTP/1.1 \(result.statusCode) \(result.reason)"]
                for (k, v) in result.headers where k.lowercased() != "connection" {
                    headerLines.append("\(k): \(v)")
                }
                headerLines.append("Connection: close")
                var out = Data((headerLines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
                if !result.body.isEmpty {
                    out.append(result.body)
                }
                return out
            }

            switch (method, forwardedPathOnly) {
            case ("GET", "/api/session"):
                let snap = try await engine.openProjectSession(projectId: projectId)
                return TailnetHTTPCodec.makeJSONResponse(statusCode: 200, reason: "OK", jsonObject: snap)

            case ("POST", "/api/live-state"):
                let patch = try JSONDecoder().decode(StudioLiveStatePatchRequest.self, from: body)
                let liveState = try await engine.applyLiveStatePatch(projectId: projectId, patch: patch)
                return TailnetHTTPCodec.makeJSONResponse(
                    statusCode: 200,
                    reason: "OK",
                    jsonObject: StudioLiveStatePatchResponse(ok: true, liveState: liveState)
                )

            case ("GET", "/api/canvas"):
                let data = try await engine.loadCanvas(projectId: projectId)
                return makeRawJSONResponse(statusCode: 200, reason: "OK", data: data)

            case ("PUT", "/api/canvas"):
                let clientId = headers.first(where: { $0.0.lowercased() == "x-dw-client-id" })?.1
                let saved = try await engine.saveCanvas(projectId: projectId, data: body, clientId: clientId)
                return TailnetHTTPCodec.makeJSONResponse(statusCode: 200, reason: "OK", jsonObject: saved)

            case ("POST", "/api/feedback"):
                let payload = try JSONDecoder().decode(StudioSubmitPayload.self, from: body)
                let resp = try await engine.submitDecision(projectId: projectId, payload: payload)
                return TailnetHTTPCodec.makeJSONResponse(statusCode: 200, reason: "OK", jsonObject: resp)

            case ("POST", "/api/finalize"), ("POST", "/api/approve"):
                let payload = try JSONDecoder().decode(StudioSubmitPayload.self, from: body)
                let resp = try await engine.approveAndCompile(projectId: projectId, payload: payload)
                return TailnetHTTPCodec.makeJSONResponse(statusCode: 200, reason: "OK", jsonObject: resp)

            default:
                return TailnetHTTPCodec.makeTextResponse(statusCode: 404, reason: "Not Found", body: "Unknown route \(forwardedPathOnly)")
            }
        } catch let wsErr as LocalWorkspaceError {
            let status: Int = switch wsErr {
            case .unknownProject, .missingSessionFile, .canvasNotFound: 404
            case .invalidSessionFile, .invalidCandidate, .invalidCanvasPayload: 400
            case .compileFailed: 500
            }
            return TailnetHTTPCodec.makeTextResponse(
                statusCode: status,
                reason: status == 404 ? "Not Found" : (status == 400 ? "Bad Request" : "Internal Server Error"),
                body: wsErr.errorDescription ?? "Workspace error"
            )
        } catch {
            return TailnetHTTPCodec.makeTextResponse(
                statusCode: 400,
                reason: "Bad Request",
                body: error.localizedDescription
            )
        }
    }

    private nonisolated static func makeRawJSONResponse(statusCode: Int, reason: String, data: Data) -> Data {
        let head = "HTTP/1.1 \(statusCode) \(reason)\r\nContent-Type: application/json; charset=utf-8\r\nCache-Control: no-store\r\nContent-Length: \(data.count)\r\nConnection: close\r\n\r\n"
        var out = Data(head.utf8)
        out.append(data)
        return out
    }

    private nonisolated static func streamSSE(
        conn: any ByteStreamConnection,
        stream: AsyncStream<Data>,
        onUnsubscribe: @escaping @Sendable () async -> Void
    ) async {
        let header = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream; charset=utf-8\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\nConnection: close\r\n\r\n"
        do {
            try await conn.write(Array(header.utf8))
        } catch {
            await onUnsubscribe()
            await conn.abort()
            return
        }

        let keepaliveTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                if Task.isCancelled { break }
                do {
                    try await conn.write(Array(": keepalive\n\n".utf8))
                } catch {
                    await onUnsubscribe()
                    await conn.abort()
                    break
                }
            }
        }
        do {
            for await chunk in stream {
                try await conn.write(Array(chunk))
            }
            keepaliveTask.cancel()
            await onUnsubscribe()
            await conn.close()
        } catch {
            keepaliveTask.cancel()
            await onUnsubscribe()
            await conn.abort()
        }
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
#endif
