#if os(iOS)
import DesignWorkbenchSwiftailKit
import Foundation
import Observation
import SwiftUI
import UIKit

@MainActor
@Observable
final class IOSPairedHubClient {
    enum PairingPhase: Equatable {
        case idle
        case confirmingOffer(StudioOfferPreview)
        case awaitingTailscaleLogin(URL, offer: StudioOfferPreview)
        case connecting
        case awaitingApproval(confirmationCode: String, host: String)
        case paired(StudioPairedHostInfo)
        case failed(String)
        // Remote pairing approved through RemoteSudo on the owner's iPhone.
        case confirmingRemoteRequest(host: String)
        case awaitingTailscaleLoginForRemote(URL)
        case remoteRequesting
        case awaitingRemoteApproval(confirmationCode: String, macName: String, expiresAt: Date)
        case remoteClaiming
        // Recovery kit.
        case confirmingRecovery(host: String)
        case recovering
        case recovered(StudioPairedHostInfo)
    }

    /// The request this device sent; kept in memory only. Nothing here is secret.
    struct RemotePairSession: Equatable {
        var link: RemotePairRequestLink
        var requestID: String
        var hostStableID: String
        var macName: String
        var expiresAt: Date
    }

    enum HubStreamState: Equatable {
        case unpaired
        case connecting
        case connected
        case reconnecting(attempt: Int)
        case failed(String)
    }

    private(set) var pairedHost: StudioPairedHostInfo?
    private(set) var nodeSnapshot = StudioTailnetSnapshot(state: .stopped)
    private(set) var pairingPhase: PairingPhase = .idle
    private(set) var hubStreamState: HubStreamState = .unpaired
    private(set) var projects: [HubProjectSummary] = []

    var onProjectsUpdated: (([HubProjectSummary], String) -> Void)?

    private let storageRoot: URL
    private let hostname: String
    private var clientService: StudioTailnetClientService?
    private var pendingOffer: StudioOfferPreview?
    private var pairingTask: Task<Void, Never>?
    private var hubEventTask: Task<Void, Never>?
    private var backgroundGraceTask: Task<Void, Never>?
    private var lifecycleTask: Task<Void, Never>?
    private var pairingBGTaskID: UIBackgroundTaskIdentifier = .invalid
    private var started = false
    private var pendingRemoteLink: RemotePairRequestLink?
    private(set) var remoteSession: RemotePairSession?
    private var remoteTask: Task<Void, Never>?
    /// The recovery code lives only here between scan/entry and confirmation, then is dropped.
    private var pendingRecovery: RecoveryKitPayload?

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.storageRoot = appSupport.appendingPathComponent("DesignWorkbenchStudio", isDirectory: true)
        try? FileManager.default.createDirectory(
            at: storageRoot,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        self.hostname = Self.loadOrCreateStableHostname(at: storageRoot.appendingPathComponent("ios-hostname.txt"))
        self.pairedHost = Self.loadPairedHost(from: storageRoot.appendingPathComponent("paired-host.json"))
        if pairedHost != nil {
            hubStreamState = .connecting
        }
    }

    func startIfPaired() async {
        guard !started else { return }
        started = true
        ensureClientService()
        guard pairedHost != nil else { return }
        await clientService?.start(authKey: nil)
        startHubEventLoop()
    }

    func receivePairingInput(_ rawLink: String, requireUserConfirmation: Bool) {
        // Both always stop at a confirmation step, whatever the caller asked for.
        if RemotePairRequestLink.isRemotePairLink(rawLink) {
            receiveRemotePairLink(rawLink)
            return
        }
        if rawLink.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("design-workbench-recovery:") {
            receiveRecoveryQR(rawLink)
            return
        }
        do {
            let preview = try StudioTailnetClientService.parseOffer(link: rawLink)
            pendingOffer = preview
            if requireUserConfirmation || preview.carriesAuthKey {
                pairingPhase = .confirmingOffer(preview)
            } else {
                confirmPendingOffer()
            }
        } catch {
            pairingPhase = .failed(error.localizedDescription)
        }
    }

