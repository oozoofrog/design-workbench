import CoreGraphics
import Foundation
import Network
internal import Swiftail
internal import SwiftailBase
internal import SwiftailPairing

// MARK: - Public Boundary Types (zero Swiftail leakage)

public enum StudioTailnetState: Sendable, Equatable {
    case stopped
    case starting
    case needsLogin(URL)
    case needsMachineAuth
    case running
    case failed(String)

    public var isRunning: Bool {
        if case .running = self { return true }
        return false
    }

    public var statusCode: String {
        switch self {
        case .stopped: return "stopped"
        case .starting: return "starting"
        case .needsLogin: return "needs_login"
        case .needsMachineAuth: return "needs_machine_auth"
        case .running: return "running"
        case .failed: return "error"
        }
    }
}

public struct StudioTailnetSnapshot: Sendable, Equatable {
    public var state: StudioTailnetState
    public var fqdn: String?
    public var stableID: String?
    public var peerCount: Int
    public var tailnetLockSignCommand: String?

    public init(
        state: StudioTailnetState = .stopped,
        fqdn: String? = nil,
        stableID: String? = nil,
        peerCount: Int = 0,
        tailnetLockSignCommand: String? = nil
    ) {
        self.state = state
        self.fqdn = fqdn
        self.stableID = stableID
        self.peerCount = peerCount
        self.tailnetLockSignCommand = tailnetLockSignCommand
    }
}

public struct StudioPairedPeerInfo: Codable, Sendable, Equatable, Identifiable {
    public var id: String { stableID }
    public var stableID: String
    public var deviceName: String
    public var nodeName: String
    public var loginName: String
    public var pairedAt: Date

    public init(
        stableID: String,
        deviceName: String,
        nodeName: String,
        loginName: String,
        pairedAt: Date
    ) {
        self.stableID = stableID
        self.deviceName = deviceName
        self.nodeName = nodeName
        self.loginName = loginName
        self.pairedAt = pairedAt
    }
}

public struct StudioPairedHostInfo: Codable, Sendable, Equatable {
    public var host: String
    public var stableID: String
    public var name: String
    public var pairedAt: Date

    public init(host: String, stableID: String, name: String, pairedAt: Date) {
        self.host = host
        self.stableID = stableID
        self.name = name
        self.pairedAt = pairedAt
    }
}

public struct StudioOpenOfferInfo: @unchecked Sendable {
    public let url: URL?
    public let qrCode: CGImage?
    public let expiresAt: Date
    public let carriesAuthKey: Bool

    public init(url: URL?, qrCode: CGImage?, expiresAt: Date, carriesAuthKey: Bool) {
        self.url = url
        self.qrCode = qrCode
        self.expiresAt = expiresAt
        self.carriesAuthKey = carriesAuthKey
    }
}

public struct StudioOfferPreview: Sendable, Equatable {
    public let link: String
    public let host: String
    public let port: UInt16
    public let expiresAt: Date
    public let carriesAuthKey: Bool

    public init(link: String, host: String, port: UInt16, expiresAt: Date, carriesAuthKey: Bool) {
        self.link = link
        self.host = host
        self.port = port
        self.expiresAt = expiresAt
        self.carriesAuthKey = carriesAuthKey
    }
}

public struct StudioPairingApprovalRequest: Sendable, Identifiable {
    public let id: UUID
    public let stableID: String
    public let deviceName: String
    public let nodeName: String
    public let loginName: String
    public let confirmationCode: String

    public init(
        id: UUID,
        stableID: String,
        deviceName: String,
        nodeName: String,
        loginName: String,
        confirmationCode: String
    ) {
        self.id = id
        self.stableID = stableID
        self.deviceName = deviceName
        self.nodeName = nodeName
        self.loginName = loginName
        self.confirmationCode = confirmationCode
    }
}

/// A tailnet peer on an unpaired connection, as this node's netmap reports it (`whoIs`), never as the peer claims.
/// Endpoints are the tailnet addresses of the two ends of this connection.
public struct StudioRemotePeerIdentity: Sendable, Equatable {
    public var stableID: String
    public var nodeName: String
    public var loginName: String
    public var remoteAddress: String
    public var remotePort: UInt16
    public var localAddress: String
    public var localPort: UInt16
    /// This node's own StableID at connect time.
    public var localStableID: String

    public init(
        stableID: String, nodeName: String, loginName: String,
        remoteAddress: String, remotePort: UInt16, localAddress: String, localPort: UInt16, localStableID: String
    ) {
        self.stableID = stableID
        self.nodeName = nodeName
        self.loginName = loginName
        self.remoteAddress = remoteAddress
        self.remotePort = remotePort
        self.localAddress = localAddress
        self.localPort = localPort
        self.localStableID = localStableID
    }

