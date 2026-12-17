import AppKit
import Combine
import Swiftal

/// This controller is embedded in Studio. Every pixel and hit target inside
/// the device comes from the normal PanelHost and its shared Swiftal deck.
@MainActor public final class CydeckStudioController: NSViewController {
    let source = StudioPanelModel()
    private(set) var panel: PanelHost?
    private(set) var mode = StudioSamples.Mode.live
    private(set) var compact = false
    private var running = false
    private var theme = Theme(options: .current)
    private var subscription: AnyCancellable?
    private var accessibility: AnyCancellable?
    private var tour: Task<Void, Never>?
    private var flight: CADisplayLink?
    private var flightStart: Double = 0
    private var width: CGFloat = 380
    private var viewport = CGSize(width: 380, height: 760)
    private let korean = Locale.preferredLanguages.first?.hasPrefix("ko") == true
    private let choices = NSPopUpButton()
    private let sizes = NSSegmentedControl(labels: ["320", "380"], trackingMode: .selectOne, target: nil, action: nil)
    private let play = NSButton()
    private let fold = NSButton()
    private let caption = NSTextField(labelWithString: "")
    private let bar = NSStackView()

    public init() { super.init(nibName: nil, bundle: nil) }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func text(_ ko: String, _ en: String) -> String { korean ? ko : en }
    private var hint: String {
        text("시연 중 변경한 설정은 앱에 저장되지 않습니다.", "Changes apply only to this preview.")
    }

    public override func loadView() {
        _ = PanelFonts.shared
        let root = StudioSurface()
        root.setAccessibilityIdentifier("cydeck.studio")
        view = root
        root.windowChanged = { [weak self] in self?.observeWindow() }
        choices.addItems(withTitles: [text("현재 Mac", "This Mac"), text("일반 예시", "Sample"), text("고부하 예시", "High load")])
        choices.target = self
        choices.action = #selector(sourceChanged)
        choices.setAccessibilityIdentifier("studio.source")
        sizes.selectedSegment = 1
        sizes.target = self
        sizes.action = #selector(sizeChanged)
        sizes.setAccessibilityLabel(text("패널 너비", "Panel width"))
        sizes.setAccessibilityIdentifier("studio.width")
        play.target = self
        play.action = #selector(toggleTour)
        play.setAccessibilityIdentifier("studio.tour")
        fold.target = self
        fold.action = #selector(toggleFold)
        fold.setAccessibilityIdentifier("studio.fold")
        for button in [play, fold] { button.bezelStyle = .rounded }
        bar.orientation = .horizontal
        bar.spacing = 8
        for control in [choices, sizes, fold, play] { bar.addArrangedSubview(control) }
        caption.alignment = .center
        caption.font = .systemFont(ofSize: 12)
        caption.textColor = .secondaryLabelColor
        caption.lineBreakMode = .byTruncatingTail
        caption.setAccessibilityIdentifier("studio.caption")
        bar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(bar)
        NSLayoutConstraint.activate([
            bar.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            bar.topAnchor.constraint(equalTo: view.topAnchor, constant: 10)
        ])
        view.addSubview(caption)
        caption.stringValue = hint
        updateBar()
    }

    public override func viewDidAppear() {
        super.viewDidAppear()
        observeWindow()
    }

    private func observeWindow() {
        NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        guard let window = view.window else { suspend(); return }
        NotificationCenter.default.addObserver(self, selector: #selector(visibilityChanged),
                                               name: NSWindow.didChangeOcclusionStateNotification, object: window)
        visibilityChanged()
    }

    @objc private func visibilityChanged() {
        if view.window?.occlusionState.contains(.visible) == true { resume() }
        else { suspend() }
    }

    private func updateBar() {
        play.title = tour == nil ? text("전체 시연", "Play tour") : text("중지", "Stop")
        fold.title = compact ? text("펼치기", "Expand") : text("접기", "Fold")
        choices.selectItem(at: StudioSamples.Mode.allCases.firstIndex(of: mode) ?? 0)
        view.needsLayout = true
    }

    public override func viewDidLayout() {
        super.viewDidLayout()
        let bounds = view.bounds
        caption.frame = CGRect(x: 4, y: 6, width: max(1, bounds.width - 8), height: 20)
        let next = CGSize(width: min(width, max(320, bounds.width - 12)),
                          height: min(760, max(300, bounds.height - 84)))
        if next != viewport {
            viewport = next
            if flight != nil { finishFlight() }
            panel?.resize(to: viewport)
            if compact { showHUD() }
        }
        placeDeck()
    }

    private func placeDeck() {
        guard let panel else { return }
        var size = viewport
        if compact, flight == nil, let hud = panel.deck.hud {
            size = .init(width: CGFloat(hud.viewport.width), height: CGFloat(hud.viewport.height))
        }
        panel.controller.view.frame = CGRect(x: floor((view.bounds.width - size.width) / 2),
                                              y: floor((view.bounds.height - size.height) / 2) - 9,
                                              width: size.width, height: size.height)
    }

