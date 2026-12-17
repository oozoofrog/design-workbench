#if os(macOS)
import DesignWorkbenchSwiftailKit
import Foundation
import Observation

/// The hub side of `RemotePairingHost`: wires it to the tailnet service, the Mac sheet, the status file and the
/// CLI command folder (`~/Library/Application Support/design-workbench/remote-pair/`).
///
/// The Mac owner manages settings locally. A signed RemoteSudo owner can also opt in to
/// receiving pairing requests. A CLI command can only ask, open a window, or cancel.
@MainActor
@Observable
final class MacRemotePairingController {
    private(set) var status = RemotePairPublicStatus(
        remoteApprovalEnabled: false, approverPinned: false, listening: false,
        recovery: .init(present: false, remainingCodes: 0)
    )
    private(set) var approverCandidates: [RemotePairApproverDevice] = []
    private(set) var approverLookupError: String?
    private(set) var message: String?
    /// Codes shown once after creating a kit; cleared when the sheet closes.
    private(set) var freshKit: (codes: [String], host: String, hostStableID: String, validUntil: Date)?

    let directory: URL
    private let commandDirectory: URL
    private let statusURL: URL
    let auditLog: RemotePairAuditLog
    private let consent: any RemotePairConsentProvider
    private let authenticator: any RemotePairOwnerAuthenticator
    private let notifier: any RemotePairNotifier
    private let secrets: any RemotePairSecretStore
    private weak var hub: MacStudioHub?
    private var service: StudioTailnetHostService?
    private(set) var host: RemotePairingHost?
    private var pollTask: Task<Void, Never>?
    private var setup: Task<Void, Never>?
    private var lastSetup: Date?

    private let cydeckRelay: MacCydeckRelay
    private(set) var claimOfferOpen = false

    init(
        supportRoot: URL,
        consent: any RemotePairConsentProvider = RemoteSudoConsentClient(socketPath: RemoteSudoConsentClient.defaultSocketPath()),
        authenticator: any RemotePairOwnerAuthenticator = LocalOwnerAuthenticator(),
        notifier: any RemotePairNotifier = SystemRemotePairNotifier(),
        secrets: any RemotePairSecretStore = KeychainRemotePairSecretStore()
    ) {
        cydeckRelay = MacCydeckRelay(supportRoot: supportRoot)
        directory = supportRoot.appendingPathComponent("remote-pair", isDirectory: true)
        commandDirectory = directory.appendingPathComponent("commands", isDirectory: true)
        statusURL = directory.appendingPathComponent("status.json")
        auditLog = RemotePairAuditLog(fileURL: directory.appendingPathComponent("audit.jsonl"))
        self.consent = consent
        self.authenticator = authenticator
        self.notifier = notifier
        self.secrets = secrets
        RemotePairFiles.ensurePrivateDirectory(directory)
        RemotePairFiles.ensurePrivateDirectory(commandDirectory)
    }