    /// Builds the identity only from this node's netmap answer for the connection's remote address (`whoIs`):
    /// nil when the address is unknown, either StableID is missing, or the "peer" is this node itself. A peer's
    /// own claims (names, addresses in a message) never feed into it.
    public static func fromNetmap(
        peerStableID: String?, peerNodeName: String, peerLoginName: String, selfStableID: String?,
        remoteAddress: String, remotePort: UInt16, localAddress: String, localPort: UInt16
    ) -> StudioRemotePeerIdentity? {
        guard let peerStableID, !peerStableID.isEmpty, let selfStableID, !selfStableID.isEmpty,
              peerStableID != selfStableID else { return nil }
        return StudioRemotePeerIdentity(
            stableID: peerStableID, nodeName: peerNodeName, loginName: peerLoginName,
            remoteAddress: remoteAddress, remotePort: remotePort, localAddress: localAddress, localPort: localPort,
            localStableID: selfStableID
        )
    }
}

public protocol ByteStreamConnection: Sendable {
    func read(upTo maximumLength: Int) async throws -> [UInt8]?
    func write(_ bytes: [UInt8]) async throws
    func finishWriting() async throws
    func close() async
    func abort() async
}

public enum StudioClientPairingError: LocalizedError, Sendable, Equatable {
    case invalidOffer(String)
    case needsTailscaleLogin(URL)
    case needsMachineApproval
    case hostVerificationFailed
    case nodeNotRunning(String)
    case pairingFailed(String)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .invalidOffer(let reason):
            return reason
        case .needsTailscaleLogin:
            return "Tailscale sign-in is required before pairing can complete."
        case .needsMachineApproval:
            return "This device needs approval in your Tailscale admin console."
        case .hostVerificationFailed:
            return "Remote peer identity did not match the paired Mac."
        case .nodeNotRunning(let detail):
            return detail
        case .pairingFailed(let detail):
            return detail
        case .cancelled:
            return "Pairing cancelled."
        }
    }
}

public enum PairingDeviceNameSanitizer {
    public static let maxBytes = 64

    /// Strips Unicode Control (Cc) and Format (Cf) characters (preserving ZWJ/ZWNJ) and truncates to <= 64 UTF-8 bytes.
    public static func sanitize(_ raw: String, fallback: String = "Device") -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in raw.unicodeScalars {
            let category = scalar.properties.generalCategory
            if category == .control { continue }
            if category == .format, scalar.value != 0x200C, scalar.value != 0x200D { continue }
            scalars.append(scalar)
        }
        let cleaned = String(scalars).trimmingCharacters(in: .whitespacesAndNewlines)
        var out = ""
        var used = 0
        for ch in cleaned {
            let byteCount = String(ch).utf8.count
            if used + byteCount > maxBytes { break }
            out.append(ch)
            used += byteCount
        }
        let trimmed = out.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? fallback : trimmed
    }
}

// MARK: - Internal Helpers

private struct TailnetConnectionStreamAdapter: ByteStreamConnection {
    let connection: TailnetConnection

    func read(upTo maximumLength: Int) async throws -> [UInt8]? {
        try await connection.read(upTo: maximumLength)
    }

    func write(_ bytes: [UInt8]) async throws {
        try await connection.write(bytes)
    }

    func finishWriting() async throws {
        try await connection.finishWriting()
    }

    func close() async {
        await connection.close()
    }

    func abort() async {
        await connection.abort()
    }
}

private enum SwiftailPathFollower {
    private static let tunnelPrefixes = [
        "utun", "ipsec", "ppp", "tun", "tap", "gif", "stf", "awdl", "llw", "anpi", "ap",
    ]

    static func follow(node: TailnetNode) async {
        let monitor = NWPathMonitor()
        let (paths, sink) = AsyncStream.makeStream(of: NWPath.self, bufferingPolicy: .bufferingNewest(1))
        monitor.pathUpdateHandler = { sink.yield($0) }
        monitor.start(queue: DispatchQueue(label: "dev.oozoofrog.design-workbench.swiftail.path"))
        defer { monitor.cancel() }

        await withTaskCancellationHandler {
            for await path in paths where path.status == .satisfied {
                let chosen = path.availableInterfaces.first { iface in
                    guard [.wifi, .wiredEthernet, .cellular].contains(iface.type) else { return false }
                    return !tunnelPrefixes.contains { prefix in
                        iface.name.hasPrefix(prefix) && iface.name.dropFirst(prefix.count).allSatisfy(\.isNumber)
                    }
                }
                if let chosen {
                    await node.setDefaultInterface(chosen)
                }
            }
        } onCancel: {
            sink.finish()
        }
    }
}

private func ensurePrivateDirectory(_ url: URL) throws {
    try FileManager.default.createDirectory(
        at: url,
        withIntermediateDirectories: true,
        attributes: [.posixPermissions: 0o700]
    )
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
}

