#if os(macOS)
import AppKit
import Foundation
import Observation
import Swiftal

// Pure-Metal (Swiftal) replacement for the SwiftUI `NativeSpecimenView` on macOS.
//
// `SwiftalSpecimenRootView` is a pure value: it renders a `SpecimenSnapshot` (plus the session's
// `RealServiceContent`) and reports interaction through `SwiftalSpecimenActions`. It can therefore be rendered
// headlessly with `SwiftalSnapshot.render` in tests. `SwiftalSpecimenViewController` hosts it in a
// `SwiftalHostView` on `SwiftalMetalContext.shared()` and feeds it from pane-local `Signal`s.

// MARK: - Shared paint / theme helpers (used by the Inspector and Specimen panes)

/// Converts studio hex tokens to Swiftal colours, optionally desaturating to luminance (grayscale silhouette).
struct SwiftalStudioPaint: Sendable, Equatable {
    var grayscale: Bool

    init(grayscale: Bool = false) {
        self.grayscale = grayscale
    }

    func callAsFunction(_ hex: String, alpha: Float = 1) -> ColorRGBA {
        tone(Self.rgba(hex, alpha: alpha))
    }

    func tone(_ color: ColorRGBA) -> ColorRGBA {
        grayscale ? Self.desaturate(color) : color
    }

    static func rgba(_ hex: String, alpha: Float = 1) -> ColorRGBA {
        guard let rgb = StudioTokenMath.parseHex(hex) else { return ColorRGBA(r: 0.5, g: 0.5, b: 0.5, a: alpha) }
        return ColorRGBA(r: Float(rgb.red / 255), g: Float(rgb.green / 255), b: Float(rgb.blue / 255), a: alpha)
    }

    /// Rec. 709 luma; quantised to 8 bits so every channel lands on the exact same byte.
    static func desaturate(_ color: ColorRGBA) -> ColorRGBA {
        let luma = 0.2126 * color.r + 0.7152 * color.g + 0.0722 * color.b
        let quantised = (min(1, max(0, luma)) * 255).rounded() / 255
        return ColorRGBA(r: quantised, g: quantised, b: quantised, a: color.a)
    }
}

extension AppleFontDesign {
    var swiftalDesign: FontDesign {
        switch self {
        case .default: .default
        case .rounded: .rounded
        case .serif: .serif
        case .monospaced: .monospaced
        }
    }
}

/// Re-resolves the studio theme for pane-local (zero-lag) dial values.
enum SwiftalLiveTheme {
    /// Returns `snapshotTheme` untouched when the live dials match the snapshot's; otherwise re-resolves the
    /// theme for `liveDials` with the same appearance (dark / high-contrast) that produced `snapshotTheme`.
    static func resolve(
        snapshotTheme: ResolvedStudioTheme?,
        snapshotDials: DialSettings,
        candidate: CandidateDirection?,
        liveDials: DialSettings
    ) -> ResolvedStudioTheme? {
        guard liveDials != snapshotDials, let candidate else { return snapshotTheme }
        let appearance = inferAppearance(theme: snapshotTheme, candidate: candidate, dials: snapshotDials)
        return StudioTokenMath.resolveTheme(
            candidate: candidate,
            dials: liveDials,
            isDark: appearance.isDark,
            isHighContrast: appearance.isHighContrast
        )
    }

    /// Finds which (dark, high-contrast) combination reproduces `theme` for `candidate` + `dials`.
    static func inferAppearance(
        theme: ResolvedStudioTheme?,
        candidate: CandidateDirection,
        dials: DialSettings
    ) -> (isDark: Bool, isHighContrast: Bool) {
        guard let theme else { return (false, false) }
        for isDark in [false, true] {
            for isHighContrast in [false, true] {
                let probe = StudioTokenMath.resolveTheme(
                    candidate: candidate, dials: dials, isDark: isDark, isHighContrast: isHighContrast
                )
                if probe.scheme == theme.scheme { return (isDark, isHighContrast) }
            }
        }
        return (false, false)
    }
}

/// Runs `body` on the main actor: inline when already on the main thread (Swiftal control callbacks are
/// delivered there by `SwiftalHostView`), otherwise hopped asynchronously.
func swiftalPaneOnMain(_ body: @escaping @MainActor @Sendable () -> Void) {
    if Thread.isMainThread {
        MainActor.assumeIsolated { body() }
    } else {
        DispatchQueue.main.async { MainActor.assumeIsolated { body() } }
    }
}

// MARK: - Actions

struct SwiftalSpecimenActions: Sendable {
    var selectCandidate: @Sendable (String) -> Void = { _ in }
    var setSurfaceState: @Sendable (SpecimenStressState) -> Void = { _ in }
    var selectNavItem: @Sendable (Int) -> Void = { _ in }
    var selectWorkspaceItem: @Sendable (Int) -> Void = { _ in }

    init() {}
}

// MARK: - Root view

struct SwiftalSpecimenRootView: SwiftalView {
    var snapshot: SpecimenSnapshot
    /// Session copy rendered by the archetypes (`SessionSpec.realContent`); falls back to a neutral sample.
    var content: RealServiceContent
    /// Pane-local dial override for zero-lag feedback (`nil` → `snapshot.dials`).
    var liveDials: DialSettings?
    var activeNavIndex: Int
    var selectedItemIndex: Int
    var isCompact: Bool
    var actions: SwiftalSpecimenActions

    init(
        snapshot: SpecimenSnapshot,
        content: RealServiceContent? = nil,
        liveDials: DialSettings? = nil,
        activeNavIndex: Int = 0,
        selectedItemIndex: Int = 0,
        isCompact: Bool = false,
        actions: SwiftalSpecimenActions = SwiftalSpecimenActions()
    ) {
        self.snapshot = snapshot
        self.content = content ?? Self.placeholderContent
        self.liveDials = liveDials
        self.activeNavIndex = activeNavIndex
        self.selectedItemIndex = selectedItemIndex
        self.isCompact = isCompact
        self.actions = actions
    }

    var dials: DialSettings { liveDials ?? snapshot.dials }

    var theme: ResolvedStudioTheme? {
        SwiftalLiveTheme.resolve(
            snapshotTheme: snapshot.theme,
            snapshotDials: snapshot.dials,
            candidate: snapshot.selectedCandidate,
            liveDials: dials
        )
    }

