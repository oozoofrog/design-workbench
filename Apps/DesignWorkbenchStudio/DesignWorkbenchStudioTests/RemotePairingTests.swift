#if os(macOS)
import CryptoKit
import DesignWorkbenchSwiftailKit
import Foundation
import Testing
@testable import DesignWorkbenchStudio

// Remote pairing (request – RemoteSudo consent – claim) and recovery kit, against mocks only:
// in-memory secret store, temp directories, an in-memory duplex byte stream, a mock RemoteSudo and a mock hub.
// Case IDs (A/X/N) follow section 14 of the design document.

// MARK: - Fixtures

/// One direction of an in-memory stream. Reads wait for bytes or close; cancellation ends a wait.
private final class ByteQueue: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer: [UInt8] = []
    private var closed = false
    private var waiter: CheckedContinuation<Void, Never>?

    func push(_ bytes: [UInt8]) {
        let w = lock.withLock { () -> CheckedContinuation<Void, Never>? in
            guard !closed else { return nil }
            buffer += bytes
            defer { waiter = nil }
            return waiter
        }
        w?.resume()
    }

    func close() {
        let w = lock.withLock { () -> CheckedContinuation<Void, Never>? in
            closed = true
            defer { waiter = nil }
            return waiter
        }
        w?.resume()
    }

    private enum Take { case bytes([UInt8]), closed, empty }

    private func take(max: Int) -> Take {
        lock.withLock {
            if !buffer.isEmpty {
                let n = min(max, buffer.count)
                let out = Array(buffer.prefix(n))
                buffer.removeFirst(n)
                return .bytes(out)
            }
            return closed ? .closed : .empty
        }
    }

    private func park(_ c: CheckedContinuation<Void, Never>) {
        let resumeNow = lock.withLock { () -> Bool in
            if !buffer.isEmpty || closed { return true }
            waiter = c
            return false
        }
        if resumeNow { c.resume() }
    }

    func pop(max: Int) async -> [UInt8]? {
        while true {
            switch take(max: max) {
            case .bytes(let out): return out
            case .closed: return nil
            case .empty: break
            }
            if Task.isCancelled { return nil }
            await withTaskCancellationHandler {
                await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in park(c) }
            } onCancel: {
                self.close()
            }
        }
    }
}

private struct PipeEnd: ByteStreamConnection {
    let inbound: ByteQueue
    let outbound: ByteQueue
    func read(upTo maximumLength: Int) async throws -> [UInt8]? { await inbound.pop(max: maximumLength) }
    func write(_ bytes: [UInt8]) async throws { outbound.push(bytes) }
    func finishWriting() async throws { outbound.close() }
    func close() async { outbound.close(); inbound.close() }
    func abort() async { await close() }
}

private func makePipe() -> (client: PipeEnd, server: PipeEnd) {
    let a = ByteQueue(), b = ByteQueue()
    return (PipeEnd(inbound: a, outbound: b), PipeEnd(inbound: b, outbound: a))
}

private final class Clock: @unchecked Sendable {
    private let lock = NSLock()
    private var value = Date(timeIntervalSince1970: 1_800_000_000)
    var now: Date { lock.withLock { value } }
    func advance(_ seconds: TimeInterval) { lock.withLock { value = value.addingTimeInterval(seconds) } }
}

private actor MockHub: RemotePairHostEnvironment {
    var context: RemotePairHostContext? = RemotePairHostContext(
        hostID: "host-1", macName: "Studio Mac", stableID: "nHOST", fqdn: "studio-mac.example.ts.net"
    )
    var screenOfferOpen = false
    var claimOffersOpened = 0
    var claimOffersClosed = 0
    var peers: [StudioPairedPeerInfo] = []
    var removed: [String] = []
    var offerDelay: Duration = .zero
    var failRemoving: Set<String> = []
    static let offerLink = "design-workbench://pair#v=1&h=studio-mac.example.ts.net&secret-offer-token"

    func hostContext() async -> RemotePairHostContext? { context }
    func isScreenOfferOpen() async -> Bool { screenOfferOpen }
    func openClaimOffer() async throws -> String {
        claimOffersOpened += 1
        if offerDelay > .zero { try await Task.sleep(for: offerDelay) }
        return Self.offerLink
    }
    func closeClaimOffer() async { claimOffersClosed += 1 }
    func pairedPeers() async -> [StudioPairedPeerInfo] { peers }
    func removePairedPeer(stableID: String) async throws {
        if failRemoving.contains(stableID) { throw TestFailure("remove failed") }
        removed.append(stableID)
        peers.removeAll { $0.stableID == stableID }
    }

    func setContext(_ value: RemotePairHostContext?) { context = value }
    func setScreenOfferOpen(_ value: Bool) { screenOfferOpen = value }
    func setPeers(_ value: [StudioPairedPeerInfo]) { peers = value }
    func setOfferDelay(_ value: Duration) { offerDelay = value }
    func setFailRemoving(_ value: Set<String>) { failRemoving = value }
}

/// RemoteSudo stand-in. `decision` is what the owner does on the iPhone.
private final class MockConsent: RemotePairConsentProvider, @unchecked Sendable {
    enum Decision { case approve, deny, unavailable, timeout, wait }
    private let lock = NSLock()
    var approvers: [RemotePairApproverDevice]
    var listFails = false
    var decision: Decision = .approve
    var consumeFails = false
    private(set) var authorizeCalls: [(digest: String, summary: String, approver: RemotePairApproverDevice, confirmation: RemotePairConfirmationCommitment)] = []
    private(set) var consumed: [String] = []
    private(set) var authorizeCancelled = false

    init(approvers: [RemotePairApproverDevice]) { self.approvers = approvers }

    func listApprovers() async throws(RemotePairConsentError) -> [RemotePairApproverDevice] {
        if lock.withLock({ listFails }) { throw .unavailable("daemon_not_running") }
        return lock.withLock { approvers }
    }

    func authorize(
        parametersDigest: String, summary: String, approver: RemotePairApproverDevice,
        confirmation: RemotePairConfirmationCommitment
    ) async throws(RemotePairConsentError) -> RemotePairConsentLease {
        let decision = lock.withLock { () -> Decision in
            authorizeCalls.append((parametersDigest, summary, approver, confirmation))
            return self.decision
        }
        switch decision {
        case .approve:
            return RemotePairConsentLease(
                leaseID: "lease-\(UUID().uuidString)", parametersDigest: parametersDigest,
                expiresAt: Date(timeIntervalSince1970: 1_800_000_000).addingTimeInterval(300),
                approverDeviceID: approver.deviceID, approverKeySHA256: approver.keySHA256,
                approverName: approver.deviceName, authMethod: "remote_ios_device_key"
            )
        case .deny: throw .denied(code: "approval_denied")
        case .unavailable: throw .unavailable("approval_unavailable")
        case .timeout: throw .timedOut
        case .wait:
            do {
                try await Task.sleep(for: .seconds(30))
            } catch {
                lock.withLock { authorizeCancelled = true }
                throw .cancelled
            }
            throw .timedOut
        }
    }