private func snapshotFromNode(_ node: TailnetNode) async -> StudioTailnetSnapshot {
    let st = await node.status
    let mappedState: StudioTailnetState = switch st.state {
    case .starting: .starting
    case .needsLogin(let url): .needsLogin(url)
    case .needsMachineAuth: .needsMachineAuth
    case .running: .running
    }
    let lockCommand = st.tailnetLock.signingRequest.map {
        "tailscale lock sign \($0.nodeKey) \($0.lockKey)"
    }
    return StudioTailnetSnapshot(
        state: mappedState,
        fqdn: st.fqdn,
        stableID: st.stableID,
        peerCount: st.peerCount,
        tailnetLockSignCommand: lockCommand
    )
}

private func pairedPeerInfo(from peer: PairedPeer) -> StudioPairedPeerInfo {
    StudioPairedPeerInfo(
        stableID: peer.peer.stableID,
        deviceName: peer.deviceName,
        nodeName: peer.peer.computedName,
        loginName: peer.peer.loginName,
        pairedAt: peer.pairedAt
    )
}

private func pairingOfferErrorMessage(_ error: PairingOfferError) -> String {
    switch error {
    case .notAnOffer: return "Not a Design Studio pairing QR code or link."
    case .invalidHost: return "Pairing link contains an invalid Mac host name."
    case .invalidPort: return "Pairing link contains an invalid port."
    case .invalidSecret: return "Pairing link secret is invalid or incomplete."
    case .invalidExpiry: return "Pairing link expiration timestamp is invalid."
    case .invalidAuthKey: return "Pairing link Tailscale auth key is invalid."
    case .wrappedAuthKey: return "Tailnet-Lock wrapped auth keys are not permitted in pairing links."
    }
}

private func pairingErrorMessage(_ error: PairingError) -> String {
    switch error {
    case .invalidConfiguration(let detail): return "Pairing configuration error: \(detail)"
    case .invalidAuthKey: return "The Tailscale auth key in this offer was rejected."
    case .notRunning: return "Tailnet node is not ready with an FQDN yet."
    case .storeUnreadable: return "Pairing peer store directory permissions or contents are invalid."
    case .storeInUse: return "Pairing peer store is already in use."
    case .storeWriteFailed: return "Failed to persist paired device list."
    case .unreachable: return "Could not reach your paired Mac within 60 seconds. Verify Tailscale/Tailnet Lock status and retry."
    case .notOnTailnet: return "Device is not currently on the tailnet."
    case .rejected: return "Pairing offer expired, was already used, or secret mismatched."
    case .hostNotVerified: return "Host verification failed during pairing."
    case .denied: return "Pairing request was denied on Mac."
    case .timedOut: return "Pairing approval timed out on Mac."
    case .protocolViolation: return "Pairing protocol mismatch between Mac and device."
    case .cancelled: return "Pairing cancelled."
    }
}

// MARK: - Mac Host Service (Pairing Port 4747 + Hub HTTP/SSE Port 4748)