    func confirmPendingOffer() {
        guard let offer = pendingOffer ?? activeOfferFromPhase() else { return }
        pendingOffer = offer
        pairingTask?.cancel()
        beginPairingBackgroundProtection()

        pairingTask = Task { [weak self] in
            guard let self else { return }
            defer { self.endPairingBackgroundProtection() }
            self.ensureClientService()
            guard let clientService = self.clientService else { return }

            self.pairingPhase = .connecting
            let deviceName = PairingDeviceNameSanitizer.sanitize(UIDevice.current.name, fallback: "iPad")
            do {
                let paired = try await clientService.pair(
                    offerLink: offer.link,
                    deviceName: deviceName,
                    onAwaitingApproval: { [weak self] code in
                        Task { @MainActor in
                            guard let self else { return }
                            self.pairingPhase = .awaitingApproval(confirmationCode: code, host: offer.host)
                        }
                    }
                )
                self.pendingOffer = nil
                self.savePairedHost(paired)
                self.pairingPhase = .paired(paired)
                self.startHubEventLoop()
            } catch let error as StudioClientPairingError {
                switch error {
                case .needsTailscaleLogin(let loginURL):
                    self.pairingPhase = .awaitingTailscaleLogin(loginURL, offer: offer)
                case .cancelled:
                    self.pairingPhase = .idle
                default:
                    self.pairingPhase = .failed(error.localizedDescription)
                }
            } catch {
                self.pairingPhase = .failed(error.localizedDescription)
            }
        }
    }

    func resumePendingPairingAfterLoginIfNeeded() {
        guard nodeSnapshot.state.isRunning, nodeSnapshot.fqdn != nil else { return }
        if case .awaitingTailscaleLoginForRemote = pairingPhase, pendingRemoteLink != nil {
            confirmRemoteRequest()
            return
        }
        guard case .awaitingTailscaleLogin = pairingPhase else { return }
        confirmPendingOffer()
    }

    // MARK: Remote pairing (request – consent – claim)

    /// A request link never starts anything by itself (another app may own the scheme, X18): the person confirms.
    func receiveRemotePairLink(_ raw: String) {
        guard let link = RemotePairRequestLink(link: raw) else {
            pairingPhase = .failed("원격 페어링 요청 링크가 올바르지 않습니다.")
            return
        }
        guard remoteTask == nil else {
            pairingPhase = .failed(RemotePairText.outcome(.busy))
            return
        }
        pendingRemoteLink = link
        pairingPhase = .confirmingRemoteRequest(host: link.host)
    }

    func confirmRemoteRequest() {
        guard let link = pendingRemoteLink else { return }
        guard let appKey = RemotePairAppKeyStore.loadOrCreate() else {
            pairingPhase = .failed("이 기기의 요청 키를 만들지 못했습니다.")
            return
        }
        remoteTask?.cancel()
        pairingPhase = .remoteRequesting
        remoteTask = Task { [weak self] in
            guard let self else { return }
            self.ensureClientService()
            guard let service = self.clientService else { return }
            let deviceName = PairingDeviceNameSanitizer.sanitize(UIDevice.current.name, fallback: "iPhone")
            do {
                let (connection, peer) = try await service.connectUnpaired(host: link.host, port: link.port)
                let io = RemotePairFrameIO(connection)
                defer { Task { await connection.close() } }
                let outcome = try await RemotePairClientProtocol.request(
                    io: io, peer: peer, windowID: link.windowID, appKey: appKey, deviceName: deviceName,
                    expectedHostStableID: link.hostStableID
                )
                self.pendingRemoteLink = nil
                self.remoteSession = RemotePairSession(
                    link: link, requestID: outcome.requestID, hostStableID: outcome.hostStableID,
                    macName: outcome.macName, expiresAt: outcome.expiresAt
                )
                self.pairingPhase = .awaitingRemoteApproval(
                    confirmationCode: outcome.confirmationCode, macName: outcome.macName, expiresAt: outcome.expiresAt
                )
            } catch let error as StudioClientPairingError {
                self.remoteTask = nil
                if case .needsTailscaleLogin(let url) = error {
                    self.pairingPhase = .awaitingTailscaleLoginForRemote(url)
                } else {
                    self.pendingRemoteLink = nil
                    self.pairingPhase = .failed(error.localizedDescription)
                }
                return
            } catch let error as RemotePairClientError {
                self.remoteTask = nil
                self.pendingRemoteLink = nil
                self.pairingPhase = .failed(error.userMessage)
                return
            } catch {
                self.remoteTask = nil
                self.pendingRemoteLink = nil
                self.pairingPhase = .failed(RemotePairClientError.wire("").userMessage)
                return
            }
            await self.pollRemoteClaim(appKey: appKey)
        }
    }