    func consume(_ lease: RemotePairConsentLease) async throws(RemotePairConsentError) {
        if lock.withLock({ consumeFails }) { throw .unavailable("lease_spent") }
        lock.withLock { consumed.append(lease.leaseID) }
    }

    var calls: Int { lock.withLock { authorizeCalls.count } }
    var lastSummary: String? { lock.withLock { authorizeCalls.last?.summary } }
    var lastDigest: String? { lock.withLock { authorizeCalls.last?.digest } }
    var lastConfirmation: RemotePairConfirmationCommitment? { lock.withLock { authorizeCalls.last?.confirmation } }
    var wasCancelled: Bool { lock.withLock { authorizeCancelled } }
    var consumedCount: Int { lock.withLock { consumed.count } }
}

private let approverDevice = RemotePairApproverDevice(
    deviceID: "2B1E0C1A-0000-4000-8000-000000000001", deviceName: "Owner iPhone",
    keySHA256: String(repeating: "ab", count: 32)
)

private let requesterOnHost = StudioRemotePeerIdentity(
    stableID: "nPHONE", nodeName: "owner-iphone", loginName: "owner@example.com",
    remoteAddress: "100.64.0.2", remotePort: 50_123, localAddress: "100.64.0.1", localPort: 4749, localStableID: "nHOST"
)
private let hostOnRequester = StudioRemotePeerIdentity(
    stableID: "nHOST", nodeName: "studio-mac", loginName: "owner@example.com",
    remoteAddress: "100.64.0.1", remotePort: 4749, localAddress: "100.64.0.2", localPort: 50_123, localStableID: "nPHONE"
)

private func peers(for requester: StudioRemotePeerIdentity) -> (onHost: StudioRemotePeerIdentity, onRequester: StudioRemotePeerIdentity) {
    let onHost = requester
    var onRequester = hostOnRequester
    onRequester.localStableID = requester.stableID
    return (onHost, onRequester)
}

private final class Harness: @unchecked Sendable {
    let dir: URL
    let secrets: InMemoryRemotePairSecretStore
    let settingsStore: RemotePairSettingsStore
    let kitStore: RecoveryKitStore
    let audit: RemotePairAuditLog
    let notifier = RecordingRemotePairNotifier()
    let hub = MockHub()
    let consent = MockConsent(approvers: [approverDevice])
    let clock = Clock()
    let host: RemotePairingHost
    let appKey = SoftwareRemotePairAppKey()

    init(enabled: Bool = true, secrets: InMemoryRemotePairSecretStore = InMemoryRemotePairSecretStore()) {
        self.secrets = secrets
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("remote-pair-tests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        settingsStore = RemotePairSettingsStore(fileURL: dir.appendingPathComponent("settings.json"), secrets: secrets)
        kitStore = RecoveryKitStore(secrets: secrets)
        audit = RemotePairAuditLog(fileURL: dir.appendingPathComponent("audit.jsonl"))
        if enabled {
            var settings = RemotePairSettings.off
            settings.remoteApprovalEnabled = true
            settings.approver = RemotePairPinnedApprover(
                deviceID: approverDevice.deviceID, deviceName: approverDevice.deviceName,
                keySHA256: approverDevice.keySHA256, pinnedAt: Date(timeIntervalSince1970: 1_799_000_000)
            )
            _ = settingsStore.save(settings)
        }
        let clock = self.clock
        host = RemotePairingHost(
            environment: hub, consent: consent, settingsStore: settingsStore, kitStore: kitStore,
            audit: audit, notifier: notifier, now: { clock.now }
        )
    }

    deinit { try? FileManager.default.removeItem(at: dir) }

    /// Runs one client session against `host.handle` over a fresh pipe.
    func session<T: Sendable>(
        as requester: StudioRemotePeerIdentity = requesterOnHost,
        _ body: @Sendable (RemotePairFrameIO, StudioRemotePeerIdentity) async throws -> T
    ) async throws -> T {
        let (client, server) = makePipe()
        let pair = peers(for: requester)
        let host = self.host
        let serverTask = Task { await host.handle(server, peer: pair.onHost) }
        defer { serverTask.cancel() }
        do {
            let result = try await body(RemotePairFrameIO(client, timeout: 5), pair.onRequester)
            await client.close()
            await serverTask.value
            return result
        } catch {
            await client.close()
            await serverTask.value
            throw error
        }
    }

    func openWindow() async throws -> String {
        guard case .opened(let window) = await host.openWindow(source: "test") else {
            throw TestFailure("window refused")
        }
        return window.windowID
    }

    func request(windowID: String, as requester: StudioRemotePeerIdentity = requesterOnHost, key: (any RemotePairAppKey)? = nil, pin: String? = nil) async throws -> RemotePairRequestOutcome {
        let key = key ?? appKey
        return try await session(as: requester) { io, peer in
            try await RemotePairClientProtocol.request(
                io: io, peer: peer, windowID: windowID, appKey: key, deviceName: "Travel iPhone", expectedHostStableID: pin
            )
        }
    }

    func claim(_ outcome: RemotePairRequestOutcome, as requester: StudioRemotePeerIdentity = requesterOnHost, key: (any RemotePairAppKey)? = nil, op: RemotePairOp = .claim) async throws -> (status: RemotePairStatus, offerLink: String?) {
        let key = key ?? appKey
        return try await session(as: requester) { io, peer in
            try await RemotePairClientProtocol.claim(
                io: io, peer: peer, requestID: outcome.requestID, expectedHostStableID: outcome.hostStableID, appKey: key, op: op
            )
        }
    }

    func recover(code: String, as requester: StudioRemotePeerIdentity = requesterOnHost, pin: String? = nil) async throws -> String {
        let key = appKey
        return try await session(as: requester) { io, peer in
            try await RemotePairClientProtocol.recover(
                io: io, peer: peer, code: code, appKey: key, deviceName: "Travel iPhone", expectedHostStableID: pin
            )
        }
    }

    /// Waits until the consent task has left `awaiting_consent`.
    func settle() async throws -> String {
        for _ in 0 ..< 200 {
            let state = await host.publicStatus().request?.state
            if let state, state != "awaiting_consent" { return state }
            try await Task.sleep(for: .milliseconds(10))
        }
        return await host.publicStatus().request?.state ?? "none"
    }

    func approval(stableID: String = "nPHONE") -> StudioPairingApprovalRequest {
        StudioPairingApprovalRequest(
            id: UUID(), stableID: stableID, deviceName: "Travel iPhone", nodeName: "owner-iphone",
            loginName: "owner@example.com", confirmationCode: "000000"
        )
    }

    func peer(_ id: String) -> StudioPairedPeerInfo {
        StudioPairedPeerInfo(stableID: id, deviceName: "Device \(id)", nodeName: id, loginName: "owner@example.com", pairedAt: clock.now)
    }

    func auditText() -> String { (try? String(contentsOf: audit.fileURL, encoding: .utf8)) ?? "" }
}

private struct TestFailure: Error, CustomStringConvertible {
    var description: String
    init(_ description: String) { self.description = description }
}

private func status(of error: any Error) -> RemotePairStatus? {
    if case .status(let status) = error as? RemotePairClientError { return status }
    return nil
}

// MARK: - Pure pieces

@Suite struct RemotePairingFormatTests {
    @Test func requestLinkRoundTripsAndRejectsForeignInput() throws {
        let link = RemotePairRequestLink(host: "studio-mac.example.ts.net", windowID: UUID().uuidString.lowercased())
        let parsed = try #require(RemotePairRequestLink(link: link.url.absoluteString))
        #expect(parsed == link)
        #expect(RemotePairRequestLink.isRemotePairLink(link.url.absoluteString))
        #expect(RemotePairRequestLink(link: "design-workbench://pair#v=1&h=x") == nil)
        #expect(RemotePairRequestLink(link: "https://evil.example/remote-pair#v=1&h=a.ts.net&p=4749&w=abc") == nil)
        #expect(RemotePairRequestLink(link: "design-workbench://remote-pair#v=1&h=a b&p=4749&w=\(UUID().uuidString)") == nil)
        #expect(RemotePairRequestLink(link: "design-workbench://remote-pair#v=2&h=a.ts.net&p=4749&w=\(UUID().uuidString)") == nil)
    }

