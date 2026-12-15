#if os(macOS)
import AppKit
import CoreGraphics
import DesignWorkbenchSwiftailKit
import Foundation
import Observation
import Swiftal
import WebKit

// MARK: - Shared Metal chrome helpers (used by the draft stage, the project browser and the pairing sheet)

/// Adaptive dark/light colours for the Metal chrome of the draft stage, project browser and pairing sheet.
struct DBPPalette: Sendable, Equatable {
    var isDark: Bool
    /// Window-sized background behind cards.
    var ground: ColorRGBA
    /// Toolbar / bar background.
    var bar: ColorRGBA
    var surface: ColorRGBA
    var raised: ColorRGBA
    var border: ColorRGBA
    var text: ColorRGBA
    var muted: ColorRGBA
    var accent: ColorRGBA
    var onAccent: ColorRGBA
    var success: ColorRGBA
    var warning: ColorRGBA
    var danger: ColorRGBA

    static let dark = DBPPalette(
        isDark: true,
        ground: ColorRGBA(hex: 0x16181A), bar: ColorRGBA(hex: 0x1E2124), surface: ColorRGBA(hex: 0x24282B),
        raised: ColorRGBA(hex: 0x2D3236), border: ColorRGBA(hex: 0x3A4045), text: ColorRGBA(hex: 0xECEFF1),
        muted: ColorRGBA(hex: 0x9BA4AB), accent: ColorRGBA(hex: 0x4C8DFF), onAccent: .white,
        success: ColorRGBA(hex: 0x34C759), warning: ColorRGBA(hex: 0xFF9F0A), danger: ColorRGBA(hex: 0xFF5A52)
    )

    static let light = DBPPalette(
        isDark: false,
        ground: ColorRGBA(hex: 0xF4F5F7), bar: ColorRGBA(hex: 0xFFFFFF), surface: ColorRGBA(hex: 0xFFFFFF),
        raised: ColorRGBA(hex: 0xEDEFF2), border: ColorRGBA(hex: 0xD5D9DE), text: ColorRGBA(hex: 0x1C1F22),
        muted: ColorRGBA(hex: 0x6A737B), accent: ColorRGBA(hex: 0x2F6FEB), onAccent: .white,
        success: ColorRGBA(hex: 0x1E9E48), warning: ColorRGBA(hex: 0xC76A00), danger: ColorRGBA(hex: 0xD93025)
    )

    static func resolve(isDark: Bool) -> DBPPalette { isDark ? .dark : .light }

    @MainActor
    static func resolve(for appearance: NSAppearance) -> DBPPalette {
        resolve(isDark: appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
    }

    /// Accent colour for a review status badge.
    func tint(for status: ReviewStatus?) -> ColorRGBA {
        switch status {
        case .finalized: success
        case .rejected, .expired: danger
        case .held: warning
        case .feedbackReceived: accent
        case .pending, .none: muted
        }
    }
}

/// `#RRGGBB` token → Swiftal colour (falls back when the token is malformed).
func dbpColor(hex: String, fallback: ColorRGBA) -> ColorRGBA {
    guard let rgb = StudioTokenMath.parseHex(hex) else { return fallback }
    return ColorRGBA(r: Float(rgb.red / 255), g: Float(rgb.green / 255), b: Float(rgb.blue / 255))
}

/// `0 → A`, `1 → B`, … (candidate letter badges).
func dbpCandidateLetter(_ index: Int) -> String {
    let scalar = UnicodeScalar(UInt8(65 + (max(0, index) % 26)))
    return String(Character(scalar))
}

/// Runs `body` on the main actor; synchronously when already on the main thread (Swiftal control callbacks).
func dbpOnMain(_ body: @escaping @MainActor @Sendable () -> Void) {
    if Thread.isMainThread {
        MainActor.assumeIsolated { body() }
    } else {
        Task { @MainActor in body() }
    }
}

@MainActor
enum DBPHost {
    /// A `SwiftalHostView` on the shared Metal context, or `nil` when no Metal device is available.
    static func make<Root: SwiftalView>(
        clearColor: ColorRGBA,
        @ViewBuilder content: @escaping @Sendable () -> Root
    ) -> SwiftalHostView? {
        guard let context = try? SwiftalMetalContext.shared() else { return nil }
        return try? SwiftalHostView(clearColor: clearColor, context: context, content: content)
    }
}

/// Root `NSView` that reports system appearance changes so the Metal palette can follow dark/light mode.
@MainActor
final class DBPAppearanceView: NSView {
    var onAppearanceChange: ((NSAppearance) -> Void)?

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChange?(effectiveAppearance)
    }
}