    /// Asks the Mac every few seconds until the request ends. Only an approved answer carries the offer, and
    /// only to this device (same node, same app key). Then the ordinary Swiftail pairing finishes the job.
    private func pollRemoteClaim(appKey: any RemotePairAppKey) async {
        defer { remoteTask = nil }
        while !Task.isCancelled, let session = remoteSession {
            if Date() > session.expiresAt.addingTimeInterval(5) {
                finishRemote(.failed(RemotePairText.outcome(.expired)))
                return
            }
            ensureClientService()
            guard let service = clientService else { return }
            do {
                let (connection, peer) = try await service.connectUnpaired(host: session.link.host, port: session.link.port)
                let io = RemotePairFrameIO(connection)
                let answer = try await RemotePairClientProtocol.claim(
                    io: io, peer: peer, requestID: session.requestID, expectedHostStableID: session.hostStableID, appKey: appKey
                )
                await connection.close()
                switch answer.status {
                case .pending:
                    break
                case .approved:
                    guard let link = answer.offerLink else { return }
                    pairingPhase = .remoteClaiming
                    await completePairing(offerLink: link, expectedHostStableID: session.hostStableID) { [weak self] host in
                        self?.finishRemote(.paired(host))
                    }
                    return
                case .paired:
                    finishRemote(.failed("이미 처리된 요청입니다. Mac 연결 상태를 확인하세요."))
                    return
                default:
                    finishRemote(.failed(RemotePairText.outcome(answer.status)))
                    return
                }
            } catch let error as RemotePairClientError {
                if case .status(let status) = error, status != .busy {
                    finishRemote(.failed(error.userMessage))
                    return
                }
            } catch {
                // Not reachable right now (backgrounded, offline): keep the request and retry. Nothing is approved.
            }
            try? await Task.sleep(for: .seconds(3))
        }
    }

    /// Cancels this device's request on the Mac (best effort) and forgets it.
    func cancelRemotePairing() {
        remoteTask?.cancel()
        remoteTask = nil
        pendingRemoteLink = nil
        let session = remoteSession
        remoteSession = nil
        pairingPhase = .idle
        guard let session, let appKey = RemotePairAppKeyStore.loadOrCreate() else { return }
        Task { [weak self] in
            guard let service = self?.clientService,
                  let (connection, peer) = try? await service.connectUnpaired(host: session.link.host, port: session.link.port) else { return }
            _ = try? await RemotePairClientProtocol.claim(
                io: RemotePairFrameIO(connection), peer: peer, requestID: session.requestID,
                expectedHostStableID: session.hostStableID, appKey: appKey, op: .cancel
            )
            await connection.close()
        }
    }

    private func finishRemote(_ phase: PairingPhase) {
        remoteSession = nil
        pairingPhase = phase
    }

    /// Joins with an offer that arrived inside an authenticated tailnet connection, and only keeps the pairing if
    /// the Mac is the same node this device proved its request or recovery to.
    private func completePairing(
        offerLink: String, expectedHostStableID: String, onSuccess: @escaping (StudioPairedHostInfo) -> Void
    ) async {
        ensureClientService()
        guard let service = clientService else { return }
        beginPairingBackgroundProtection()
        defer { endPairingBackgroundProtection() }
        let deviceName = PairingDeviceNameSanitizer.sanitize(UIDevice.current.name, fallback: "iPhone")
        do {
            let paired = try await service.pair(offerLink: offerLink, deviceName: deviceName, onAwaitingApproval: { _ in })
            guard paired.stableID == expectedHostStableID else {
                pairingPhase = .failed(RemotePairText.outcome(.identityMismatch))
                return
            }
            savePairedHost(paired)
            startHubEventLoop()
            onSuccess(paired)
        } catch {
            pairingPhase = .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }

    // MARK: Recovery kit

    /// From the in-app camera or typed by the person. Never from a URL handed over by the system.
    func receiveRecoveryInput(host: String, code: String) {
        guard let normalized = RecoveryCodeFormat.normalize(code),
              RemotePairRequestLink.isValidHost(host.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            pairingPhase = .failed("Mac 주소나 복구 코드 형식이 올바르지 않습니다.")
            return
        }
        pendingRecovery = RecoveryKitPayload(host: host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), code: normalized)
        pairingPhase = .confirmingRecovery(host: pendingRecovery!.host)
    }

