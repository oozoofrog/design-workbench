#if os(macOS)
import AppKit
import Foundation
import Observation
import Swiftal

// Pure-Metal (Swiftal) replacement for the SwiftUI `InspectorPanelView` on macOS.
//
// `SwiftalInspectorRootView` is a pure value (snapshot + pane-local state + `@Sendable` actions), so tests can
// render it headlessly with `SwiftalSnapshot.render`. `SwiftalInspectorViewController` hosts it in a
// `SwiftalHostView` on `SwiftalMetalContext.shared()`; slider drags update a pane-local `Signal<DialSettings>`
// first (zero-lag re-render) and then commit to `store.dials` on the main actor.

// MARK: - Dial model

enum SwiftalInspectorDial: String, CaseIterable, Sendable {
    case density, warmth, borderClarity, roundness, motion

    var title: String {
        switch self {
        case .density: "Density"
        case .warmth: "Warmth"
        case .borderClarity: "Border Clarity"
        case .roundness: "Roundness"
        case .motion: "Motion"
        }
    }

    var leftLabel: String {
        switch self {
        case .density: "Spacious"
        case .warmth: "Cool"
        case .borderClarity: "Soft"
        case .roundness: "Sharp"
        case .motion: "Immediate"
        }
    }

    var rightLabel: String {
        switch self {
        case .density: "Dense"
        case .warmth: "Warm"
        case .borderClarity: "Crisp"
        case .roundness: "Pill"
        case .motion: "Spring"
        }
    }

    var accessibilityIdentifier: String { "inspector.dial.\(rawValue)" }

    func value(in dials: DialSettings) -> Double {
        switch self {
        case .density: dials.density
        case .warmth: dials.warmth
        case .borderClarity: dials.borderClarity
        case .roundness: dials.roundness
        case .motion: dials.motion
        }
    }

    func set(_ value: Double, in dials: inout DialSettings) {
        let clamped = min(100, max(0, value.rounded()))
        switch self {
        case .density: dials.density = clamped
        case .warmth: dials.warmth = clamped
        case .borderClarity: dials.borderClarity = clamped
        case .roundness: dials.roundness = clamped
        case .motion: dials.motion = clamped
        }
    }

    /// Live token readout, matching `InspectorPanelView.readout(for:)`.
    func readout(theme: ResolvedStudioTheme) -> String {
        switch self {
        case .density: "pad \(Self.pt(theme.panelPadding))"
        case .warmth:
            if theme.warmthDelta > 0.1 { "Warm" } else if theme.warmthDelta < -0.1 { "Cool" } else { "Neutral" }
        case .borderClarity: Self.pt(theme.borderWidth)
        case .roundness: Self.pt(theme.radiusMD)
        case .motion: String(format: "%.2fs", Double(theme.durationBaseMs) / 1000)
        }
    }

    static func pt(_ value: CGFloat) -> String {
        let rounded = (Double(value) * 100).rounded() / 100
        return rounded == rounded.rounded() ? "\(Int(rounded))pt" : String(format: "%.2fpt", rounded)
    }
}

enum SwiftalInspectorDial3D: String, CaseIterable, Sendable {
    case lighting, material, camera, motionBudget

    var title: String {
        switch self {
        case .lighting: "Lighting"
        case .material: "Material"
        case .camera: "Camera"
        case .motionBudget: "Motion Budget"
        }
    }

    var options: [String] {
        switch self {
        case .lighting: LightingMood.allCases.map(\.title)
        case .material: MaterialFeel.allCases.map(\.title)
        case .camera: CameraPerspective.allCases.map(\.title)
        case .motionBudget: MotionBudget3D.allCases.map(\.title)
        }
    }

    func selectedIndex(in settings: Dial3DSettings) -> Int {
        switch self {
        case .lighting: LightingMood.allCases.firstIndex(of: settings.lightingMood) ?? 0
        case .material: MaterialFeel.allCases.firstIndex(of: settings.materialFeel) ?? 0
        case .camera: CameraPerspective.allCases.firstIndex(of: settings.cameraPerspective) ?? 0
        case .motionBudget: MotionBudget3D.allCases.firstIndex(of: settings.motionBudget) ?? 0
        }
    }

