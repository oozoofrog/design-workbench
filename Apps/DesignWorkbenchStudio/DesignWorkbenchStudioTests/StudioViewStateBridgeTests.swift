#if os(macOS)
import Foundation
import Testing
@testable import DesignWorkbenchStudio

@MainActor
private final class Recorder<S: Sendable> {
    private(set) var values: [S] = []
    var count: Int { values.count }
    var last: S? { values.last }
    func record(_ value: S) { values.append(value) }
}

@MainActor
struct StudioViewStateBridgeTests {
    private func makeSampleStore() -> StudioAppStore {
        let store = StudioAppStore()
        store.loadSamplePreview()
        return store
    }

    /// Polls the main actor until `condition` holds (observation hops are asynchronous).
    private func waitUntil(timeout: Duration = .seconds(3), _ condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }

    // MARK: Initial snapshots

    @Test func initialSnapshotsDescribeProjectBrowserWithoutSession() {
        let store = StudioAppStore()
        let bridge = StudioViewStateBridge(store: store)

        #expect(bridge.shell.isProjectBrowser)
        #expect(!bridge.shell.hasSession)
        #expect(bridge.shell.windowTitle == "Design Studio")
        #expect(bridge.shell.stage == store.centerStageMode)
        #expect(bridge.inspector.candidates.isEmpty)
        #expect(bridge.inspector.theme == nil)
        #expect(bridge.specimen.candidates.isEmpty)
        #expect(bridge.draftBar.drafts.isEmpty)
        #expect(bridge.draftBar.decisionStatusLabel == "—")
        #expect(!bridge.pairing.hubEnabled)
        #expect(bridge.pairing.pairedDevices.isEmpty)
        #expect(bridge.canvasChrome.canUndo == false)
        #expect(bridge.canvasChrome.activePageId == store.canvasEditor.document.activePageId)
    }

    @Test func initialSnapshotsReflectSampleSession() throws {
        let store = makeSampleStore()
        let bridge = StudioViewStateBridge(store: store)
        let session = try #require(store.session)

        #expect(bridge.shell.hasSession && !bridge.shell.isProjectBrowser)
        #expect(bridge.shell.windowTitle == session.project.name)
        #expect(bridge.shell.isSamplePreview)
        #expect(bridge.shell.connectionLabel == "Sample")
        #expect(bridge.shell.selectedCandidateId == store.selectedCandidateId)

        #expect(bridge.inspector.candidates == session.candidates)
        #expect(bridge.inspector.selectedCandidate?.id == store.selectedCandidate?.id)
        #expect(bridge.inspector.selectedLayoutProfile == store.selectedCandidate?.effectiveLayoutProfile)
        #expect(bridge.inspector.selectedRationale == store.selectedCandidate?.rationale)
        #expect(bridge.inspector.dials == store.dials)
        #expect(bridge.inspector.defaultDials == store.selectedCandidate?.defaultDials)
        #expect(bridge.inspector.theme != nil)

        #expect(bridge.specimen.projectName == session.project.name)
        #expect(bridge.specimen.layoutProfiles.count == session.candidates.count)
        #expect(bridge.specimen.surfaceState == .normal)
        #expect(bridge.specimen.theme == bridge.inspector.theme)
    }

    // MARK: Updates via refreshNow

    @Test func refreshNowPublishesDialStageAndCandidateMutations() throws {
        let store = makeSampleStore()
        let bridge = StudioViewStateBridge(store: store)
        let shellEvents = Recorder<StudioShellSnapshot>()
        let inspectorEvents = Recorder<InspectorSnapshot>()
        let specimenEvents = Recorder<SpecimenSnapshot>()
        bridge.onShellChange = { shellEvents.record($0) }
        bridge.onInspectorChange = { inspectorEvents.record($0) }
        bridge.onSpecimenChange = { specimenEvents.record($0) }

        let before = try #require(bridge.inspector.theme)
        store.dials.density = 90
        bridge.refreshNow()
        #expect(bridge.inspector.dials.density == 90)
        #expect(bridge.specimen.dials.density == 90)
        #expect(inspectorEvents.count == 1)
        #expect(specimenEvents.count == 1)
        #expect(shellEvents.count == 0) // dials are not shell state
        let after = try #require(bridge.inspector.theme)
        #expect(after.densityScale < before.densityScale) // higher density → tighter scale

        store.centerStageMode = .draw
        store.previewGrayscaleWireframe = true
        store.isInspectorVisible = false
        bridge.refreshNow()
        #expect(bridge.shell.stage == .draw)
        #expect(bridge.shell.grayscaleSilhouette)
        #expect(!bridge.shell.isInspectorVisible)
        #expect(bridge.specimen.grayscale)
        #expect(shellEvents.count == 1)

        let session = try #require(store.session)
        let other = try #require(session.candidates.first { $0.id != store.selectedCandidateId })
        store.selectedCandidateId = other.id
        bridge.refreshNow()
        #expect(bridge.shell.selectedCandidateId == other.id)
        #expect(bridge.inspector.selectedCandidate?.id == other.id)
        #expect(bridge.specimen.selectedCandidate?.id == other.id)
        #expect(bridge.draftBar.selectedCandidateId == other.id)
    }