    func receiveRecoveryQR(_ raw: String) {
        guard let payload = RecoveryKitPayload(qr: raw) else {
            pairingPhase = .failed("복구 키트의 QR이 아닙니다.")
            return
        }
        pendingRecovery = payload
        pairingPhase = .confirmingRecovery(host: payload.host)
    }

    /// Runs only after the person confirmed the destructive consequence on screen.
    func confirmRecovery() {
        guard let payload = pendingRecovery else { return }
        pendingRecovery = nil
        guard let appKey = RemotePairAppKeyStore.loadOrCreate() else {
            pairingPhase = .failed("이 기기의 요청 키를 만들지 못했습니다.")
            return
        }
        pairingPhase = .recovering
        remoteTask?.cancel()
        remoteTask = Task { [weak self] in
            guard let self else { return }
            defer { self.remoteTask = nil }
            self.ensureClientService()
            guard let service = self.clientService else { return }
            let deviceName = PairingDeviceNameSanitizer.sanitize(UIDevice.current.name, fallback: "iPhone")
            do {
                let (connection, peer) = try await service.connectUnpaired(host: payload.host, port: RemotePairConstants.port)
                let link: String
                do {
                    link = try await RemotePairClientProtocol.recover(
                        io: RemotePairFrameIO(connection), peer: peer, code: payload.code, appKey: appKey, deviceName: deviceName,
                        expectedHostStableID: payload.hostStableID
                    )
                } catch {
                    await connection.close()
                    throw error
                }
                await connection.close()
                await self.completePairing(offerLink: link, expectedHostStableID: peer.stableID) { [weak self] host in
                    self?.pairingPhase = .recovered(host)
                }
            } catch let error as RemotePairClientError {
                self.pairingPhase = .failed(error.userMessage)
            } catch let error as StudioClientPairingError {
                if case .needsTailscaleLogin = error {
                    self.pairingPhase = .failed("먼저 이 기기에서 Tailscale 계정에 로그인한 뒤 다시 복구하세요. Tailscale 로그인이 첫째 증명, 복구 코드가 둘째 증명입니다.")
                } else {
                    self.pairingPhase = .failed(error.localizedDescription)
                }
            } catch {
                self.pairingPhase = .failed(RemotePairClientError.wire("").userMessage)
            }
        }
    }

    func cancelPairing() {
        if remoteSession != nil || remoteTask != nil {
            cancelRemotePairing()
            return
        }
        pendingRecovery = nil
        pendingRemoteLink = nil
        pairingTask?.cancel()
        pairingTask = nil
        pendingOffer = nil
        endPairingBackgroundProtection()
        pairingPhase = .idle
    }

    func forgetPairedHost() async {
        hubEventTask?.cancel()
        hubEventTask = nil
        projects = []
        pairedHost = nil
        hubStreamState = .unpaired
        pairingPhase = .idle
        try? FileManager.default.removeItem(at: storageRoot.appendingPathComponent("paired-host.json"))
    }

    func logOutTailnet() async {
        await forgetPairedHost()
        try? await clientService?.logOutAndReset()
    }

    func makeTransport(projectId: String? = nil) -> TailnetStudioTransport {
        TailnetStudioTransport(projectId: projectId) { [weak self] in
            guard let self else { throw StudioClientPairingError.cancelled }
            return try await self.dialHubConnection()
        }
    }

    func makeDraftLoader() -> DraftSchemeHandler.Loader {
        let transport = makeTransport(projectId: nil)
        return { request in
            try await transport.execute(request, timeout: 15)
        }
    }