    var body: some SwiftalView {
        if let theme = theme {
            SpecimenStage(
                snapshot: snapshot,
                content: content,
                theme: theme,
                paint: SwiftalStudioPaint(grayscale: snapshot.grayscale),
                activeNavIndex: activeNavIndex,
                selectedItemIndex: selectedItemIndex,
                isCompact: isCompact,
                actions: actions
            )
        } else {
            VStack(spacing: 6) {
                Text("열린 시안이 없습니다")
                    .font(FontSpec(size: 13, weight: .semibold))
                    .foregroundColor(ColorRGBA(hex: 0x8E8E93))
                Text("프로젝트나 샘플 미리보기를 열면 네이티브 스페시먼이 표시됩니다.")
                    .font(FontSpec(size: 11))
                    .foregroundColor(ColorRGBA(hex: 0x8E8E93))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(ColorRGBA(hex: 0x1E1E1E))
        }
    }

    static let placeholderContent = RealServiceContent(
        appTitle: "Workspace",
        primaryAction: "New",
        secondaryAction: "Share",
        navItems: ["Overview", "Activity", "Settings"],
        metrics: [ServiceMetric(label: "Items", value: "0", delta: nil)],
        workspaceTitle: "Items",
        workspaceItems: [WorkspaceItem(title: "Untitled", subtitle: "No session content", status: "Draft", meta: "—")],
        longStringSample: "",
        emptyState: EmptyStateCopy(title: "Nothing here yet", body: "Open a project to preview real content.", action: "Open"),
        errorState: ErrorStateCopy(title: "Something went wrong", body: "Try again.", retryLabel: "Retry"),
        sceneSubject: nil
    )
}

// MARK: - Stage (theme resolved)

private struct SpecimenStage: SwiftalView {
    let snapshot: SpecimenSnapshot
    let content: RealServiceContent
    let theme: ResolvedStudioTheme
    let paint: SwiftalStudioPaint
    let activeNavIndex: Int
    let selectedItemIndex: Int
    let isCompact: Bool
    let actions: SwiftalSpecimenActions

    // MARK: Token shorthands

    private func f(_ value: CGFloat) -> Float { Float(value) }
    private var scheme: SemanticColorScheme { theme.scheme }
    private var wire: Bool { snapshot.grayscale }
    private var design: FontDesign { wire ? .default : theme.fontDesign.swiftalDesign }

    private func font(_ size: CGFloat, _ weight: FontWeight = .regular, mono: Bool = false) -> FontSpec {
        FontSpec(size: Float(size), weight: weight, design: mono ? .monospaced : design)
    }

    private var profile: LayoutProfile {
        snapshot.selectedCandidate?.effectiveLayoutProfile ?? LayoutProfile(
            navigation: .topTabs,
            surfaceTreatment: .elevatedCards,
            contentLayout: .singleColumn,
            viewportFocus: .editorialIndex
        )
    }

    private var radiusMultiplier: Float { profile.surfaceTreatment == .hairlineGrid ? 0.5 : 1 }
    private var tonalBorderOpacity: Float { Float(0.15 + theme.borderClarityFactor * 0.80) }

    // MARK: Body