    @Test func incomingRouteNeverTreatsRequestLinkAsOffer() {
        let link = RemotePairRequestLink(host: "studio-mac.example.ts.net", windowID: UUID().uuidString.lowercased())
        if case .remotePairRequest = StudioIncomingRoute.classify(link.url.absoluteString) {} else {
            Issue.record("request link should route to remote pairing")
        }
    }

    @Test func recoveryCodeFormatAndQR() throws {
        let code = RecoveryCodeFormat.generate()
        #expect(code.count == 26)
        let typed = RecoveryCodeFormat.grouped(code).lowercased()
        #expect(RecoveryCodeFormat.normalize(typed) == code)
        #expect(RecoveryCodeFormat.normalize("short") == nil)
        let payload = RecoveryKitPayload(host: "studio-mac.example.ts.net", code: code)
        #expect(RecoveryKitPayload(qr: payload.qrString) == payload)
        let pinned = RecoveryKitPayload(host: "studio-mac.example.ts.net", code: code, hostStableID: "nHOSTabc123CNTRL")
        #expect(RecoveryKitPayload(qr: pinned.qrString) == pinned)
        #expect(RecoveryKitPayload(qr: pinned.qrString + "%20") == nil)
        let link = RemotePairRequestLink(host: "studio-mac.example.ts.net", windowID: UUID().uuidString.lowercased(), hostStableID: "nHOST1")
        #expect(RemotePairRequestLink(link: link.url.absoluteString) == link)
        #expect(RecoveryKitPayload(qr: "design-workbench-recovery:v1?h=bad host&c=\(code)") == nil)
    }

    @Test func settingsMissingTamperedOrUnknownReadAsOff() throws { // N8, N19
        let harness = Harness(enabled: true)
        #expect(harness.settingsStore.load().isRemoteApprovalUsable)

        let missing = RemotePairSettingsStore(fileURL: harness.dir.appendingPathComponent("none.json"), secrets: harness.secrets)
        #expect(missing.load() == .off)

        // Tamper: flip a stored field without the integrity key.
        var raw = try String(contentsOf: harness.settingsStore.fileURL, encoding: .utf8)
        raw = raw.replacingOccurrences(of: "Owner iPhone", with: "Other iPhone")
        try raw.write(to: harness.settingsStore.fileURL, atomically: true, encoding: .utf8)
        #expect(harness.settingsStore.load() == .off)

        // Unknown version, even with a valid tag.
        var future = RemotePairSettings.off
        future.version = 99
        future.remoteApprovalEnabled = true
        future.approver = RemotePairPinnedApprover(deviceID: "X", deviceName: "X", keySHA256: "00", pinnedAt: Date())
        _ = harness.settingsStore.save(future)
        #expect(harness.settingsStore.load().isRemoteApprovalUsable == false)

        // Key lost (another Mac, wiped Keychain): off.
        _ = harness.settingsStore.save({ var s = RemotePairSettings.off; s.remoteApprovalEnabled = true; return s }())
        _ = harness.secrets.delete(RemotePairSettingsStore.tagKeyAccount)
        #expect(harness.settingsStore.load() == .off)
    }

    @Test func ownerSetupPinsOnePhoneWithoutPairing() async throws {
        let h = Harness(enabled: false)
        let before = await h.host.currentSettings()
        #expect(await h.host.applyOwnerApproval(approverDevice, ifUnchanged: before))
        #expect(h.settingsStore.load().approver?.keySHA256 == approverDevice.keySHA256)
        #expect(await h.host.publicStatus().window == nil)
        #expect(h.consent.consumedCount == 0)
        var other = approverDevice
        other.keySHA256 = String(repeating: "cf", count: 32)
        #expect(await !h.host.applyOwnerApproval(other, ifUnchanged: before))
        let pinned = await h.host.currentSettings()
        #expect(await !h.host.applyOwnerApproval(other, ifUnchanged: pinned))
        let id = try await h.openWindow()
        let intent = try await h.request(windowID: id)
        #expect(try await h.settle() == "approved")
        #expect(try await h.claim(intent).status == .approved)
        #expect(await h.host.preApprove(h.approval()) == true)
        #expect(h.consent.consumedCount == 1)
    }