struct DBPButton: SwiftalView {
    enum Kind: Sendable { case primary, secondary, destructive }

    let title: String
    let kind: Kind
    let enabled: Bool
    let palette: DBPPalette
    let identifier: String
    let action: @Sendable () -> Void

    init(
        _ title: String, kind: Kind = .secondary, enabled: Bool = true, palette: DBPPalette,
        identifier: String = "", action: @escaping @Sendable () -> Void
    ) {
        self.title = title
        self.kind = kind
        self.enabled = enabled
        self.palette = palette
        self.identifier = identifier
        self.action = action
    }

    var body: some SwiftalView {
        let enabled = self.enabled
        let action = self.action
        let (foreground, background, border): (ColorRGBA, ColorRGBA, ColorRGBA) = switch kind {
        case .primary: (palette.onAccent, palette.accent, palette.accent)
        case .secondary: (palette.text, palette.raised, palette.border)
        case .destructive: (palette.danger, palette.raised, palette.danger.opacity(0.55))
        }
        return Text(title, lineLimit: 1)
            .font(FontSpec(size: 12, weight: .semibold))
            .foregroundColor(foreground)
            .padding(horizontal: 12, vertical: 6)
            .background(background, cornerRadius: 7)
            .border(border, width: 1, cornerRadius: 7)
            .opacity(enabled ? 1 : 0.4)
            .cursor(.pointingHand)
            .onTap { if enabled { action() } }
            .accessibility(
                identifier: identifier.isEmpty ? nil : identifier, label: title, isEnabled: enabled,
                pressAction: { if enabled { action() } }
            )
    }
}

struct DBPChip: SwiftalView {
    let title: String
    let selected: Bool
    let dot: ColorRGBA?
    let palette: DBPPalette
    let action: @Sendable () -> Void

    var body: some SwiftalView {
        let action = self.action
        return HStack(spacing: 6) {
            if let dot {
                Circle(fill: dot).frame(width: 8, height: 8)
            }
            Text(title, lineLimit: 1)
                .font(FontSpec(size: 12, weight: selected ? .semibold : .regular))
                .foregroundColor(selected ? palette.onAccent : palette.text)
        }
        .padding(horizontal: 10, vertical: 4)
        .background(selected ? palette.accent : palette.raised, cornerRadius: 12)
        .border(selected ? palette.accent : palette.border, width: 1, cornerRadius: 12)
        .cursor(.pointingHand)
        .onTap(action)
        .accessibility(label: title, isSelected: selected, pressAction: action)
    }
}

struct DBPBadge: SwiftalView {
    let title: String
    let tint: ColorRGBA

    var body: some SwiftalView {
        Text(title, lineLimit: 1)
            .font(FontSpec(size: 11, weight: .medium))
            .foregroundColor(tint)
            .padding(horizontal: 8, vertical: 3)
            .background(tint.opacity(0.16), cornerRadius: 10)
    }
}

/// 1 pt separator line.
struct DBPDivider: SwiftalView {
    let color: ColorRGBA

    var body: some SwiftalView {
        RoundedRect(cornerRadius: 0, fill: color).frame(height: 1)
    }
}

// MARK: - Draft bars (Metal)

struct SwiftalDraftBarsState: Sendable, Equatable {
    var bar: DraftBarSnapshot
    var palette: DBPPalette
    /// `false` for sample previews, disconnected sessions and while a decision is being submitted.
    var actionsEnabled: Bool

    static let empty = SwiftalDraftBarsState(
        bar: DraftBarSnapshot(
            candidates: [], drafts: [], selectedCandidateId: "", selectedDraftId: nil, reviewStatus: nil,
            decisionStatusLabel: "—", reviewerNoteDraft: ""
        ),
        palette: .dark,
        actionsEnabled: false
    )
}