public actor StudioTailnetHostService {
    private let nodeDirectory: URL
    private let pairingDirectory: URL
    private let hostname: String
    private let pairingPort: UInt16
    private let hubPort: UInt16

    private let onSnapshotChange: @Sendable (StudioTailnetSnapshot) -> Void
    private let onPeersChange: @Sendable ([StudioPairedPeerInfo]) -> Void
    private let onApprovalAdded: @Sendable (StudioPairingApprovalRequest) -> Void
    private let onApprovalRemoved: @Sendable (UUID) -> Void
    private let onOfferClosed: @Sendable () -> Void
    private let onHubConnection: @Sendable (any ByteStreamConnection, StudioPairedPeerInfo) async -> Void

    private var node: TailnetNode?
    private var pairingHost: PairingHost?
    private var hubListener: TailnetListener?
    private var runTask: Task<Void, Never>?
    private var pendingApprovals: [UUID: CheckedContinuation<Bool, Never>] = [:]
    private var lastSnapshot = StudioTailnetSnapshot(state: .stopped)
    private let remotePairPort: UInt16
    private var remotePairHandler: (@Sendable (any ByteStreamConnection, StudioRemotePeerIdentity) async -> Void)?
    private var remotePairListener: TailnetListener?
    private var remotePairTask: Task<Void, Never>?
    private var preApprovalResolver: (@Sendable (StudioPairingApprovalRequest) async -> Bool?)?

    public init(
        nodeDirectory: URL,
        pairingDirectory: URL,
        hostname: String,
        pairingPort: UInt16 = 4747,
        hubPort: UInt16 = 4748,
        remotePairPort: UInt16 = 4749,
        onSnapshotChange: @escaping @Sendable (StudioTailnetSnapshot) -> Void,
        onPeersChange: @escaping @Sendable ([StudioPairedPeerInfo]) -> Void,
        onApprovalAdded: @escaping @Sendable (StudioPairingApprovalRequest) -> Void,
        onApprovalRemoved: @escaping @Sendable (UUID) -> Void,
        onOfferClosed: @escaping @Sendable () -> Void,
        onHubConnection: @escaping @Sendable (any ByteStreamConnection, StudioPairedPeerInfo) async -> Void
    ) {
        self.nodeDirectory = nodeDirectory
        self.pairingDirectory = pairingDirectory
        self.hostname = hostname
        self.pairingPort = pairingPort
        self.hubPort = hubPort
        self.remotePairPort = remotePairPort
        self.onSnapshotChange = onSnapshotChange
        self.onPeersChange = onPeersChange
        self.onApprovalAdded = onApprovalAdded
        self.onApprovalRemoved = onApprovalRemoved
        self.onOfferClosed = onOfferClosed
        self.onHubConnection = onHubConnection
    }

    public func hasSavedIdentity() -> Bool {
        (try? TailnetNode.hasSavedIdentity(in: nodeDirectory)) ?? false
    }

    public func currentSnapshot() -> StudioTailnetSnapshot {
        lastSnapshot
    }

    public func start(authKey: String? = nil) async {
        if runTask != nil { return }
        do {
            try ensurePrivateDirectory(nodeDirectory)
            try ensurePrivateDirectory(pairingDirectory)

            let createdNode = try TailnetNode(
                configuration: NodeConfiguration(
                    stateDirectory: nodeDirectory,
                    hostname: hostname,
                    authKey: authKey
                ),
                device: .inProcess
            )
            let createdPairing = try await PairingHost(
                node: createdNode,
                port: pairingPort,
                storeDirectory: pairingDirectory
            ) { [weak self] request in
                guard let self else { return false }
                return await self.awaitApproval(for: request)
            }
            let hubListener = try await createdNode.listen(port: hubPort)

            self.node = createdNode
            self.pairingHost = createdPairing
            self.hubListener = hubListener

            let initialPeers = await createdPairing.pairedPeers.map(pairedPeerInfo)
            onPeersChange(initialPeers)
            await emitSnapshot(StudioTailnetSnapshot(state: .starting))

            await openRemotePairListenerIfNeeded()

            runTask = Task { [weak self] in
                guard let self else { return }
                await self.runLoop(
                    node: createdNode,
                    pairingHost: createdPairing,
                    hubListener: hubListener
                )
            }
        } catch {
            await stop()
            await emitSnapshot(StudioTailnetSnapshot(state: .failed(error.localizedDescription)))
        }
    }

    public func stop() async {
        cancelAllApprovals()
        await closeRemotePairListener()
        let existingListener = hubListener
        hubListener = nil
        await existingListener?.close()
        let existingTask = runTask
        runTask = nil
        existingTask?.cancel()
        if let existingTask {
            await existingTask.value
        }
        pairingHost = nil
        node = nil
        await emitSnapshot(StudioTailnetSnapshot(state: .stopped))
    }

    public func logOutAndReset() async throws {
        await stop()
        try ensurePrivateDirectory(nodeDirectory)
        let tempNode = try TailnetNode(
            configuration: NodeConfiguration(stateDirectory: nodeDirectory, hostname: hostname),
            device: .inProcess
        )
        try? await tempNode.logOut()
        try? FileManager.default.removeItem(at: nodeDirectory)
        try ensurePrivateDirectory(nodeDirectory)
    }

    public func refreshDefaultInterface() async {
        guard let node else { return }
        let monitor = NWPathMonitor()
        let path: NWPath = await withCheckedContinuation { cont in
            let queue = DispatchQueue(label: "dev.oozoofrog.design-workbench.swiftail.rebind")
            nonisolated(unsafe) var resumed = false
            monitor.pathUpdateHandler = { p in
                guard !resumed else { return }
                resumed = true
                monitor.cancel()
                cont.resume(returning: p)
            }
            monitor.start(queue: queue)
        }
        let tunnelPrefixes = ["utun", "ipsec", "ppp", "tun", "tap", "gif", "stf", "awdl", "llw", "anpi", "ap"]
        if let chosen = path.availableInterfaces.first(where: { iface in
            guard [.wifi, .wiredEthernet, .cellular].contains(iface.type) else { return false }
            return !tunnelPrefixes.contains { prefix in
                iface.name.hasPrefix(prefix) && iface.name.dropFirst(prefix.count).allSatisfy(\.isNumber)
            }
        }) {
            await node.setDefaultInterface(chosen)
        }
    }

    public func openKeylessOffer(baseURL: URL, lifetimeSeconds: Int = 600) async throws -> StudioOpenOfferInfo {
        guard let pairingHost else {
            throw StudioClientPairingError.nodeNotRunning("Tailnet host service is not running.")
        }
        do throws(PairingError) {
            let offer = try await pairingHost.openOffer(
                lifetime: .seconds(Int64(max(60, min(3600, lifetimeSeconds)))),
                authKey: nil
            )
            return StudioOpenOfferInfo(
                url: offer.url(base: baseURL),
                qrCode: offer.qrCode(base: baseURL),
                expiresAt: offer.expires,
                carriesAuthKey: false
            )
        } catch {
            throw StudioClientPairingError.pairingFailed(pairingErrorMessage(error))
        }
    }

    public func openOAuthOffer(
        clientID: String,
        clientSecret: String,
        tags: [String],
        baseURL: URL,
        lifetimeSeconds: Int = 600
    ) async throws -> StudioOpenOfferInfo {
        guard let pairingHost else {
            throw StudioClientPairingError.nodeNotRunning("Tailnet host service is not running.")
        }
        let ttl = Int64(max(60, min(3600, lifetimeSeconds)))
        let client = TailscaleOAuthClient(id: clientID, secret: clientSecret, tags: tags)
        let issued: IssuedAuthKey
        do throws(AuthKeyIssueError) {
            let issuer = try AuthKeyIssuer(client: client)
            issued = try await issuer.issue(lifetime: .seconds(ttl))
        } catch {
            throw StudioClientPairingError.pairingFailed(authKeyErrorMessage(error))
        }

        do throws(PairingError) {
            let offer = try await pairingHost.openOffer(
                lifetime: .seconds(ttl),
                authKey: issued.key
            )
            // Security contract (SwiftailPairing §3): omit custom-scheme URL when carrying authKey.
            return StudioOpenOfferInfo(
                url: nil,
                qrCode: offer.qrCode(base: baseURL),
                expiresAt: offer.expires,
                carriesAuthKey: true
            )
        } catch {
            throw StudioClientPairingError.pairingFailed(pairingErrorMessage(error))
        }
    }

    public func closeOffer() async {
        await pairingHost?.closeOffer()
        onOfferClosed()
    }

    public func pairedPeers() async -> [StudioPairedPeerInfo] {
        guard let pairingHost else { return [] }
        return await pairingHost.pairedPeers.map(pairedPeerInfo)
    }

    public func removePairedPeer(stableID: String) async throws {
        guard let pairingHost else { return }
        do throws(PairingError) {
            try await pairingHost.removePairedPeer(withStableID: stableID)
            let updated = await pairingHost.pairedPeers.map(pairedPeerInfo)
            onPeersChange(updated)
        } catch {
            throw StudioClientPairingError.pairingFailed(pairingErrorMessage(error))
        }
    }

    /// Opens (handler set) or closes (nil) the remote-pairing port. Each accepted connection reaches the handler
    /// only after `whoIs` names its peer; unknown addresses are aborted. The port stays closed while the node is
    /// stopped and reopens on the next start while a handler is set.
    public func setRemotePairHandler(
        _ handler: (@Sendable (any ByteStreamConnection, StudioRemotePeerIdentity) async -> Void)?
    ) async {
        remotePairHandler = handler
        if handler == nil {
            await closeRemotePairListener()
        } else {
            await openRemotePairListenerIfNeeded()
        }
    }

    public var isRemotePairListening: Bool { remotePairListener != nil }

    /// Consulted before a pairing request is shown on the Mac. A non-nil answer decides the request without the
    /// approval sheet; nil falls through to the owner's on-screen decision.
    public func setPreApprovalResolver(_ resolver: (@Sendable (StudioPairingApprovalRequest) async -> Bool?)?) {
        preApprovalResolver = resolver
    }

    private func openRemotePairListenerIfNeeded() async {
        guard remotePairListener == nil, let handler = remotePairHandler, let node else { return }
        let listener: TailnetListener
        do {
            listener = try await node.listen(port: remotePairPort)
        } catch {
            return
        }
        remotePairListener = listener
        remotePairTask = Task {
            await withDiscardingTaskGroup { group in
                for await connection in listener {
                    group.addTask {
                        let peer = await node.whoIs(connection.remoteEndpoint.address)
                        let selfStableID = await node.status.stableID
                        guard let peer, let identity = StudioRemotePeerIdentity.fromNetmap(
                            peerStableID: peer.stableID, peerNodeName: peer.computedName, peerLoginName: peer.loginName,
                            selfStableID: selfStableID,
                            remoteAddress: "\(connection.remoteEndpoint.address)", remotePort: connection.remoteEndpoint.port,
                            localAddress: "\(connection.localEndpoint.address)", localPort: connection.localEndpoint.port
                        ) else {
                            await connection.abort()
                            return
                        }
                        await handler(TailnetConnectionStreamAdapter(connection: connection), identity)
                    }
                }
            }
        }
    }

    private func closeRemotePairListener() async {
        let listener = remotePairListener
        remotePairListener = nil
        await listener?.close()
        remotePairTask?.cancel()
        remotePairTask = nil
    }

    public func respondToApproval(id: UUID, approve: Bool) {
        guard let cont = pendingApprovals.removeValue(forKey: id) else { return }
        onApprovalRemoved(id)
        cont.resume(returning: approve)
    }

    // MARK: Private Host Loops

    private func runLoop(
        node: TailnetNode,
        pairingHost: PairingHost,
        hubListener: TailnetListener
    ) async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                do throws(NodeError) {
                    try await node.run()
                } catch {
                    await self.emitSnapshot(StudioTailnetSnapshot(state: .failed(error.localizedDescription)))
                }
                await hubListener.close()
            }
            group.addTask {
                await SwiftailPathFollower.follow(node: node)
            }
            group.addTask {
                for await _ in node.events {
                    let snap = await snapshotFromNode(node)
                    await self.emitSnapshot(snap)
                }
            }
            group.addTask {
                try? await pairingHost.run()
            }
            group.addTask {
                for await event in pairingHost.events {
                    switch event {
                    case .pairedPeerAdded, .pairedPeerRemoved:
                        let peers = await pairingHost.pairedPeers.map(pairedPeerInfo)
                        await self.deliverPeers(peers)
                    case .offerChanged(let offerState):
                        switch offerState {
                        case .used, .expired, .closed:
                            await self.deliverOfferClosed()
                        case .opened:
                            break
                        }
                    }
                }
            }
            group.addTask {
                await withDiscardingTaskGroup { connGroup in
                    for await connection in hubListener {
                        connGroup.addTask {
                            guard let peer = await node.whoIs(connection.remoteEndpoint.address),
                                  let paired = await pairingHost.pairedPeer(withStableID: peer.stableID) else {
                                await connection.abort()
                                return
                            }
                            let stream = TailnetConnectionStreamAdapter(connection: connection)
                            await self.onHubConnection(stream, pairedPeerInfo(from: paired))
                        }
                    }
                }
            }

            await group.waitForAll()
        }
        await hubListener.close()
    }

    private func emitSnapshot(_ snap: StudioTailnetSnapshot) {
        lastSnapshot = snap
        onSnapshotChange(snap)
    }

    private func deliverPeers(_ peers: [StudioPairedPeerInfo]) {
        onPeersChange(peers)
    }

    private func deliverOfferClosed() {
        onOfferClosed()
    }

    private func awaitApproval(for request: PairingRequest) async -> Bool {
        let approvalID = UUID()
        let item = StudioPairingApprovalRequest(
            id: approvalID,
            stableID: request.peer.stableID,
            deviceName: request.deviceName,
            nodeName: request.peer.computedName,
            loginName: request.peer.loginName,
            confirmationCode: request.confirmationCode
        )
        if let resolver = preApprovalResolver, let decided = await resolver(item) {
            return decided
        }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                pendingApprovals[approvalID] = continuation
                onApprovalAdded(item)
            }
        } onCancel: {
            Task { await self.cancelApproval(id: approvalID) }
        }
    }

    private func cancelApproval(id: UUID) {
        guard let cont = pendingApprovals.removeValue(forKey: id) else { return }
        onApprovalRemoved(id)
        cont.resume(returning: false)
    }

    private func cancelAllApprovals() {
        let items = pendingApprovals
        pendingApprovals.removeAll()
        for (id, cont) in items {
            onApprovalRemoved(id)
            cont.resume(returning: false)
        }
    }

    private func authKeyErrorMessage(_ error: AuthKeyIssueError) -> String {
        switch error {
        case .invalidClient: return "OAuth Client ID or Secret format is invalid."
        case .invalidTags: return "Tailscale OAuth tag must start with tag: followed by a letter."
        case .invalidLifetime: return "Auth key lifetime is invalid."
        case .invalidBaseURL: return "Tailscale API base URL is invalid."
        case .clientRejected: return "Tailscale rejected the OAuth client credentials."
        case .unauthorized: return "OAuth client is not authorized."
        case .forbidden: return "OAuth client lacks auth_keys write permission or requested tag."
        case .http(let status): return "Tailscale API returned HTTP \(status)."
        case .invalidResponse: return "Invalid response from Tailscale API."
        case .network: return "Network error issuing Tailscale auth key."
        case .cancelled: return "Auth key issuance cancelled."
        }
    }
}