    @Test func setupChecksScopeSignatureExpiryAndResponse() throws {
        let now = Date()
        let context = RemotePairHostContext(hostID: "m", macName: "test", stableID: "nMAC", fqdn: "a.ts.net")
        let request = RemoteSudoConsentClient.setupRequest(for: context)
        let action = try #require(request.authorizeAction)
        #expect(action.parametersDigest != RemoteSudoConsentClient.setupRequest(for: context).authorizeAction?.parametersDigest)
        var reply = RemoteSudoConsentClient.Response(
            id: request.id, ok: true,
            actionAuthorized: .init(leaseId: UUID().uuidString, kind: action.kind, subject: action.subject,
                operation: action.operation, parametersDigest: action.parametersDigest, expiresAt: now.addingTimeInterval(119),
                remainingUses: 1, authMethod: "remote_ios_device_key", approvedByDevice: approverDevice.deviceName,
                approvedByDeviceID: approverDevice.deviceID, approvedByDeviceKeySHA256: approverDevice.keySHA256))
        #expect(try RemoteSudoConsentClient.setupDevice(response: reply, request: request, now: now) == approverDevice)
        #expect(throws: RemotePairConsentError.self) {
            try RemoteSudoConsentClient.setupDevice(response: reply, request: request, now: now.addingTimeInterval(121))
        }
        reply.actionAuthorized?.operation = "approve_pairing"
        #expect(throws: RemotePairConsentError.self) {
            try RemoteSudoConsentClient.setupDevice(response: reply, request: request, now: now)
        }
        reply.actionAuthorized?.operation = action.operation
        reply.actionAuthorized?.authMethod = "local"
        #expect(throws: RemotePairConsentError.self) {
            try RemoteSudoConsentClient.setupDevice(response: reply, request: request, now: now)
        }
    }

    @Test func consentLeaseValidationFailsClosed() throws { // N18, X13
        let approver = approverDevice
        let request = RemoteSudoConsentClient.Request(
            id: "REQ-1", method: "authorize_action",
            authorizeAction: .init(
                summary: "s", parametersDigest: "digest-1", requiredApproverDeviceID: approver.deviceID,
                confirmationSalt: "00", confirmationCommitment: "00"
            )
        )
        func response(
            id: String = "REQ-1", digest: String? = "digest-1", uses: Int = 1, method: String = "remote_ios_device_key",
            deviceID: String? = approverDevice.deviceID, keyHash: String? = approverDevice.keySHA256, operation: String = "approve_pairing"
        ) -> RemoteSudoConsentClient.Response {
            RemoteSudoConsentClient.Response(
                id: id, ok: true,
                actionAuthorized: .init(
                    leaseId: "lease-1", kind: "agent_tool", subject: "design-studio", operation: operation,
                    parametersDigest: digest, expiresAt: Date().addingTimeInterval(300), remainingUses: uses,
                    authMethod: method, approvedByDevice: "Owner iPhone", approvedByDeviceID: deviceID,
                    approvedByDeviceKeySHA256: keyHash
                )
            )
        }
        let ok = try RemoteSudoConsentClient.lease(from: response(), request: request, approver: approver)
        #expect(ok.leaseID == "lease-1")

        let bad: [RemoteSudoConsentClient.Response] = [
            response(id: "REQ-2"),
            response(digest: "digest-2"),
            response(digest: nil),
            response(uses: 2),
            response(method: "cached_session"),
            response(method: "remote_watch"),
            response(method: "local_touch_id"),
            response(deviceID: "2B1E0C1A-0000-4000-8000-000000000002"),
            response(deviceID: nil),
            response(keyHash: String(repeating: "cd", count: 32)),
            response(operation: "approve_everything"),
        ]
        for candidate in bad {
            #expect(throws: RemotePairConsentError.self) {
                try RemoteSudoConsentClient.lease(from: candidate, request: request, approver: approver)
            }
        }
        let denied = RemoteSudoConsentClient.Response(id: "REQ-1", ok: false, error: .init(error: "approval_denied"))
        #expect(throws: RemotePairConsentError.denied(code: "approval_denied")) {
            try RemoteSudoConsentClient.lease(from: denied, request: request, approver: approver)
        }
    }
}

// MARK: - Request, consent, claim

@Suite(.serialized) struct RemotePairingHostTests {
    @Test func approvedRequestPairsOnceAndSpendsTheLease() async throws { // A1, X8
        let h = Harness()
        let windowID = try await h.openWindow()
        let outcome = try await h.request(windowID: windowID)
        #expect(try await h.settle() == "approved")

        // The approver sees the same confirmation number the requester shows (SAS agreement).
        // Stage 3: RemoteSudo gets a salted commitment to the requester's number, and its summary has no number.
        let summary = try #require(h.consent.lastSummary)
        let code = outcome.confirmationCode
        #expect(!summary.contains(code) && !summary.contains("\(code.prefix(3)) \(code.suffix(3))"))
        #expect(summary.contains("Studio Mac") && summary.contains("Travel iPhone") && summary.contains("1회"))
        let confirmation = try #require(h.consent.lastConfirmation)
        #expect(confirmation.salt.count == 32)
        #expect(confirmation == RemotePairConfirmationCommitment(number: code, salt: confirmation.salt))
        #expect(confirmation != RemotePairConfirmationCommitment(number: "000000", salt: confirmation.salt))
        #expect(h.consent.calls == 1)

        let claim = try await h.claim(outcome)
        #expect(claim.status == .approved)
        #expect(claim.offerLink == MockHub.offerLink)

        // Swiftail asks: only the claimant is pre-approved, and the lease is spent first.
        #expect(await h.host.preApprove(h.approval(stableID: "nOTHER")) == nil) // X6
        #expect(await h.host.preApprove(h.approval()) == true)
        #expect(h.consent.consumedCount == 1)
        #expect(await h.host.preApprove(h.approval()) == nil) // replay: no second approval

        await h.host.peersChanged([h.peer("nPHONE")])
        #expect(await h.host.publicStatus().request?.state == "paired")
        #expect(await h.host.publicStatus().window == nil)

        // Replayed claim after pairing: no new offer.
        let again = try await h.claim(outcome)
        #expect(again.status == .paired)
        #expect(again.offerLink == nil)
        #expect(await h.hub.claimOffersOpened == 1)
    }

    @Test func consentDigestBindsTheRequest() async throws {
        let h = Harness()
        let first = try await h.request(windowID: try await h.openWindow())
        _ = try await h.settle()
        let digest1 = try #require(h.consent.lastDigest)
        _ = try await h.claim(first, op: .cancel)
        let h2 = Harness()
        _ = try await h2.request(windowID: try await h2.openWindow())
        _ = try await h2.settle()
        #expect(digest1 != h2.consent.lastDigest)
        #expect(digest1.count == 64)
    }

    @Test func deniedRequestStaysDenied() async throws { // A4
        let h = Harness()
        h.consent.decision = .deny
        let outcome = try await h.request(windowID: try await h.openWindow())
        #expect(try await h.settle() == "denied")
        #expect(try await h.claim(outcome).status == .denied)
        #expect(await h.host.preApprove(h.approval()) == nil)
        #expect(await h.hub.claimOffersOpened == 0)
    }

    @Test func requesterCancelStopsTheApprovalRequest() async throws { // A5
        let h = Harness()
        h.consent.decision = .wait
        let outcome = try await h.request(windowID: try await h.openWindow())
        try await Task.sleep(for: .milliseconds(50))
        let cancelled = try await h.claim(outcome, op: .cancel)
        #expect(cancelled.status == .cancelledByRequester)
        try await Task.sleep(for: .milliseconds(100))
        #expect(h.consent.wasCancelled)
        #expect(try await h.claim(outcome).status == .cancelledByRequester)
    }

    @Test func macCancelEndsWindowAndRequest() async throws { // A6
        let h = Harness()
        h.consent.decision = .wait
        let outcome = try await h.request(windowID: try await h.openWindow())
        await h.host.cancelAll(source: "cli")
        #expect(try await h.claim(outcome).status == .cancelledByMac)
        #expect(await h.host.publicStatus().window == nil)
        // A local QR also wins over a remote request.
        let h2 = Harness()
        h2.consent.decision = .wait
        let o2 = try await h2.request(windowID: try await h2.openWindow())
        await h2.host.yieldToLocalOffer()
        #expect(try await h2.claim(o2).status == .cancelledByMac)
    }

