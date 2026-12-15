#if os(macOS)
import CoreGraphics
import DesignWorkbenchSwiftailKit
import Foundation
import Observation

// MARK: - Snapshot value types
//
// Immutable, `Sendable & Equatable` copies of everything a macOS pane renders. They contain no references to
// `@Observable` stores, so a background layout queue (Swiftal, Phase A2) can consume them off the main actor.

struct StudioShellSnapshot: Sendable, Equatable {
    var stage: CenterStageMode
    var availableStages: [CenterStageMode]
    var windowTitle: String
    var activeProjectId: String?
    var activeProjectName: String?
    var activeProjectDir: String?
    var projects: [HubProjectSummary]
    var selectedCandidateId: String
    var selectedDraftId: String?
    var grayscaleSilhouette: Bool
    var isInspectorVisible: Bool
    var isLayersSidebarVisible: Bool
    var connectionLabel: String
    var isLive: Bool
    var isSamplePreview: Bool
    var hubEnabled: Bool
    var hubRunning: Bool
    var hubPeerCount: Int
    var pendingApprovalCount: Int
    var actionError: String?
    var statusBanner: String?
    /// `true` when neither a project session nor a standalone canvas is open (the project browser / welcome).
    var isProjectBrowser: Bool
    var isStandaloneCanvas: Bool
    var hasSession: Bool
}

struct InspectorSnapshot: Sendable, Equatable {
    var candidates: [CandidateDirection]
    var selectedCandidate: CandidateDirection?
    var selectedLayoutProfile: LayoutProfile?
    var selectedRationale: String
    var dials: DialSettings
    var defaultDials: DialSettings?
    var theme: ResolvedStudioTheme?
    var dials3D: Dial3DSettings?
    var rejectedPatterns: [String]
    var reviewerNotes: String
    var reviewStatus: ReviewStatus?
    /// Decision state of the active project (`reviewStatus.lastEvent`), if any.
    var projectDecision: ReviewDecisionOutcome?
}

struct SpecimenSnapshot: Sendable, Equatable {
    var projectName: String?
    var projectSummary: String?
    var candidates: [CandidateDirection]
    /// Effective layout profile per candidate, same order as `candidates`.
    var layoutProfiles: [LayoutProfile]
    var selectedCandidate: CandidateDirection?
    var theme: ResolvedStudioTheme?
    var dials: DialSettings
    var surfaceState: SpecimenStressState
    var grayscale: Bool
}

struct DraftBarSnapshot: Sendable, Equatable {
    var candidates: [CandidateDirection]
    var drafts: [MountedDraftInfo]
    var selectedCandidateId: String
    var selectedDraftId: String?
    var reviewStatus: ReviewStatus?
    var decisionStatusLabel: String
    var reviewerNoteDraft: String
}

struct PairedDeviceSnapshot: Sendable, Equatable, Identifiable {
    var id: String { stableID }
    var stableID: String
    var deviceName: String
    var nodeName: String
    var loginName: String
    var pairedAt: Date
}

struct PairingApprovalSnapshot: Sendable, Equatable, Identifiable {
    var id: UUID
    var stableID: String
    var deviceName: String
    var nodeName: String
    var loginName: String
    var confirmationCode: String
}

struct PairingSnapshot: Sendable, Equatable {
    var hubEnabled: Bool
    var hubRunning: Bool
    var statusCode: String
    var hostName: String
    /// Tailnet FQDN of this Mac (peer address), when the node is up.
    var tailnetAddress: String?
    var tailnetPeerCount: Int
    var pairedDevices: [PairedDeviceSnapshot]
    var pendingApprovals: [PairingApprovalSnapshot]
    var remotePairing: RemotePairPublicStatus?
    var recoveryKit: RemotePairPublicStatus.Recovery?
    /// A freshly created recovery kit is waiting to be shown (the codes themselves are never snapshotted).
    var hasFreshRecoveryKit: Bool
    var offerURI: String?
    var offerExpiresAt: Date?
    var offerCarriesAuthKey: Bool
    var lastError: String?
}

struct CanvasPageSummary: Sendable, Equatable, Identifiable {
    var id: UUID
    var name: String
}

struct CanvasLayerRow: Sendable, Equatable, Identifiable {
    var id: UUID
    var name: String
    var systemImage: String
    var depth: Int
    var visible: Bool
    var locked: Bool
    var hasChildren: Bool
}