struct SwiftalDraftTopBarActions: Sendable {
    var selectCandidate: @Sendable (String) -> Void = { _ in }
    var selectDraft: @Sendable (String) -> Void = { _ in }
    var reload: @Sendable () -> Void = {}

    static let none = SwiftalDraftTopBarActions()
}

struct SwiftalDraftDecisionActions: Sendable {
    var memoChanged: @Sendable (String) -> Void = { _ in }
    var hold: @Sendable () -> Void = {}
    var reject: @Sendable () -> Void = {}
    var revise: @Sendable () -> Void = {}
    var approve: @Sendable () -> Void = {}

    static let none = SwiftalDraftDecisionActions()
}

/// Top bar (72 pt): candidate chips (`후보`), draft chips (`시안`) and `Reload Draft`.
struct SwiftalDraftTopBarView: SwiftalView {
    static let height: Float = 72

    let state: SwiftalDraftBarsState
    let actions: SwiftalDraftTopBarActions

    init(state: SwiftalDraftBarsState, actions: SwiftalDraftTopBarActions = .none) {
        self.state = state
        self.actions = actions
    }

    init(bar: DraftBarSnapshot, palette: DBPPalette = .dark, actions: SwiftalDraftTopBarActions = .none) {
        self.init(state: SwiftalDraftBarsState(bar: bar, palette: palette, actionsEnabled: true), actions: actions)
    }