    func handleScenePhase(_ phase: ScenePhase) {
        switch phase {
        case .inactive:
            // Preserve Split View / Slide Over / Control Center transitions on iPad.
            return
        case .background:
            guard pairedHost != nil else { return }
            if case .awaitingApproval = pairingPhase { return }
            if case .connecting = pairingPhase { return }
            if remoteTask != nil { return }
            backgroundGraceTask?.cancel()
            backgroundGraceTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(15))
                guard !Task.isCancelled, let self else { return }
                await self.teardownForBackground()
            }
        case .active:
            backgroundGraceTask?.cancel()
            backgroundGraceTask = nil
            enqueueLifecycle { [weak self] in
                guard let self else { return }
                self.ensureClientService()
                let service = self.clientService
                if case .awaitingTailscaleLoginForRemote = self.pairingPhase {
                    await service?.start(authKey: nil)
                    if let ready = try? await service?.waitUntilRunning(timeoutSeconds: 8), ready {
                        self.resumePendingPairingAfterLoginIfNeeded()
                    }
                    return
                }
                if case .awaitingTailscaleLogin = self.pairingPhase {
                    await service?.start(authKey: nil)
                    if let ready = try? await service?.waitUntilRunning(timeoutSeconds: 8), ready {
                        self.resumePendingPairingAfterLoginIfNeeded()
                    }
                    return
                }
                guard self.pairedHost != nil else { return }
                await service?.start(authKey: nil)
                if self.hubEventTask == nil {
                    self.startHubEventLoop()
                }
            }
        @unknown default:
            break
        }
    }

    // MARK: Private Helpers

    private func enqueueLifecycle(_ operation: @escaping @MainActor () async -> Void) {
        let previous = lifecycleTask
        lifecycleTask = Task { @MainActor in
            await previous?.value
            await operation()
        }
    }

    private func teardownForBackground() async {
        hubEventTask?.cancel()
        hubEventTask = nil
        enqueueLifecycle { [weak self] in
            await self?.clientService?.stop()
        }
    }

    private func ensureClientService() {
        guard clientService == nil else { return }
        clientService = StudioTailnetClientService(
            nodeDirectory: storageRoot.appendingPathComponent("swiftail/node", isDirectory: true),
            hostname: hostname,
            onSnapshotChange: { [weak self] snapshot in
                Task { @MainActor in
                    guard let self else { return }
                    self.nodeSnapshot = snapshot
                    self.resumePendingPairingAfterLoginIfNeeded()
                }
            }
        )
    }

    private func dialHubConnection() async throws -> any ByteStreamConnection {
        ensureClientService()
        guard let clientService, let host = pairedHost else {
            throw StudioClientPairingError.nodeNotRunning("Not paired to a Mac yet.")
        }
        if !nodeSnapshot.state.isRunning {
            await clientService.start(authKey: nil)
            _ = try await clientService.waitUntilRunning(timeoutSeconds: 20)
        }
        return try await clientService.connect(to: host, port: StudioHubConstants.hubTailnetPort)
    }

    private func startHubEventLoop() {
        hubEventTask?.cancel()
        guard pairedHost != nil else {
            hubStreamState = .unpaired
            return
        }
        hubEventTask = Task { [weak self] in
            guard let self else { return }
            var attempt = 0
            while !Task.isCancelled, self.pairedHost != nil {
                if attempt == 0 {
                    self.hubStreamState = .connecting
                } else {
                    self.hubStreamState = .reconnecting(attempt: attempt)
                }
                do {
                    let conn = try await self.dialHubConnection()
                    let targetHost = self.pairedHost?.name ?? "Mac"
                    guard let url = URL(string: "https://design-studio.tailnet/v1/hub/events") else { break }
                    var req = URLRequest(url: url)
                    req.httpMethod = "GET"
                    req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                    let payload = try TailnetHTTPCodec.serializeRequest(req)
                    try await conn.write(Array(payload))

                    let (head, initial) = try await TailnetHTTPCodec.readResponseHead(from: conn)
                    guard (200 ..< 300).contains(head.statusCode) else {
                        await conn.abort()
                        throw TailnetHTTPError.malformedResponse
                    }

                    attempt = 0
                    self.hubStreamState = .connected

                    let liveness = HubWatchdog()
                    let stream = AsyncThrowingStream<UInt8, Error> { continuation in
                        let readTask = Task {
                            await TailnetHTTPCodec.streamDecodedBodyBytes(
                                head: head,
                                initial: initial,
                                from: conn,
                                continuation: continuation
                            )
                        }
                        let watchTask = Task {
                            while !Task.isCancelled {
                                try? await Task.sleep(for: .seconds(5))
                                if Task.isCancelled { break }
                                if liveness.age() > .seconds(35) {
                                    liveness.markTimedOut()
                                    readTask.cancel()
                                    break
                                }
                            }
                        }
                        continuation.onTermination = { _ in
                            watchTask.cancel()
                            readTask.cancel()
                        }
                    }

                    var lineBuf: [UInt8] = []
                    var acc = SSELineAccumulator()
                    for try await byte in stream {
                        if Task.isCancelled { break }
                        liveness.touch()
                        if byte == 0x0A {
                            let line = String(decoding: lineBuf, as: UTF8.self)
                            lineBuf.removeAll(keepingCapacity: true)
                            if let ev = acc.consume(line: line), ev.event == "hub_snapshot",
                               let envelope = try? JSONDecoder().decode(HubSSESnapshotEnvelope.self, from: Data(ev.data.utf8)) {
                                self.projects = envelope.projects
                                self.onProjectsUpdated?(envelope.projects, envelope.hostName.isEmpty ? targetHost : envelope.hostName)
                            }
                        } else {
                            lineBuf.append(byte)
                        }
                    }
                    if liveness.timedOut {
                        attempt += 1
                    } else if !Task.isCancelled {
                        attempt += 1
                    }
                } catch is CancellationError {
                    break
                } catch {
                    attempt += 1
                    if attempt == 1 {
                        self.hubStreamState = .reconnecting(attempt: 1)
                    }
                }

                guard !Task.isCancelled, self.pairedHost != nil else { break }
                let delay = min(8.0, pow(2.0, Double(min(attempt - 1, 3))))
                try? await Task.sleep(for: .seconds(delay))
            }
        }
    }

    private func activeOfferFromPhase() -> StudioOfferPreview? {
        switch pairingPhase {
        case .confirmingOffer(let offer), .awaitingTailscaleLogin(_, let offer):
            return offer
        default:
            return nil
        }
    }

    private func beginPairingBackgroundProtection() {
        UIApplication.shared.isIdleTimerDisabled = true
        if pairingBGTaskID == .invalid {
            pairingBGTaskID = UIApplication.shared.beginBackgroundTask(withName: "DesignStudioPairing") { [weak self] in
                Task { @MainActor in
                    self?.endPairingBackgroundProtection()
                }
            }
        }
    }

    private func endPairingBackgroundProtection() {
        UIApplication.shared.isIdleTimerDisabled = false
        if pairingBGTaskID != .invalid {
            UIApplication.shared.endBackgroundTask(pairingBGTaskID)
            pairingBGTaskID = .invalid
        }
    }

    private func savePairedHost(_ host: StudioPairedHostInfo) {
        pairedHost = host
        let path = storageRoot.appendingPathComponent("paired-host.json")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(host) {
            _ = FileManager.default.createFile(
                atPath: path.path,
                contents: data,
                attributes: [.posixPermissions: 0o600]
            )
        }
    }

    private static func loadPairedHost(from url: URL) -> StudioPairedHostInfo? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(StudioPairedHostInfo.self, from: data)
    }

    private static func loadOrCreateStableHostname(at url: URL) -> String {
        if let raw = try? String(contentsOf: url, encoding: .utf8) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        var buf = [UInt8](repeating: 0, count: 4)
        _ = SecRandomCopyBytes(kSecRandomDefault, 4, &buf)
        let suffix = buf.map { String(format: "%02x", $0) }.joined()
        let name = "design-studio-ios-\(suffix)"
        _ = FileManager.default.createFile(
            atPath: url.path,
            contents: Data(name.utf8),
            attributes: [.posixPermissions: 0o600]
        )
        return name
    }
}

private final class HubWatchdog: @unchecked Sendable {
    private let lock = NSLock()
    private var lastByteAt = ContinuousClock.now
    private(set) var timedOut = false

    func touch() { lock.withLock { lastByteAt = .now } }
    func markTimedOut() { lock.withLock { timedOut = true } }
    func age() -> Duration { lock.withLock { ContinuousClock.now - lastByteAt } }
}
#endif