    @Test func secondRequestIsBusyAndWindowLimitHolds() async throws { // X17
        let h = Harness()
        h.consent.decision = .wait
        let windowID = try await h.openWindow()
        let first = try await h.request(windowID: windowID)
        var other = requesterOnHost
        other.stableID = "nOTHER"
        await #expect(throws: RemotePairClientError.status(.busy)) {
            _ = try await h.request(windowID: windowID, as: other, key: SoftwareRemotePairAppKey())
        }
        _ = try await h.claim(first, op: .cancel)

        h.consent.decision = .deny
        let h2 = Harness()
        h2.consent.decision = .deny
        let w2 = try await h2.openWindow()
        for _ in 0 ..< RemotePairConstants.maxRequestsPerWindow {
            _ = try await h2.request(windowID: w2)
            _ = try await h2.settle()
        }
        await #expect(throws: RemotePairClientError.status(.busy)) {
            _ = try await h2.request(windowID: w2)
        }
    }

    @Test func claimFromAnotherNodeOrKeyIsRejected() async throws { // X4, X5
        let h = Harness()
        let outcome = try await h.request(windowID: try await h.openWindow())
        #expect(try await h.settle() == "approved")
        var other = requesterOnHost
        other.stableID = "nOTHER"
        await #expect(throws: RemotePairClientError.status(.identityMismatch)) {
            _ = try await h.claim(outcome, as: other)
        }
        await #expect(throws: RemotePairClientError.status(.identityMismatch)) {
            _ = try await h.claim(outcome, key: SoftwareRemotePairAppKey())
        }
        #expect(await h.hub.claimOffersOpened == 0)
        // The genuine claimant still can.
        #expect(try await h.claim(outcome).status == .approved)
    }

    @Test func expiredRequestCannotBeClaimed() async throws { // N10
        let h = Harness()
        let outcome = try await h.request(windowID: try await h.openWindow())
        _ = try await h.settle()
        h.clock.advance(RemotePairConstants.claimLifetime + 1)
        #expect(try await h.claim(outcome).status == .expired)
        #expect(await h.hub.claimOffersOpened == 0)
    }

    @Test func approvedButLatePairingIsRefused() async throws {
        let h = Harness()
        let outcome = try await h.request(windowID: try await h.openWindow())
        _ = try await h.settle()
        #expect(try await h.claim(outcome).status == .approved)
        h.clock.advance(RemotePairConstants.claimLifetime + 1)
        #expect(await h.host.preApprove(h.approval()) == false)
        #expect(h.consent.consumedCount == 0)
    }

    @Test func leaseThatCannotBeSpentRefusesPairing() async throws {
        let h = Harness()
        h.consent.consumeFails = true
        let outcome = try await h.request(windowID: try await h.openWindow())
        _ = try await h.settle()
        #expect(try await h.claim(outcome).status == .approved)
        #expect(await h.host.preApprove(h.approval()) == false)
        try await Task.sleep(for: .milliseconds(50))
        #expect(await h.hub.claimOffersClosed == 1)
    }

    @Test func changedApproverTurnsRemoteApprovalOff() async throws { // N2
        let h = Harness()
        h.consent.approvers = [RemotePairApproverDevice(
            deviceID: approverDevice.deviceID, deviceName: approverDevice.deviceName, keySHA256: String(repeating: "cd", count: 32)
        )]
        let outcome = try await h.request(windowID: try await h.openWindow())
        #expect(try await h.settle() == RemotePairStatus.unavailable.rawValue)
        #expect(h.consent.calls == 0)
        #expect(h.settingsStore.load().remoteApprovalEnabled == false)
        #expect(h.notifier.all.contains { $0.1.contains("원격 승인을 껐습니다") })
        #expect(try await h.claim(outcome).status == .unavailable)

        let h2 = Harness()
        h2.consent.approvers = []
        _ = try await h2.request(windowID: try await h2.openWindow())
        #expect(try await h2.settle() == RemotePairStatus.unavailable.rawValue)
        #expect(h2.settingsStore.load().remoteApprovalEnabled == false)
    }

    @Test func remoteSudoUnavailableOrTimedOutIsNotApproval() async throws { // N4, N6
        for (decision, expected) in [(MockConsent.Decision.unavailable, RemotePairStatus.unavailable), (.timeout, .expired)] {
            let h = Harness()
            h.consent.decision = decision
            let outcome = try await h.request(windowID: try await h.openWindow())
            #expect(try await h.settle() == expected.rawValue)
            #expect(try await h.claim(outcome).status == expected)
        }
        let h = Harness()
        h.consent.listFails = true
        _ = try await h.request(windowID: try await h.openWindow())
        #expect(try await h.settle() == RemotePairStatus.unavailable.rawValue)
        #expect(h.settingsStore.load().remoteApprovalEnabled) // a down daemon does not change settings
    }

    @Test func windowRefusedWhenOffOrNodeNotReady() async throws { // N1, N13, N5
        let off = Harness(enabled: false)
        #expect(await off.host.openWindow(source: "cli") == .refused("remote_approval_unavailable"))
        #expect(await off.host.shouldListen() == false)

        let h = Harness()
        await h.hub.setContext(nil)
        #expect(await h.host.openWindow(source: "cli") == .refused("mac_node_needs_login"))
    }

    @Test func requestNeedsTheOpenWindow() async throws {
        let h = Harness()
        await #expect(throws: RemotePairClientError.status(.windowClosed)) {
            _ = try await h.request(windowID: UUID().uuidString.lowercased())
        }
        let windowID = try await h.openWindow()
        h.clock.advance(RemotePairConstants.windowLifetime + 1)
        await #expect(throws: RemotePairClientError.status(.windowClosed)) {
            _ = try await h.request(windowID: windowID)
        }
        let off = Harness(enabled: false)
        await #expect(throws: RemotePairClientError.status(.remoteApprovalOff)) {
            _ = try await off.request(windowID: windowID)
        }
    }

    @Test func screenOfferMakesRemoteRequestsWait() async throws {
        let h = Harness()
        let windowID = try await h.openWindow()
        await h.hub.setScreenOfferOpen(true)
        await #expect(throws: RemotePairClientError.status(.busy)) {
            _ = try await h.request(windowID: windowID)
        }
    }

    @Test func turningOffDropsPendingRequests() async throws {
        let h = Harness()
        let outcome = try await h.request(windowID: try await h.openWindow())
        _ = try await h.settle()
        #expect(await h.host.applySettings(.off, event: "remote_approval_disabled"))
        #expect(try await h.claim(outcome).status == .remoteApprovalOff)
        #expect(await h.host.preApprove(h.approval()) == false)
    }

    @Test func publicStatusAndAuditCarryNoSecrets() async throws { // A10, A11
        let h = Harness()
        let outcome = try await h.request(windowID: try await h.openWindow())
        _ = try await h.settle()
        _ = try await h.claim(outcome)
        _ = await h.host.preApprove(h.approval())
        await h.host.peersChanged([h.peer("nPHONE")])
        let status = String(decoding: try JSONEncoder().encode(await h.host.publicStatus()), as: UTF8.self)
        let audit = h.auditText()
        for text in [status, audit] {
            #expect(!text.contains(outcome.confirmationCode))
            #expect(!text.contains("secret-offer-token"))
        }
        #expect(!status.contains("lease-"))
        #expect(audit.contains("lease-")) // lease IDs belong in the audit log only
        for (_, body) in h.notifier.all {
            #expect(!body.contains(outcome.confirmationCode))
            #expect(!body.contains("secret-offer-token"))
        }
    }
}