struct CanvasSelectedNodeSnapshot: Sendable, Equatable {
    var id: UUID
    var name: String
    var systemImage: String
    var frame: CanvasRect
    var rotation: Double
    var opacity: Double
    var visible: Bool
    var locked: Bool
    var clipsContent: Bool
    var fillCount: Int
    var strokeCount: Int
    var effectCount: Int
    var hasAutoLayout: Bool
}

struct CanvasChromeSnapshot: Sendable, Equatable {
    var documentName: String
    var isStandalone: Bool
    var isDirty: Bool
    var activePageId: UUID
    var pages: [CanvasPageSummary]
    var components: [CanvasPageSummary]
    /// Flattened layer tree, top-most first (same order as the Layers sidebar).
    var layers: [CanvasLayerRow]
    var selectedNodeIds: Set<UUID>
    var activeTool: CanvasTool
    var zoom: Double
    var panX: Double
    var panY: Double
    var showGrid: Bool
    var showRulers: Bool
    var snapEnabled: Bool
    var canUndo: Bool
    var canRedo: Bool
    var selectedNode: CanvasSelectedNodeSnapshot?
}

// MARK: - Bridge

/// Publishes immutable pane snapshots derived from `StudioAppStore` / `CanvasEditorStore`.
///
/// Each channel runs `withObservationTracking` over only the values its snapshot reads, re-registers after every
/// change, and publishes only when the new snapshot is `!=` the previous one. Callbacks are `@Sendable` and are
/// invoked on the main actor; a Swiftal `Signal<Snapshot>` can be fed straight from them.
@MainActor
final class StudioViewStateBridge {
    typealias Handler<S> = @MainActor @Sendable (S) -> Void

    let store: StudioAppStore
    let canvasEditor: CanvasEditorStore

    var onShellChange: Handler<StudioShellSnapshot>?
    var onInspectorChange: Handler<InspectorSnapshot>?
    var onSpecimenChange: Handler<SpecimenSnapshot>?
    var onDraftBarChange: Handler<DraftBarSnapshot>?
    var onPairingChange: Handler<PairingSnapshot>?
    var onCanvasChromeChange: Handler<CanvasChromeSnapshot>?

    /// System appearance feeding `previewAppearance == .system` theme resolution. Updating it refreshes
    /// theme-bearing snapshots.
    var isSystemDark: Bool {
        didSet {
            guard oldValue != isSystemDark else { return }
            refreshNow()
        }
    }

    private(set) var shell: StudioShellSnapshot
    private(set) var inspector: InspectorSnapshot
    private(set) var specimen: SpecimenSnapshot
    private(set) var draftBar: DraftBarSnapshot
    private(set) var pairing: PairingSnapshot
    private(set) var canvasChrome: CanvasChromeSnapshot

    private var channels: [AnyChannel] = []
    private var isRunning = false

    init(store: StudioAppStore, canvasEditor: CanvasEditorStore? = nil, isSystemDark: Bool = false) {
        let editor = canvasEditor ?? store.canvasEditor
        self.store = store
        self.canvasEditor = editor
        self.isSystemDark = isSystemDark
        self.shell = Self.makeShell(store)
        self.inspector = Self.makeInspector(store, isSystemDark: isSystemDark)
        self.specimen = Self.makeSpecimen(store, isSystemDark: isSystemDark)
        self.draftBar = Self.makeDraftBar(store)
        self.pairing = Self.makePairing(store)
        self.canvasChrome = Self.makeCanvasChrome(editor)
    }