#if os(macOS)
/// A temporary listener on the running Studio node. It never changes the
/// pairing handler, pre-approvals, or the paired hub's authorization policy.
public struct StudioCydeckListener: Sendable {
    public static let port: UInt16 = 4751
    public let host: String
    private let node: TailnetNode
    private let listener: TailnetListener

    fileprivate init(node: TailnetNode, host: String) async throws {
        self.node = node
        self.host = host
        listener = try await node.listen(port: Self.port)
    }

    /// Only the node's authenticated netmap can identify the remote device.
    /// The caller must separately validate its single-use invitation.
    public func accept() async -> (any ByteStreamConnection)? {
        for await connection in listener {
            let peer = await node.whoIs(connection.remoteEndpoint.address)
            let status = await node.status
            guard !Task.isCancelled, status.state == .running,
                  connection.localEndpoint.address.description == host,
                  let peer, StudioRemotePeerIdentity.fromNetmap(
                    peerStableID: peer.stableID, peerNodeName: peer.computedName, peerLoginName: peer.loginName,
                    selfStableID: status.stableID,
                    remoteAddress: connection.remoteEndpoint.address.description, remotePort: connection.remoteEndpoint.port,
                    localAddress: host, localPort: connection.localEndpoint.port
                  ) != nil else {
                await connection.abort()
                continue
            }
            return TailnetConnectionStreamAdapter(connection: connection)
        }
        return nil
    }