// MARK: - Recovery kit

@Suite(.serialized) struct RemotePairingRecoveryTests {
    @Test func recoveryPairsAndInvalidatesEverythingElse() async throws { // A9
        let h = Harness()
        await h.hub.setPeers([h.peer("nOLD1"), h.peer("nOLD2")])
        let kit = try #require(await h.host.createRecoveryKit(validForDays: 30))
        #expect(kit.codes.count == 2)
        #expect(await h.host.shouldListen())

        let link = try await h.recover(code: RecoveryCodeFormat.grouped(kit.codes[1]).lowercased())
        #expect(link == MockHub.offerLink)
        #expect(await h.host.preApprove(h.approval(stableID: "nOTHER")) == nil)
        #expect(await h.host.preApprove(h.approval()) == true)

        await h.hub.setPeers([h.peer("nOLD1"), h.peer("nOLD2"), h.peer("nPHONE")])
        await h.host.peersChanged(await h.hub.pairedPeers())

        #expect(h.kitStore.load() == nil) // both codes gone at once
        #expect(h.settingsStore.load() == .off) // remote approval off, approver cleared
        #expect(Set(await h.hub.removed) == ["nOLD1", "nOLD2"])
        #expect(await h.hub.pairedPeers().map(\.stableID) == ["nPHONE"])
        #expect(await h.host.shouldListen() == false)

        // The other code no longer works.
        await #expect(throws: RemotePairClientError.status(.recoveryUnavailable)) {
            _ = try await h.recover(code: kit.codes[0])
        }
        let text = h.auditText()
        #expect(!text.contains(kit.codes[0]) && !text.contains(kit.codes[1]))
    }

    @Test func wrongOrExpiredCodeIsRejected() async throws { // N14
        let h = Harness()
        let kit = try #require(await h.host.createRecoveryKit(validForDays: 1))
        await #expect(throws: RemotePairClientError.status(.recoveryRejected)) {
            _ = try await h.recover(code: RecoveryCodeFormat.generate())
        }
        h.clock.advance(86_400 + 1)
        await #expect(throws: RemotePairClientError.status(.recoveryUnavailable)) {
            _ = try await h.recover(code: kit.codes[0])
        }
        #expect(await h.hub.claimOffersOpened == 0)
    }

    @Test func repeatedFailuresLockRecovery() async throws { // N15
        let h = Harness()
        let kit = try #require(await h.host.createRecoveryKit(validForDays: 30))
        for _ in 0 ..< 5 {
            await #expect(throws: RemotePairClientError.status(.recoveryRejected)) {
                _ = try await h.recover(code: RecoveryCodeFormat.generate())
            }
        }
        await #expect(throws: RemotePairClientError.status(.recoveryLocked)) {
            _ = try await h.recover(code: kit.codes[0])
        }
        // Another node is still limited by the global count, not this node's.
        var other = requesterOnHost
        other.stableID = "nOTHER"
        let link = try await h.recover(code: kit.codes[0], as: other)
        #expect(link == MockHub.offerLink)
        // After ten minutes the node may try again.
        let h2 = Harness()
        let kit2 = try #require(await h2.host.createRecoveryKit(validForDays: 30))
        for _ in 0 ..< 5 { _ = try? await h2.recover(code: RecoveryCodeFormat.generate()) }
        h2.clock.advance(601)
        #expect(try await h2.recover(code: kit2.codes[0]) == MockHub.offerLink)
    }

    @Test func globalFailureLimitLocksForAnHour() async throws {
        let h = Harness()
        let kit = try #require(await h.host.createRecoveryKit(validForDays: 30))
        for index in 0 ..< 20 {
            var node = requesterOnHost
            node.stableID = "nATTACK\(index)"
            _ = try? await h.recover(code: RecoveryCodeFormat.generate(), as: node)
        }
        await #expect(throws: RemotePairClientError.status(.recoveryLocked)) {
            _ = try await h.recover(code: kit.codes[0])
        }
        h.clock.advance(3601)
        #expect(try await h.recover(code: kit.codes[0]) == MockHub.offerLink)
    }

    @Test func unfinishedRecoveryKeepsCodes() async throws { // N16
        let h = Harness()
        let kit = try #require(await h.host.createRecoveryKit(validForDays: 30))
        _ = try await h.recover(code: kit.codes[0])
        h.clock.advance(TimeInterval(RemotePairConstants.claimOfferLifetimeSeconds + 31))
        await h.host.tick()
        #expect(await h.host.preApprove(h.approval()) == nil)
        #expect(h.kitStore.load()?.verifiers.count == 2)
        #expect(try await h.recover(code: kit.codes[0]) == MockHub.offerLink)
    }

    @Test func listenerStaysClosedWithNothingConfigured() async throws { // N17
        let h = Harness(enabled: false)
        #expect(await h.host.shouldListen() == false)
        await #expect(throws: RemotePairClientError.status(.recoveryUnavailable)) {
            _ = try await h.recover(code: RecoveryCodeFormat.generate())
        }
        _ = await h.host.createRecoveryKit(validForDays: 7)
        #expect(await h.host.shouldListen())
        await h.host.deleteRecoveryKit()
        #expect(await h.host.shouldListen() == false)
    }

    @Test func recoveryWaitsForPendingRemoteRequest() async throws {
        let h = Harness()
        let kit = try #require(await h.host.createRecoveryKit(validForDays: 30))
        h.consent.decision = .wait
        _ = try await h.request(windowID: try await h.openWindow())
        var other = requesterOnHost
        other.stableID = "nOTHER"
        await #expect(throws: RemotePairClientError.status(.busy)) {
            _ = try await h.recover(code: kit.codes[0], as: other)
        }
        await h.host.cancelAll(source: "test")
    }
}

// MARK: - Identity, persistence and concurrency