    /// Begins observation and publishes the initial snapshot of every channel. Idempotent.
    func start() {
        guard !isRunning else { return }
        isRunning = true
        channels = [
            makeChannel(compute: { [unowned self] in Self.makeShell(self.store) },
                        current: { [unowned self] in self.shell },
                        store: { [unowned self] in self.shell = $0 },
                        emit: { [unowned self] in self.onShellChange?($0) }),
            makeChannel(compute: { [unowned self] in Self.makeInspector(self.store, isSystemDark: self.isSystemDark) },
                        current: { [unowned self] in self.inspector },
                        store: { [unowned self] in self.inspector = $0 },
                        emit: { [unowned self] in self.onInspectorChange?($0) }),
            makeChannel(compute: { [unowned self] in Self.makeSpecimen(self.store, isSystemDark: self.isSystemDark) },
                        current: { [unowned self] in self.specimen },
                        store: { [unowned self] in self.specimen = $0 },
                        emit: { [unowned self] in self.onSpecimenChange?($0) }),
            makeChannel(compute: { [unowned self] in Self.makeDraftBar(self.store) },
                        current: { [unowned self] in self.draftBar },
                        store: { [unowned self] in self.draftBar = $0 },
                        emit: { [unowned self] in self.onDraftBarChange?($0) }),
            makeChannel(compute: { [unowned self] in Self.makePairing(self.store) },
                        current: { [unowned self] in self.pairing },
                        store: { [unowned self] in self.pairing = $0 },
                        emit: { [unowned self] in self.onPairingChange?($0) }),
            makeChannel(compute: { [unowned self] in Self.makeCanvasChrome(self.canvasEditor) },
                        current: { [unowned self] in self.canvasChrome },
                        store: { [unowned self] in self.canvasChrome = $0 },
                        emit: { [unowned self] in self.onCanvasChromeChange?($0) }),
        ]
        for channel in channels { channel.start(forceEmit: true) }
    }

    /// Cancels all pending observation. In-flight `onChange` hops become no-ops. Safe to call repeatedly.
    func stop() {
        isRunning = false
        for channel in channels { channel.stop() }
        channels = []
    }

    /// Recomputes every snapshot synchronously and publishes the ones that changed. Deterministic hook for tests;
    /// also used when non-observable inputs (system appearance) change.
    func refreshNow() {
        if isRunning {
            for channel in channels { channel.refresh() }
        } else {
            refreshWithoutObservation()
        }
    }

    private func refreshWithoutObservation() {
        publish(Self.makeShell(store), current: shell, set: { shell = $0 }, emit: onShellChange)
        publish(Self.makeInspector(store, isSystemDark: isSystemDark), current: inspector, set: { inspector = $0 }, emit: onInspectorChange)
        publish(Self.makeSpecimen(store, isSystemDark: isSystemDark), current: specimen, set: { specimen = $0 }, emit: onSpecimenChange)
        publish(Self.makeDraftBar(store), current: draftBar, set: { draftBar = $0 }, emit: onDraftBarChange)
        publish(Self.makePairing(store), current: pairing, set: { pairing = $0 }, emit: onPairingChange)
        publish(Self.makeCanvasChrome(canvasEditor), current: canvasChrome, set: { canvasChrome = $0 }, emit: onCanvasChromeChange)
    }

    private func publish<S: Equatable>(
        _ next: S,
        current: S,
        set: (S) -> Void,
        emit: Handler<S>?
    ) {
        guard next != current else { return }
        set(next)
        emit?(next)
    }

    private func makeChannel<S: Sendable & Equatable>(
        compute: @escaping @MainActor () -> S,
        current: @escaping @MainActor () -> S,
        store: @escaping @MainActor (S) -> Void,
        emit: @escaping @MainActor (S) -> Void
    ) -> AnyChannel {
        Channel(compute: compute, current: current, store: store, emit: emit)
    }

    // MARK: Snapshot builders (read only the values their snapshot needs, so tracking stays narrow)

    private static func makeShell(_ store: StudioAppStore) -> StudioShellSnapshot {
        let focused = store.focusedProjectId.flatMap { id in store.hubProjects.first { $0.projectId == id } }
        let hub = store.macHub
        let editor = store.canvasEditor
        let hasSession = store.session != nil
        let standalone = editor.isStandaloneMode
        let title: String = if let session = store.session {
            session.project.name
        } else if standalone {
            editor.document.name
        } else {
            "Design Studio"
        }
        return StudioShellSnapshot(
            stage: store.centerStageMode,
            availableStages: store.availableStages,
            windowTitle: title,
            activeProjectId: store.focusedProjectId,
            activeProjectName: store.session?.project.name ?? focused?.projectName,
            activeProjectDir: focused?.projectDir,
            projects: store.hubProjects,
            selectedCandidateId: store.selectedCandidateId,
            selectedDraftId: store.activeDraft?.id,
            grayscaleSilhouette: store.previewGrayscaleWireframe,
            isInspectorVisible: store.isInspectorVisible,
            isLayersSidebarVisible: store.isLayersSidebarVisible,
            connectionLabel: store.isSamplePreview ? "Sample" : store.connectionPhase.statusLabel,
            isLive: store.connectionPhase.isLive,
            isSamplePreview: store.isSamplePreview,
            hubEnabled: store.hubModeEnabled,
            hubRunning: hub?.nodeSnapshot.state.isRunning ?? false,
            hubPeerCount: hub?.pairedPeers.count ?? 0,
            pendingApprovalCount: hub?.pendingApprovals.count ?? 0,
            actionError: store.actionError,
            statusBanner: store.statusBanner,
            isProjectBrowser: !hasSession && !standalone,
            isStandaloneCanvas: standalone,
            hasSession: hasSession
        )
    }