    func resume() {
        guard !running else { return }
        running = true
        accessibility = DisplayOptions.observeChanges { [weak self] in
            guard let self else { return }
            theme.options = .current
            if flight != nil { finishFlight() }
            panel?.settings(theme)
            if compact { showHUD() }
        }
        source.unavailable = { [weak self] in self?.blocked() }
        subscription = source.screenUpdates.sink { [weak self] _ in
            guard let self, compact, flight == nil else { return }
            showHUD()
        }
        mount()
    }

    private func mount() {
        let actions = PanelHost.EmbeddedActions(collapse: { [weak self] in self?.toggleFold() },
                                                unavailable: { [weak self] in self?.blocked() })
        let panel = PanelHost(id: "studio", model: source, theme: theme, embedded: actions, standalone: true,
                              traceClose: { _ in }, openURL: { _ in }, starRepository: { _ in },
                              confirm: { [weak self] _, _ in self?.blocked() },
                              terminate: { [weak self] _, _ in self?.blocked() })
        panel.managesWindowSize = false
        self.panel = panel
        panel.onOpenPanel = { [weak self] in self?.setCompact(false) }
        addChild(panel.controller)
        view.addSubview(panel.controller.view, positioned: .below, relativeTo: bar)
        placeDeck()
        source.start(mode)
        if compact { showHUD() } else { expandPanel() }
        updateBar()
    }

    private func unmount() {
        flight?.invalidate()
        flight = nil
        source.stop()
        panel?.retireSurface()
        panel?.controller.view.removeFromSuperview()
        panel?.controller.removeFromParent()
        panel = nil
    }

    func suspend() {
        guard running else { return }
        running = false
        stopTour()
        subscription = nil
        accessibility = nil
        unmount()
    }

    private func blocked() {
        stopTour()
        caption.stringValue = text("이 작업은 시연에서 실행하지 않습니다.", "This action is disabled in the preview.")
    }

    @objc private func sourceChanged() {
        let index = choices.indexOfSelectedItem
        stopTour()
        let all = StudioSamples.Mode.allCases
        if all.indices.contains(index) { use(all[index]) }
    }

    func use(_ mode: StudioSamples.Mode) {
        unmount()
        self.mode = mode
        compact = false
        if running { mount() } else { resume() }
    }

    @objc private func sizeChanged() {
        width = sizes.selectedSegment == 0 ? 320 : 380
        view.needsLayout = true
    }

    @objc private func toggleFold() {
        stopTour()
        setCompact(!compact)
    }

    private func expandPanel() {
        guard let panel else { return }
        panel.open(on: nil, suppressCRTTransition: true)
        panel.resize(to: viewport)
        panel.prepareForHUDExpand()
        panel.attachExposedContent()
        panel.swiftalHostView?.layer?.cornerRadius = CydeckDeckPanel.cornerRadius
        view.window?.makeFirstResponder(panel.swiftalHostView?.metalView)
    }

    private func overlay(_ panel: PanelHost) -> SwiftalOverlayState {
        let p = OverlayPresentation(screen: source.screen, agentActiveRecently: !source.screen.recentCalls.isEmpty,
                                    options: theme.options, metric: panel.selectedMetric, panelWidth: viewport.width)
        let count = p.historyBoard?.fanCount ?? (p.style == .xray ? MacAnatomyLayout(p.formFactor).fans.count : 0)
        let bank = panel.hudFanRotors(fanCount: count, readings: p.cutaway, allowMotion: !theme.options.reduceMotion)
        return SwiftalOverlayState(presentation: p, theme: theme, fanRotors: bank,
                                   sparkPhaseOverride: theme.options.reduceMotion ? p.sparkPhase : nil)
    }

    private func showHUD() {
        guard let panel else { return }
        let hud = overlay(panel)
        panel.setDeck(SwiftalDeckLayer(expansion: 0, hud: hud, corner: source.screen.overlayOptions.corner))
        placeDeck()
        guard let host = panel.attachCompactSurface() else { return }
        let p = hud.presentation
        host.layer?.cornerRadius = p.historyBoard == nil ? p.style.cornerRadius : 0
        host.setScreenEffect(p.historyBoard == nil && source.screen.crtEffectEnabled
            ? .overlay(options: theme.options, launching: false, overdrive: p.strain.tier == .cyberpsychosis,
                       strain: p.strain, tearRect: p.style == .xray ? DeckHost.schematicTearRect(viewport: p.estimatedSize()) : .zero,
                       ice: source.screen.iceShield) : .off)
        host.animationSuspended = theme.options.reduceMotion
        host.frameRatePolicy = theme.options.reduceMotion ? .onDemand : .capped(Int(Motion.loopFPS))
    }