    var body: some SwiftalView {
        let bar = state.bar
        let palette = state.palette
        let actions = self.actions
        return VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    if !bar.candidates.isEmpty {
                        HStack(spacing: 8) {
                            Text("후보").font(FontSpec(size: 11, weight: .semibold)).foregroundColor(palette.muted)
                            ScrollView(.horizontal, id: "draft.candidates") {
                                HStack(spacing: 6) {
                                    ForEach(0..<bar.candidates.count) { index in
                                        let candidate = bar.candidates[index]
                                        DBPChip(
                                            title: "\(dbpCandidateLetter(index)) · \(candidate.name)",
                                            selected: candidate.id == bar.selectedCandidateId,
                                            dot: dbpColor(hex: candidate.palette.light.accent, fallback: palette.accent),
                                            palette: palette,
                                            action: { actions.selectCandidate(candidate.id) }
                                        )
                                    }
                                }
                            }
                        }
                    }
                    if !bar.drafts.isEmpty {
                        HStack(spacing: 8) {
                            Text("시안").font(FontSpec(size: 11, weight: .semibold)).foregroundColor(palette.muted)
                            ScrollView(.horizontal, id: "draft.drafts") {
                                HStack(spacing: 6) {
                                    ForEach(0..<bar.drafts.count) { index in
                                        let draft = bar.drafts[index]
                                        DBPChip(
                                            title: draft.label,
                                            selected: draft.id == bar.selectedDraftId,
                                            dot: nil,
                                            palette: palette,
                                            action: { actions.selectDraft(draft.id) }
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                DBPButton("Reload Draft", palette: palette, identifier: "draft.reload", action: actions.reload)
            }
            .padding(horizontal: 12, vertical: 8)
            .frame(maxHeight: .infinity)
            DBPDivider(color: palette.border)
        }
        .frame(maxWidth: .infinity)
        .frame(height: Self.height)
        .background(palette.bar)
    }
}

/// Bottom decision bar (84 pt, 2 compact rows): active candidate + status + memo on row 1,
/// and the four decision buttons always visible on row 2 even at narrow center-pane widths.
struct SwiftalDraftDecisionBarView: SwiftalView {
    static let height: Float = 84
    static let memoFieldID = "draft.memo"
    static let memoPlaceholder = "수정·반려·보류 메모 입력..."

    let state: SwiftalDraftBarsState
    let actions: SwiftalDraftDecisionActions

    init(state: SwiftalDraftBarsState, actions: SwiftalDraftDecisionActions = .none) {
        self.state = state
        self.actions = actions
    }

    init(bar: DraftBarSnapshot, palette: DBPPalette = .dark, actionsEnabled: Bool = true,
         actions: SwiftalDraftDecisionActions = .none) {
        self.init(state: SwiftalDraftBarsState(bar: bar, palette: palette, actionsEnabled: actionsEnabled), actions: actions)
    }

    var body: some SwiftalView {
        let bar = state.bar
        let palette = state.palette
        let enabled = state.actionsEnabled
        let actions = self.actions
        let activeIndex = bar.candidates.firstIndex { $0.id == bar.selectedCandidateId } ?? (bar.candidates.isEmpty ? nil : 0)
        return VStack(spacing: 0) {
            DBPDivider(color: palette.border)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .center, spacing: 8) {
                    if let activeIndex {
                        let candidate = bar.candidates[activeIndex]
                        HStack(spacing: 6) {
                            Circle(fill: dbpColor(hex: candidate.palette.light.accent, fallback: palette.accent))
                                .frame(width: 8, height: 8)
                            Text("\(dbpCandidateLetter(activeIndex)) · \(candidate.name)", lineLimit: 1)
                                .font(FontSpec(size: 12, weight: .semibold))
                                .foregroundColor(palette.text)
                        }
                        .padding(horizontal: 8, vertical: 4)
                        .background(palette.raised, cornerRadius: 11)
                    }
                    if let status = bar.reviewStatus {
                        DBPBadge(title: bar.decisionStatusLabel, tint: palette.tint(for: status))
                    }
                    TextField(
                        id: Self.memoFieldID,
                        text: bar.reviewerNoteDraft,
                        placeholder: Self.memoPlaceholder,
                        font: FontSpec(size: 12),
                        textColor: palette.text,
                        placeholderColor: palette.muted,
                        backgroundColor: palette.surface,
                        borderColor: palette.border,
                        cornerRadius: 6,
                        onChange: actions.memoChanged
                    )
                    .frame(minWidth: 100, maxWidth: .infinity)
                }
                HStack(alignment: .center, spacing: 8) {
                    Spacer()
                    DBPButton("보류", enabled: enabled, palette: palette, identifier: "draft.hold", action: actions.hold)
                    DBPButton("반려", kind: .destructive, enabled: enabled, palette: palette,
                              identifier: "draft.reject", action: actions.reject)
                    DBPButton("수정 요청", enabled: enabled, palette: palette, identifier: "draft.revise", action: actions.revise)
                    DBPButton("승인 · 확정", kind: .primary, enabled: enabled, palette: palette,
                              identifier: "draft.approve", action: actions.approve)
                }
            }
            .padding(horizontal: 12, vertical: 8)
            .frame(maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity)
        .frame(height: Self.height)
        .background(palette.bar)
    }
}

// MARK: - WKWebView sibling

/// Owns the draft `WKWebView` (custom `dw-draft` scheme + live Design Dial bridge). Mirrors the load/payload
/// bookkeeping of `DraftWebView`'s private coordinator, without SwiftUI.
@MainActor
final class SwiftalDraftWebController: NSObject, WKNavigationDelegate {
    struct LoadKey: Equatable {
        var url: URL
        var token: String?
        var nonce: Int
    }

    enum Plan: Equatable {
        /// Same page, same payload: nothing to do.
        case none
        /// Same page, new dials/theme: evaluate the sync script without reloading.
        case applyPayload
        /// New URL, token or reload nonce.
        case reload
    }

    let schemeHandler: DraftSchemeHandler
    let webView: WKWebView

    private(set) var isLoading = false
    private(set) var loadError: String?
    private(set) var pageTitle = ""
    private(set) var loadCount = 0
    private(set) var payloadApplyCount = 0
    var onStateChange: (() -> Void)?

    private var lastKey: LoadKey?
    private var lastAppliedPayload: DraftDialPayload?
    private var currentPayload: DraftDialPayload?

    override init() {
        let handler = DraftSchemeHandler()
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        // `WKWebView` copies its configuration on init, so the handler must be registered first.
        config.setURLSchemeHandler(handler, forURLScheme: StudioHubConstants.draftScheme)
        schemeHandler = handler
        webView = WKWebView(frame: .zero, configuration: config)
        super.init()
        webView.navigationDelegate = self
    }

    /// Pure decision: what an `apply` with these inputs has to do. Dial/theme changes never reload the page.
    nonisolated static func plan(
        lastKey: LoadKey?, newKey: LoadKey, lastAppliedPayload: DraftDialPayload?, payload: DraftDialPayload
    ) -> Plan {
        if lastKey != newKey { return .reload }
        return lastAppliedPayload == payload ? .none : .applyPayload
    }

    func apply(
        url: URL?, token: String?, nonce: Int, loader: DraftSchemeHandler.Loader?, payload: DraftDialPayload
    ) {
        schemeHandler.setLoader(loader)
        currentPayload = payload
        guard let url else {
            lastKey = nil
            lastAppliedPayload = nil
            setLoading(false, error: nil)
            return
        }
        let key = LoadKey(url: url, token: token, nonce: nonce)
        switch Self.plan(lastKey: lastKey, newKey: key, lastAppliedPayload: lastAppliedPayload, payload: payload) {
        case .none:
            break
        case .applyPayload:
            applyPayload(payload)
        case .reload:
            lastKey = key
            lastAppliedPayload = nil
            loadCount += 1
            setLoading(true, error: nil)
            webView.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData))
        }
    }

    private func applyPayload(_ payload: DraftDialPayload) {
        lastAppliedPayload = payload
        payloadApplyCount += 1
        webView.evaluateJavaScript(DraftDialBridge.makeSyncScript(payload: payload), completionHandler: nil)
    }

    private func setLoading(_ loading: Bool, error: String?) {
        isLoading = loading
        loadError = error
        onStateChange?()
    }

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        setLoading(true, error: nil)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        pageTitle = webView.title ?? ""
        setLoading(false, error: nil)
        if let payload = currentPayload { applyPayload(payload) }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        fail(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        fail(error)
    }

    private func fail(_ error: Error) {
        let cancelled = (error as NSError).code == NSURLErrorCancelled
        setLoading(false, error: cancelled ? nil : error.localizedDescription)
    }
}

// MARK: - Draft stage view controller

/// Pure-AppKit draft stage: Metal top bar, `WKWebView` sibling and Metal decision bar stacked vertically with
/// Auto Layout, so the Metal surfaces and the web view never overlap.
@MainActor
final class SwiftalDraftStageViewController: NSViewController {
    static let emptyMessage = "마운트된 시안이 없습니다. Specimen으로 전환하거나 design-workbench open --draft <경로> 로 시안을 연결하세요."