@Suite(.serialized) struct RemotePairingHardeningTests {
    @Test func netmapIdentityUsesTheRealSwiftailType() {
        // `StudioRemotePeerIdentity.fromNetmap` is what the 4749 listener and `connectUnpaired` use.
        func make(_ peer: String?, _ me: String?) -> StudioRemotePeerIdentity? {
            StudioRemotePeerIdentity.fromNetmap(
                peerStableID: peer, peerNodeName: "phone", peerLoginName: "owner@example.com", selfStableID: me,
                remoteAddress: "100.64.0.2", remotePort: 50_000, localAddress: "100.64.0.1", localPort: 4749
            )
        }
        #expect(make(nil, "nHOST") == nil) // whoIs did not know the address
        #expect(make("", "nHOST") == nil)
        #expect(make("nPHONE", nil) == nil) // this node has no StableID yet
        #expect(make("nHOST", "nHOST") == nil) // a connection from itself
        let ok = make("nPHONE", "nHOST")
        #expect(ok?.stableID == "nPHONE" && ok?.localStableID == "nHOST")
        #expect(RemotePairingHost.isPersonalPeer(requesterOnHost))
    }

    @Test func taggedOrLoginlessNodesAreRefused() async throws {
        let h = Harness()
        let kit = try #require(await h.host.createRecoveryKit(validForDays: 30))
        let windowID = try await h.openWindow()
        for login in ["tagged-devices", ""] {
            var node = requesterOnHost
            node.loginName = login
            #expect(!RemotePairingHost.isPersonalPeer(node), "login=\(login) node=\(node)")
            #expect(peers(for: node).onHost.loginName == login)
            await #expect(throws: RemotePairClientError.status(.identityMismatch)) {
                _ = try await h.request(windowID: windowID, as: node)
            }
            await #expect(throws: RemotePairClientError.status(.identityMismatch)) {
                _ = try await h.recover(code: kit.codes[0], as: node)
            }
        }
        #expect(h.consent.calls == 0 && h.kitStore.load()?.verifiers.count == 2)
    }

    @Test func pinnedMacIdentityIsCheckedBeforeAnythingIsSent() async throws {
        let h = Harness()
        let kit = try #require(await h.host.createRecoveryKit(validForDays: 30))
        #expect(kit.hostStableID == "nHOST")
        let windowID = try await h.openWindow()
        await #expect(throws: RemotePairClientError.status(.identityMismatch)) {
            _ = try await h.request(windowID: windowID, pin: "nIMPOSTOR")
        }
        await #expect(throws: RemotePairClientError.status(.identityMismatch)) {
            _ = try await h.recover(code: kit.codes[0], pin: "nIMPOSTOR")
        }
        #expect(h.consent.calls == 0)
        #expect(await h.hub.claimOffersOpened == 0)
        #expect(await h.host.publicStatus().window?.requestCount == 0)
        // The right pin works, and the published request link carries it.
        let link = try #require(await h.host.publicStatus().window?.requestLink)
        #expect(RemotePairRequestLink(link: link)?.hostStableID == "nHOST")
        #expect(try await h.recover(code: kit.codes[0], pin: "nHOST") == MockHub.offerLink)
    }

    @Test func confirmationNumberIgnoresNetworkEndpoints() async throws {
        // Each end may see different addresses/ports (NAT, DERP); the number must not depend on them.
        let h = Harness()
        let windowID = try await h.openWindow()
        var natted = requesterOnHost
        natted.remoteAddress = "100.100.1.1"
        natted.remotePort = 41_641
        let (client, server) = makePipe()
        var onRequester = hostOnRequester
        onRequester.localAddress = "100.64.0.99"
        onRequester.localPort = 1
        let host = h.host
        let serverTask = Task { await host.handle(server, peer: natted) }
        let key = h.appKey
        let outcome = try await RemotePairClientProtocol.request(
            io: RemotePairFrameIO(client, timeout: 5), peer: onRequester, windowID: windowID, appKey: key, deviceName: "Travel iPhone"
        )
        await client.close()
        await serverTask.value
        _ = try await h.settle()
        let confirmation = try #require(h.consent.lastConfirmation)
        #expect(confirmation == RemotePairConfirmationCommitment(number: outcome.confirmationCode, salt: confirmation.salt))
    }

    @Test func attemptLimitsSurviveRestartAndFailClosed() async throws {
        let secrets = InMemoryRemotePairSecretStore()
        let first = Harness(secrets: secrets)
        let kit = try #require(await first.host.createRecoveryKit(validForDays: 30))
        for _ in 0 ..< 5 { _ = try? await first.recover(code: RecoveryCodeFormat.generate()) }

        // "Restart": a new coordinator over the same Keychain still refuses this node.
        let second = Harness(secrets: secrets)
        await #expect(throws: RemotePairClientError.status(.recoveryLocked)) {
            _ = try await second.recover(code: kit.codes[0])
        }

        // An attempt record that cannot be read locks recovery (fail closed).
        let broken = InMemoryRemotePairSecretStore()
        let third = Harness(secrets: broken)
        let kit3 = try #require(await third.host.createRecoveryKit(validForDays: 30))
        broken.put(RecoveryAttemptStore.account, Data("not json".utf8))
        let restarted = Harness(secrets: broken)
        await #expect(throws: RemotePairClientError.status(.recoveryLocked)) {
            _ = try await restarted.recover(code: kit3.codes[0])
        }

        // A failure that cannot be written locks recovery instead of being forgotten.
        let h = Harness()
        let kit4 = try #require(await h.host.createRecoveryKit(validForDays: 30))
        h.secrets.failWrites = true
        _ = try? await h.recover(code: RecoveryCodeFormat.generate())
        h.secrets.failWrites = false
        var other = requesterOnHost
        other.stableID = "nOTHER"
        await #expect(throws: RemotePairClientError.status(.recoveryLocked)) {
            _ = try await h.recover(code: kit4.codes[0], as: other)
        }
    }

    @Test func concurrentCorrectCodesYieldOneReservation() async throws {
        let h = Harness()
        let kit = try #require(await h.host.createRecoveryKit(validForDays: 30))
        await h.hub.setOfferDelay(.milliseconds(200))
        let results = await withTaskGroup(of: Result<String, RemotePairClientError>.self) { group in
            for index in 0 ..< 4 {
                var node = requesterOnHost
                node.stableID = "nRACE\(index)"
                group.addTask {
                    do { return .success(try await h.recover(code: kit.codes[index % 2], as: node)) }
                    catch let error as RemotePairClientError { return .failure(error) }
                    catch { return .failure(.wire("other")) }
                }
            }
            var all: [Result<String, RemotePairClientError>] = []
            for await result in group { all.append(result) }
            return all
        }
        let winners = results.filter { if case .success = $0 { true } else { false } }
        #expect(winners.count == 1)
        #expect(await h.hub.claimOffersOpened == 1)
    }

    @Test func concurrentWrongCodesCannotExceedTheLimit() async throws {
        let h = Harness()
        let kit = try #require(await h.host.createRecoveryKit(validForDays: 30))
        await withTaskGroup(of: Void.self) { group in
            for _ in 0 ..< 12 {
                group.addTask { _ = try? await h.recover(code: RecoveryCodeFormat.generate()) }
            }
        }
        guard case .state(let state) = RecoveryAttemptStore(secrets: h.secrets).load() else {
            Issue.record("attempts were not persisted")
            return
        }
        let counted = state.failuresByPeer["nPHONE"]?.count ?? 0
        #expect(counted >= 1 && counted <= 5)
        // Keep trying one at a time: the sixth attempt overall is refused even with the right code.
        for _ in counted ..< 5 { _ = try? await h.recover(code: RecoveryCodeFormat.generate()) }
        await #expect(throws: RemotePairClientError.status(.recoveryLocked)) {
            _ = try await h.recover(code: kit.codes[0])
        }
    }

    @Test func concurrentRequestsYieldOneSession() async throws {
        let h = Harness()
        h.consent.decision = .wait
        let windowID = try await h.openWindow()
        let results = await withTaskGroup(of: Bool.self) { group in
            for index in 0 ..< 3 {
                var node = requesterOnHost
                node.stableID = "nREQ\(index)"
                group.addTask {
                    (try? await h.request(windowID: windowID, as: node, key: SoftwareRemotePairAppKey())) != nil
                }
            }
            var all: [Bool] = []
            for await ok in group { all.append(ok) }
            return all
        }
        #expect(results.filter { $0 }.count == 1)
        await h.host.cancelAll(source: "test")
    }

    @Test func recoveryInvalidatesEvenWhenTheKeychainDeleteFails() async throws {
        let h = Harness()
        await h.hub.setPeers([h.peer("nOLD1"), h.peer("nOLD2")])
        await h.hub.setFailRemoving(["nOLD2"])
        let kit = try #require(await h.host.createRecoveryKit(validForDays: 30))
        _ = try await h.recover(code: kit.codes[0])
        #expect(await h.host.preApprove(h.approval()) == true)
        h.secrets.failDeletes = true
        await h.host.peersChanged([h.peer("nOLD1"), h.peer("nOLD2"), h.peer("nPHONE")])
        #expect(h.kitStore.load()?.isUsable(at: h.clock.now) != true) // overwritten with no verifiers
        #expect(h.settingsStore.load() == .off)
        #expect(await h.hub.removed == ["nOLD1"])
        #expect(h.auditText().contains("failed=1"))
        await #expect(throws: RemotePairClientError.status(.recoveryUnavailable)) {
            _ = try await h.recover(code: kit.codes[1])
        }

        // Neither delete nor overwrite works: recovery stays locked until a new kit replaces it.
        let h2 = Harness()
        let kit2 = try #require(await h2.host.createRecoveryKit(validForDays: 30))
        _ = try await h2.recover(code: kit2.codes[0])
        #expect(await h2.host.preApprove(h2.approval()) == true)
        h2.secrets.failDeletes = true
        h2.secrets.failWrites = true
        await h2.host.peersChanged([h2.peer("nPHONE")])
        h2.secrets.failWrites = false
        #expect(h2.settingsStore.load().isRemoteApprovalUsable == false)
        var other = requesterOnHost
        other.stableID = "nOTHER"
        await #expect(throws: RemotePairClientError.status(.recoveryLocked)) {
            _ = try await h2.recover(code: kit2.codes[1], as: other)
        }
    }

    @Test func macCancelStopsAPendingRecovery() async throws {
        let h = Harness()
        let kit = try #require(await h.host.createRecoveryKit(validForDays: 30))
        _ = try await h.recover(code: kit.codes[0])
        await h.host.cancelAll(source: "mac")
        #expect(await h.host.preApprove(h.approval()) == nil)
        try await Task.sleep(for: .milliseconds(50))
        #expect(await h.hub.claimOffersClosed == 1)
        #expect(h.kitStore.load()?.verifiers.count == 2) // codes stay valid; nothing was paired
    }
}

