import Combine
import CydeckCore
import Foundation

/// Studio has no AppModel, persistent defaults, process gate, notification service or registrar.
@MainActor final class StudioPanelModel: PanelModel {
    let screenUpdates = PassthroughSubject<ScreenSnapshot, Never>()
    private(set) var screen = ScreenSnapshot()
    private(set) var historyPoints: [HistoryPoint] = []
    private(set) var observedScans: [HistoryScan] = []
    private(set) var recordedCalls: [ActivityStore.Call] = []
    var historyThrough: Date { historyPoints.last?.t ?? Date() }
    var unavailable: () -> Void = {}
    private let samples = StudioSamples()

    init() {
        screen.panelAppearance = .his
        screen.overlayOptions.isEnabled = true
        screen.soundEnabled = false
        screen.crtEffectEnabled = false
    }

    func start(_ mode: StudioSamples.Mode) {
        let ingest: StudioSamples.Receive = { [weak self] input, points, scans, calls in
            guard let self else { return }
            historyPoints = points
            observedScans = scans
            recordedCalls = calls
            var next = input
            next.panelAppearance = screen.panelAppearance
            next.overlayOptions = screen.overlayOptions
            next.menuBarOptions = screen.menuBarOptions
            next.soundEnabled = screen.soundEnabled
            next.crtEffectEnabled = screen.crtEffectEnabled
            next.iceShield = screen.iceShield
            next.launchAtLogin = screen.launchAtLogin
            next.revision = screen.revision
            screen = next
            publish()
        }
        if mode == .live { ingest(ScreenSnapshot(), [], [], []) }
        samples.start(mode, receive: ingest)
    }

    func stop() { samples.stop() }
    private func publish() {
        screen.revision &+= 1
        screenUpdates.send(screen)
    }

    func setPanelAppearance(_ appearance: PanelAppearance) { screen.panelAppearance = appearance; publish() }
    func setOverlayOptions(_ next: OverlayHUDOptions) { screen.overlayOptions = next; publish() }
    func setMenuBarOptions(_ next: MenuBarOptions) { screen.menuBarOptions = next.normalized(); publish() }
    func setCRTEffectEnabled(_ enabled: Bool) { screen.crtEffectEnabled = enabled; publish() }
    func setICEShield(_ level: ICEShieldLevel) { screen.iceShield = level; publish() }
    func setSoundEnabled(_ enabled: Bool) { screen.soundEnabled = enabled; publish() }
    func setLaunchAtLogin(_ enabled: Bool) {
        screen.launchAtLogin.status = enabled ? .enabled : .notRegistered
        publish()
    }

    func refresh() {}
    func setExposed(_ id: String, exposed: Bool) -> Bool { true }
    func perform(_ action: AppModel.Action, _ target: AgentTarget) { unavailable() }
    func refreshRegistrations() { unavailable() }
    func openLoginItemsSettings() { unavailable() }
    func requestMemoryReliefNotification() { unavailable() }
    func cancelMemoryReliefNotification() { unavailable() }
}
