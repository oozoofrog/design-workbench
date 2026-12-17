#if os(macOS)
import DesignWorkbenchSwiftailKit
import Foundation

/// The Mac node as the coordinator needs it. Nil context means the node is not running with an address.
struct RemotePairHostContext: Sendable, Equatable {
    var hostID: String
    var macName: String
    var stableID: String
    var fqdn: String
}

/// What the coordinator asks of the hub. Implemented by `MacStudioHub`; replaced in tests.
protocol RemotePairHostEnvironment: Sendable {
    func hostContext() async -> RemotePairHostContext?
    func isScreenOfferOpen() async -> Bool
    /// Opens a keyless 60-second offer and returns its link. The link goes only to the verified claimant.
    func openClaimOffer() async throws -> String
    func closeClaimOffer() async
    func pairedPeers() async -> [StudioPairedPeerInfo]
    func removePairedPeer(stableID: String) async throws
}

/// What the Mac sheet, the status file and the CLI may see. No confirmation number, offer, code or lease ID.
struct RemotePairPublicStatus: Codable, Sendable, Equatable {
    struct Window: Codable, Sendable, Equatable {
        var windowID: String
        var expiresAt: Date
        var requestCount: Int
        var requestLink: String
    }
    struct Request: Codable, Sendable, Equatable {
        var requestID: String
        var deviceName: String
        var nodeName: String
        var loginName: String
        var requesterStableID: String
        var state: String
        var updatedAt: Date
        var expiresAt: Date
    }
    struct Recovery: Codable, Sendable, Equatable {
        var present: Bool
        var validUntil: Date?
        var remainingCodes: Int
        var lockedUntil: Date?
    }

    var remoteApprovalEnabled: Bool
    var approverPinned: Bool
    var approverName: String?
    var approverFingerprint: String?
    var listening: Bool
    var window: Window?
    var request: Request?
    var recovery: Recovery
    var lastEvent: String?
}

enum RemotePairOpenResult: Sendable, Equatable {
    case opened(RemotePairPublicStatus.Window)
    case refused(String)
}