    public func close() async { await listener.close() }
}

extension StudioTailnetHostService {
    public func listenForCydeck() async throws -> StudioCydeckListener {
        guard let node else { throw StudioClientPairingError.nodeNotRunning("Studio node is offline.") }
        let status = await node.status
        guard status.state == .running, status.stableID?.isEmpty == false,
              let address = status.addresses.first(where: { $0.isIPv4 }), self.node === node else {
            throw StudioClientPairingError.nodeNotRunning("Studio node has no active tailnet IPv4 address.")
        }
        return try await StudioCydeckListener(node: node, host: address.description)
    }
}
#endif

// MARK: - iOS / iPadOS Client Service (In-Process Joiner + Persistent Dialer)

public actor StudioTailnetClientService {
    private let nodeDirectory: URL
    private let hostname: String
    private let onSnapshotChange: @Sendable (StudioTailnetSnapshot) -> Void

    private var node: TailnetNode?
    private var runTask: Task<Void, Never>?
    private var lastSnapshot = StudioTailnetSnapshot(state: .stopped)

    public init(
        nodeDirectory: URL,
        hostname: String,
        onSnapshotChange: @escaping @Sendable (StudioTailnetSnapshot) -> Void
    ) {
        self.nodeDirectory = nodeDirectory
        self.hostname = hostname
        self.onSnapshotChange = onSnapshotChange
    }

    public static func parseOffer(link: String) throws -> StudioOfferPreview {
        let trimmed = link.trimmingCharacters(in: .whitespacesAndNewlines)
        do throws(PairingOfferError) {
            let offer = try PairingOffer(link: trimmed)
            return StudioOfferPreview(
                link: trimmed,
                host: offer.host,
                port: offer.port,
                expiresAt: offer.expires,
                carriesAuthKey: offer.authKey != nil
            )
        } catch {
            throw StudioClientPairingError.invalidOffer(pairingOfferErrorMessage(error))
        }
    }

    public func hasSavedIdentity() -> Bool {
        (try? TailnetNode.hasSavedIdentity(in: nodeDirectory)) ?? false
    }

    public func currentSnapshot() -> StudioTailnetSnapshot {
        lastSnapshot
    }

    public func start(authKey: String? = nil) async {
        if runTask != nil { return }
        do {
            try ensurePrivateDirectory(nodeDirectory)
            let createdNode = try TailnetNode(
                configuration: NodeConfiguration(
                    stateDirectory: nodeDirectory,
                    hostname: hostname,
                    authKey: authKey
                ),
                device: .inProcess
            )
            self.node = createdNode
            emitSnapshot(StudioTailnetSnapshot(state: .starting))

            runTask = Task { [weak self] in
                guard let self else { return }
                await self.runLoop(node: createdNode)
            }
        } catch {
            await stop()
            emitSnapshot(StudioTailnetSnapshot(state: .failed(error.localizedDescription)))
        }
    }

    public func stop() async {
        let existingTask = runTask
        runTask = nil
        existingTask?.cancel()
        if let existingTask {
            await existingTask.value
        }
        node = nil
        emitSnapshot(StudioTailnetSnapshot(state: .stopped))
    }

    public func logOutAndReset() async throws {
        await stop()
        try ensurePrivateDirectory(nodeDirectory)
        let tempNode = try TailnetNode(
            configuration: NodeConfiguration(stateDirectory: nodeDirectory, hostname: hostname),
            device: .inProcess
        )
        try? await tempNode.logOut()
        try? FileManager.default.removeItem(at: nodeDirectory)
        try ensurePrivateDirectory(nodeDirectory)
    }

    public func waitUntilRunning(timeoutSeconds: Double = 60) async throws -> Bool {
        let deadline = ContinuousClock.now + .seconds(timeoutSeconds)
        while ContinuousClock.now < deadline {
            if Task.isCancelled { throw StudioClientPairingError.cancelled }
            guard let node else { return false }
            let snap = await snapshotFromNode(node)
            emitSnapshot(snap)
            switch snap.state {
            case .running:
                if snap.fqdn != nil { return true }
            case .needsLogin(let url):
                throw StudioClientPairingError.needsTailscaleLogin(url)
            case .needsMachineAuth:
                throw StudioClientPairingError.needsMachineApproval
            case .failed(let msg):
                throw StudioClientPairingError.nodeNotRunning(msg)
            case .starting, .stopped:
                break
            }
            try await Task.sleep(for: .milliseconds(200))
        }
        return false
    }

    public func pair(
        offerLink: String,
        deviceName: String,
        onAwaitingApproval: @escaping @Sendable (String) -> Void
    ) async throws -> StudioPairedHostInfo {
        let trimmed = offerLink.trimmingCharacters(in: .whitespacesAndNewlines)
        let offer: PairingOffer
        do throws(PairingOfferError) {
            offer = try PairingOffer(link: trimmed)
        } catch {
            throw StudioClientPairingError.invalidOffer(pairingOfferErrorMessage(error))
        }

        let safeName = PairingDeviceNameSanitizer.sanitize(deviceName, fallback: "Device")

        if node == nil || (lastSnapshot.state != .running && offer.authKey != nil) {
            if let authKey = offer.authKey, !hasSavedIdentity() {
                await stop()
                await start(authKey: authKey)
            } else if node == nil {
                await start(authKey: nil)
            }
        }

        let ready = try await waitUntilRunning(timeoutSeconds: 60)
        guard ready, let runningNode = node else {
            throw StudioClientPairingError.nodeNotRunning("Timed out waiting for Tailscale node connection.")
        }

        do throws(PairingError) {
            let paired = try await PairingJoiner.pair(
                with: offer,
                deviceName: safeName,
                node: runningNode,
                awaitingApproval: onAwaitingApproval
            )
            return StudioPairedHostInfo(
                host: paired.host,
                stableID: paired.stableID,
                name: paired.name,
                pairedAt: paired.pairedAt
            )
        } catch {
            if error == .cancelled {
                throw StudioClientPairingError.cancelled
            }
            throw StudioClientPairingError.pairingFailed(pairingErrorMessage(error))
        }
    }

    /// Dials an unpaired Mac for remote pairing or recovery. The returned identity comes from this node's netmap.
    public func connectUnpaired(host: String, port: UInt16) async throws -> (any ByteStreamConnection, StudioRemotePeerIdentity) {
        if node == nil { await start(authKey: nil) }
        guard try await waitUntilRunning(timeoutSeconds: 30), let node else {
            throw StudioClientPairingError.nodeNotRunning("Timed out waiting for Tailscale node connection.")
        }
        let conn: TailnetConnection
        do {
            conn = try await node.connect(to: host, port: port)
        } catch {
            throw StudioClientPairingError.pairingFailed("Could not reach the Mac on the tailnet.")
        }
        let peer = await node.whoIs(conn.remoteEndpoint.address)
        let selfStableID = await node.status.stableID
        guard let peer, let identity = StudioRemotePeerIdentity.fromNetmap(
            peerStableID: peer.stableID, peerNodeName: peer.computedName, peerLoginName: peer.loginName,
            selfStableID: selfStableID,
            remoteAddress: "\(conn.remoteEndpoint.address)", remotePort: conn.remoteEndpoint.port,
            localAddress: "\(conn.localEndpoint.address)", localPort: conn.localEndpoint.port
        ) else {
            await conn.abort()
            throw StudioClientPairingError.hostVerificationFailed
        }
        return (TailnetConnectionStreamAdapter(connection: conn), identity)
    }

    public func connect(to pairedHost: StudioPairedHostInfo, port: UInt16 = 4748) async throws -> any ByteStreamConnection {
        guard let node else {
            throw StudioClientPairingError.nodeNotRunning("Tailnet node is not started.")
        }
        let snapshot = await snapshotFromNode(node)
        guard snapshot.state.isRunning else {
            throw StudioClientPairingError.nodeNotRunning("Tailnet node is \(snapshot.state.statusCode).")
        }
        let conn = try await node.connect(to: pairedHost.host, port: port)
        guard let peer = await node.whoIs(conn.remoteEndpoint.address), peer.stableID == pairedHost.stableID else {
            await conn.abort()
            throw StudioClientPairingError.hostVerificationFailed
        }
        return TailnetConnectionStreamAdapter(connection: conn)
    }

    // MARK: Private Client Loop

    private func runLoop(node: TailnetNode) async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                do throws(NodeError) {
                    try await node.run()
                } catch {
                    await self.emitSnapshot(StudioTailnetSnapshot(state: .failed(error.localizedDescription)))
                }
            }
            group.addTask {
                await SwiftailPathFollower.follow(node: node)
            }
            group.addTask {
                for await _ in node.events {
                    let snap = await snapshotFromNode(node)
                    await self.emitSnapshot(snap)
                }
            }
            await group.waitForAll()
        }
    }

    private func emitSnapshot(_ snap: StudioTailnetSnapshot) {
        lastSnapshot = snap
        onSnapshotChange(snap)
    }
}