    func setCompact(_ value: Bool, animated: Bool = true) {
        guard let panel, flight == nil, compact != value else { return }
        if panel.isSettingsSheetOpen { panel.toggleSettings() }
        if value { panel.selectStratum(.system, animated: false) }
        compact = value
        updateBar()
        if !value {
            placeDeck()
            expandPanel()
        }
        guard animated, !theme.options.reduceMotion, let window = view.window else {
            finishFlight()
            return
        }
        let hud = overlay(panel)
        let size = hud.viewport
        let rect = Rect2D(x: (Float(viewport.width) - size.width) / 2,
                          y: (Float(viewport.height) - size.height) / 2, width: size.width, height: size.height)
        panel.setDeck(SwiftalDeckLayer(expansion: value ? 1 : 0, hud: hud, hudRectInPanel: rect,
                                        corner: source.screen.overlayOptions.corner, targets: panel.extractMorphTargets()))
        flightStart = GPUMotionClock.now()
        let link = window.displayLink(target: self, selector: #selector(stepFlight(_:)))
        flight = link
        link.add(to: .main, forMode: .common)
    }

    @objc private func stepFlight(_ link: CADisplayLink) {
        guard let panel, flight === link else { return }
        let raw = (GPUMotionClock.now() - flightStart) / (compact ? Motion.deckCollapse : Motion.deckExpand)
        guard raw < 1 else { finishFlight(); return }
        var layer = panel.deck
        let remaining = Float(pow(1 - max(0, raw), 3))
        layer.expansion = compact ? remaining : 1 - remaining
        panel.setDeck(layer)
    }

    private func finishFlight() {
        flight?.invalidate()
        flight = nil
        if compact {
            panel?.endExposureKeepingSurface()
            showHUD()
        } else {
            panel?.setDeck(SwiftalDeckLayer())
            placeDeck()
        }
    }

    enum Step: CaseIterable {
        case overview, history, processes, agents, memory, hud, pressure, settings, classic, implants,
             processList, trace, activity, backToSettings, restore, live
    }

    @objc func toggleTour() {
        if tour != nil { stopTour(); return }
        tour = Task { @MainActor [weak self] in
            for step in Step.allCases {
                guard !Task.isCancelled, self?.running == true else { return }
                self?.present(step)
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
            }
            self?.stopTour()
        }
        updateBar()
    }

    private func stopTour() {
        tour?.cancel()
        tour = nil
        caption.stringValue = hint
        updateBar()
    }

    func present(_ step: Step) {
        if flight != nil { finishFlight() }
        func settings(_ open: Bool) {
            if panel?.isSettingsSheetOpen != open { panel?.toggleSettings() }
        }
        func label(_ ko: String, _ en: String) { caption.stringValue = text(ko, en) }
        switch step {
        case .overview:
            use(.recorded)
            if source.screen.panelAppearance != .his {
                settings(true)
                panel?.chooseAppearance(.his)
                settings(false)
            }
            label("부품 위에서 사용량과 온도를 확인합니다.", "Read utilization and temperatures on the components.")
        case .history:
            panel?.selectMetric(.gpu)
            panel?.historyAction(.step(-3))
            label("GPU 사용량과 같은 시점의 기록을 살펴봅니다.", "Inspect GPU usage alongside events from the same moment.")
        case .processes:
            panel?.selectStratum(.processes)
            label("선택한 시점의 프로세스를 확인합니다.", "Inspect processes at the selected time.")
        case .agents:
            panel?.selectStratum(.agents)
            label("같은 시간대의 에이전트 활동입니다.", "Review agent activity in the same interval.")
        case .memory:
            panel?.historyAction(.live)
            panel?.selectStratum(.system, animated: false)
            panel?.memoryAction(.open)
            label("메모리 압력과 대응 방법을 확인합니다.", "Inspect memory pressure and possible actions.")
        case .hud:
            panel?.memoryAction(.close)
            setCompact(true)
            label("접으면 기기만 남습니다.", "Fold the panel down to the device.")
        case .pressure:
            use(.pressure)
            label("고부하 예시에서 부품별 변화를 살펴봅니다.", "Compare the components under simulated load.")
        case .settings:
            settings(true)
            label("설정에서 테마를 바꿀 수 있습니다.", "Change the theme in Settings.")
        case .classic:
            panel?.chooseAppearance(.cydeck)
            settings(false)
            label("CYDECK 테마에서 같은 데이터를 봅니다.", "View the same data in the CYDECK theme.")
        case .implants:
            panel?.setAnatomyMode(.implants)
            label("연결된 외부 기기를 확인합니다.", "Inspect connected devices.")
        case .processList:
            panel?.selectStratum(.processes)
            label("프로세스별 부하를 비교합니다.", "Compare process load.")
        case .trace:
            panel?.processController.update { $0.tab = .trace }
            label("프로세스의 실행 경로를 추적합니다.", "Trace process ancestry.")
        case .activity:
            panel?.selectStratum(.agents)
            label("에이전트 호출 내역입니다.", "Review agent calls.")
        case .backToSettings:
            settings(true)
            label("CYDECK 테마의 설정입니다.", "Explore Settings in the CYDECK theme.")
        case .restore:
            panel?.chooseAppearance(.his)
            label("설정도 HIS 테마로 돌아옵니다.", "Settings now uses the HIS theme.")
        case .live:
            use(.live)
            label("이제 현재 Mac의 데이터로 직접 살펴보세요.", "Explore live data from this Mac.")
        }
    }
}

@MainActor private final class StudioSurface: NSView {
    var windowChanged: (() -> Void)?
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        windowChanged?()
    }
}