    func start(hub: MacStudioHub, service: StudioTailnetHostService) async {
        self.hub = hub
        self.service = service
        let environment = MacRemotePairEnvironment(controller: self)
        let host = RemotePairingHost(
            environment: environment,
            consent: consent,
            settingsStore: RemotePairSettingsStore(fileURL: directory.appendingPathComponent("settings.json"), secrets: secrets),
            kitStore: RecoveryKitStore(secrets: secrets),
            audit: auditLog,
            notifier: notifier,
            onChange: { [weak self] in
                Task { @MainActor in await self?.refresh() }
            }
        )
        self.host = host
        await service.setPreApprovalResolver { request in
            await host.preApprove(request)
        }
        await syncListener()
        await cydeckRelay.start(service: service)
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.pollOnce()
                try? await Task.sleep(for: .seconds(1))
            }
        }
        await refresh()
    }

    func stop() async {
        setup?.cancel()
        pollTask?.cancel()
        pollTask = nil
        await cydeckRelay.stop()
        await host?.cancelAll(source: "app_stop")
        await service?.setRemotePairHandler(nil)
        await service?.setPreApprovalResolver(nil)
        await host?.setListening(false)
        writeStatusFile()
        service = nil
    }

    // MARK: Hub hooks

    func nodeChanged() {
        Task { await syncListener() }
    }

    func peersChanged(_ peers: [StudioPairedPeerInfo]) {
        guard let host else { return }
        Task {
            await host.peersChanged(peers)
            await syncListener()
        }
    }

    func yieldToLocalOffer() async {
        setup?.cancel()
        await host?.yieldToLocalOffer()
        if claimOfferOpen { await closeClaimOffer() }
    }

    func offerClosed() {
        claimOfferOpen = false
    }

    // MARK: Environment (called by the coordinator)

    func hostContext() -> RemotePairHostContext? {
        guard let hub, hub.isNodeReadyForPairing, let fqdn = hub.nodeSnapshot.fqdn, let stableID = hub.nodeSnapshot.stableID else { return nil }
        return RemotePairHostContext(hostID: hub.hostIdentifier, macName: hub.hostDisplayName, stableID: stableID, fqdn: fqdn)
    }

    func isScreenOfferOpen() -> Bool {
        (hub?.openOffer != nil) && !claimOfferOpen
    }

    func openClaimOffer() async throws -> String {
        guard let service else { throw StudioClientPairingError.nodeNotRunning("Tailnet host service is not running.") }
        let offer = try await service.openKeylessOffer(
            baseURL: StudioHubConstants.pairLinkBase, lifetimeSeconds: RemotePairConstants.claimOfferLifetimeSeconds
        )
        guard let link = offer.url?.absoluteString else { throw StudioClientPairingError.pairingFailed("No offer link.") }
        claimOfferOpen = true
        return link
    }

    func closeClaimOffer() async {
        guard claimOfferOpen else { return }
        claimOfferOpen = false
        await service?.closeOffer()
    }

    func pairedPeers() async -> [StudioPairedPeerInfo] {
        await service?.pairedPeers() ?? []
    }

    func removePairedPeer(stableID: String) async throws {
        try await service?.removePairedPeer(stableID: stableID)
    }

    // MARK: Owner actions in the Mac sheet

    func openRequestWindow() async {
        guard let host else { return }
        switch await host.openWindow(source: "mac_sheet") {
        case .opened: message = "원격 페어링 요청 창을 10분 동안 열었습니다."
        case .refused(let reason): message = Self.refusalText(reason)
        }
    }

    func cancelRemoteRequest() async {
        setup?.cancel()
        await host?.cancelAll(source: "mac_sheet")
        message = "원격 페어링 요청을 취소했습니다."
    }

    func loadApproverCandidates() async {
        approverLookupError = nil
        do {
            approverCandidates = try await consent.listApprovers()
            if approverCandidates.isEmpty {
                approverLookupError = "RemoteSudo에 페어링된 승인 기기가 없습니다."
            }
        } catch {
            approverCandidates = []
            approverLookupError = "RemoteSudo에서 승인 기기 목록을 받지 못했습니다. RemoteSudo가 실행 중이고 'Design Studio 페어링' 승인 요청 받기가 켜져 있는지 확인하세요."
        }
    }

    func enableRemoteApproval(with device: RemotePairApproverDevice) async {
        guard let host else { return }
        guard await authenticator.authenticate(reason: "외출 중 페어링 승인을 켜려면 인증하세요.") else {
            message = "인증하지 않아 원격 승인을 켜지 않았습니다."
            return
        }
        let next = RemotePairSettings(
            remoteApprovalEnabled: true,
            approver: RemotePairPinnedApprover(deviceID: device.deviceID, deviceName: device.deviceName, keySHA256: device.keySHA256, pinnedAt: Date())
        )
        if await host.applySettings(next, event: "remote_approval_enabled") {
            message = "원격 승인을 켰습니다. 승인 기기: \(device.deviceName)"
        } else {
            message = "설정을 저장하지 못했습니다. 원격 승인은 꺼진 상태입니다."
        }
        await syncListener()
    }

    func disableRemoteApproval(forgetApprover: Bool) async {
        setup?.cancel()
        guard let host else { return }
        guard await authenticator.authenticate(reason: "원격 승인 설정을 바꾸려면 인증하세요.") else {
            message = "인증하지 않아 설정을 바꾸지 않았습니다."
            return
        }
        var next = await host.currentSettings()
        next.remoteApprovalEnabled = false
        if forgetApprover { next.approver = nil }
        _ = await host.applySettings(next, event: forgetApprover ? "approver_removed" : "remote_approval_disabled")
        message = forgetApprover ? "승인 기기를 지우고 원격 승인을 껐습니다." : "원격 승인을 껐습니다."
        await syncListener()
    }

    func createRecoveryKit(days: Int) async {
        guard let host else { return }
        guard await authenticator.authenticate(reason: "복구 키트를 만들려면 인증하세요.") else {
            message = "인증하지 않아 복구 키트를 만들지 않았습니다."
            return
        }
        guard let kit = await host.createRecoveryKit(validForDays: days) else {
            message = "복구 키트를 만들지 못했습니다. Mac 노드가 연결돼 있는지 확인하세요."
            return
        }
        freshKit = kit
        await syncListener()
    }

    func dismissFreshKit() {
        freshKit = nil
    }

    func deleteRecoveryKit() async {
        guard let host else { return }
        guard await authenticator.authenticate(reason: "복구 키트를 지우려면 인증하세요.") else {
            message = "인증하지 않아 복구 키트를 지우지 않았습니다."
            return
        }
        await host.deleteRecoveryKit()
        message = "복구 키트를 지웠습니다. 이전 복구 코드는 더 이상 쓸 수 없습니다."
        await syncListener()
    }

    /// Asked before the Mac's own Allow button and the trash button: UI automation cannot pass it.
    func authenticateOwner(reason: String) async -> Bool {
        await authenticator.authenticate(reason: reason)
    }

    func recordRevocation(_ peer: StudioPairedPeerInfo) {
        auditLog.record(RemotePairAuditEvent(
            at: Date(), event: "peer_revoked", requesterStableID: peer.stableID, requesterDeviceName: peer.deviceName,
            detail: "mac_sheet"
        ))
        notifier.notify(title: "Design Studio", body: "페어링을 해제했습니다: \(peer.deviceName)")
    }

    // MARK: Listener, status file, commands

    private func syncListener() async {
        guard let host, let service else { return }
        let wanted = await host.shouldListen() && hostContext() != nil
        let open = await service.isRemotePairListening
        if wanted, !open {
            await service.setRemotePairHandler { connection, peer in
                await host.handle(connection, peer: peer)
            }
        } else if !wanted, open {
            await service.setRemotePairHandler(nil)
        }
        await host.setListening(await service.isRemotePairListening)
    }

    private func refresh() async {
        guard let host else { return }
        status = await host.publicStatus()
        writeStatusFile()
    }

    /// The CLI's view: node state, switches, window and last outcome. Never a code, offer, login link or lease.
    private func writeStatusFile() {
        struct File: Encodable {
            var updatedAt: Date
            var nodeState: String
            var remotePairing: RemotePairPublicStatus
        }
        let file = File(updatedAt: Date(), nodeState: hub?.nodeSnapshot.state.statusCode ?? "stopped", remotePairing: status)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(file) {
            RemotePairFiles.writeAtomically(data, to: statusURL)
        }
    }

    private func requestOwnerSetup() {
        guard setup == nil, let host, let context = hostContext(), let client = consent as? RemoteSudoConsentClient,
              lastSetup.map({ Date().timeIntervalSince($0) >= 30 }) ?? true else { return }
        lastSetup = Date()
        setup = Task {
            defer { setup = nil }
            let before = await host.currentSettings()
            guard !Task.isCancelled else { return }
            do {
                if !before.isRemoteApprovalUsable {
                    let device = try await client.enablePairing(for: context)
                    guard !Task.isCancelled, hostContext() == context,
                          await host.applyOwnerApproval(device, ifUnchanged: before) else {
                        message = "승인 기기 설정을 확인하지 못했습니다."
                        return
                    }
                }
                await syncListener()
                guard !Task.isCancelled, await host.listening else { return }
                _ = await host.openWindow(source: "remote_owner")
            } catch {
                message = "RemoteSudo의 설정 승인이 완료되지 않았습니다."
            }
            await refresh()
        }
    }

    private func pollOnce() async {
        guard let host else { return }
        await cydeckRelay.poll()
        await host.tick()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: commandDirectory.path)) ?? []
        for name in names.sorted() where name.hasSuffix(".json") {
            let url = commandDirectory.appendingPathComponent(name)
            let data = try? Data(contentsOf: url)
            try? FileManager.default.removeItem(at: url)
            guard let data, data.count < 4096,
                  let command = try? JSONDecoder().decode(RemotePairCommand.self, from: data) else { continue }
            switch command.command {
            case "request-setup":
                if let issuedAt = command.issuedAt, abs(issuedAt.timeIntervalSinceNow) < 20 {
                    requestOwnerSetup()
                }
            case "remote-open":
                if case .refused(let reason) = await host.openWindow(source: "cli") {
                    message = Self.refusalText(reason)
                }
            case "cancel":
                setup?.cancel()
                await host.cancelAll(source: "cli")
            default:
                continue
            }
        }
        await refresh()
    }

    static func refusalText(_ reason: String) -> String {
        switch reason {
        case "remote_approval_unavailable": "원격 승인 꺼짐 — 승인 기기가 없거나 원격 승인이 꺼져 있습니다. 원격 요청은 모두 거부됩니다."
        case "mac_node_needs_login": "Mac Tailscale 노드가 연결되지 않아 요청 창을 열 수 없습니다."
        default: "요청 창을 열지 못했습니다."
        }
    }
}

struct RemotePairCommand: Codable {
    var command: String
    var issuedAt: Date?
}

/// Bridges the coordinator actor to the main-actor controller.
final class MacRemotePairEnvironment: RemotePairHostEnvironment, @unchecked Sendable {
    private weak var controller: MacRemotePairingController?

    init(controller: MacRemotePairingController) { self.controller = controller }

    func hostContext() async -> RemotePairHostContext? { await controller?.hostContext() }
    func isScreenOfferOpen() async -> Bool { await controller?.isScreenOfferOpen() ?? true }
    func openClaimOffer() async throws -> String {
        guard let controller = await controller else { throw StudioClientPairingError.cancelled }
        return try await controller.openClaimOffer()
    }
    func closeClaimOffer() async { await controller?.closeClaimOffer() }
    func pairedPeers() async -> [StudioPairedPeerInfo] { await controller?.pairedPeers() ?? [] }
    func removePairedPeer(stableID: String) async throws { try await controller?.removePairedPeer(stableID: stableID) }
}
#endif