    func apply(index: Int, to settings: inout Dial3DSettings) {
        switch self {
        case .lighting:
            guard LightingMood.allCases.indices.contains(index) else { return }
            settings.lightingMood = LightingMood.allCases[index]
        case .material:
            guard MaterialFeel.allCases.indices.contains(index) else { return }
            settings.materialFeel = MaterialFeel.allCases[index]
        case .camera:
            guard CameraPerspective.allCases.indices.contains(index) else { return }
            settings.cameraPerspective = CameraPerspective.allCases[index]
        case .motionBudget:
            guard MotionBudget3D.allCases.indices.contains(index) else { return }
            settings.motionBudget = MotionBudget3D.allCases[index]
        }
    }
}

enum SwiftalInspectorDecision: String, CaseIterable, Sendable {
    case revise, approve, hold, reject

    var title: String {
        switch self {
        case .revise: "수정 요청"
        case .approve: "승인 · 확정"
        case .hold: "보류"
        case .reject: "반려"
        }
    }

    var accessibilityIdentifier: String { "inspector.decision.\(rawValue)" }
}

// MARK: - Chrome palette (native inspector chrome; the candidate theme only tints accents)

struct SwiftalInspectorChrome: Sendable, Equatable {
    var background: ColorRGBA
    var groupFill: ColorRGBA
    var groupBorder: ColorRGBA
    var text: ColorRGBA
    var secondary: ColorRGBA
    var tertiary: ColorRGBA
    var accent: ColorRGBA
    var onAccent: ColorRGBA
    var track: ColorRGBA
    var control: ColorRGBA
    var field: ColorRGBA
    var danger: ColorRGBA

    static let dark = SwiftalInspectorChrome(
        background: ColorRGBA(hex: 0x1E1E1E), groupFill: ColorRGBA(hex: 0x262626), groupBorder: ColorRGBA(hex: 0x3A3A3C),
        text: ColorRGBA(hex: 0xEBEBF0), secondary: ColorRGBA(hex: 0xA1A1A6), tertiary: ColorRGBA(hex: 0x6E6E73),
        accent: ColorRGBA(hex: 0x0A84FF), onAccent: .white, track: ColorRGBA(hex: 0x3A3A3C),
        control: ColorRGBA(hex: 0x323234), field: ColorRGBA(hex: 0x1C1C1E), danger: ColorRGBA(hex: 0xFF453A)
    )

    static let light = SwiftalInspectorChrome(
        background: ColorRGBA(hex: 0xF5F5F7), groupFill: ColorRGBA(hex: 0xFFFFFF), groupBorder: ColorRGBA(hex: 0xD8D8DC),
        text: ColorRGBA(hex: 0x1D1D1F), secondary: ColorRGBA(hex: 0x6E6E73), tertiary: ColorRGBA(hex: 0xA1A1A6),
        accent: ColorRGBA(hex: 0x007AFF), onAccent: .white, track: ColorRGBA(hex: 0xD8D8DC),
        control: ColorRGBA(hex: 0xECECEE), field: ColorRGBA(hex: 0xFFFFFF), danger: ColorRGBA(hex: 0xFF3B30)
    )
}

// MARK: - Actions & pane-local state

struct SwiftalInspectorActions: Sendable {
    var selectCandidate: @Sendable (String) -> Void = { _ in }
    var setDial: @Sendable (SwiftalInspectorDial, Double) -> Void = { _, _ in }
    var resetDials: @Sendable () -> Void = {}
    var replayMotionPreview: @Sendable () -> Void = {}
    var set3D: @Sendable (SwiftalInspectorDial3D, Int) -> Void = { _, _ in }
    var toggleRejectedPattern: @Sendable (String) -> Void = { _ in }
    var setAntiPatternDraft: @Sendable (String) -> Void = { _ in }
    var addAntiPattern: @Sendable (String) -> Void = { _ in }
    var setNotes: @Sendable (String) -> Void = { _ in }
    var decide: @Sendable (SwiftalInspectorDecision) -> Void = { _ in }

    init() {}
}

/// Pane-local values that `InspectorSnapshot` does not carry (store flags, text drafts, animation state).
struct SwiftalInspectorLocalState: Sendable, Equatable {
    var isSamplePreview = false
    var actionsDisabled = true
    var antiPatternDraft = ""
    /// Spring preview thumb position (0 = leading end, 1 = trailing end; overshoot allowed).
    var motionThumb: Double = 0
    var isDark = true

    init(isSamplePreview: Bool = false, actionsDisabled: Bool = true, antiPatternDraft: String = "",
         motionThumb: Double = 0, isDark: Bool = true) {
        self.isSamplePreview = isSamplePreview
        self.actionsDisabled = actionsDisabled
        self.antiPatternDraft = antiPatternDraft
        self.motionThumb = motionThumb
        self.isDark = isDark
    }
}