    var body: some SwiftalView {
        ScrollView(.vertical, id: "specimen.scroll") {
            VStack(alignment: .leading, spacing: f(theme.spacingLG)) {
                if !snapshot.candidates.isEmpty {
                    candidateBar
                }
                stressModePicker
                specimenSurface
                if !wire {
                    paletteSwatches
                }
            }
            .padding(f(theme.panelPadding))
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(paint(scheme.canvas))
    }

    // MARK: Candidate switcher

    private var candidateBar: AnySwiftalView {
        let candidates = snapshot.candidates
        let profiles = snapshot.layoutProfiles
        let selectedId = snapshot.selectedCandidate?.id ?? ""
        return AnySwiftalView(ScrollView(.horizontal, id: "specimen.candidates") {
            HStack(spacing: f(theme.spacingSM)) {
                ForEach(0..<candidates.count) { index in
                    let candidate = candidates[index]
                    let cardProfile = profiles.indices.contains(index) ? profiles[index] : candidate.effectiveLayoutProfile
                    candidateCard(candidate, profile: cardProfile, isSelected: candidate.id == selectedId)
                }
            }
        })
    }

    private func candidateCard(_ candidate: CandidateDirection, profile: LayoutProfile, isSelected: Bool) -> AnySwiftalView {
        let foreground = paint(isSelected ? scheme.accentForeground : scheme.textPrimary)
        let select = actions.selectCandidate
        let id = candidate.id
        return AnySwiftalView(HStack(spacing: 10) {
            ArchetypeGlyph(
                navigation: profile.navigation,
                ink: foreground,
                fill: isSelected ? paint(scheme.accentForeground, alpha: 0.18) : paint(scheme.surfaceElevated)
            )
            if !wire {
                HStack(spacing: 3) {
                    Circle(fill: paint(candidate.palette.light.canvas))
                        .frame(width: 10, height: 10)
                        .border(paint(scheme.border), width: 0.5, cornerRadius: 5)
                    Circle(fill: paint(candidate.palette.light.accent))
                        .frame(width: 10, height: 10)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(candidate.name, lineLimit: 1)
                    .font(font(theme.bodySize, .semibold))
                    .foregroundColor(foreground)
                Text(profile.badgeSummary, lineLimit: 1)
                    .font(FontSpec(size: Float(max(10, theme.captionSize - 1)), design: .monospaced))
                    .foregroundColor(foreground.opacity(0.82))
            }
        }
        .padding(horizontal: f(theme.spacingMD), vertical: f(theme.spacingSM))
        .background(paint(isSelected ? scheme.accent : scheme.surface), cornerRadius: f(theme.radiusMD))
        .border(
            paint(isSelected ? scheme.accent : scheme.border),
            width: f(isSelected ? theme.strongBorderWidth : theme.borderWidth),
            cornerRadius: f(theme.radiusMD)
        )
        .onTap { select(id) }
        .cursor(.pointingHand)
        .accessibility(
            identifier: "specimen.candidate.\(id)",
            label: candidate.name,
            value: profile.badgeSummary,
            role: .radioButton,
            isSelected: isSelected,
            pressAction: { select(id) }
        ))
    }

    // MARK: Layout badge + surface state

    private var stressModePicker: AnySwiftalView {
        let states = SpecimenStressState.allCases
        let selected = states.firstIndex(of: snapshot.surfaceState) ?? 0
        let setState = actions.setSurfaceState
        return AnySwiftalView(HStack(spacing: 12) {
            HStack(spacing: 6) {
                ArchetypeGlyph(
                    navigation: profile.navigation,
                    ink: paint(scheme.textSecondary),
                    fill: paint(scheme.surfaceElevated)
                )
                Text(profile.badgeSummary, lineLimit: 1)
                    .font(FontSpec(size: f(theme.captionSize), weight: .medium, design: .monospaced))
                    .foregroundColor(paint(scheme.textSecondary))
            }
            .accessibility(identifier: "specimen.layoutProfile", label: "Layout profile", value: profile.badgeSummary,
                           role: .staticText)
            Spacer()
            SegmentedControl(
                options: states.map(\.title),
                selectedIndex: selected,
                accentColor: paint(scheme.accent),
                surfaceColor: paint(scheme.surfaceElevated),
                textColor: paint(scheme.textPrimary)
            ) { index in
                guard states.indices.contains(index) else { return }
                setState(states[index])
            }
            .font(FontSpec(size: 12, weight: .medium))
        })
    }

    // MARK: Structural surface

    private var outerCornerRadius: Float {
        switch profile.surfaceTreatment {
        case .hairlineGrid: f(theme.radiusSM) * 0.5
        case .tonalFlat: f(theme.radiusMD)
        case .insetGrouped, .elevatedCards: f(theme.radiusLG)
        }
    }

    private var outerBorderColor: ColorRGBA {
        let hex = wire ? scheme.borderStrong : (profile.surfaceTreatment == .tonalFlat ? scheme.border : scheme.borderStrong)
        let alpha: Float = profile.surfaceTreatment == .tonalFlat && !wire ? tonalBorderOpacity : 1
        return paint(hex, alpha: alpha)
    }

    private var outerBorderWidth: Float {
        switch profile.surfaceTreatment {
        case .tonalFlat: wire ? max(1, f(theme.borderWidth)) : max(0.5, f(theme.borderWidth) * 0.65)
        case .hairlineGrid: max(1, f(theme.borderWidth))
        case .insetGrouped, .elevatedCards: f(theme.borderWidth)
        }
    }

    private var specimenSurface: AnySwiftalView {
        let radius = outerCornerRadius
        let fill = paint(profile.surfaceTreatment == .tonalFlat ? scheme.canvas : scheme.surface)
        return AnySwiftalView(navigationArchetype
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(fill, cornerRadius: radius)
            .border(outerBorderColor, width: outerBorderWidth, cornerRadius: radius)
            .clipped()
            .accessibility(identifier: "specimen.surface", label: "Native specimen",
                           value: profile.badgeSummary, role: .group))
    }

    private var navigationArchetype: AnySwiftalView { AnySwiftalView(navigationArchetypeContent) }

    @ViewBuilder
    private var navigationArchetypeContent: some SwiftalView {
        let pad = f(theme.panelPadding)
        switch profile.navigation {
        case .sidebarRail, .splitMasterDetail:
            if isCompact {
                VStack(alignment: .leading, spacing: f(theme.spacingMD)) {
                    compactSidebarStrip
                    mainStageStack(includeHeaderNav: false)
                        .padding(EdgeInsets(top: 0, leading: pad, bottom: pad, trailing: pad))
                }
            } else {
                HStack(alignment: .top, spacing: 0) {
                    sidebarRailColumn
                        .frame(width: profile.navigation == .sidebarRail ? 186 : 220)
                        .overlay {
                            HStack(spacing: 0) {
                                Spacer()
                                RoundedRect(cornerRadius: 0, fill: paint(scheme.border))
                                    .frame(width: max(1, f(theme.borderWidth)))
                            }
                        }
                    mainStageStack(includeHeaderNav: false)
                        .padding(pad)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
        case .floatingToolbar:
            VStack(alignment: .leading, spacing: f(theme.spacingMD)) {
                mainStageStack(includeHeaderNav: false)
                floatingCapsuleBar
            }
            .padding(pad)
        case .inlineSwitcher:
            VStack(alignment: .leading, spacing: f(theme.spacingLG)) {
                inlineMinimalHeader
                mainStageStack(includeHeaderNav: false)
            }
            .padding(pad)
        case .topTabs:
            mainStageStack(includeHeaderNav: true)
                .padding(pad)
        }
    }

    // MARK: Navigation archetypes

    private var sidebarRailColumn: AnySwiftalView {
        let navItems = content.navItems
        let active = activeNavIndex
        return AnySwiftalView(VStack(alignment: .leading, spacing: f(theme.spacingMD)) {
            VStack(alignment: .leading, spacing: 3) {
                Text(content.appTitle)
                    .font(font(theme.headlineSize, .bold))
                    .foregroundColor(paint(scheme.textPrimary))
                if let candidate = snapshot.selectedCandidate {
                    Text(candidate.referenceMetaphor, lineLimit: 2)
                        .font(font(max(10, theme.captionSize - 1)))
                        .foregroundColor(paint(scheme.textSecondary))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                ForEach(0..<navItems.count) { index in
                    let isActive = index == active
                    HStack(spacing: 8) {
                        RoundedRect(cornerRadius: 2, fill: isActive ? paint(scheme.accent) : .clear)
                            .frame(width: 3, height: 14)
                        Text(navItems[index], lineLimit: 1)
                            .font(font(theme.calloutSize, isActive ? .semibold : .regular))
                            .foregroundColor(paint(isActive ? scheme.textPrimary : scheme.textSecondary))
                        Spacer()
                    }
                    .padding(horizontal: 8, vertical: 6)
                    .background(isActive ? paint(scheme.surfaceElevated) : .clear,
                                cornerRadius: f(theme.radiusSM) * radiusMultiplier)
                    .navTapped(navTap(index, label: navItems[index], isActive: isActive))
                }
            }
            Spacer(minLength: f(theme.spacingMD))
            VStack(alignment: .leading, spacing: 6) {
                primaryActionButton(content.primaryAction)
                secondaryActionButton(content.secondaryAction)
            }
        }
        .padding(f(theme.spacingMD))
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(paint(scheme.surfaceElevated, alpha: 0.65)))
    }

    private var compactSidebarStrip: AnySwiftalView {
        let navItems = content.navItems
        let active = activeNavIndex
        return AnySwiftalView(VStack(alignment: .leading, spacing: f(theme.spacingSM)) {
            HStack {
                Text(content.appTitle)
                    .font(font(theme.headlineSize, .bold))
                    .foregroundColor(paint(scheme.textPrimary))
                Spacer()
                primaryActionButton(content.primaryAction)
            }
            ScrollView(.horizontal, id: "specimen.compactNav") {
                HStack(spacing: 6) {
                    ForEach(0..<navItems.count) { index in
                        let isActive = index == active
                        Text(navItems[index], lineLimit: 1)
                            .font(font(theme.captionSize, isActive ? .semibold : .regular))
                            .foregroundColor(paint(scheme.textPrimary))
                            .padding(horizontal: 8, vertical: 4)
                            .background(isActive ? paint(scheme.accent, alpha: 0.16) : .clear, cornerRadius: 4)
                            .navTapped(navTap(index, label: navItems[index], isActive: isActive))
                    }
                }
            }
        }
        .padding(f(theme.spacingMD))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(paint(scheme.surfaceElevated)))
    }

    private var inlineMinimalHeader: AnySwiftalView {
        let navItems = content.navItems
        let active = activeNavIndex
        return AnySwiftalView(VStack(alignment: .leading, spacing: f(theme.spacingSM)) {
            HStack(alignment: .bottom) {
                Text(content.appTitle)
                    .font(font(theme.displaySize, .semibold))
                    .foregroundColor(paint(scheme.textPrimary))
                Spacer()
                Text(content.primaryAction)
                    .font(font(theme.calloutSize, .semibold))
                    .foregroundColor(paint(scheme.accent))
                    .accessibility(identifier: "specimen.primaryAction", label: content.primaryAction)
            }
            HStack(spacing: f(theme.spacingMD)) {
                ForEach(0..<navItems.count) { index in
                    let isActive = index == active
                    VStack(alignment: .leading, spacing: 4) {
                        Text(navItems[index], lineLimit: 1)
                            .font(font(theme.captionSize, isActive ? .semibold : .regular))
                            .foregroundColor(paint(isActive ? scheme.textPrimary : scheme.textSecondary))
                        RoundedRect(cornerRadius: 0, fill: isActive ? paint(scheme.accent) : .clear)
                            .frame(height: 2)
                    }
                    .navTapped(navTap(index, label: navItems[index], isActive: isActive))
                }
                Spacer()
            }
            divider
        })
    }

    private var floatingCapsuleBar: AnySwiftalView {
        let navItems = Array(content.navItems.prefix(3))
        let active = activeNavIndex
        return AnySwiftalView(HStack(spacing: f(theme.spacingSM)) {
            ForEach(0..<navItems.count) { index in
                let isActive = index == active
                Text(navItems[index], lineLimit: 1)
                    .font(font(theme.captionSize, isActive ? .semibold : .regular))
                    .foregroundColor(paint(isActive ? scheme.accentForeground : scheme.textPrimary))
                    .padding(horizontal: 10, vertical: 6)
                    .background(isActive ? paint(scheme.accent) : .clear, cornerRadius: 999)
                    .navTapped(navTap(index, label: navItems[index], isActive: isActive))
            }
            Spacer()
            secondaryActionButton(content.secondaryAction)
            primaryActionButton(content.primaryAction)
        }
        .padding(horizontal: 12, vertical: 8)
        .background(paint(scheme.surfaceElevated), cornerRadius: 999)
        .border(paint(scheme.borderStrong), width: f(theme.borderWidth), cornerRadius: 999)
        .shadow(color: wire ? .clear : ColorRGBA.black.opacity(0.08), radius: 10, offsetY: 4))
    }

    // MARK: Main stage & viewport focus ordering

    private func mainStageStack(includeHeaderNav: Bool) -> AnySwiftalView {
        AnySwiftalView(VStack(alignment: .leading, spacing: f(theme.spacingMD)) {
            if includeHeaderNav {
                topTabHeader
            } else if profile.navigation == .floatingToolbar {
                HStack {
                    Text(content.appTitle)
                        .font(font(theme.titleSize, .semibold))
                        .foregroundColor(paint(scheme.textPrimary))
                    Spacer()
                    if let candidate = snapshot.selectedCandidate {
                        Text(candidate.referenceMetaphor, lineLimit: 1)
                            .font(font(theme.captionSize))
                            .foregroundColor(paint(scheme.textSecondary))
                    }
                }
            }
            focusOrderedBody
        }
        .frame(maxWidth: .infinity, alignment: .topLeading))
    }

    private var focusOrderedBody: AnySwiftalView { AnySwiftalView(focusOrderedBodyContent) }

    @ViewBuilder
    private var focusOrderedBodyContent: some SwiftalView {
        if snapshot.surfaceState != .normal {
            stressStateBody
        } else {
            switch profile.viewportFocus {
            case .metricsDashboard:
                metricsSection
                contentBody
            case .immediateWorkspace, .canvasFirst:
                contentBody
                metricsSection
            case .editorialIndex:
                contentBody
                compactInlineMetricsFooter
            }
        }
    }

    private var topTabHeader: AnySwiftalView {
        let navItems = content.navItems
        let active = activeNavIndex
        let tonal = profile.surfaceTreatment == .tonalFlat
        return AnySwiftalView(VStack(alignment: .leading, spacing: f(theme.spacingSM)) {
            HStack(spacing: f(theme.spacingSM)) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(content.appTitle)
                        .font(font(theme.titleSize, .semibold))
                        .foregroundColor(paint(scheme.textPrimary))
                    if let candidate = snapshot.selectedCandidate {
                        Text(candidate.referenceMetaphor, lineLimit: 2)
                            .font(font(theme.captionSize))
                            .foregroundColor(paint(scheme.textSecondary))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: f(theme.spacingSM)) {
                    secondaryActionButton(content.secondaryAction)
                    primaryActionButton(content.primaryAction)
                }
            }
            ScrollView(.horizontal, id: "specimen.topTabs") {
                HStack(spacing: f(theme.spacingXS)) {
                    ForEach(0..<navItems.count) { index in
                        let isActive = index == active
                        Text(navItems[index], lineLimit: 1)
                            .font(font(theme.captionSize, isActive ? .semibold : .regular))
                            .foregroundColor(paint(isActive ? scheme.textPrimary : scheme.textSecondary))
                            .padding(horizontal: f(theme.spacingSM), vertical: f(theme.spacingXS) + 2)
                            .background(isActive ? paint(scheme.surfaceElevated) : .clear, cornerRadius: f(theme.radiusSM))
                            .border(isActive && !tonal ? paint(scheme.border) : .clear,
                                    width: f(theme.borderWidth), cornerRadius: f(theme.radiusSM))
                            .navTapped(navTap(index, label: navItems[index], isActive: isActive))
                    }
                }
            }
        })
    }

    // MARK: Content layout archetypes

    private var contentBody: AnySwiftalView { AnySwiftalView(contentBodyContent) }

    @ViewBuilder
    private var contentBodyContent: some SwiftalView {
        switch profile.contentLayout {
        case .denseTable: denseTableView
        case .masterDetail: masterDetailView
        case .bentoMetrics: bentoWorkspaceView
        case .canvasStage: canvasStageHeroView
        case .singleColumn: editorialSingleColumnView
        }
    }

    private var denseTableView: AnySwiftalView {
        let items = content.workspaceItems
        let radius = f(theme.radiusSM) * radiusMultiplier
        return AnySwiftalView(VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(content.workspaceTitle.uppercased(), lineLimit: 1)
                    .font(FontSpec(size: Float(max(10, theme.captionSize - 1)), weight: .semibold, design: .monospaced))
                    .foregroundColor(paint(scheme.textSecondary))
                Spacer()
                Text("STATUS")
                    .font(FontSpec(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundColor(paint(scheme.textSecondary))
                    .frame(width: 84, alignment: .trailing)
                Text("META")
                    .font(FontSpec(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundColor(paint(scheme.textSecondary))
                    .frame(width: 72, alignment: .trailing)
            }
            .padding(horizontal: 10, vertical: 7)
            .background(paint(scheme.surfaceElevated))
            ForEach(0..<items.count) { index in
                let item = items[index]
                VStack(alignment: .leading, spacing: 0) {
                    divider
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.title, lineLimit: 1)
                                .font(font(theme.calloutSize, .medium))
                                .foregroundColor(paint(scheme.textPrimary))
                            Text(item.subtitle, lineLimit: 1)
                                .font(font(max(10, theme.captionSize - 1)))
                                .foregroundColor(paint(scheme.textSecondary))
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Text(item.status, lineLimit: 1)
                            .font(FontSpec(size: f(theme.captionSize), weight: .semibold, design: .monospaced))
                            .foregroundColor(paint(scheme.accent))
                            .frame(width: 84, alignment: .trailing)
                        Text(item.meta, lineLimit: 1)
                            .font(FontSpec(size: f(theme.captionSize), design: .monospaced))
                            .foregroundColor(paint(scheme.textSecondary))
                            .frame(width: 72, alignment: .trailing)
                    }
                    .padding(horizontal: 10, vertical: 8)
                    .background(index % 2 == 1 ? paint(scheme.canvas, alpha: 0.45) : .clear)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(paint(scheme.surface), cornerRadius: radius)
        .border(paint(scheme.borderStrong), width: max(1, f(theme.borderWidth)), cornerRadius: radius)
        .clipped())
    }

    private var masterDetailView: AnySwiftalView {
        let items = content.workspaceItems
        let safeIndex = min(selectedItemIndex, max(0, items.count - 1))
        let selectItem = actions.selectWorkspaceItem
        let listPane = VStack(alignment: .leading, spacing: 4) {
            Text(content.workspaceTitle)
                .font(font(theme.captionSize, .semibold))
                .foregroundColor(paint(scheme.textSecondary))
                .padding(EdgeInsets(bottom: 4))
            ForEach(0..<items.count) { index in
                let item = items[index]
                let active = index == safeIndex
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title, lineLimit: 1)
                            .font(font(theme.calloutSize, active ? .semibold : .regular))
                            .foregroundColor(paint(scheme.textPrimary))
                        Text(item.meta, lineLimit: 1)
                            .font(FontSpec(size: 10, design: .monospaced))
                            .foregroundColor(paint(scheme.textSecondary))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text(item.status, lineLimit: 1)
                        .font(font(10, .medium))
                        .foregroundColor(paint(scheme.accent))
                }
                .padding(8)
                .background(active ? paint(scheme.accent, alpha: 0.14) : paint(scheme.surfaceElevated),
                            cornerRadius: f(theme.radiusSM))
                .border(paint(active ? scheme.accent : scheme.border),
                        width: active ? f(theme.strongBorderWidth) : 0.75, cornerRadius: f(theme.radiusSM))
                .onTap { selectItem(index) }
                .cursor(.pointingHand)
                .accessibility(identifier: "specimen.item.\(index)", label: item.title, value: item.status,
                               role: .radioButton, isSelected: active, pressAction: { selectItem(index) })
            }
        }
        return AnySwiftalView(Group2 {
            if isCompact {
                VStack(alignment: .leading, spacing: f(theme.spacingSM)) {
                    listPane
                    masterDetailPane(safeIndex: safeIndex)
                }
            } else {
                HStack(alignment: .top, spacing: f(theme.spacingMD)) {
                    listPane.frame(width: 220)
                    masterDetailPane(safeIndex: safeIndex)
                }
            }
        })
    }

    private func masterDetailPane(safeIndex: Int) -> AnySwiftalView { AnySwiftalView(masterDetailPaneContent(safeIndex: safeIndex)) }

    @ViewBuilder
    private func masterDetailPaneContent(safeIndex: Int) -> some SwiftalView {
        if content.workspaceItems.indices.contains(safeIndex) {
            let item = content.workspaceItems[safeIndex]
            card(
                VStack(alignment: .leading, spacing: f(theme.spacingSM)) {
                    HStack {
                        Text(item.status.uppercased(), lineLimit: 1)
                            .font(FontSpec(size: 10, weight: .bold, design: .monospaced))
                            .foregroundColor(paint(scheme.accent))
                        Spacer()
                        Text(item.meta, lineLimit: 1)
                            .font(FontSpec(size: f(theme.captionSize), design: .monospaced))
                            .foregroundColor(paint(scheme.textSecondary))
                    }
                    Text(item.title)
                        .font(font(theme.headlineSize, .semibold))
                        .foregroundColor(paint(scheme.textPrimary))
                    Text(item.subtitle)
                        .font(font(theme.bodySize))
                        .foregroundColor(paint(scheme.textSecondary))
                    divider
                    Text(content.longStringSample, lineLimit: 2)
                        .font(FontSpec(size: f(theme.captionSize), design: .monospaced))
                        .foregroundColor(paint(scheme.textSecondary))
                    Spacer(minLength: 8)
                    HStack {
                        primaryActionButton(content.primaryAction)
                        secondaryActionButton(content.secondaryAction)
                    }
                }
                .padding(f(theme.spacingMD))
                .frame(maxWidth: .infinity, alignment: .leading)
            )
        }
    }

    private var bentoWorkspaceView: AnySwiftalView {
        let items = content.workspaceItems
        let columns = isCompact ? 1 : 2
        return AnySwiftalView(VStack(alignment: .leading, spacing: f(theme.spacingSM)) {
            Text(content.workspaceTitle)
                .font(font(theme.calloutSize, .semibold))
                .foregroundColor(paint(scheme.textPrimary))
            grid(count: items.count, columns: columns) { index in
                let item = items[index]
                card(
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(item.status, lineLimit: 1)
                                .font(FontSpec(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundColor(paint(scheme.accent))
                            Spacer()
                            Text(item.meta, lineLimit: 1)
                                .font(FontSpec(size: 10, design: .monospaced))
                                .foregroundColor(paint(scheme.textSecondary))
                        }
                        Text(item.title)
                            .font(font(theme.bodySize, .semibold))
                            .foregroundColor(paint(scheme.textPrimary))
                        Text(item.subtitle, lineLimit: 2)
                            .font(font(theme.captionSize))
                            .foregroundColor(paint(scheme.textSecondary))
                    }
                    .padding(f(theme.spacingMD))
                    .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
                )
            }
        })
    }

    private var canvasStageHeroView: AnySwiftalView {
        let items = content.workspaceItems
        let rest = Array(items.dropFirst())
        return AnySwiftalView(card(
            VStack(alignment: .leading, spacing: f(theme.spacingSM)) {
                HStack {
                    HStack(spacing: 6) {
                        Canvas(size: Size2D(width: 12, height: 12)) { [ink = paint(scheme.accent)] frame, out in
                            let len: Float = 3.5
                            let corners: [(Point2D, Float, Float)] = [
                                (Point2D(x: frame.minX, y: frame.minY), 1, 1),
                                (Point2D(x: frame.maxX, y: frame.minY), -1, 1),
                                (Point2D(x: frame.minX, y: frame.maxY), 1, -1),
                                (Point2D(x: frame.maxX, y: frame.maxY), -1, -1),
                            ]
                            for (p, dx, dy) in corners {
                                out.line(from: p, to: Point2D(x: p.x + dx * len, y: p.y), color: ink, width: 1.4, glow: 0)
                                out.line(from: p, to: Point2D(x: p.x, y: p.y + dy * len), color: ink, width: 1.4, glow: 0)
                            }
                        }
                        Text(content.workspaceTitle, lineLimit: 1)
                            .font(FontSpec(size: f(theme.captionSize), weight: .semibold, design: .monospaced))
                            .foregroundColor(paint(scheme.accent))
                    }
                    Spacer()
                    if let first = items.first {
                        Text(first.meta, lineLimit: 1)
                            .font(FontSpec(size: f(theme.captionSize), design: .monospaced))
                            .foregroundColor(paint(scheme.textSecondary))
                    }
                }
                Spacer(minLength: 24)
                if let first = items.first {
                    Text(first.title)
                        .font(font(theme.displaySize, .semibold))
                        .foregroundColor(paint(scheme.textPrimary))
                    Text(first.subtitle)
                        .font(font(theme.bodySize))
                        .foregroundColor(paint(scheme.textSecondary))
                }
                Spacer(minLength: 24)
                HStack(spacing: f(theme.spacingSM)) {
                    ForEach(0..<rest.count) { index in
                        HStack(spacing: 6) {
                            Text(rest[index].title, lineLimit: 1)
                                .font(font(theme.captionSize, .medium))
                                .foregroundColor(paint(scheme.textPrimary))
                            Text(rest[index].status, lineLimit: 1)
                                .font(FontSpec(size: 10, design: .monospaced))
                                .foregroundColor(paint(scheme.accent))
                        }
                        .padding(horizontal: 10, vertical: 6)
                        .background(paint(scheme.surface), cornerRadius: 999)
                        .border(paint(scheme.border), width: 0.75, cornerRadius: 999)
                    }
                }
            }
            .padding(f(theme.spacingLG))
            .frame(maxWidth: .infinity, minHeight: 210, alignment: .topLeading)
        ))
    }

    private var editorialSingleColumnView: AnySwiftalView {
        let items = content.workspaceItems
        let inset = profile.surfaceTreatment == .insetGrouped
        let tonal = profile.surfaceTreatment == .tonalFlat
        return AnySwiftalView(VStack(alignment: .leading, spacing: f(theme.spacingMD)) {
            Text(content.workspaceTitle)
                .font(font(theme.headlineSize, .semibold))
                .foregroundColor(paint(scheme.textPrimary))
            if inset {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(0..<items.count) { index in
                        VStack(alignment: .leading, spacing: 0) {
                            if index > 0 {
                                divider.padding(EdgeInsets(leading: f(theme.spacingMD)))
                            }
                            editorialRow(items[index])
                                .padding(f(theme.spacingMD))
                        }
                    }
                }
                .background(paint(scheme.surfaceElevated), cornerRadius: f(theme.radiusMD))
                .border(paint(scheme.border), width: f(theme.borderWidth), cornerRadius: f(theme.radiusMD))
            } else {
                VStack(alignment: .leading, spacing: f(theme.rowGap) + 4) {
                    ForEach(0..<items.count) { index in
                        VStack(alignment: .leading, spacing: f(theme.rowGap) + 4) {
                            card(
                                editorialRow(items[index])
                                    .padding(tonal ? f(theme.spacingSM) : f(theme.spacingMD))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            )
                            if tonal && index < items.count - 1 {
                                divider
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: 620, alignment: .leading))
    }

    private func editorialRow(_ item: WorkspaceItem) -> AnySwiftalView {
        AnySwiftalView(HStack(alignment: .top, spacing: f(theme.spacingSM)) {
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(font(theme.bodySize, .semibold))
                    .foregroundColor(paint(scheme.textPrimary))
                Text(item.subtitle)
                    .font(font(theme.captionSize))
                    .foregroundColor(paint(scheme.textSecondary))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 3) {
                Text(item.status, lineLimit: 1)
                    .font(font(theme.captionSize, .medium))
                    .foregroundColor(paint(scheme.accent))
                Text(item.meta, lineLimit: 1)
                    .font(FontSpec(size: f(theme.captionSize), design: .monospaced))
                    .foregroundColor(paint(scheme.textSecondary))
            }
        })
    }

    // MARK: Metrics & stress states

    private var metricsSection: AnySwiftalView {
        let metrics = content.metrics
        let columns = isCompact ? 1 : max(1, min(3, metrics.count))
        let monoValue = profile.contentLayout == .denseTable
        return AnySwiftalView(grid(count: metrics.count, columns: columns) { index in
            let metric = metrics[index]
            card(
                VStack(alignment: .leading, spacing: f(theme.spacingXS)) {
                    Text(metric.label, lineLimit: 1)
                        .font(font(theme.captionSize))
                        .foregroundColor(paint(scheme.textSecondary))
                    HStack(alignment: .bottom, spacing: 6) {
                        Text(metric.value, lineLimit: 1)
                            .font(FontSpec(size: f(theme.headlineSize), weight: .semibold,
                                           design: monoValue ? .monospaced : design))
                            .foregroundColor(paint(scheme.textPrimary))
                        if let delta = metric.delta {
                            Text(delta, lineLimit: 1)
                                .font(font(theme.captionSize, .medium))
                                .foregroundColor(paint(scheme.success))
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(f(theme.spacingMD))
            )
        })
    }

    private var compactInlineMetricsFooter: AnySwiftalView {
        let metrics = content.metrics
        return AnySwiftalView(HStack(spacing: f(theme.spacingLG)) {
            ForEach(0..<metrics.count) { index in
                HStack(alignment: .bottom, spacing: 6) {
                    Text(metrics[index].label, lineLimit: 1)
                        .font(font(theme.captionSize))
                        .foregroundColor(paint(scheme.textSecondary))
                    Text(metrics[index].value, lineLimit: 1)
                        .font(FontSpec(size: f(theme.calloutSize), weight: .semibold, design: .monospaced))
                        .foregroundColor(paint(scheme.textPrimary))
                }
            }
            Spacer()
        }
        .padding(EdgeInsets(top: 4)))
    }

    private var stressStateBody: AnySwiftalView { AnySwiftalView(stressStateBodyContent) }

    @ViewBuilder
    private var stressStateBodyContent: some SwiftalView {
        switch snapshot.surfaceState {
        case .normal:
            EmptyView()
        case .longCopy:
            card(
                VStack(alignment: .leading, spacing: f(theme.spacingSM)) {
                    Text("Long Copy & Dynamic Type Stress")
                        .font(font(theme.calloutSize, .semibold))
                        .foregroundColor(paint(scheme.textPrimary))
                    Text(content.longStringSample)
                        .font(font(theme.bodySize))
                        .foregroundColor(paint(scheme.textSecondary))
                }
                .padding(f(theme.spacingMD))
                .frame(maxWidth: .infinity, alignment: .leading)
            )
        case .empty:
            card(
                VStack(alignment: .leading, spacing: f(theme.spacingSM)) {
                    Text(content.emptyState.title)
                        .font(font(theme.headlineSize, .semibold))
                        .foregroundColor(paint(scheme.textPrimary))
                    Text(content.emptyState.body)
                        .font(font(theme.bodySize))
                        .foregroundColor(paint(scheme.textSecondary))
                    primaryActionButton(content.emptyState.action)
                }
                .padding(f(theme.spacingLG))
                .frame(maxWidth: .infinity, alignment: .leading)
            )
        case .error:
            VStack(alignment: .leading, spacing: f(theme.spacingSM)) {
                Text(content.errorState.title)
                    .font(font(theme.headlineSize, .semibold))
                    .foregroundColor(paint(scheme.danger))
                Text(content.errorState.body)
                    .font(font(theme.bodySize))
                    .foregroundColor(paint(scheme.textPrimary))
                Text(content.errorState.retryLabel)
                    .font(font(theme.calloutSize, .semibold))
                    .foregroundColor(paint(scheme.textPrimary))
                    .padding(horizontal: f(theme.spacingMD), vertical: f(theme.spacingSM))
                    .background(paint(scheme.surface), cornerRadius: f(theme.radiusSM))
                    .border(paint(scheme.danger), width: f(theme.strongBorderWidth), cornerRadius: f(theme.radiusSM))
                    .accessibility(identifier: "specimen.errorRetry", label: content.errorState.retryLabel)
            }
            .padding(f(theme.spacingLG))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(paint(scheme.surfaceElevated), cornerRadius: f(theme.radiusMD))
            .border(paint(scheme.danger), width: f(theme.borderWidth), cornerRadius: f(theme.radiusMD))
        }
    }

    // MARK: Buttons, swatches, building blocks

    private func primaryActionButton(_ title: String) -> AnySwiftalView {
        AnySwiftalView(Text(title, lineLimit: 1)
            .font(font(theme.calloutSize, .semibold))
            .foregroundColor(paint(scheme.accentForeground))
            .padding(horizontal: f(theme.spacingMD), vertical: f(theme.spacingSM))
            .background(paint(scheme.accent), cornerRadius: f(theme.radiusSM) * radiusMultiplier)
            .accessibility(identifier: "specimen.primaryAction", label: title))
    }

    private func secondaryActionButton(_ title: String) -> AnySwiftalView {
        AnySwiftalView(Text(title, lineLimit: 1)
            .font(font(theme.calloutSize, .medium))
            .foregroundColor(paint(scheme.textPrimary))
            .padding(horizontal: f(theme.spacingMD), vertical: f(theme.spacingSM))
            .background(paint(scheme.surfaceElevated), cornerRadius: f(theme.radiusSM) * radiusMultiplier)
            .border(paint(scheme.borderStrong), width: f(theme.borderWidth), cornerRadius: f(theme.radiusSM) * radiusMultiplier)
            .accessibility(identifier: "specimen.secondaryAction", label: title))
    }

    private var paletteSwatches: AnySwiftalView {
        let items: [(String, String)] = [
            ("Canvas", scheme.canvas),
            ("Surface", scheme.surface),
            ("Elevated", scheme.surfaceElevated),
            ("Accent", scheme.accent),
            ("Text", scheme.textPrimary),
            ("Border", scheme.borderStrong),
        ]
        return AnySwiftalView(ScrollView(.horizontal, id: "specimen.swatches") {
            HStack(spacing: f(theme.spacingSM)) {
                ForEach(0..<items.count) { index in
                    let (label, hex) = items[index]
                    HStack(spacing: 6) {
                        RoundedRect(cornerRadius: 4, fill: paint(hex))
                            .frame(width: 16, height: 16)
                            .border(paint(scheme.textSecondary, alpha: 0.4), width: 0.5, cornerRadius: 4)
                        Text("\(label) \(hex)", lineLimit: 1)
                            .font(FontSpec(size: 11, design: .monospaced))
                            .foregroundColor(paint(scheme.textSecondary))
                    }
                    .padding(horizontal: 8, vertical: 5)
                    .background(paint(scheme.surface), cornerRadius: f(theme.radiusSM))
                    .accessibility(identifier: "specimen.swatch.\(label.lowercased())", label: label, value: hex,
                                   role: .staticText)
                }
            }
        })
    }

    private var divider: AnySwiftalView {
        AnySwiftalView(RoundedRect(cornerRadius: 0, fill: paint(scheme.border))
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 1))
    }

    /// Port of `SpecimenCardStyle`: per-treatment radius / fill / border, plus a Swiftal `.shadow` for
    /// floating (`elevatedCards`) surfaces.
    private func card<Content: SwiftalView>(_ content: Content) -> AnySwiftalView {
        let treatment = profile.surfaceTreatment
        let radius: Float = switch treatment {
        case .hairlineGrid: f(theme.radiusSM) * 0.5
        case .tonalFlat: f(theme.radiusSM)
        case .insetGrouped, .elevatedCards: f(theme.radiusMD)
        }
        let fillHex = treatment == .tonalFlat ? scheme.surface : scheme.surfaceElevated
        let borderWidth: Float = switch treatment {
        case .tonalFlat: wire ? max(1, f(theme.borderWidth)) : max(0.5, f(theme.borderWidth) * 0.65)
        case .hairlineGrid: max(1, f(theme.borderWidth))
        case .insetGrouped, .elevatedCards: f(theme.borderWidth)
        }
        let borderAlpha: Float = treatment == .tonalFlat && !wire ? tonalBorderOpacity : 1
        let floating = treatment == .elevatedCards && !wire
        return AnySwiftalView(content
            .background(paint(fillHex), cornerRadius: radius)
            .border(paint(wire ? scheme.borderStrong : scheme.border, alpha: borderAlpha), width: borderWidth,
                    cornerRadius: radius)
            .shadow(color: floating ? ColorRGBA.black.opacity(0.08) : .clear, radius: 8, offsetY: 3))
    }

    /// Manual `LazyVGrid`: rows of `columns` equal-width cells (short last rows are padded).
    private func grid<Cell: SwiftalView>(
        count: Int,
        columns: Int,
        @ViewBuilder cell: @escaping @Sendable (Int) -> Cell
    ) -> AnySwiftalView {
        let columns = max(1, columns)
        let rows = (count + columns - 1) / columns
        let spacing = f(theme.spacingSM)
        return AnySwiftalView(VStack(alignment: .leading, spacing: spacing) {
            ForEach(0..<rows) { row in
                HStack(alignment: .top, spacing: spacing) {
                    ForEach(0..<columns) { column in
                        let index = row * columns + column
                        if index < count {
                            cell(index).frame(maxWidth: .infinity, alignment: .topLeading)
                        } else {
                            RoundedRect(cornerRadius: 0, fill: .clear).frame(maxWidth: .infinity).frame(height: 1)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading))
    }

    private func navTap(_ index: Int, label: String, isActive: Bool) -> NavTap {
        NavTap(index: index, label: label, isActive: isActive, select: actions.selectNavItem)
    }
}

/// Tap + accessibility wiring shared by every navigation archetype item.
private struct NavTap: Sendable {
    let index: Int
    let label: String
    let isActive: Bool
    let select: @Sendable (Int) -> Void
}

private extension SwiftalView {
    func navTapped(_ tap: NavTap) -> AnySwiftalView {
        let (index, select) = (tap.index, tap.select)
        return AnySwiftalView(onTap { select(index) }
            .cursor(.pointingHand)
            .accessibility(identifier: "specimen.nav.\(index)", label: tap.label, role: .radioButton,
                           isSelected: tap.isActive, pressAction: { select(index) }))
    }
}

/// Transparent grouping wrapper for `if`/`else` branches returned from a computed property.
private struct Group2<Content: SwiftalView>: SwiftalView {
    let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: Content { content }
}

/// 24×24 miniature of a navigation archetype (replaces the SwiftUI SF Symbol badge).
private struct ArchetypeGlyph: SwiftalView {
    let navigation: LayoutNavigationPattern
    let ink: ColorRGBA
    let fill: ColorRGBA

    var body: some SwiftalView {
        let (navigation, ink, fill) = (self.navigation, self.ink, self.fill)
        return Canvas(size: Size2D(width: 24, height: 24)) { frame, out in
            out.roundedRect(frame, fill: fill, cornerRadius: 6)
            let box = Rect2D(x: frame.x + 5, y: frame.y + 6, width: 14, height: 12)
            out.roundedRect(box, fill: .clear, cornerRadius: 2, border: ink, borderWidth: 1.2)
            switch navigation {
            case .sidebarRail:
                out.roundedRect(Rect2D(x: box.x, y: box.y, width: 4.5, height: box.height), fill: ink, cornerRadius: 1.5)
            case .topTabs:
                out.roundedRect(Rect2D(x: box.x, y: box.y, width: box.width, height: 4), fill: ink, cornerRadius: 1.5)
            case .splitMasterDetail:
                out.roundedRect(Rect2D(x: box.midX - 0.6, y: box.y, width: 1.2, height: box.height), fill: ink)
            case .floatingToolbar:
                out.roundedRect(Rect2D(x: box.x + 3, y: box.maxY - 4, width: box.width - 6, height: 2.5),
                                fill: ink, cornerRadius: 1.25)
            case .inlineSwitcher:
                for row in 0..<3 {
                    let y = box.y + 3 + Float(row) * 3
                    out.line(from: Point2D(x: box.x + 2.5, y: y), to: Point2D(x: box.maxX - 2.5 - Float(row) * 2, y: y),
                             color: ink, width: 1, glow: 0)
                }
            }
        }
    }
}

// MARK: - View controller

private struct SpecimenLocalState: Sendable, Equatable {
    var activeNavIndex = 0
    var selectedItemIndex = 0
    var isCompact = false
    var content: RealServiceContent?
}

/// AppKit host of the pure-Metal Native Specimen. Pane-local `Signal`s make dial drags from the Inspector
/// (`previewDials`) re-render here without waiting for the store → bridge round trip.
@MainActor
final class SwiftalSpecimenViewController: NSViewController {
    let store: StudioAppStore
    let bridge: StudioViewStateBridge

    let snapshotSignal: Signal<SpecimenSnapshot>
    let dialsSignal: Signal<DialSettings>
    private let localState: Signal<SpecimenLocalState>
    private(set) var hostView: SwiftalHostView?

    init(store: StudioAppStore, bridge: StudioViewStateBridge) {
        self.store = store
        self.bridge = bridge
        let initial = bridge.specimen
        snapshotSignal = Signal(initial)
        dialsSignal = Signal(initial.dials)
        localState = Signal(SpecimenLocalState(content: store.session?.realContent))
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func loadView() {
        let snapshots = snapshotSignal
        let dials = dialsSignal
        let local = localState
        let actions = makeActions()
        let host: SwiftalHostView? = {
            guard let context = try? SwiftalMetalContext.shared() else { return nil }
            return try? SwiftalHostView(clearColor: ColorRGBA(hex: 0x1E1E1E), context: context) {
                let state = local.value
                return SwiftalSpecimenRootView(
                    snapshot: snapshots.value,
                    content: state.content,
                    liveDials: dials.value,
                    activeNavIndex: state.activeNavIndex,
                    selectedItemIndex: state.selectedItemIndex,
                    isCompact: state.isCompact,
                    actions: actions
                )
            }
        }()
        hostView = host
        let root = host ?? NSView()
        root.setAccessibilityIdentifier("specimen.pane")
        view = root
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        let compact = view.bounds.width > 0 && view.bounds.width < 560
        if localState.peek().isCompact != compact {
            localState.update { $0.isCompact = compact }
        }
    }

    /// Subscribes this pane to `bridge.onSpecimenChange` and applies the bridge's current snapshot.
    func connectToBridge() {
        bridge.onSpecimenChange = { [weak self] snapshot in self?.update(snapshot) }
        update(bridge.specimen)
    }

    func update(_ snapshot: SpecimenSnapshot) {
        let content = store.session?.realContent
        if localState.peek().content != content {
            localState.update {
                $0.content = content
                $0.activeNavIndex = 0
                $0.selectedItemIndex = 0
            }
        }
        if dialsSignal.peek() != snapshot.dials {
            dialsSignal.value = snapshot.dials
        }
        if snapshotSignal.peek() != snapshot {
            snapshotSignal.value = snapshot
        }
    }

    /// Zero-lag cross-pane dial feedback: re-renders with `dials` before the store round trip completes.
    func previewDials(_ dials: DialSettings) {
        guard dialsSignal.peek() != dials else { return }
        dialsSignal.value = dials
    }

    private func makeActions() -> SwiftalSpecimenActions {
        var actions = SwiftalSpecimenActions()
        let local = localState
        let store = self.store
        actions.selectCandidate = { id in
            swiftalPaneOnMain { store.selectedCandidateId = id }
        }
        actions.setSurfaceState = { state in
            swiftalPaneOnMain { store.stressState = state }
        }
        actions.selectNavItem = { index in local.update { $0.activeNavIndex = index } }
        actions.selectWorkspaceItem = { index in local.update { $0.selectedItemIndex = index } }
        return actions
    }
}
#endif