    private static func makeInspector(_ store: StudioAppStore, isSystemDark: Bool) -> InspectorSnapshot {
        let candidate = store.selectedCandidate
        return InspectorSnapshot(
            candidates: store.session?.candidates ?? [],
            selectedCandidate: candidate,
            selectedLayoutProfile: candidate?.effectiveLayoutProfile,
            selectedRationale: candidate?.rationale ?? "",
            dials: store.dials,
            defaultDials: candidate?.defaultDials,
            theme: store.resolvedTheme(isSystemDark: isSystemDark),
            dials3D: store.dials3D,
            rejectedPatterns: store.rejectedPatterns,
            reviewerNotes: store.notes,
            reviewStatus: store.reviewStatus?.status,
            projectDecision: store.reviewStatus?.lastEvent
        )
    }

    private static func makeSpecimen(_ store: StudioAppStore, isSystemDark: Bool) -> SpecimenSnapshot {
        let candidates = store.session?.candidates ?? []
        return SpecimenSnapshot(
            projectName: store.session?.project.name,
            projectSummary: store.session?.project.oneLiner,
            candidates: candidates,
            layoutProfiles: candidates.map(\.effectiveLayoutProfile),
            selectedCandidate: store.selectedCandidate,
            theme: store.resolvedTheme(isSystemDark: isSystemDark),
            dials: store.dials,
            surfaceState: store.stressState,
            grayscale: store.previewGrayscaleWireframe
        )
    }

    private static func makeDraftBar(_ store: StudioAppStore) -> DraftBarSnapshot {
        let status = store.reviewStatus?.status
        return DraftBarSnapshot(
            candidates: store.session?.candidates ?? [],
            drafts: store.drafts,
            selectedCandidateId: store.selectedCandidateId,
            selectedDraftId: store.activeDraft?.id,
            reviewStatus: status,
            decisionStatusLabel: status?.badgeTitle ?? "—",
            reviewerNoteDraft: store.notes
        )
    }

    private static func makePairing(_ store: StudioAppStore) -> PairingSnapshot {
        guard let hub = store.macHub else {
            return PairingSnapshot(
                hubEnabled: false, hubRunning: false, statusCode: "stopped", hostName: store.hubHostName,
                tailnetAddress: nil, tailnetPeerCount: 0, pairedDevices: [], pendingApprovals: [],
                remotePairing: nil, recoveryKit: nil, hasFreshRecoveryKit: false,
                offerURI: nil, offerExpiresAt: nil, offerCarriesAuthKey: false, lastError: nil
            )
        }
        let node = hub.nodeSnapshot
        let remote = hub.remotePairing.status
        return PairingSnapshot(
            hubEnabled: store.hubModeEnabled,
            hubRunning: node.state.isRunning,
            statusCode: node.state.statusCode,
            hostName: store.hubHostName,
            tailnetAddress: node.fqdn,
            tailnetPeerCount: node.peerCount,
            pairedDevices: hub.pairedPeers.map {
                PairedDeviceSnapshot(
                    stableID: $0.stableID, deviceName: $0.deviceName, nodeName: $0.nodeName,
                    loginName: $0.loginName, pairedAt: $0.pairedAt
                )
            },
            pendingApprovals: hub.pendingApprovals.map {
                PairingApprovalSnapshot(
                    id: $0.id, stableID: $0.stableID, deviceName: $0.deviceName, nodeName: $0.nodeName,
                    loginName: $0.loginName, confirmationCode: $0.confirmationCode
                )
            },
            remotePairing: remote,
            recoveryKit: remote.recovery,
            hasFreshRecoveryKit: hub.remotePairing.freshKit != nil,
            offerURI: hub.openOffer?.url?.absoluteString,
            offerExpiresAt: hub.openOffer?.expiresAt,
            offerCarriesAuthKey: hub.openOffer?.carriesAuthKey ?? false,
            lastError: hub.lastError
        )
    }