// MARK: - Root view

struct SwiftalInspectorRootView: SwiftalView {
    static let suggestedRejections = [
        "Generic blue glassmorphic gradient",
        "Low-contrast muted grey body",
        "Crowded 4-column bento grid",
        "Floating explanatory wall of text",
    ]

    var snapshot: InspectorSnapshot
    /// Pane-local dial override for zero-lag slider feedback (`nil` → `snapshot.dials`).
    var liveDials: DialSettings?
    var local: SwiftalInspectorLocalState
    var actions: SwiftalInspectorActions

    init(
        snapshot: InspectorSnapshot,
        liveDials: DialSettings? = nil,
        local: SwiftalInspectorLocalState = SwiftalInspectorLocalState(),
        actions: SwiftalInspectorActions = SwiftalInspectorActions()
    ) {
        self.snapshot = snapshot
        self.liveDials = liveDials
        self.local = local
        self.actions = actions
    }

    var dials: DialSettings { liveDials ?? snapshot.dials }

    var liveTheme: ResolvedStudioTheme? {
        SwiftalLiveTheme.resolve(
            snapshotTheme: snapshot.theme,
            snapshotDials: snapshot.dials,
            candidate: snapshot.selectedCandidate,
            liveDials: dials
        )
    }

    private var chrome: SwiftalInspectorChrome { local.isDark ? .dark : .light }