    private let store: StudioAppStore
    private let bridge: StudioViewStateBridge
    private let barsSignal = Signal(SwiftalDraftBarsState.empty)
    let webController = SwiftalDraftWebController()

    private(set) var topBarHost: SwiftalHostView?
    private(set) var decisionBarHost: SwiftalHostView?
    private(set) var webView: WKWebView
    private var palette = DBPPalette.dark
    private var localReloadNonce = 0
    private var latestBar: DraftBarSnapshot
    /// Last inputs given to `update`, replayed by `reloadDraft()`.
    private var applied: (url: URL?, token: String?, nonce: Int, loader: DraftSchemeHandler.Loader?, payload: DraftDialPayload)?

    private let emptyLabel = NSTextField(wrappingLabelWithString: SwiftalDraftStageViewController.emptyMessage)
    private let errorLabel = NSTextField(wrappingLabelWithString: "")
    private let spinner = NSProgressIndicator()

    /// Presents a confirmation `NSAlert`; the default shows a sheet on the stage window (or runs it modally).
    /// Tests replace it to answer without UI.
    var confirmationPresenter: (NSAlert, NSWindow?, @escaping @MainActor (Bool) -> Void) -> Void = { alert, window, completion in
        if let window {
            alert.beginSheetModal(for: window) { response in
                Task { @MainActor in completion(response == .alertFirstButtonReturn) }
            }
        } else {
            completion(alert.runModal() == .alertFirstButtonReturn)
        }
    }