struct MacCydeckRelayTests {
    @Test func ticketDoesNotConsumeFollowingHandshakeBytes() async throws {
        let ticket = try CydeckTicket()
        #expect(ticket.hex.count == 64)
        #expect(ticket.hex.allSatisfy { $0.isHexDigit && !$0.isUppercase })
        let pipe = makePipe()
        let payload: [UInt8] = [0, 0xff, 10, 95]
        try await pipe.client.write(Array(ticket.hex.utf8) + payload)
        #expect(await ticket.verify(pipe.server, until: .now.advanced(by: .seconds(1))))
        #expect(try await pipe.server.read(upTo: payload.count) == payload)
        await pipe.client.close()
    }

    @Test func rejectsMismatchesAndTimesOutPartialInput() async throws {
        let ticket = try CydeckTicket()
        let wrong = makePipe()
        try await wrong.client.write(Array(repeating: 0x78, count: 64))
        #expect(await ticket.verify(wrong.server, until: .now.advanced(by: .seconds(1))) == false)
        await wrong.client.close()
        let partial = makePipe()
        try await partial.client.write(Array(ticket.hex.utf8.prefix(63)))
        #expect(await ticket.verify(partial.server, until: .now.advanced(by: .milliseconds(50))) == false)
        #expect(try await partial.client.read(upTo: 1) == nil)
    }

    @Test func mailboxConsumesOnceRejectsStaleRequestsAndKeepsSecretsPrivate() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let files = CydeckRelayFiles(supportRoot: root)
        let directory = root.appendingPathComponent("cydeck-relay")
        let request = directory.appendingPathComponent("request")
        let invite = directory.appendingPathComponent("invite.json")
        let status = directory.appendingPathComponent("status.json")
        try #require(files.prepare())
        try #require(RemotePairFiles.writeAtomically(Data("start\n".utf8), to: request))
        #expect(files.consume() == .start)
        #expect(files.consume() == nil)
        try #require(RemotePairFiles.writeAtomically(Data("start".utf8), to: request))
        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: request.path)
        #expect(files.consume() == nil)
        try #require(RemotePairFiles.writeAtomically(Data("start".utf8), to: request))
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-60)], ofItemAtPath: request.path)
        #expect(files.consume() == nil)
        try #require(RemotePairFiles.writeAtomically(Data("stop".utf8), to: request))
        #expect(files.consume() == .stop)
        let ticket = try CydeckTicket()
        #expect(!files.invite(host: "127.0.0.1", ticket: ticket))
        try #require(files.invite(host: "100.75.2.1", ticket: ticket))
        let attrs = try fm.attributesOfItem(atPath: invite.path)
        #expect((attrs[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        let data = try Data(contentsOf: invite)
        let item = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(item["port"] as? Int == 4751)
        #expect((item["ticket"] as? String)?.count == 64)
        let text = try String(contentsOf: status, encoding: .utf8)
        #expect(!text.contains("ticket"))
        try #require(RemotePairFiles.writeAtomically(Data("start".utf8), to: request))
        try #require(files.prepare())
        #expect(files.consume() == nil)
        #expect(!fm.fileExists(atPath: invite.path))
    }
}
#endif