    @Test func surfaceStateNotesAndRejectedPatternsFlowToSnapshots() {
        let store = makeSampleStore()
        let bridge = StudioViewStateBridge(store: store)
        store.stressState = .longCopy
        store.notes = "Tighten the header"
        store.rejectedPatterns = ["Generic blue glassmorphic gradient"]
        bridge.refreshNow()
        #expect(bridge.specimen.surfaceState == .longCopy)
        #expect(bridge.inspector.reviewerNotes == "Tighten the header")
        #expect(bridge.draftBar.reviewerNoteDraft == "Tighten the header")
        #expect(bridge.inspector.rejectedPatterns == ["Generic blue glassmorphic gradient"])
    }

    // MARK: Deduplication

    @Test func equalSnapshotsAreNotRepublished() {
        let store = makeSampleStore()
        let bridge = StudioViewStateBridge(store: store)
        let events = Recorder<InspectorSnapshot>()
        let shellEvents = Recorder<StudioShellSnapshot>()
        bridge.onInspectorChange = { events.record($0) }
        bridge.onShellChange = { shellEvents.record($0) }

        bridge.refreshNow()
        bridge.refreshNow()
        #expect(events.count == 0)
        #expect(shellEvents.count == 0)

        store.dials.warmth = 80
        bridge.refreshNow()
        bridge.refreshNow()
        #expect(events.count == 1)

        // Writing the same value leaves the snapshot equal.
        store.dials.warmth = 80
        bridge.refreshNow()
        #expect(events.count == 1)

        // A change that no snapshot reads publishes nothing.
        store.draftReloadNonce += 1
        bridge.refreshNow()
        #expect(events.count == 1)
        #expect(shellEvents.count == 0)
    }

    @Test func snapshotValueEquality() {
        let store = makeSampleStore()
        let a = StudioViewStateBridge(store: store)
        let b = StudioViewStateBridge(store: store)
        #expect(a.shell == b.shell)
        #expect(a.inspector == b.inspector)
        #expect(a.specimen == b.specimen)
        #expect(a.draftBar == b.draftBar)
        #expect(a.pairing == b.pairing)
        #expect(a.canvasChrome == b.canvasChrome)
        store.dials.motion = 5
        b.refreshNow()
        #expect(a.inspector != b.inspector)
    }

    // MARK: Observation tracking

    @Test func observationTrackingPublishesInitialAndChangesWithoutManualRefresh() async {
        let store = makeSampleStore()
        let bridge = StudioViewStateBridge(store: store)
        let inspectorEvents = Recorder<InspectorSnapshot>()
        let shellEvents = Recorder<StudioShellSnapshot>()
        bridge.onInspectorChange = { inspectorEvents.record($0) }
        bridge.onShellChange = { shellEvents.record($0) }

        bridge.start()
        #expect(inspectorEvents.count == 1) // initial publish
        #expect(shellEvents.count == 1)

        store.dials.density = 77
        #expect(await waitUntil { inspectorEvents.last?.dials.density == 77 })
        #expect(inspectorEvents.count == 2)

        // Tracking re-registered: a second mutation also arrives.
        store.centerStageMode = .draft
        #expect(await waitUntil { shellEvents.last?.stage == .draft })

        // Coalescing: many synchronous mutations yield a single final snapshot, not one per write.
        let before = inspectorEvents.count
        for value in stride(from: 10.0, through: 60.0, by: 10.0) { store.dials.roundness = value }
        #expect(await waitUntil { inspectorEvents.last?.dials.roundness == 60 })
        #expect(inspectorEvents.count - before <= 2)

        bridge.stop()
    }