/// Remote pairing on the Mac: request window, request session, RemoteSudo consent, claim, recovery.
///
/// Every failure path ends in "not approved": no settings, no approver, a changed approver key, RemoteSudo down,
/// a timeout, a cancel, an expired window or lease, an identity mismatch. Approval state lives in memory only;
/// a restart forgets every pending request and reservation (N11).
actor RemotePairingHost {
    enum Phase: Sendable, Equatable {
        case awaitingConsent
        case approved
        case claimed
        case paired
        case finished(RemotePairStatus)

        var label: String {
            switch self {
            case .awaitingConsent: "awaiting_consent"
            case .approved: "approved"
            case .claimed: "claimed"
            case .paired: "paired"
            case .finished(let status): status.rawValue
            }
        }
    }

    struct PendingRequest: Sendable {
        var requestID: String
        var windowID: String
        var requesterStableID: String
        var nodeName: String
        var loginName: String
        var deviceName: String
        var appPublicKey: Data
        var appKeySHA256: String
        var issuedAt: Date
        var expiresAt: Date
        var binding: RemotePairConsentBinding
        var phase: Phase
        var lease: RemotePairConsentLease?
        var leaseConsumed = false
        var updatedAt: Date
    }

    struct Window: Sendable {
        var id: String
        var expiresAt: Date
        var requestCount: Int
        var host: String
        var hostStableID: String
    }

    struct RecoveryReservation: Sendable {
        var stableID: String
        var deviceName: String
        var expiresAt: Date
        var completed = false
    }

    private let environment: any RemotePairHostEnvironment
    private let consent: any RemotePairConsentProvider
    private let settingsStore: RemotePairSettingsStore
    private let kitStore: RecoveryKitStore
    private let attemptStore: RecoveryAttemptStore
    private let audit: RemotePairAuditLog
    private let notifier: any RemotePairNotifier
    private let now: @Sendable () -> Date
    private let onChange: @Sendable () -> Void

    private var settings: RemotePairSettings
    private var window: Window?
    private var current: PendingRequest?
    private var consentTask: Task<Void, Never>?
    private var finishedOutcomes: [String: RemotePairStatus] = [:]
    private var recovery: RecoveryReservation?
    private var recoveryFailuresByPeer: [String: [Date]] = [:]
    private var recoveryFailures: [Date] = []
    private var recoveryLockedUntil: Date?
    /// One recovery attempt at a time: concurrent attempts cannot slip past the per-node and global limits.
    private var recoveryAttemptInFlight = false
    private var lastEvent: String?
    private(set) var listening = false

    init(
        environment: any RemotePairHostEnvironment,
        consent: any RemotePairConsentProvider,
        settingsStore: RemotePairSettingsStore,
        kitStore: RecoveryKitStore,
        audit: RemotePairAuditLog,
        notifier: any RemotePairNotifier,
        now: @escaping @Sendable () -> Date = { Date() },
        onChange: @escaping @Sendable () -> Void = {}
    ) {
        self.environment = environment
        self.consent = consent
        self.settingsStore = settingsStore
        self.kitStore = kitStore
        self.audit = audit
        self.notifier = notifier
        self.now = now
        self.onChange = onChange
        self.settings = settingsStore.load()
        self.attemptStore = RecoveryAttemptStore(secrets: kitStore.secrets)
        switch attemptStore.load() {
        case .missing:
            break
        case .state(let state):
            recoveryFailures = state.failures
            recoveryFailuresByPeer = state.failuresByPeer
            recoveryLockedUntil = state.lockedUntil
        case .unreadable:
            // Fail closed: an attempt record we cannot read locks recovery for an hour.
            recoveryLockedUntil = now().addingTimeInterval(3600)
        }
    }

    // MARK: Settings

    /// A paired phone may opt in. It cannot replace an existing pin or issue the pairing itself.
    func applyOwnerApproval(_ device: RemotePairApproverDevice, ifUnchanged before: RemotePairSettings) -> Bool {
        guard !Task.isCancelled, settings == before, settingsStore.load() == before,
              before.approver == nil || (before.approver?.deviceID == device.deviceID
                && before.approver?.keySHA256 == device.keySHA256) else { return false }
        let pin = RemotePairPinnedApprover(deviceID: device.deviceID, deviceName: device.deviceName,
                                           keySHA256: device.keySHA256, pinnedAt: now())
        return applySettings(.init(remoteApprovalEnabled: true, approver: pin), event: "remote_owner_enabled")
            && settings.isRemoteApprovalUsable && settings.approver?.keySHA256 == pin.keySHA256
    }


    func currentSettings() -> RemotePairSettings { settings }

    /// Reloads from disk; anything unreadable is off. Turning off clears the window, requests and reservations.
    func reloadSettings() {
        settings = settingsStore.load()
        if !settings.isRemoteApprovalUsable { dropRemoteState(reason: .remoteApprovalOff) }
        onChange()
    }

    func applySettings(_ next: RemotePairSettings, event: String) -> Bool {
        guard settingsStore.save(next) else { return false }
        settings = settingsStore.load()
        if !settings.isRemoteApprovalUsable { dropRemoteState(reason: .remoteApprovalOff) }
        record(event, detail: settings.approver.map { "approver=\($0.deviceName)" })
        onChange()
        return true
    }

    /// The listener is open while remote approval is usable or an unexpired kit exists (N17).
    func shouldListen() -> Bool {
        settings.isRemoteApprovalUsable || (kitStore.load()?.isUsable(at: now()) ?? false)
    }

    func setListening(_ value: Bool) {
        listening = value
        onChange()
    }

    // MARK: Window

    func openWindow(source: String) async -> RemotePairOpenResult {
        expireIfNeeded()
        guard settings.isRemoteApprovalUsable else {
            record("window_refused", detail: "remote_approval_unavailable source=\(source)")
            return .refused("remote_approval_unavailable")
        }
        guard let context = await environment.hostContext() else {
            record("window_refused", detail: "mac_node_needs_login source=\(source)")
            return .refused("mac_node_needs_login")
        }
        let id = UUID().uuidString.lowercased()
        let opened = Window(id: id, expiresAt: now().addingTimeInterval(RemotePairConstants.windowLifetime), requestCount: 0, host: context.fqdn, hostStableID: context.stableID)
        window = opened
        record("window_opened", detail: "source=\(source)")
        onChange()
        return .opened(publicWindow(opened))
    }

    /// Cancels the window and any request in flight. Allowed from the Mac sheet and the CLI: it only narrows.
    func cancelAll(source: String) {
        let hadAnything = window != nil || current != nil || recovery != nil
        if let reservation = recovery, !reservation.completed {
            // The Mac owner stops a recovery that has not paired yet; the codes stay valid.
            recovery = nil
            record("recovery_cancelled", requesterStableID: reservation.stableID, deviceName: reservation.deviceName, detail: "source=\(source)")
            Task { await environment.closeClaimOffer() }
        }
        window = nil
        if var request = current, !isTerminal(request.phase) {
            consentTask?.cancel()
            consentTask = nil
            request.phase = .finished(.cancelledByMac)
            request.updatedAt = now()
            current = request
            finish(request, status: .cancelledByMac, detail: "source=\(source)")
        }
        if hadAnything { record("cancelled", detail: "source=\(source)") }
        onChange()
    }

    /// Opening the on-screen QR always wins over a remote request (design §8.6).
    func yieldToLocalOffer() {
        guard current.map({ !isTerminal($0.phase) }) == true || window != nil else { return }
        cancelAll(source: "local_qr")
    }

    // MARK: Connections on port 4749

    func handle(_ connection: any ByteStreamConnection, peer: StudioRemotePeerIdentity) async {
        let io = RemotePairFrameIO(connection)
        defer { Task { await connection.close() } }
        guard let hello = try? await io.receive(expecting: "hello"), let op = hello.op else {
            await io.sendError(.protocolError)
            return
        }
        guard Self.isPersonalPeer(peer) else {
            record("connection_rejected", requesterStableID: peer.stableID, detail: "not a personal tailnet node")
            await io.sendError(.identityMismatch)
            return
        }
        switch op {
        case .request: await handleRequest(io: io, hello: hello, peer: peer)
        case .claim, .cancel: await handleClaim(io: io, hello: hello, peer: peer, op: op)
        case .recover: await handleRecover(io: io, hello: hello, peer: peer)
        }
    }

    /// The peer as this Mac's netmap names it: a distinct node with a StableID, logged in as a person. Tagged
    /// (shared/server) nodes and nodes without a login never get remote pairing or recovery.
    static func isPersonalPeer(_ peer: StudioRemotePeerIdentity) -> Bool {
        !peer.stableID.isEmpty && !peer.localStableID.isEmpty && peer.stableID != peer.localStableID
            && !peer.loginName.isEmpty && peer.loginName != "tagged-devices"
    }

    private func handleRequest(io: RemotePairFrameIO, hello: RemotePairMessage, peer: StudioRemotePeerIdentity) async {
        expireIfNeeded()
        guard settings.isRemoteApprovalUsable, let approver = settings.approver else {
            await io.sendError(.remoteApprovalOff)
            return
        }
        guard var openWindow = window, let windowID = hello.windowID, windowID == openWindow.id else {
            await io.sendError(.windowClosed)
            return
        }
        guard let context = await environment.hostContext(), context.stableID == peer.localStableID else {
            await io.sendError(.macNodeNotReady)
            return
        }
        if let request = current, !isTerminal(request.phase) {
            record("request_busy", requesterStableID: peer.stableID)
            await io.sendError(.busy)
            return
        }
        guard recovery == nil, await !environment.isScreenOfferOpen() else {
            await io.sendError(.busy)
            return
        }
        guard openWindow.requestCount < RemotePairConstants.maxRequestsPerWindow else {
            record("request_limit", requesterStableID: peer.stableID)
            await io.sendError(.busy)
            return
        }
        guard let commitJ = hello.commit, commitJ.count == 32, let appKey = hello.appPublicKey, appKey.count == 65 else {
            await io.sendError(.protocolError)
            return
        }
        openWindow.requestCount += 1
        window = openWindow

        let nonceH = RemotePairCrypto.randomBytes()
        let commitH = RemotePairCrypto.commit(label: RemotePairConstants.labelCommitHost, nonce: nonceH)
        var challenge = RemotePairMessage(type: "challenge")
        challenge.commit = commitH
        challenge.hostID = context.hostID
        do {
            try await io.send(challenge)
            let reveal = try await io.receive(expecting: "reveal")
            guard let nonceJ = reveal.nonce, nonceJ.count == 32,
                  RemotePairCrypto.constantTimeEqual(RemotePairCrypto.commit(label: RemotePairConstants.labelCommitRequester, nonce: nonceJ), commitJ),
                  let signature = reveal.signature,
                  RemotePairCrypto.verifySignature(signature, message: RemotePairCrypto.keyProofMessage(
                      commitRequester: commitJ, commitHost: commitH, nonceRequester: nonceJ,
                      requesterStableID: peer.stableID, hostStableID: context.stableID, windowID: windowID
                  ), publicKeyX963: appKey) else {
                record("request_rejected", requesterStableID: peer.stableID, detail: "bad commitment or key proof")
                await io.sendError(.protocolError)
                return
            }
            // A request that lost a race while this one was talking must not replace it.
            if let request = current, !isTerminal(request.phase) {
                await io.sendError(.busy)
                return
            }
            let requestID = UUID().uuidString.lowercased()
            let issuedAt = now()
            let expiresAt = issuedAt.addingTimeInterval(RemotePairConstants.claimLifetime)
            let transcript = RemotePairCrypto.Transcript(
                commitRequester: commitJ, commitHost: commitH, nonceRequester: nonceJ, nonceHost: nonceH,
                appPublicKey: appKey, requesterStableID: peer.stableID, hostStableID: context.stableID,
                hostID: context.hostID,
                windowID: windowID
            )
            let deviceName = PairingDeviceNameSanitizer.sanitize(hello.deviceName ?? "", fallback: "iPhone")
            let appKeyHash = RemotePairCrypto.hex(RemotePairCrypto.sha256(appKey))
            let binding = RemotePairConsentBinding(
                requestID: requestID, hostID: context.hostID, hostStableID: context.stableID, hostFQDN: context.fqdn,
                requesterStableID: peer.stableID, requesterAppKeySHA256: appKeyHash,
                requesterNodeName: peer.nodeName, requesterLoginName: peer.loginName, requesterDeviceName: deviceName,
                sessionTranscriptSHA256: transcript.sha256Hex,
                approverDeviceID: approver.deviceID, approverKeySHA256: approver.keySHA256,
                issuedAtUnix: Int64(issuedAt.timeIntervalSince1970), expiresAtUnix: Int64(expiresAt.timeIntervalSince1970)
            )
            let request = PendingRequest(
                requestID: requestID, windowID: windowID, requesterStableID: peer.stableID,
                nodeName: peer.nodeName, loginName: peer.loginName, deviceName: deviceName,
                appPublicKey: appKey, appKeySHA256: appKeyHash, issuedAt: issuedAt, expiresAt: expiresAt,
                binding: binding, phase: .awaitingConsent, updatedAt: issuedAt
            )
            // Take the slot before the next suspension, so a concurrent request sees "busy".
            current = request
            var hostReveal = RemotePairMessage(type: "reveal")
            hostReveal.nonce = nonceH
            hostReveal.requestID = requestID
            hostReveal.expiresAt = expiresAt
            hostReveal.macName = context.macName
            do {
                try await io.send(hostReveal)
            } catch {
                conclude(requestID: requestID, status: .cancelledByRequester, detail: "connection closed before the request was confirmed")
                return
            }
            record("request_received", requestID: requestID, requesterStableID: peer.stableID, deviceName: deviceName)
            let summary = Self.consentSummary(request: request, context: context, appKeyHash: appKeyHash)
            let confirmation = RemotePairConfirmationCommitment(number: transcript.confirmationCode)
            consentTask = Task { [weak self] in
                await self?.runConsent(requestID: requestID, summary: summary, confirmation: confirmation)
            }
            onChange()
        } catch {
            record("request_rejected", requesterStableID: peer.stableID, detail: "connection closed during the request session")
        }
    }

    /// The line RemoteSudo shows above the number field (stage 3). It names the Mac, the requesting device and
    /// app key, the scope and the deadline. It never contains the confirmation number: the approver must read
    /// that off the requesting device and type it, and this text also reaches notifications and relay records.
    static func consentSummary(request: PendingRequest, context: RemotePairHostContext, appKeyHash: String) -> String {
        let key = appKeyHash.uppercased()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.dateFormat = "HH:mm"
        return "Design Studio 페어링 승인 · 요청 기기 '\(request.deviceName)'(\(request.nodeName), \(request.loginName))"
            + " · 대상 Mac '\(context.macName)'(\(context.fqdn))"
            + " · 앱 키 \(key.prefix(4)) \(key.dropFirst(4).prefix(4))"
            + " · 모든 프로젝트 보기·캔버스 수정·검토 결정 · 1회 · \(formatter.string(from: request.expiresAt))까지"
    }

    private func runConsent(requestID: String, summary: String, confirmation: RemotePairConfirmationCommitment) async {
        // Re-read the pinned approver right before asking (design §8.7).
        settings = settingsStore.load()
        guard settings.isRemoteApprovalUsable, let pinned = settings.approver else {
            conclude(requestID: requestID, status: .remoteApprovalOff, detail: "remote approval turned off before consent")
            return
        }
        let devices: [RemotePairApproverDevice]
        do {
            devices = try await consent.listApprovers()
        } catch {
            conclude(requestID: requestID, status: .unavailable, detail: "RemoteSudo approver list unavailable: \(error)")
            return
        }
        guard let live = devices.first(where: { $0.deviceID.caseInsensitiveCompare(pinned.deviceID) == .orderedSame }),
              live.keySHA256.lowercased() == pinned.keySHA256.lowercased() else {
            // The pinned device is gone or its key changed: turn remote approval off; only the Mac can turn it on.
            var off = settings
            off.remoteApprovalEnabled = false
            _ = settingsStore.save(off)
            settings = settingsStore.load()
            notifier.notify(title: "Design Studio", body: "승인 기기가 바뀌어 원격 승인을 껐습니다. Mac에서 다시 설정하세요.")
            conclude(requestID: requestID, status: .unavailable, detail: "pinned approver missing or key changed; remote approval turned off")
            return
        }
        guard current?.requestID == requestID, let binding = current?.binding else { return }
        do {
            let lease = try await consent.authorize(
                parametersDigest: binding.parametersDigest, summary: summary, approver: pinned.device, confirmation: confirmation
            )
            guard var request = current, request.requestID == requestID, request.phase == .awaitingConsent else {
                // Cancelled or replaced while the owner decided: the lease is left unspent and expires.
                record("consent_discarded", requestID: requestID, leaseID: lease.leaseID)
                return
            }
            guard settings.isRemoteApprovalUsable, settings.approver?.deviceID == pinned.deviceID, now() < request.expiresAt else {
                conclude(requestID: requestID, status: .expired, detail: "approval arrived after the request ended")
                return
            }
            request.lease = lease
            request.phase = .approved
            request.updatedAt = now()
            current = request
            audit.record(RemotePairAuditEvent(
                at: now(), event: "consent_granted", requestID: requestID, outcome: "approved",
                requesterStableID: request.requesterStableID, requesterDeviceName: request.deviceName,
                approverName: lease.approverName ?? pinned.deviceName, authMethod: lease.authMethod, leaseID: lease.leaseID
            ))
            lastEvent = "consent_granted"
            onChange()
        } catch {
            let status: RemotePairStatus = switch error {
            case .denied: .denied
            case .timedOut: .expired
            case .cancelled: .cancelledByMac
            case .unavailable, .untrustedServer, .invalidResponse: .unavailable
            }
            conclude(requestID: requestID, status: status, detail: "consent failed: \(error)")
        }
    }

    private func handleClaim(io: RemotePairFrameIO, hello: RemotePairMessage, peer: StudioRemotePeerIdentity, op: RemotePairOp) async {
        expireIfNeeded()
        guard let requestID = hello.requestID, let appKey = hello.appPublicKey else {
            await io.sendError(.protocolError)
            return
        }
        guard let request = current, request.requestID == requestID else {
            await io.sendError(finishedOutcomes[requestID] ?? .notFound)
            return
        }
        guard request.requesterStableID == peer.stableID,
              RemotePairCrypto.hex(RemotePairCrypto.sha256(appKey)) == request.appKeySHA256 else {
            record("claim_rejected", requestID: requestID, requesterStableID: peer.stableID, detail: "identity mismatch")
            await io.sendError(.identityMismatch)
            return
        }
        let nonce = RemotePairCrypto.randomBytes()
        var challenge = RemotePairMessage(type: "challenge")
        challenge.nonce = nonce
        guard (try? await io.send(challenge)) != nil,
              let proof = try? await io.receive(expecting: "proof"), let signature = proof.signature,
              RemotePairCrypto.verifySignature(signature, message: RemotePairCrypto.claimMessage(
                  requestID: requestID, nonce: nonce, requesterStableID: peer.stableID,
                  hostStableID: peer.localStableID, op: op
              ), publicKeyX963: request.appPublicKey) else {
            record("claim_rejected", requestID: requestID, requesterStableID: peer.stableID, detail: "bad key proof")
            await io.sendError(.identityMismatch)
            return
        }
        // State may have moved while we talked.
        guard var live = current, live.requestID == requestID else {
            await io.sendError(finishedOutcomes[requestID] ?? .notFound)
            return
        }
        if op == .cancel {
            if !isTerminal(live.phase) {
                consentTask?.cancel()
                consentTask = nil
                live.phase = .finished(.cancelledByRequester)
                current = live
                finish(live, status: .cancelledByRequester, detail: nil)
                onChange()
            }
            await reply(io, status: .cancelledByRequester)
            return
        }
        switch live.phase {
        case .awaitingConsent:
            await reply(io, status: .pending)
        case .finished(let status):
            await reply(io, status: status)
        case .paired:
            await reply(io, status: .paired)
        case .approved, .claimed:
            guard !live.leaseConsumed, let lease = live.lease, now() < lease.expiresAt, now() < live.expiresAt else {
                if !live.leaseConsumed { conclude(requestID: requestID, status: .expired, detail: "claim after the lease expired") }
                await reply(io, status: live.leaseConsumed ? .paired : .expired)
                return
            }
            guard settings.isRemoteApprovalUsable else {
                conclude(requestID: requestID, status: .remoteApprovalOff, detail: "remote approval turned off before claim")
                await reply(io, status: .remoteApprovalOff)
                return
            }
            guard await !environment.isScreenOfferOpen() || live.phase == .claimed else {
                await reply(io, status: .busy)
                return
            }
            let link: String
            do {
                link = try await environment.openClaimOffer()
            } catch {
                await reply(io, status: .macNodeNotReady)
                return
            }
            guard var still = current, still.requestID == requestID, still.phase == .approved || still.phase == .claimed else {
                await environment.closeClaimOffer()
                await reply(io, status: finishedOutcomes[requestID] ?? .notFound)
                return
            }
            still.phase = .claimed
            still.updatedAt = now()
            current = still
            record("claimed", requestID: requestID, requesterStableID: peer.stableID, deviceName: still.deviceName)
            var answer = RemotePairMessage(type: "result")
            answer.status = .approved
            answer.offerLink = link
            try? await io.send(answer)
            onChange()
        }
    }

    private func reply(_ io: RemotePairFrameIO, status: RemotePairStatus) async {
        var message = RemotePairMessage(type: "result")
        message.status = status
        try? await io.send(message)
    }

    // MARK: Swiftail decision hook

    /// Decides a Swiftail pairing request without the sheet only for the claimant of an approved, unspent request
    /// (spending the RemoteSudo lease first) or the device that just proved a recovery code. Others: nil.
    func preApprove(_ request: StudioPairingApprovalRequest) async -> Bool? {
        expireIfNeeded()
        if var reservation = recovery, reservation.stableID == request.stableID, !reservation.completed, now() < reservation.expiresAt {
            reservation.completed = true
            recovery = reservation
            record("recovery_pairing_accepted", requesterStableID: request.stableID, deviceName: reservation.deviceName)
            return true
        }
        guard var live = current, live.requesterStableID == request.stableID, live.phase == .claimed,
              !live.leaseConsumed, let lease = live.lease else {
            // The claimant of an approved request that has since expired or ended: refuse outright rather than
            // falling back to the on-screen sheet.
            if let ended = current, ended.requesterStableID == request.stableID, ended.lease != nil, !ended.leaseConsumed {
                return false
            }
            return nil
        }
        guard settings.isRemoteApprovalUsable, now() < lease.expiresAt, now() < live.expiresAt else {
            conclude(requestID: live.requestID, status: .expired, detail: "pairing arrived after the lease expired")
            return false
        }
        do {
            try await consent.consume(lease)
        } catch {
            conclude(requestID: live.requestID, status: .unavailable, detail: "lease could not be spent: \(error)")
            return false
        }
        guard let after = current, after.requestID == live.requestID, after.phase == .claimed else {
            // Cancelled while spending: the spent lease is useless, and the pairing is refused.
            return false
        }
        live = after
        live.leaseConsumed = true
        live.updatedAt = now()
        current = live
        record("lease_consumed", requestID: live.requestID, requesterStableID: live.requesterStableID, leaseID: lease.leaseID)
        return true
    }

    /// Paired-peer list changed. Completes remote pairings and recoveries once Swiftail stored the device.
    func peersChanged(_ peers: [StudioPairedPeerInfo]) async {
        let ids = Set(peers.map(\.stableID))
        if var live = current, live.phase == .claimed, live.leaseConsumed, ids.contains(live.requesterStableID) {
            live.phase = .paired
            live.updatedAt = now()
            current = live
            window = nil
            finish(live, status: .paired, detail: nil)
            notifier.notify(title: "Design Studio", body: "원격 승인으로 새 기기를 페어링했습니다: \(live.deviceName)")
            onChange()
        }
        if let reservation = recovery, reservation.completed, ids.contains(reservation.stableID) {
            await completeRecovery(reservation, peers: peers)
        }
    }

    // MARK: Recovery

    private func handleRecover(io: RemotePairFrameIO, hello: RemotePairMessage, peer: StudioRemotePeerIdentity) async {
        expireIfNeeded()
        let at = now()
        pruneRecoveryFailures(at: at)
        if let until = recoveryLockedUntil, at < until {
            await io.sendError(.recoveryLocked)
            return
        }
        if (recoveryFailuresByPeer[peer.stableID]?.count ?? 0) >= 5 {
            await io.sendError(.recoveryLocked)
            return
        }
        guard !recoveryAttemptInFlight else {
            await io.sendError(.busy)
            return
        }
        recoveryAttemptInFlight = true
        defer { recoveryAttemptInFlight = false }
        guard let kit = kitStore.load(), kit.isUsable(at: at) else {
            await io.sendError(.recoveryUnavailable)
            return
        }
        guard let context = await environment.hostContext(), context.stableID == peer.localStableID else {
            await io.sendError(.macNodeNotReady)
            return
        }
        if recovery != nil || current.map({ !isTerminal($0.phase) }) == true {
            await io.sendError(.busy)
            return
        }
        guard await !environment.isScreenOfferOpen() else {
            await io.sendError(.busy)
            return
        }
        guard let commitJ = hello.commit, commitJ.count == 32, let appKey = hello.appPublicKey, appKey.count == 65 else {
            await io.sendError(.protocolError)
            return
        }
        let deviceName = PairingDeviceNameSanitizer.sanitize(hello.deviceName ?? "", fallback: "iPhone")
        let nonceH = RemotePairCrypto.randomBytes()
        let commitH = RemotePairCrypto.commit(label: RemotePairConstants.labelCommitHost, nonce: nonceH)
        do {
            var challenge = RemotePairMessage(type: "challenge")
            challenge.commit = commitH
            challenge.hostID = context.hostID
            challenge.kitSalt = kit.salt
            try await io.send(challenge)
            let reveal = try await io.receive(expecting: "reveal")
            guard let nonceJ = reveal.nonce, nonceJ.count == 32,
                  RemotePairCrypto.constantTimeEqual(RemotePairCrypto.commit(label: RemotePairConstants.labelCommitRequester, nonce: nonceJ), commitJ) else {
                await io.sendError(.protocolError)
                return
            }
            var hostReveal = RemotePairMessage(type: "reveal")
            hostReveal.nonce = nonceH
            hostReveal.macName = context.macName
            try await io.send(hostReveal)
            let transcript = RemotePairCrypto.Transcript(
                commitRequester: commitJ, commitHost: commitH, nonceRequester: nonceJ, nonceHost: nonceH,
                appPublicKey: appKey, requesterStableID: peer.stableID, hostStableID: context.stableID,
                hostID: context.hostID,
                windowID: RemotePairConstants.recoverWindowID
            ).bytes
            let proofMessage = try await io.receive(expecting: "proof")
            guard let proof = proofMessage.proof,
                  let verifier = kit.verifiers.first(where: {
                      RemotePairCrypto.constantTimeEqual(
                          RemotePairCrypto.recoveryProof(verifier: $0, label: RemotePairConstants.labelRecoveryClient, transcript: transcript), proof
                      )
                  }) else {
                noteRecoveryFailure(peer: peer, deviceName: deviceName, reason: "wrong code")
                await io.sendError(.recoveryRejected)
                return
            }
            // The kit may have been replaced or used while we talked.
            guard let fresh = kitStore.load(), fresh.kitID == kit.kitID, fresh.isUsable(at: now()),
                  recovery == nil, current.map({ !isTerminal($0.phase) }) != true,
                  recoveryLockedUntil.map({ now() >= $0 }) ?? true else {
                await io.sendError(.busy)
                return
            }
            // Reserve before the next suspension: a concurrent correct code from another node sees "busy".
            let reservation = RecoveryReservation(
                stableID: peer.stableID, deviceName: deviceName,
                expiresAt: now().addingTimeInterval(TimeInterval(RemotePairConstants.claimOfferLifetimeSeconds + 30))
            )
            recovery = reservation
            let link: String
            do {
                link = try await environment.openClaimOffer()
            } catch {
                if recovery?.stableID == reservation.stableID, recovery?.completed == false { recovery = nil }
                await io.sendError(.macNodeNotReady)
                return
            }
            guard recovery?.stableID == reservation.stableID, recovery?.completed == false else {
                // Cancelled on the Mac while the offer opened.
                await environment.closeClaimOffer()
                await io.sendError(.cancelledByMac)
                return
            }
            var answer = RemotePairMessage(type: "result")
            answer.status = .approved
            answer.proof = RemotePairCrypto.recoveryProof(verifier: verifier, label: RemotePairConstants.labelRecoveryHost, transcript: transcript)
            answer.offerLink = link
            try await io.send(answer)
            record("recovery_code_accepted", requesterStableID: peer.stableID, deviceName: deviceName)
            notifier.notify(title: "Design Studio", body: "복구 코드로 새 기기가 연결을 시도합니다: \(deviceName)")
            onChange()
        } catch {
            if recovery == nil {
                record("recovery_aborted", requesterStableID: peer.stableID, deviceName: deviceName, detail: "connection closed")
            }
        }
    }

    /// After Swiftail stored the recovered device: every code is invalidated in one Keychain delete, remote
    /// approval is turned off and its approver removed, then every other paired device is removed (design §10.2).
    private func completeRecovery(_ reservation: RecoveryReservation, peers: [StudioPairedPeerInfo]) async {
        recovery = nil
        // No suspension until the codes and remote approval are gone, so nothing can interleave with this part.
        var codesGone = kitStore.invalidateAll()
        if !codesGone, let kit = kitStore.load() {
            // Delete failed: overwrite with a kit that has no verifiers (one write; unusable either way).
            var spent = kit
            spent.verifiers = []
            spent.validUntil = now()
            codesGone = kitStore.replace(spent)
        }
        if !codesGone {
            // Neither worked: keep recovery locked until the owner deletes the kit at the Mac.
            recoveryLockedUntil = .distantFuture
            persistAttempts()
            notifier.notify(title: "Design Studio", body: "복구 코드를 지우지 못해 복구를 잠갔습니다. Mac에서 복구 키트를 삭제하세요.")
        }
        var off = RemotePairSettings.off
        off.version = RemotePairSettings.currentVersion
        var settingsSaved = settingsStore.save(off)
        if !settingsSaved {
            // A missing settings file reads as off.
            settingsSaved = (try? FileManager.default.removeItem(at: settingsStore.fileURL)) != nil
                || !FileManager.default.fileExists(atPath: settingsStore.fileURL.path)
        }
        settings = settingsStore.load()
        if settings.isRemoteApprovalUsable { settings = .off }
        dropRemoteState(reason: .remoteApprovalOff)
        var removed = 0
        var failed: [String] = []
        for peer in peers where peer.stableID != reservation.stableID {
            do {
                try await environment.removePairedPeer(stableID: peer.stableID)
                removed += 1
            } catch {
                failed.append(peer.deviceName)
            }
        }
        record(
            "recovery_completed", requesterStableID: reservation.stableID, deviceName: reservation.deviceName,
            detail: "codes_invalidated=\(codesGone) remote_approval_off=\(settingsSaved) removed_peers=\(removed) failed=\(failed.count)"
        )
        notifier.notify(
            title: "Design Studio",
            body: "복구 코드로 \(reservation.deviceName)을(를) 페어링했습니다. 다른 기기 \(removed)대와 원격 승인 기기를 해제했습니다."
        )
        onChange()
    }

    private func noteRecoveryFailure(peer: StudioRemotePeerIdentity, deviceName: String, reason: String) {
        let at = now()
        recoveryFailuresByPeer[peer.stableID, default: []].append(at)
        recoveryFailures.append(at)
        pruneRecoveryFailures(at: at)
        if recoveryFailures.count >= 20 {
            recoveryLockedUntil = at.addingTimeInterval(3600)
        }
        persistAttempts()
        record("recovery_rejected", requesterStableID: peer.stableID, deviceName: deviceName, detail: reason)
        notifier.notify(title: "Design Studio", body: "복구 코드 시도가 실패했습니다: \(deviceName)")
        onChange()
    }

    /// Writes the attempt counters before the requester hears the result. If the write fails, recovery locks for
    /// an hour instead of forgetting the failure (fail closed).
    private func persistAttempts() {
        let state = RecoveryAttemptState(
            failures: recoveryFailures, failuresByPeer: recoveryFailuresByPeer, lockedUntil: recoveryLockedUntil
        )
        if !attemptStore.save(state) {
            recoveryLockedUntil = max(recoveryLockedUntil ?? .distantPast, now().addingTimeInterval(3600))
            record("recovery_attempts_unsaved", detail: "recovery locked for an hour")
        }
    }

    private func pruneRecoveryFailures(at: Date) {
        recoveryFailures.removeAll { at.timeIntervalSince($0) > 3600 }
        for (key, list) in recoveryFailuresByPeer {
            let kept = list.filter { at.timeIntervalSince($0) <= 600 }
            recoveryFailuresByPeer[key] = kept.isEmpty ? nil : kept
        }
        if let until = recoveryLockedUntil, at >= until { recoveryLockedUntil = nil }
    }

    /// Creates or replaces the kit (Mac UI, after local authentication). Returns the codes once.
    func createRecoveryKit(validForDays days: Int) async -> (codes: [String], host: String, hostStableID: String, validUntil: Date)? {
        guard let context = await environment.hostContext() else { return nil }
        let made = RecoveryKitStore.makeKit(host: context.fqdn, hostStableID: context.stableID, validFor: days, now: now())
        guard kitStore.replace(made.record) else { return nil }
        record("recovery_kit_created", detail: "valid_until=\(Int(made.record.validUntil.timeIntervalSince1970))")
        onChange()
        if recoveryLockedUntil == .distantFuture {
            // A new kit replaces the one that could not be deleted; lift that lock only.
            recoveryLockedUntil = nil
            persistAttempts()
        }
        return (made.codes, context.fqdn, context.stableID, made.record.validUntil)
    }

    func deleteRecoveryKit() {
        kitStore.invalidateAll()
        record("recovery_kit_deleted")
        onChange()
    }

    // MARK: Expiry and status

    func tick() {
        expireIfNeeded()
    }

    private func expireIfNeeded() {
        let at = now()
        if let open = window, at >= open.expiresAt {
            window = nil
            record("window_expired")
            onChange()
        }
        if let live = current, !isTerminal(live.phase), at >= live.expiresAt, !(live.phase == .claimed && live.leaseConsumed) {
            conclude(requestID: live.requestID, status: .expired, detail: "request expired")
        }
        if let reservation = recovery, at >= reservation.expiresAt {
            recovery = nil
            record("recovery_reservation_expired", requesterStableID: reservation.stableID, deviceName: reservation.deviceName,
                   detail: "pairing did not complete; codes stay valid")
            recoveryFailures.append(at)
            recoveryFailuresByPeer[reservation.stableID, default: []].append(at)
            persistAttempts()
            Task { await environment.closeClaimOffer() }
            onChange()
        }
    }

    func publicStatus() -> RemotePairPublicStatus {
        let kit = kitStore.load()
        let at = now()
        return RemotePairPublicStatus(
            remoteApprovalEnabled: settings.isRemoteApprovalUsable,
            approverPinned: settings.approver != nil,
            approverName: settings.approver?.deviceName,
            approverFingerprint: settings.approver?.device.shortFingerprint,
            listening: listening,
            window: window.map(publicWindow),
            request: current.map {
                .init(requestID: $0.requestID, deviceName: $0.deviceName, nodeName: $0.nodeName, loginName: $0.loginName,
                      requesterStableID: $0.requesterStableID, state: $0.phase.label, updatedAt: $0.updatedAt, expiresAt: $0.expiresAt)
            },
            recovery: .init(
                present: kit?.isUsable(at: at) ?? false,
                validUntil: kit?.validUntil,
                remainingCodes: (kit?.isUsable(at: at) ?? false) ? kit?.verifiers.count ?? 0 : 0,
                lockedUntil: recoveryLockedUntil
            ),
            lastEvent: lastEvent
        )
    }

    // MARK: Helpers

    private func publicWindow(_ open: Window) -> RemotePairPublicStatus.Window {
        .init(windowID: open.id, expiresAt: open.expiresAt, requestCount: open.requestCount,
              requestLink: RemotePairRequestLink(host: open.host, windowID: open.id, hostStableID: open.hostStableID).url.absoluteString)
    }

    private func isTerminal(_ phase: Phase) -> Bool {
        switch phase {
        case .paired, .finished: true
        case .awaitingConsent, .approved, .claimed: false
        }
    }

    private func conclude(requestID: String, status: RemotePairStatus, detail: String?) {
        guard var live = current, live.requestID == requestID, !isTerminal(live.phase) else { return }
        if consentTask != nil, status != .paired { consentTask?.cancel() }
        consentTask = nil
        live.phase = .finished(status)
        live.updatedAt = now()
        current = live
        finish(live, status: status, detail: detail)
        onChange()
    }

    private func finish(_ request: PendingRequest, status: RemotePairStatus, detail: String?) {
        finishedOutcomes[request.requestID] = status
        if finishedOutcomes.count > 64 { finishedOutcomes.removeValue(forKey: finishedOutcomes.keys.first!) }
        audit.record(RemotePairAuditEvent(
            at: now(), event: "request_finished", requestID: request.requestID, outcome: status.rawValue,
            requesterStableID: request.requesterStableID, requesterDeviceName: request.deviceName,
            approverName: request.lease?.approverName, authMethod: request.lease?.authMethod,
            leaseID: request.lease?.leaseID, detail: detail
        ))
        lastEvent = "request_\(status.rawValue)"
        // A claim offer left open after a cancel or expiry is closed; the hub closes only its own claim offer.
        if request.lease != nil, status != .paired { Task { await environment.closeClaimOffer() } }
    }

    private func dropRemoteState(reason: RemotePairStatus) {
        window = nil
        if let live = current, !isTerminal(live.phase) {
            conclude(requestID: live.requestID, status: reason, detail: "remote approval off")
        }
    }

    private func record(
        _ event: String, requestID: String? = nil, requesterStableID: String? = nil, deviceName: String? = nil,
        leaseID: String? = nil, detail: String? = nil
    ) {
        audit.record(RemotePairAuditEvent(
            at: now(), event: event, requestID: requestID, outcome: nil, requesterStableID: requesterStableID,
            requesterDeviceName: deviceName, approverName: nil, authMethod: nil, leaseID: leaseID, detail: detail
        ))
        lastEvent = event
    }
}
#endif