    init(store: StudioAppStore, bridge: StudioViewStateBridge) {
        self.store = store
        self.bridge = bridge
        self.latestBar = bridge.draftBar
        self.webView = webController.webView
        super.init(nibName: nil, bundle: nil)
        webController.onStateChange = { [weak self] in self?.syncOverlays() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    // MARK: View

    override func loadView() {
        let root = DBPAppearanceView()
        root.onAppearanceChange = { [weak self] appearance in self?.applyPalette(DBPPalette.resolve(for: appearance)) }
        palette = DBPPalette.resolve(for: root.effectiveAppearance)
        barsSignal.value = makeState()

        let topActions = makeTopActions()
        let decisionActions = makeDecisionActions()
        let signal = barsSignal
        topBarHost = DBPHost.make(clearColor: palette.bar) {
            SwiftalDraftTopBarView(state: signal.value, actions: topActions)
        }
        decisionBarHost = DBPHost.make(clearColor: palette.bar) {
            SwiftalDraftDecisionBarView(state: signal.value, actions: decisionActions)
        }

        webView.translatesAutoresizingMaskIntoConstraints = false
        configureOverlays()

        let topView: NSView = topBarHost ?? NSView()
        let bottomView: NSView = decisionBarHost ?? NSView()
        for view in [topView, webView, bottomView, emptyLabel, errorLabel, spinner] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        NSLayoutConstraint.activate([
            topView.topAnchor.constraint(equalTo: root.topAnchor),
            topView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            topView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            topView.heightAnchor.constraint(equalToConstant: CGFloat(SwiftalDraftTopBarView.height)),

            webView.topAnchor.constraint(equalTo: topView.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: bottomView.topAnchor),

            bottomView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            bottomView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            bottomView.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            bottomView.heightAnchor.constraint(equalToConstant: CGFloat(SwiftalDraftDecisionBarView.height)),

            emptyLabel.centerXAnchor.constraint(equalTo: webView.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: webView.centerYAnchor),
            emptyLabel.widthAnchor.constraint(lessThanOrEqualTo: webView.widthAnchor, constant: -48),
            errorLabel.centerXAnchor.constraint(equalTo: webView.centerXAnchor),
            errorLabel.centerYAnchor.constraint(equalTo: webView.centerYAnchor),
            errorLabel.widthAnchor.constraint(lessThanOrEqualTo: webView.widthAnchor, constant: -48),
            spinner.centerXAnchor.constraint(equalTo: webView.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: webView.centerYAnchor),
        ])
        view = root
        syncOverlays()
        observeActionState()
    }

    private func configureOverlays() {
        for label in [emptyLabel, errorLabel] {
            label.alignment = .center
            label.textColor = .secondaryLabelColor
            label.font = .systemFont(ofSize: 13)
            label.isSelectable = false
        }
        errorLabel.textColor = .systemRed
        spinner.style = .spinning
        spinner.controlSize = .regular
        spinner.isDisplayedWhenStopped = false
    }

    private func syncOverlays() {
        guard isViewLoaded else { return }
        let hasDraft = applied?.url != nil
        emptyLabel.isHidden = hasDraft
        webView.isHidden = !hasDraft
        errorLabel.stringValue = webController.loadError.map { "시안을 불러오지 못했습니다\n\($0)" } ?? ""
        errorLabel.isHidden = webController.loadError == nil
        if webController.isLoading { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
    }

    // MARK: Public API

    /// Pushes one frame of store state into the bars and the web view. Dial/theme/appearance changes are applied to
    /// the loaded page through `DraftDialBridge` without reloading it; a new `draftURL`, `token` or `reloadNonce`
    /// reloads it.
    func update(
        bar: DraftBarSnapshot,
        theme: ResolvedStudioTheme?,
        dials: DialSettings,
        defaultDials: DialSettings?,
        isDark: Bool,
        isHighContrast: Bool,
        grayscale: Bool,
        draftURL: URL?,
        loader: DraftSchemeHandler.Loader?,
        token: String? = nil,
        reloadNonce: Int = 0
    ) {
        _ = view
        latestBar = bar
        barsSignal.value = makeState()
        let payload = DraftDialBridge.makePayload(
            theme: theme, dials: dials, defaultDials: defaultDials,
            isDark: isDark, isHighContrast: isHighContrast, grayscaleWireframe: grayscale
        )
        applied = (draftURL, token, reloadNonce, loader, payload)
        reapply()
    }

    /// Reloads the active draft page (the `Reload Draft` button, or a menu command).
    func reloadDraft() {
        localReloadNonce &+= 1
        reapply()
    }

    private func reapply() {
        guard let applied else { return }
        webController.apply(url: applied.url, token: applied.token, nonce: applied.nonce &+ localReloadNonce,
                  loader: applied.loader, payload: applied.payload)
        syncOverlays()
    }

    // MARK: Bars state

    private var actionsEnabled: Bool {
        !(store.isSamplePreview || store.activeTarget == nil || store.isSubmitting)
    }

    private func makeState() -> SwiftalDraftBarsState {
        SwiftalDraftBarsState(bar: latestBar, palette: palette, actionsEnabled: actionsEnabled)
    }

    private func applyPalette(_ next: DBPPalette) {
        guard next != palette else { return }
        palette = next
        topBarHost?.updateClearColor(next.bar)
        decisionBarHost?.updateClearColor(next.bar)
        barsSignal.value = makeState()
    }

    /// `isSubmitting`, `isSamplePreview` and `activeTarget` are not part of `DraftBarSnapshot`; track them here.
    private func observeActionState() {
        withObservationTracking {
            _ = store.isSamplePreview
            _ = store.activeTarget
            _ = store.isSubmitting
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.isViewLoaded else { return }
                self.barsSignal.value = self.makeState()
                self.observeActionState()
            }
        }
    }

    // MARK: Actions

    private func makeTopActions() -> SwiftalDraftTopBarActions {
        SwiftalDraftTopBarActions(
            selectCandidate: { [weak self] id in dbpOnMain { self?.store.selectedCandidateId = id } },
            selectDraft: { [weak self] id in
                dbpOnMain {
                    guard let store = self?.store, let draft = store.drafts.first(where: { $0.id == id }) else { return }
                    store.selectDraft(draft)
                }
            },
            reload: { [weak self] in dbpOnMain { self?.reloadDraft() } }
        )
    }

    private func makeDecisionActions() -> SwiftalDraftDecisionActions {
        SwiftalDraftDecisionActions(
            memoChanged: { [weak self] text in dbpOnMain { self?.store.notes = text } },
            hold: { [weak self] in dbpOnMain { self?.submit(.hold) } },
            reject: { [weak self] in dbpOnMain { self?.requestReject() } },
            revise: { [weak self] in dbpOnMain { self?.submit(.revise) } },
            approve: { [weak self] in dbpOnMain { self?.requestApprove() } }
        )
    }

    private func submit(_ intent: FeedbackDecisionIntent) {
        guard actionsEnabled else { return }
        let store = store
        Task { await store.submitDecision(intent) }
    }

    /// `승인 · 확정`: confirms with a native alert, then saves decisions and compiles tokens.
    func requestApprove() {
        guard actionsEnabled else { return }
        let store = store
        confirmationPresenter(Self.approveAlert(), view.window) { confirmed in
            guard confirmed else { return }
            Task { await store.approveAndCompile() }
        }
    }

    /// `반려`: confirms with a native (destructive) alert, then records the rejection.
    func requestReject() {
        guard actionsEnabled else { return }
        let store = store
        confirmationPresenter(Self.rejectAlert(), view.window) { confirmed in
            guard confirmed else { return }
            Task { await store.submitDecision(.reject) }
        }
    }

    static func approveAlert() -> NSAlert {
        let alert = NSAlert()
        alert.messageText = "현재 시안을 승인 · 확정하고 토큰을 컴파일할까요?"
        alert.informativeText = ".design-env/decisions.json 을 저장하고 디자인 토큰을 생성합니다."
        alert.addButton(withTitle: "승인 · 확정")
        alert.addButton(withTitle: "취소")
        return alert
    }

    static func rejectAlert() -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "현재 시안을 반려할까요?"
        alert.informativeText = "작성한 검토 메모와 제외 패턴을 .design-env/feedback.json 에 반려 사유로 기록합니다."
        alert.addButton(withTitle: "반려 제출")
        alert.addButton(withTitle: "취소")
        alert.buttons.first?.hasDestructiveAction = true
        return alert
    }
}
#endif