    @Test func stopCancelsObservationAndIsIdempotent() async {
        let store = makeSampleStore()
        let bridge = StudioViewStateBridge(store: store)
        let events = Recorder<InspectorSnapshot>()
        bridge.onInspectorChange = { events.record($0) }
        bridge.start()
        bridge.start() // idempotent
        #expect(events.count == 1)

        bridge.stop()
        bridge.stop()
        store.dials.density = 12
        try? await Task.sleep(for: .milliseconds(150))
        #expect(events.count == 1)
    }

    @Test func systemAppearanceChangeRefreshesResolvedTheme() throws {
        let store = makeSampleStore()
        store.previewAppearance = .system
        let bridge = StudioViewStateBridge(store: store, isSystemDark: false)
        let light = try #require(bridge.inspector.theme)
        bridge.isSystemDark = true
        let dark = try #require(bridge.inspector.theme)
        #expect(light.scheme != dark.scheme)
        #expect(bridge.specimen.theme == dark)

        // An explicit appearance wins over the system setting.
        store.previewAppearance = .light
        bridge.refreshNow()
        #expect(bridge.inspector.theme == light)
    }

    // MARK: Canvas chrome

    @Test func canvasChromeTracksCreationSelectionAndHistory() throws {
        let store = StudioAppStore()
        store.newStandaloneCanvas()
        let editor = store.canvasEditor
        let bridge = StudioViewStateBridge(store: store)
        #expect(bridge.shell.isStandaloneCanvas)
        #expect(bridge.canvasChrome.isStandalone)
        let initialLayers = bridge.canvasChrome.layers.count

        editor.createNode(tool: .rectangle, rect: CanvasRect(x: 10, y: 10, width: 120, height: 80))
        bridge.refreshNow()
        #expect(bridge.canvasChrome.layers.count == initialLayers + 1)
        #expect(bridge.canvasChrome.canUndo)
        #expect(!bridge.canvasChrome.canRedo)
        #expect(!bridge.canvasChrome.selectedNodeIds.isEmpty)
        let selected = try #require(bridge.canvasChrome.selectedNode)
        #expect(selected.frame.width == 120)

        editor.undo()
        bridge.refreshNow()
        #expect(bridge.canvasChrome.layers.count == initialLayers)
        #expect(bridge.canvasChrome.canRedo)

        editor.zoom = 2
        editor.activeTool = .pen
        bridge.refreshNow()
        #expect(bridge.canvasChrome.zoom == 2)
        #expect(bridge.canvasChrome.activeTool == .pen)
    }

    // MARK: Zero-SwiftUI theme resolution

    @Test func resolvedThemeUsesPlainBoolAndFrameworkNeutralFontDesign() throws {
        let store = makeSampleStore()
        store.previewAppearance = .system
        let light = try #require(store.resolvedTheme(isSystemDark: false))
        let dark = try #require(store.resolvedTheme(isSystemDark: true))
        #expect(light.scheme != dark.scheme)

        store.previewAppearance = .dark
        #expect(store.resolvedTheme(isSystemDark: false) == dark)
        store.previewAppearance = .light
        #expect(store.resolvedTheme(isSystemDark: true) == light)

        let candidate = try #require(store.selectedCandidate)
        let direct = StudioTokenMath.resolveTheme(
            candidate: candidate, dials: store.dials, isDark: false, isHighContrast: false
        )
        #expect(direct == light)
        let design: AppleFontDesign = direct.fontDesign // compile-time proof: not `Font.Design`
        #expect(design == candidate.typography.appleFontDesign)
    }

    @Test func lifecyclePhaseIsPlainEquatableEnum() {
        let phases: [StudioLifecyclePhase] = [.active, .inactive, .background]
        #expect(Set(phases.map { "\($0)" }).count == 3)
        #expect(StudioLifecyclePhase.active == .active)
        StudioAppStore().handleLifecyclePhase(.active) // macOS no-op; must not crash
    }
}
#endif