    var body: some SwiftalView {
        let theme = liveTheme
        let chrome = self.chrome
        return ScrollView(.vertical, id: "inspector.scroll") {
            VStack(alignment: .leading, spacing: 18) {
                if let candidate = snapshot.selectedCandidate {
                    candidateSummary(candidate, chrome: chrome)
                }
                dialsSection(theme: theme, chrome: chrome)
                if let dials3D = snapshot.dials3D {
                    dials3DSection(dials3D, chrome: chrome)
                }
                rejectedPatternsSection(chrome: chrome)
                notesSection(chrome: chrome)
                decisionSection(chrome: chrome)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(chrome.background)
    }

    // MARK: Group box

    private func group<Content: SwiftalView>(
        _ title: String,
        chrome: SwiftalInspectorChrome,
        @ViewBuilder content: () -> Content
    ) -> AnySwiftalView {
        AnySwiftalView(VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(FontSpec(size: 11, weight: .semibold))
                .foregroundColor(chrome.secondary)
                .accessibility(label: title, role: .header)
            VStack(alignment: .leading, spacing: 10) {
                content()
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(chrome.groupFill, cornerRadius: 8)
            .border(chrome.groupBorder, width: 1, cornerRadius: 8)
        })
    }

    private func pillButton(
        _ title: String,
        identifier: String,
        chrome: SwiftalInspectorChrome,
        style: PillStyle = .bordered,
        fillsWidth: Bool = false,
        isEnabled: Bool = true,
        action: @escaping @Sendable () -> Void
    ) -> AnySwiftalView {
        let (fill, ink, stroke): (ColorRGBA, ColorRGBA, ColorRGBA) = switch style {
        case .bordered: (chrome.control, chrome.text, chrome.groupBorder)
        case .prominent: (chrome.accent, chrome.onAccent, chrome.accent)
        case .destructive: (chrome.control, chrome.danger, chrome.danger.opacity(0.6))
        }
        let guarded: @Sendable () -> Void = { if isEnabled { action() } }
        return AnySwiftalView(Text(title, lineLimit: 1)
            .font(FontSpec(size: 12, weight: style == .prominent ? .semibold : .medium))
            .foregroundColor(ink)
            .multilineTextAlignment(.center)
            .padding(horizontal: 12, vertical: 6)
            .frame(maxWidth: fillsWidth ? Float.infinity : nil)
            .background(fill, cornerRadius: 6)
            .border(stroke, width: 1, cornerRadius: 6)
            .opacity(isEnabled ? 1 : 0.4)
            .onTap(guarded)
            .cursor(isEnabled ? .pointingHand : .arrow)
            .accessibility(identifier: identifier, label: title, role: .button, isEnabled: isEnabled,
                           pressAction: guarded))
    }

    fileprivate enum PillStyle: Sendable { case bordered, prominent, destructive }

    // MARK: 후보 방향

    private func candidateSummary(_ candidate: CandidateDirection, chrome: SwiftalInspectorChrome) -> AnySwiftalView {
        let candidates = snapshot.candidates
        let select = actions.selectCandidate
        let profile = snapshot.selectedLayoutProfile ?? candidate.effectiveLayoutProfile
        let rationale = snapshot.selectedRationale.isEmpty ? candidate.rationale : snapshot.selectedRationale
        return AnySwiftalView(group("후보 방향", chrome: chrome) {
            if candidates.count > 1 {
                ScrollView(.horizontal, id: "inspector.candidates") {
                    HStack(spacing: 6) {
                        ForEach(0..<candidates.count) { index in
                            let option = candidates[index]
                            let active = option.id == candidate.id
                            let id = option.id
                            HStack(spacing: 5) {
                                Circle(fill: SwiftalStudioPaint.rgba(option.palette.light.accent))
                                    .frame(width: 7, height: 7)
                                Text(option.name, lineLimit: 1)
                                    .font(FontSpec(size: 11, weight: active ? .semibold : .regular))
                                    .foregroundColor(active ? chrome.accent : chrome.text)
                            }
                            .padding(horizontal: 8, vertical: 4)
                            .background(active ? chrome.accent.opacity(0.18) : chrome.control, cornerRadius: 6)
                            .border(active ? chrome.accent : chrome.groupBorder, width: 1, cornerRadius: 6)
                            .onTap { select(id) }
                            .cursor(.pointingHand)
                            .accessibility(identifier: "inspector.candidate.\(id)", label: option.name,
                                           role: .radioButton, isSelected: active, pressAction: { select(id) })
                        }
                    }
                }
            }
            HStack(spacing: 8) {
                Text(candidate.name)
                    .font(FontSpec(size: 14, weight: .bold))
                    .foregroundColor(chrome.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(candidate.typography.appleFontDesign.rawValue, lineLimit: 1)
                    .font(FontSpec(size: 10, design: .monospaced))
                    .foregroundColor(chrome.secondary)
                    .padding(horizontal: 6, vertical: 2)
                    .background(chrome.control, cornerRadius: 999)
            }
            .accessibility(identifier: "inspector.candidate.title", label: candidate.name, role: .staticText)
            Text(rationale)
                .font(FontSpec(size: 11))
                .foregroundColor(chrome.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(profile.badgeSummary, lineLimit: 1)
                .font(FontSpec(size: 10, design: .monospaced))
                .foregroundColor(chrome.secondary)
                .padding(horizontal: 7, vertical: 3)
                .background(chrome.control, cornerRadius: 6)
                .accessibility(identifier: "inspector.layoutProfile", label: "Layout profile",
                               value: profile.badgeSummary, role: .staticText)
            if let notes = candidate.appleNotes, !notes.isEmpty {
                Text(notes)
                    .font(FontSpec(size: 10))
                    .foregroundColor(chrome.tertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        })
    }

    // MARK: Design Dials

    private func dialsSection(theme: ResolvedStudioTheme?, chrome: SwiftalInspectorChrome) -> AnySwiftalView {
        let reset = actions.resetDials
        return AnySwiftalView(group("Design Dials", chrome: chrome) {
            ForEach(SwiftalInspectorDial.allCases, id: \.self) { dial in
                dialRow(dial, theme: theme, chrome: chrome)
            }
            HStack {
                Spacer()
                pillButton("Reset Dials", identifier: "inspector.resetDials", chrome: chrome, action: reset)
            }
        })
    }

    private func dialRow(_ dial: SwiftalInspectorDial, theme: ResolvedStudioTheme?,
                         chrome: SwiftalInspectorChrome) -> AnySwiftalView {
        let value = dial.value(in: dials)
        let setDial = actions.setDial
        let readout = theme.map { dial.readout(theme: $0) }
        let fill = theme.map { SwiftalStudioPaint.rgba($0.scheme.accent) } ?? chrome.accent
        return AnySwiftalView(VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(dial.title)
                    .font(FontSpec(size: 12, weight: .medium))
                    .foregroundColor(chrome.text)
                Spacer()
                if let readout {
                    Text(readout, lineLimit: 1)
                        .font(FontSpec(size: 11, monospacedDigits: true))
                        .foregroundColor(chrome.tertiary)
                        .accessibility(identifier: "\(dial.accessibilityIdentifier).readout", label: "\(dial.title) token",
                                       value: readout, role: .staticText)
                }
                Text("\(Int(value.rounded()))")
                    .font(FontSpec(size: 12, monospacedDigits: true))
                    .foregroundColor(chrome.secondary)
            }
            Slider(value: value, in: 0...100, step: 1, trackColor: chrome.track, fillColor: fill,
                   thumbColor: .white, label: dial.title) { next in
                setDial(dial, next)
            }
            .accessibility(
                identifier: dial.accessibilityIdentifier,
                label: dial.title,
                value: "\(Int(value.rounded()))",
                help: "\(dial.leftLabel) ↔ \(dial.rightLabel)",
                role: .slider,
                adjustAction: { delta in setDial(dial, value + Double(delta)) }
            )
            if dial == .motion, theme != nil {
                motionPreviewTrack(accent: fill, chrome: chrome)
            }
            HStack {
                Text(dial.leftLabel)
                Spacer()
                Text(dial.rightLabel)
            }
            .font(FontSpec(size: 10))
            .foregroundColor(chrome.tertiary)
        })
    }

    /// Spring preview: the controller springs `local.motionThumb` with the live spring tokens; tap to replay.
    private func motionPreviewTrack(accent: ColorRGBA, chrome: SwiftalInspectorChrome) -> AnySwiftalView {
        let position = Float(local.motionThumb)
        let track = chrome.track
        let replay = actions.replayMotionPreview
        return AnySwiftalView(Canvas { frame, out in
            let thumbWidth: Float = 28
            let trackRect = Rect2D(x: frame.x, y: frame.midY - 3, width: frame.width, height: 6)
            out.roundedRect(trackRect, fill: track, cornerRadius: 3)
            let travel = max(0, frame.width - thumbWidth)
            let x = frame.x + travel * min(1.12, max(-0.12, position))
            out.roundedRect(Rect2D(x: x, y: frame.midY - 6, width: thumbWidth, height: 12), fill: accent, cornerRadius: 6)
        }
        .frame(height: 16)
        .onTap(replay)
        .cursor(.pointingHand)
        .accessibility(identifier: "inspector.motionPreview", label: "Motion spring preview",
                       help: "Tap to replay", role: .button, pressAction: replay))
    }

    // MARK: 3D Scene Dials

    private func dials3DSection(_ settings: Dial3DSettings, chrome: SwiftalInspectorChrome) -> AnySwiftalView {
        let set3D = actions.set3D
        return AnySwiftalView(group("3D Scene Dials", chrome: chrome) {
            ForEach(SwiftalInspectorDial3D.allCases, id: \.self) { dial in
                let options = dial.options
                let selected = dial.selectedIndex(in: settings)
                HStack(spacing: 8) {
                    Text(dial.title)
                        .font(FontSpec(size: 11))
                        .foregroundColor(chrome.text)
                    Spacer()
                    PickerButton(title: dial.title, options: options, selectedIndex: selected,
                                 textColor: chrome.text, surfaceColor: chrome.control,
                                 borderColor: chrome.groupBorder) { index in
                        set3D(dial, index)
                    }
                    .font(FontSpec(size: 11))
                    .accessibility(identifier: "inspector.dial3D.\(dial.rawValue)", label: dial.title,
                                   value: options.indices.contains(selected) ? options[selected] : nil,
                                   role: .popUpButton)
                }
            }
        })
    }

    // MARK: Reject Patterns

    private func rejectedPatternsSection(chrome: SwiftalInspectorChrome) -> AnySwiftalView {
        var seen = Set<String>()
        let patterns = (Self.suggestedRejections + snapshot.rejectedPatterns).filter { seen.insert($0).inserted }
        let rejected = Set(snapshot.rejectedPatterns)
        let toggle = actions.toggleRejectedPattern
        let setDraft = actions.setAntiPatternDraft
        let add = actions.addAntiPattern
        let draft = local.antiPatternDraft
        let canAdd = !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return AnySwiftalView(group("Reject Patterns", chrome: chrome) {
            ForEach(0..<patterns.count) { index in
                let pattern = patterns[index]
                let isRejected = rejected.contains(pattern)
                Toggle(isOn: isRejected, label: pattern, style: .checkbox, accentColor: chrome.danger) { _ in
                    toggle(pattern)
                }
                .font(FontSpec(size: 11))
                .foregroundColor(isRejected ? chrome.text : chrome.secondary)
                .accessibility(identifier: "inspector.reject.\(index)", label: pattern, role: .checkBox,
                               isSelected: isRejected, pressAction: { toggle(pattern) })
            }
            HStack(spacing: 8) {
                TextField(id: "inspector.antiPattern", text: draft, placeholder: "Add anti-pattern...",
                          font: FontSpec(size: 11), textColor: chrome.text, placeholderColor: chrome.tertiary,
                          backgroundColor: chrome.field, borderColor: chrome.groupBorder, cornerRadius: 5,
                          onChange: { setDraft($0) }, onCommit: { add($0) })
                pillButton("Add", identifier: "inspector.antiPattern.add", chrome: chrome, isEnabled: canAdd) {
                    add(draft)
                }
            }
        })
    }

    // MARK: Reviewer Notes

    private func notesSection(chrome: SwiftalInspectorChrome) -> AnySwiftalView {
        let setNotes = actions.setNotes
        return AnySwiftalView(group("Reviewer Notes", chrome: chrome) {
            TextArea(id: "inspector.notes", text: snapshot.reviewerNotes, placeholder: "검토 메모를 입력하세요",
                     font: FontSpec(size: 11), textColor: chrome.text, placeholderColor: chrome.tertiary,
                     backgroundColor: chrome.field, borderColor: chrome.groupBorder, cornerRadius: 5,
                     onChange: { setNotes($0) })
                .frame(height: 96)
        })
    }

    // MARK: Decision Actions

    private func decisionSection(chrome: SwiftalInspectorChrome) -> AnySwiftalView {
        let decide = actions.decide
        let enabled = !local.actionsDisabled
        return AnySwiftalView(VStack(alignment: .leading, spacing: 10) {
            if local.isSamplePreview {
                Text("샘플 미리보기 모드입니다. 프로젝트 폴더나 캔버스를 열면 바로 결정을 저장할 수 있습니다.")
                    .font(FontSpec(size: 10))
                    .foregroundColor(chrome.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let status = snapshot.reviewStatus {
                Text("상태 · \(status.badgeTitle)", lineLimit: 1)
                    .font(FontSpec(size: 10, weight: .medium))
                    .foregroundColor(chrome.secondary)
                    .padding(horizontal: 7, vertical: 3)
                    .background(chrome.control, cornerRadius: 999)
                    .accessibility(identifier: "inspector.reviewStatus", label: "Review status",
                                   value: status.badgeTitle, role: .staticText)
            }
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    pillButton(SwiftalInspectorDecision.revise.title,
                               identifier: SwiftalInspectorDecision.revise.accessibilityIdentifier,
                               chrome: chrome, fillsWidth: true, isEnabled: enabled) { decide(.revise) }
                    pillButton(SwiftalInspectorDecision.approve.title,
                               identifier: SwiftalInspectorDecision.approve.accessibilityIdentifier,
                               chrome: chrome, style: .prominent, fillsWidth: true, isEnabled: enabled) { decide(.approve) }
                }
                HStack(spacing: 8) {
                    pillButton(SwiftalInspectorDecision.hold.title,
                               identifier: SwiftalInspectorDecision.hold.accessibilityIdentifier,
                               chrome: chrome, fillsWidth: true, isEnabled: enabled) { decide(.hold) }
                    pillButton(SwiftalInspectorDecision.reject.title,
                               identifier: SwiftalInspectorDecision.reject.accessibilityIdentifier,
                               chrome: chrome, style: .destructive, fillsWidth: true, isEnabled: enabled) { decide(.reject) }
                }
            }
        })
    }
}

// MARK: - View controller

/// AppKit host of the pure-Metal Inspector.
///
/// Wiring for `StudioWindowController`: create with the shared store / bridge, then either call
/// `connectToBridge()` or forward `bridge.onInspectorChange` to `update(_:)` yourself. Forward
/// `onDialsPreview` to `SwiftalSpecimenViewController.previewDials(_:)` for zero-lag cross-pane feedback.
@MainActor
final class SwiftalInspectorViewController: NSViewController {
    let store: StudioAppStore
    let bridge: StudioViewStateBridge

    let snapshotSignal: Signal<InspectorSnapshot>
    let dialsSignal: Signal<DialSettings>
    let localState: Signal<SwiftalInspectorLocalState>
    private(set) var hostView: SwiftalHostView?

    /// Called on the main actor with the pane-local dials after every slider change (before / alongside the
    /// store commit).
    var onDialsPreview: ((DialSettings) -> Void)?

    /// Confirmation hook for `승인 · 확정` / `반려`. Defaults to a native `NSAlert`; tests may override.
    var confirmDecision: ((SwiftalInspectorDecision, @escaping @MainActor (Bool) -> Void) -> Void)?

    private var springTimer: Timer?
    private var springVelocity: Double = 0
    private var springTarget: Double = 0

    init(store: StudioAppStore, bridge: StudioViewStateBridge) {
        self.store = store
        self.bridge = bridge
        let initial = bridge.inspector
        snapshotSignal = Signal(initial)
        dialsSignal = Signal(initial.dials)
        localState = Signal(SwiftalInspectorLocalState(isDark: Self.systemIsDark()))
        super.init(nibName: nil, bundle: nil)
        observeStoreFlags()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func loadView() {
        let snapshots = snapshotSignal
        let dials = dialsSignal
        let local = localState
        let actions = makeActions()
        let clear = localState.peek().isDark ? SwiftalInspectorChrome.dark.background : SwiftalInspectorChrome.light.background
        let host: SwiftalHostView? = {
            guard let context = try? SwiftalMetalContext.shared() else { return nil }
            return try? SwiftalHostView(clearColor: clear, context: context) {
                SwiftalInspectorRootView(snapshot: snapshots.value, liveDials: dials.value, local: local.value,
                                         actions: actions)
            }
        }()
        hostView = host
        let root = host ?? NSView()
        root.setAccessibilityIdentifier("inspector.pane")
        view = root
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        let isDark = view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        if localState.peek().isDark != isDark {
            localState.update { $0.isDark = isDark }
            hostView?.updateClearColor(isDark ? SwiftalInspectorChrome.dark.background : SwiftalInspectorChrome.light.background)
        }
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        stopSpring()
    }

    /// Subscribes this pane to `bridge.onInspectorChange` and applies the bridge's current snapshot.
    func connectToBridge() {
        bridge.onInspectorChange = { [weak self] snapshot in self?.update(snapshot) }
        update(bridge.inspector)
    }

    func update(_ snapshot: InspectorSnapshot) {
        if dialsSignal.peek() != snapshot.dials {
            dialsSignal.value = snapshot.dials
        }
        if snapshotSignal.peek() != snapshot {
            snapshotSignal.value = snapshot
        }
    }

    // MARK: Actions

    private func makeActions() -> SwiftalInspectorActions {
        var actions = SwiftalInspectorActions()
        let store = self.store
        let dials = dialsSignal
        let local = localState
        let ref = SwiftalInspectorControllerRef(self)

        actions.selectCandidate = { id in
            swiftalPaneOnMain { store.selectedCandidateId = id }
        }
        actions.setDial = { dial, value in
            // Zero-lag: the pane re-renders from the local signal immediately, on whatever thread delivered it.
            var next = dials.peek()
            dial.set(value, in: &next)
            guard next != dials.peek() else { return }
            dials.value = next
            swiftalPaneOnMain { ref.controller?.commitDial(dial, dials: next) }
        }
        actions.resetDials = {
            swiftalPaneOnMain {
                store.resetDialsToCandidateDefault()
                dials.value = store.dials
                ref.controller?.onDialsPreview?(store.dials)
            }
        }
        actions.replayMotionPreview = {
            swiftalPaneOnMain { ref.controller?.replayMotionPreview() }
        }
        actions.set3D = { dial, index in
            swiftalPaneOnMain {
                guard var current = store.dials3D else { return }
                dial.apply(index: index, to: &current)
                store.dials3D = current
            }
        }
        actions.toggleRejectedPattern = { pattern in
            swiftalPaneOnMain { store.toggleRejectedPattern(pattern) }
        }
        actions.setAntiPatternDraft = { text in
            local.update { $0.antiPatternDraft = text }
        }
        actions.addAntiPattern = { text in
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            swiftalPaneOnMain {
                store.toggleRejectedPattern(text)
                local.update { $0.antiPatternDraft = "" }
            }
        }
        actions.setNotes = { text in
            swiftalPaneOnMain {
                guard store.notes != text else { return }
                store.notes = text
            }
        }
        actions.decide = { decision in
            swiftalPaneOnMain { ref.controller?.perform(decision) }
        }
        return actions
    }

    private func commitDial(_ dial: SwiftalInspectorDial, dials next: DialSettings) {
        if store.dials != next {
            store.dials = next
        }
        onDialsPreview?(next)
        if dial == .motion {
            replayMotionPreview()
        }
    }

    // MARK: Decisions (exact `DecisionActionBarView` calls)

    func perform(_ decision: SwiftalInspectorDecision) {
        guard !localState.peek().actionsDisabled else { return }
        let store = self.store
        switch decision {
        case .revise:
            Task { await store.submitDecision(.revise) }
        case .hold:
            Task { await store.submitDecision(.hold) }
        case .approve:
            confirm(decision) { confirmed in
                guard confirmed else { return }
                Task { await store.approveAndCompile() }
            }
        case .reject:
            confirm(decision) { confirmed in
                guard confirmed else { return }
                Task { await store.submitDecision(.reject) }
            }
        }
    }

    private func confirm(_ decision: SwiftalInspectorDecision, completion: @escaping @MainActor (Bool) -> Void) {
        if let confirmDecision {
            confirmDecision(decision, completion)
            return
        }
        let alert = NSAlert()
        switch decision {
        case .approve:
            alert.messageText = "현재 시안을 승인 · 확정하고 토큰을 컴파일할까요?"
            alert.informativeText = ".design-env/decisions.json 을 저장하고 디자인 토큰을 생성합니다."
            alert.addButton(withTitle: "승인 · 확정")
        case .reject:
            alert.alertStyle = .warning
            alert.messageText = "현재 시안을 반려할까요?"
            alert.informativeText = "작성한 검토 메모와 제외 패턴을 .design-env/feedback.json 에 반려 사유로 기록합니다."
            alert.addButton(withTitle: "반려 제출")
            alert.buttons.first?.hasDestructiveAction = true
        case .revise, .hold:
            completion(true)
            return
        }
        alert.addButton(withTitle: "취소")
        if let window = view.window {
            alert.beginSheetModal(for: window) { response in
                MainActor.assumeIsolated { completion(response == .alertFirstButtonReturn) }
            }
        } else {
            completion(alert.runModal() == .alertFirstButtonReturn)
        }
    }

    // MARK: Store flags not carried by `InspectorSnapshot`

    private func observeStoreFlags() {
        let flags = withObservationTracking {
            (sample: store.isSamplePreview,
             disabled: store.isSamplePreview || store.activeTarget == nil || store.isSubmitting)
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.observeStoreFlags() }
        }
        let current = localState.peek()
        if current.isSamplePreview != flags.sample || current.actionsDisabled != flags.disabled {
            localState.update {
                $0.isSamplePreview = flags.sample
                $0.actionsDisabled = flags.disabled
            }
        }
    }

    private static func systemIsDark() -> Bool {
        NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    // MARK: Motion spring preview (CPU spring with the live `springResponse` / `springDamping` tokens)

    func replayMotionPreview() {
        springTarget = springTarget > 0.5 ? 0 : 1
        guard springTimer == nil else { return }
        springTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] timer in
            guard let self else {
                timer.invalidate()
                return
            }
            MainActor.assumeIsolated { self.stepSpring() }
        }
    }

    private func stepSpring() {
        let snapshot = snapshotSignal.peek()
        let theme = SwiftalLiveTheme.resolve(
            snapshotTheme: snapshot.theme,
            snapshotDials: snapshot.dials,
            candidate: snapshot.selectedCandidate,
            liveDials: dialsSignal.peek()
        )
        let response = max(0.05, theme?.springResponse ?? 0.3)
        let damping = min(1, max(0.05, theme?.springDamping ?? 0.8))
        let omega = 2 * Double.pi / response
        var position = localState.peek().motionThumb
        let substeps = 4
        let dt = 1.0 / 60.0 / Double(substeps)
        for _ in 0..<substeps {
            let acceleration = omega * omega * (springTarget - position) - 2 * damping * omega * springVelocity
            springVelocity += acceleration * dt
            position += springVelocity * dt
        }
        if abs(springTarget - position) < 0.001, abs(springVelocity) < 0.001 {
            position = springTarget
            stopSpring()
        }
        localState.update { $0.motionThumb = position }
    }

    private func stopSpring() {
        springTimer?.invalidate()
        springTimer = nil
        springVelocity = 0
    }
}

/// Weak, `Sendable` handle so `@Sendable` Swiftal callbacks can reach the controller on the main actor.
private final class SwiftalInspectorControllerRef: @unchecked Sendable {
    private weak var object: SwiftalInspectorViewController?

    init(_ object: SwiftalInspectorViewController) {
        self.object = object
    }

    @MainActor var controller: SwiftalInspectorViewController? { object }
}
#endif