    private static func makeCanvasChrome(_ editor: CanvasEditorStore) -> CanvasChromeSnapshot {
        let document = editor.document
        let page = editor.activePage

        var rows: [CanvasLayerRow] = []
        func visit(_ ids: [UUID], depth: Int) {
            for id in ids.reversed() {
                guard let node = page.nodes[id] else { continue }
                rows.append(CanvasLayerRow(
                    id: id, name: node.name, systemImage: node.kind.systemImage, depth: depth,
                    visible: node.visible, locked: node.locked, hasChildren: !node.childIds.isEmpty
                ))
                visit(node.childIds, depth: depth + 1)
            }
        }
        visit(page.rootNodeIds, depth: 0)

        let selected = editor.primarySelectedNode.map { node in
            CanvasSelectedNodeSnapshot(
                id: node.id, name: node.name, systemImage: node.kind.systemImage, frame: node.frame,
                rotation: node.rotation, opacity: node.opacity, visible: node.visible, locked: node.locked,
                clipsContent: node.clipsContent, fillCount: node.fills.count, strokeCount: node.strokes.count,
                effectCount: node.effects.count, hasAutoLayout: node.autoLayout != nil
            )
        }

        return CanvasChromeSnapshot(
            documentName: document.name,
            isStandalone: editor.isStandaloneMode,
            isDirty: editor.isDirty,
            activePageId: document.activePageId,
            pages: document.pages.map { CanvasPageSummary(id: $0.id, name: $0.name) },
            components: editor.componentMasters.map { CanvasPageSummary(id: $0.id, name: $0.name) },
            layers: rows,
            selectedNodeIds: editor.selectedNodeIds,
            activeTool: editor.activeTool,
            zoom: editor.zoom,
            panX: Double(editor.pan.width),
            panY: Double(editor.pan.height),
            showGrid: editor.showGrid,
            showRulers: editor.showRulers,
            snapEnabled: editor.snapEnabled,
            canUndo: editor.history.canUndo,
            canRedo: editor.history.canRedo,
            selectedNode: selected
        )
    }
}

// MARK: - Observation channel

@MainActor
private protocol AnyChannel: AnyObject {
    func start(forceEmit: Bool)
    func refresh()
    func stop()
}

/// One observed snapshot stream. `withObservationTracking` is one-shot, so every change hops to the main actor,
/// recomputes (which re-registers tracking), and publishes only when the snapshot differs from the last one.
@MainActor
private final class Channel<S: Sendable & Equatable>: AnyChannel {
    private let compute: @MainActor () -> S
    private let current: @MainActor () -> S
    private let storeValue: @MainActor (S) -> Void
    private let emit: @MainActor (S) -> Void
    private var generation = 0
    private var stopped = false

    init(
        compute: @escaping @MainActor () -> S,
        current: @escaping @MainActor () -> S,
        store: @escaping @MainActor (S) -> Void,
        emit: @escaping @MainActor (S) -> Void
    ) {
        self.compute = compute
        self.current = current
        self.storeValue = store
        self.emit = emit
    }

    func start(forceEmit: Bool) {
        stopped = false
        run(forceEmit: forceEmit)
    }

    func refresh() {
        guard !stopped else { return }
        run(forceEmit: false)
    }

    func stop() {
        stopped = true
        generation &+= 1
    }

    private func run(forceEmit: Bool) {
        generation &+= 1
        let token = generation
        let next = withObservationTracking {
            compute()
        } onChange: { [weak self] in
            // Fires synchronously from willSet on whichever thread mutated; hop so we read the new value.
            Task { @MainActor [weak self] in
                self?.handleChange(token: token)
            }
        }
        if forceEmit || next != current() {
            storeValue(next)
            emit(next)
        }
    }

    private func handleChange(token: Int) {
        guard !stopped, token == generation else { return }
        run(forceEmit: false)
    }
}
#endif
