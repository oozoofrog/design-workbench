#if os(iOS)
import SwiftUI

struct NativeSpecimenView: View {
    @Bindable var store: StudioAppStore
    let theme: ResolvedStudioTheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var selectedItemIndex: Int = 0
    @State private var activeNavIndex: Int = 0
    @State private var motionPulse = false

    private var effectiveProfile: LayoutProfile {
        store.selectedCandidate?.effectiveLayoutProfile ?? LayoutProfile(
            navigation: .topTabs,
            surfaceTreatment: .elevatedCards,
            contentLayout: .singleColumn,
            viewportFocus: .editorialIndex
        )
    }

    private var activeFontDesign: Font.Design {
        store.previewGrayscaleWireframe ? .default : theme.fontDesign.swiftUIFontDesign
    }

    var body: some View {
        let session = store.session
        ScrollView {
            VStack(alignment: .leading, spacing: theme.spacingLG) {
                if let session {
                    candidateBar(candidates: session.candidates)
                    stressModePicker
                    specimenSurface(session: session, profile: effectiveProfile)
                    if !store.previewGrayscaleWireframe {
                        paletteSwatches
                    }
                }
            }
            .padding(theme.panelPadding)
        }
        .background(Color(hex: theme.scheme.canvas))
        .saturation(store.previewGrayscaleWireframe ? 0 : 1)
        .animation(
            .spring(response: theme.springResponse, dampingFraction: theme.springDamping),
            value: store.selectedCandidateId
        )
        .animation(
            .spring(response: theme.springResponse, dampingFraction: theme.springDamping),
            value: store.dials
        )
        .animation(
            .spring(response: theme.springResponse, dampingFraction: theme.springDamping),
            value: theme
        )
        .animation(
            .spring(response: theme.springResponse, dampingFraction: theme.springDamping),
            value: motionPulse
        )
        .onChange(of: store.dials.motion) { _, _ in motionPulse.toggle() }
    }

    private func candidateBar(candidates: [CandidateDirection]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: theme.spacingSM) {
                ForEach(candidates) { candidate in
                    let isSelected = candidate.id == (store.selectedCandidate?.id ?? "")
                    let profile = candidate.effectiveLayoutProfile
                    Button {
                        store.selectedCandidateId = candidate.id
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: profile.systemImage)
                                .font(.system(size: 13, weight: .semibold))
                                .frame(width: 24, height: 24)
                                .background(
                                    RoundedRectangle(cornerRadius: 6)
                                        .fill(
                                            isSelected
                                                ? Color(hex: theme.scheme.accentForeground).opacity(0.18)
                                                : Color(hex: theme.scheme.surfaceElevated)
                                        )
                                )
                            if !store.previewGrayscaleWireframe {
                                HStack(spacing: 3) {
                                    Circle()
                                        .fill(Color(hex: candidate.palette.light.canvas))
                                        .frame(width: 10, height: 10)
                                        .overlay(Circle().strokeBorder(.secondary.opacity(0.4), lineWidth: 0.5))
                                    Circle()
                                        .fill(Color(hex: candidate.palette.light.accent))
                                        .frame(width: 10, height: 10)
                                }
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(candidate.name)
                                    .font(.system(size: theme.bodySize, weight: .semibold, design: activeFontDesign))
                                Text(profile.badgeSummary)
                                    .font(.system(size: max(10, theme.captionSize - 1), design: .monospaced))
                                    .opacity(0.82)
                                    .lineLimit(1)
                            }
                        }
                        .padding(.horizontal, theme.spacingMD)
                        .padding(.vertical, theme.spacingSM)
                        .foregroundStyle(Color(hex: isSelected ? theme.scheme.accentForeground : theme.scheme.textPrimary))
                        .background(
                            RoundedRectangle(cornerRadius: theme.radiusMD)
                                .fill(Color(hex: isSelected ? theme.scheme.accent : theme.scheme.surface))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: theme.radiusMD)
                                .strokeBorder(
                                    Color(hex: isSelected ? theme.scheme.accent : theme.scheme.border),
                                    lineWidth: isSelected ? theme.strongBorderWidth : theme.borderWidth
                                )
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var stressModePicker: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: effectiveProfile.systemImage)
                    .font(.caption)
                    .foregroundStyle(Color(hex: theme.scheme.textSecondary))
                Text(effectiveProfile.badgeSummary)
                    .font(.system(size: theme.captionSize, weight: .medium, design: .monospaced))
                    .foregroundStyle(Color(hex: theme.scheme.textSecondary))
                    .lineLimit(1)
            }
            Spacer()
            Picker("Surface State", selection: $store.stressState) {
                ForEach(SpecimenStressState.allCases) { state in
                    Text(state.title).tag(state)
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 320)
        }
    }

    @ViewBuilder
    private func specimenSurface(session: SessionSpec, profile: LayoutProfile) -> some View {
        let content = session.realContent
        let isCompact = horizontalSizeClass == .compact

        Group {
            switch profile.navigation {
            case .sidebarRail, .splitMasterDetail:
                if isCompact {
                    VStack(alignment: .leading, spacing: theme.spacingMD) {
                        compactSidebarStrip(content: content)
                        mainStageStack(content: content, profile: profile, includeHeaderNav: false)
                    }
                } else {
                    HStack(alignment: .top, spacing: 0) {
                        sidebarRailColumn(content: content, profile: profile)
                            .frame(width: profile.navigation == .sidebarRail ? 186 : 220)
                        Rectangle()
                            .fill(Color(hex: theme.scheme.border))
                            .frame(width: max(1, theme.borderWidth))
                        mainStageStack(content: content, profile: profile, includeHeaderNav: false)
                            .padding(theme.panelPadding)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            case .floatingToolbar:
                VStack(alignment: .leading, spacing: theme.spacingMD) {
                    mainStageStack(content: content, profile: profile, includeHeaderNav: false)
                    floatingCapsuleBar(content: content)
                }
                .padding(theme.panelPadding)
            case .inlineSwitcher:
                VStack(alignment: .leading, spacing: theme.spacingLG) {
                    inlineMinimalHeader(content: content)
                    mainStageStack(content: content, profile: profile, includeHeaderNav: false)
                }
                .padding(theme.panelPadding)
            case .topTabs:
                mainStageStack(content: content, profile: profile, includeHeaderNav: true)
                    .padding(theme.panelPadding)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: outerCornerRadius(for: profile))
                .fill(Color(hex: profile.surfaceTreatment == .tonalFlat ? theme.scheme.canvas : theme.scheme.surface))
        )
        .overlay(
            RoundedRectangle(cornerRadius: outerCornerRadius(for: profile))
                .strokeBorder(
                    Color(hex: store.previewGrayscaleWireframe ? theme.scheme.borderStrong : outerBorderHex(for: profile))
                        .opacity(profile.surfaceTreatment == .tonalFlat && !store.previewGrayscaleWireframe ? theme.tonalBorderOpacity : 1),
                    lineWidth: outerBorderWidth(for: profile)
                )
        )
        .clipShape(RoundedRectangle(cornerRadius: outerCornerRadius(for: profile)))
    }

    private func outerCornerRadius(for profile: LayoutProfile) -> CGFloat {
        switch profile.surfaceTreatment {
        case .hairlineGrid: theme.radiusSM * 0.5
        case .tonalFlat: theme.radiusMD
        case .insetGrouped, .elevatedCards: theme.radiusLG
        }
    }

    private func outerBorderHex(for profile: LayoutProfile) -> String {
        switch profile.surfaceTreatment {
        case .tonalFlat: theme.scheme.border
        case .hairlineGrid: theme.scheme.borderStrong
        case .insetGrouped, .elevatedCards: theme.scheme.borderStrong
        }
    }

    private func outerBorderWidth(for profile: LayoutProfile) -> CGFloat {
        switch profile.surfaceTreatment {
        case .tonalFlat: store.previewGrayscaleWireframe ? max(1, theme.borderWidth) : max(0.5, theme.borderWidth * 0.65)
        case .hairlineGrid: max(1, theme.borderWidth)
        case .insetGrouped, .elevatedCards: theme.borderWidth
        }
    }

    // MARK: - Navigation Archetypes

    private func sidebarRailColumn(content: RealServiceContent, profile: LayoutProfile) -> some View {
        VStack(alignment: .leading, spacing: theme.spacingMD) {
            VStack(alignment: .leading, spacing: 3) {
                Text(content.appTitle)
                    .font(.system(size: theme.headlineSize, weight: .bold, design: activeFontDesign))
                    .foregroundStyle(Color(hex: theme.scheme.textPrimary))
                if let candidate = store.selectedCandidate {
                    Text(candidate.referenceMetaphor)
                        .font(.system(size: max(10, theme.captionSize - 1), design: activeFontDesign))
                        .foregroundStyle(Color(hex: theme.scheme.textSecondary))
                        .lineLimit(2)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(content.navItems.enumerated()), id: \.offset) { index, item in
                    let isActive = index == activeNavIndex
                    Button {
                        activeNavIndex = index
                    } label: {
                        HStack(spacing: 8) {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(isActive ? Color(hex: theme.scheme.accent) : .clear)
                                .frame(width: 3, height: 14)
                            Text(item)
                                .font(.system(size: theme.calloutSize, weight: isActive ? .semibold : .regular, design: activeFontDesign))
                                .foregroundStyle(Color(hex: isActive ? theme.scheme.textPrimary : theme.scheme.textSecondary))
                            Spacer()
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: theme.radiusSM * profile.surfaceTreatment.radiusMultiplier)
                                .fill(isActive ? Color(hex: theme.scheme.surfaceElevated) : .clear)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            Spacer(minLength: theme.spacingMD)

            VStack(alignment: .leading, spacing: 6) {
                primaryActionButton(content.primaryAction, profile: profile)
                    .frame(maxWidth: .infinity, alignment: .leading)
                secondaryActionButton(content.secondaryAction, profile: profile)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(theme.spacingMD)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color(hex: theme.scheme.surfaceElevated).opacity(0.65))
    }

    private func compactSidebarStrip(content: RealServiceContent) -> some View {
        VStack(alignment: .leading, spacing: theme.spacingSM) {
            HStack {
                Text(content.appTitle)
                    .font(.system(size: theme.headlineSize, weight: .bold, design: activeFontDesign))
                    .foregroundStyle(Color(hex: theme.scheme.textPrimary))
                Spacer()
                primaryActionButton(content.primaryAction, profile: effectiveProfile)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(content.navItems.enumerated()), id: \.offset) { idx, item in
                        Button(item) { activeNavIndex = idx }
                            .buttonStyle(.plain)
                            .font(.system(size: theme.captionSize, weight: idx == activeNavIndex ? .semibold : .regular, design: activeFontDesign))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(idx == activeNavIndex ? Color(hex: theme.scheme.accent).opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 4))
                    }
                }
            }
        }
        .padding(theme.spacingMD)
        .background(Color(hex: theme.scheme.surfaceElevated))
    }

    private func inlineMinimalHeader(content: RealServiceContent) -> some View {
        VStack(alignment: .leading, spacing: theme.spacingSM) {
            HStack(alignment: .firstTextBaseline) {
                Text(content.appTitle)
                    .font(.system(size: theme.displaySize, weight: .semibold, design: activeFontDesign))
                    .foregroundStyle(Color(hex: theme.scheme.textPrimary))
                Spacer()
                Button(content.primaryAction) {}
                    .buttonStyle(.plain)
                    .font(.system(size: theme.calloutSize, weight: .semibold, design: activeFontDesign))
                    .foregroundStyle(Color(hex: theme.scheme.accent))
            }
            HStack(spacing: theme.spacingMD) {
                ForEach(Array(content.navItems.enumerated()), id: \.offset) { idx, item in
                    Button {
                        activeNavIndex = idx
                    } label: {
                        VStack(spacing: 4) {
                            Text(item)
                                .font(.system(size: theme.captionSize, weight: idx == activeNavIndex ? .semibold : .regular, design: activeFontDesign))
                                .foregroundStyle(Color(hex: idx == activeNavIndex ? theme.scheme.textPrimary : theme.scheme.textSecondary))
                            Rectangle()
                                .fill(idx == activeNavIndex ? Color(hex: theme.scheme.accent) : .clear)
                                .frame(height: 2)
                        }
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
            Divider()
        }
    }

    private func floatingCapsuleBar(content: RealServiceContent) -> some View {
        HStack(spacing: theme.spacingSM) {
            ForEach(Array(content.navItems.prefix(3).enumerated()), id: \.offset) { idx, item in
                Button {
                    activeNavIndex = idx
                } label: {
                    Text(item)
                        .font(.system(size: theme.captionSize, weight: idx == activeNavIndex ? .semibold : .regular, design: activeFontDesign))
                        .foregroundStyle(Color(hex: idx == activeNavIndex ? theme.scheme.accentForeground : theme.scheme.textPrimary))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            Capsule().fill(idx == activeNavIndex ? Color(hex: theme.scheme.accent) : .clear)
                        )
                }
                .buttonStyle(.plain)
            }
            Spacer()
            secondaryActionButton(content.secondaryAction, profile: effectiveProfile)
            primaryActionButton(content.primaryAction, profile: effectiveProfile)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Capsule().fill(Color(hex: theme.scheme.surfaceElevated)))
        .overlay(Capsule().strokeBorder(Color(hex: theme.scheme.borderStrong), lineWidth: theme.borderWidth))
        .shadow(color: .black.opacity(0.08), radius: 10, y: 4)
    }

    // MARK: - Main Stage & Viewport Focus Ordering

    @ViewBuilder
    private func mainStageStack(
        content: RealServiceContent,
        profile: LayoutProfile,
        includeHeaderNav: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: theme.spacingMD) {
            if includeHeaderNav {
                topTabHeader(content: content, profile: profile)
            } else if profile.navigation == .floatingToolbar {
                HStack {
                    Text(content.appTitle)
                        .font(.system(size: theme.titleSize, weight: .semibold, design: activeFontDesign))
                        .foregroundStyle(Color(hex: theme.scheme.textPrimary))
                    Spacer()
                    if let cand = store.selectedCandidate {
                        Text(cand.referenceMetaphor)
                            .font(.system(size: theme.captionSize, design: activeFontDesign))
                            .foregroundStyle(Color(hex: theme.scheme.textSecondary))
                    }
                }
            }

            if store.stressState != .normal {
                stressStateBody(content: content, profile: profile)
            } else {
                switch profile.viewportFocus {
                case .metricsDashboard:
                    metricsSection(content: content, profile: profile)
                    contentBody(content: content, profile: profile)
                case .immediateWorkspace, .canvasFirst:
                    contentBody(content: content, profile: profile)
                    metricsSection(content: content, profile: profile)
                case .editorialIndex:
                    contentBody(content: content, profile: profile)
                    compactInlineMetricsFooter(content: content)
                }
            }
        }
    }

    private func topTabHeader(content: RealServiceContent, profile: LayoutProfile) -> some View {
        VStack(alignment: .leading, spacing: theme.spacingSM) {
            HStack(spacing: theme.spacingSM) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(content.appTitle)
                        .font(.system(size: theme.titleSize, weight: .semibold, design: activeFontDesign))
                        .foregroundStyle(Color(hex: theme.scheme.textPrimary))
                    if let candidate = store.selectedCandidate {
                        Text(candidate.referenceMetaphor)
                            .font(.system(size: theme.captionSize, design: activeFontDesign))
                            .foregroundStyle(Color(hex: theme.scheme.textSecondary))
                    }
                }
                Spacer()
                HStack(spacing: theme.spacingSM) {
                    secondaryActionButton(content.secondaryAction, profile: profile)
                    primaryActionButton(content.primaryAction, profile: profile)
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: theme.spacingXS) {
                    ForEach(Array(content.navItems.enumerated()), id: \.offset) { index, item in
                        let isActive = index == activeNavIndex
                        Button {
                            activeNavIndex = index
                        } label: {
                            Text(item)
                                .font(.system(size: theme.captionSize, weight: isActive ? .semibold : .regular, design: activeFontDesign))
                                .foregroundStyle(Color(hex: isActive ? theme.scheme.textPrimary : theme.scheme.textSecondary))
                                .padding(.horizontal, theme.spacingSM)
                                .padding(.vertical, theme.spacingXS + 2)
                                .background(
                                    RoundedRectangle(cornerRadius: theme.radiusSM)
                                        .fill(isActive ? Color(hex: theme.scheme.surfaceElevated) : .clear)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: theme.radiusSM)
                                        .strokeBorder(
                                            isActive && profile.surfaceTreatment != .tonalFlat
                                                ? Color(hex: theme.scheme.border)
                                                : .clear,
                                            lineWidth: theme.borderWidth
                                        )
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: - Content Layout Archetypes

    @ViewBuilder
    private func contentBody(content: RealServiceContent, profile: LayoutProfile) -> some View {
        switch profile.contentLayout {
        case .denseTable:
            denseTableView(content: content, profile: profile)
        case .masterDetail:
            masterDetailView(content: content, profile: profile)
        case .bentoMetrics:
            bentoWorkspaceView(content: content, profile: profile)
        case .canvasStage:
            canvasStageHeroView(content: content, profile: profile)
        case .singleColumn:
            editorialSingleColumnView(content: content, profile: profile)
        }
    }

    private func denseTableView(content: RealServiceContent, profile: LayoutProfile) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(content.workspaceTitle.uppercased())
                    .font(.system(size: max(10, theme.captionSize - 1), weight: .semibold, design: .monospaced))
                    .foregroundStyle(Color(hex: theme.scheme.textSecondary))
                Spacer()
                Text("STATUS")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Color(hex: theme.scheme.textSecondary))
                    .frame(width: 84, alignment: .trailing)
                Text("META")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Color(hex: theme.scheme.textSecondary))
                    .frame(width: 72, alignment: .trailing)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Color(hex: theme.scheme.surfaceElevated))

            ForEach(Array(content.workspaceItems.enumerated()), id: \.offset) { idx, item in
                Divider()
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.title)
                            .font(.system(size: theme.calloutSize, weight: .medium, design: activeFontDesign))
                            .foregroundStyle(Color(hex: theme.scheme.textPrimary))
                        Text(item.subtitle)
                            .font(.system(size: max(10, theme.captionSize - 1), design: activeFontDesign))
                            .foregroundStyle(Color(hex: theme.scheme.textSecondary))
                            .lineLimit(1)
                    }
                    Spacer()
                    Text(item.status)
                        .font(.system(size: theme.captionSize, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Color(hex: theme.scheme.accent))
                        .offset(x: motionPulse ? -4 : 0)
                        .frame(width: 84, alignment: .trailing)
                    Text(item.meta)
                        .font(.system(size: theme.captionSize, design: .monospaced))
                        .foregroundStyle(Color(hex: theme.scheme.textSecondary))
                        .frame(width: 72, alignment: .trailing)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(idx % 2 == 1 ? Color(hex: theme.scheme.canvas).opacity(0.45) : .clear)
            }
        }
        .background(Color(hex: theme.scheme.surface))
        .overlay(
            RoundedRectangle(cornerRadius: theme.radiusSM * profile.surfaceTreatment.radiusMultiplier)
                .strokeBorder(Color(hex: theme.scheme.borderStrong), lineWidth: max(1, theme.borderWidth))
        )
    }

    private func masterDetailView(content: RealServiceContent, profile: LayoutProfile) -> some View {
        let safeIndex = min(selectedItemIndex, max(0, content.workspaceItems.count - 1))
        let isCompact = horizontalSizeClass == .compact
        let listPane = VStack(alignment: .leading, spacing: 4) {
            Text(content.workspaceTitle)
                .font(.system(size: theme.captionSize, weight: .semibold, design: activeFontDesign))
                .foregroundStyle(Color(hex: theme.scheme.textSecondary))
                .padding(.bottom, 4)
            ForEach(Array(content.workspaceItems.enumerated()), id: \.offset) { idx, item in
                let active = idx == safeIndex
                Button {
                    selectedItemIndex = idx
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title)
                                .font(.system(size: theme.calloutSize, weight: active ? .semibold : .regular, design: activeFontDesign))
                                .foregroundStyle(Color(hex: theme.scheme.textPrimary))
                                .lineLimit(1)
                            Text(item.meta)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(Color(hex: theme.scheme.textSecondary))
                        }
                        Spacer()
                        Text(item.status)
                            .font(.system(size: 10, weight: .medium, design: activeFontDesign))
                            .foregroundStyle(Color(hex: theme.scheme.accent))
                            .offset(x: motionPulse ? -4 : 0)
                    }
                    .padding(8)
                    .background(
                        RoundedRectangle(cornerRadius: theme.radiusSM)
                            .fill(active ? Color(hex: theme.scheme.accent).opacity(0.14) : Color(hex: theme.scheme.surfaceElevated))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: theme.radiusSM)
                            .strokeBorder(Color(hex: active ? theme.scheme.accent : theme.scheme.border), lineWidth: active ? theme.strongBorderWidth : 0.75)
                    )
                }
                .buttonStyle(.plain)
            }
        }

        let detailPane = Group {
            if content.workspaceItems.indices.contains(safeIndex) {
                let item = content.workspaceItems[safeIndex]
                VStack(alignment: .leading, spacing: theme.spacingSM) {
                    HStack {
                        Text(item.status.uppercased())
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(Color(hex: theme.scheme.accent))
                        Spacer()
                        Text(item.meta)
                            .font(.system(size: theme.captionSize, design: .monospaced))
                            .foregroundStyle(Color(hex: theme.scheme.textSecondary))
                    }
                    Text(item.title)
                        .font(.system(size: theme.headlineSize, weight: .semibold, design: activeFontDesign))
                        .foregroundStyle(Color(hex: theme.scheme.textPrimary))
                    Text(item.subtitle)
                        .font(.system(size: theme.bodySize, design: activeFontDesign))
                        .foregroundStyle(Color(hex: theme.scheme.textSecondary))
                    Divider()
                    Text(content.longStringSample)
                        .font(.system(size: theme.captionSize, design: .monospaced))
                        .foregroundStyle(Color(hex: theme.scheme.textSecondary))
                        .lineLimit(2)
                    Spacer(minLength: 8)
                    HStack {
                        primaryActionButton(content.primaryAction, profile: profile)
                        secondaryActionButton(content.secondaryAction, profile: profile)
                    }
                }
                .padding(theme.spacingMD)
                .frame(maxWidth: .infinity, alignment: .leading)
                .modifier(SpecimenCardStyle(theme: theme, profile: profile, wireframe: store.previewGrayscaleWireframe))
            }
        }

        return Group {
            if isCompact {
                VStack(alignment: .leading, spacing: theme.spacingSM) {
                    listPane
                    detailPane
                }
            } else {
                HStack(alignment: .top, spacing: theme.spacingMD) {
                    listPane.frame(width: 220)
                    detailPane
                }
            }
        }
    }

    private func bentoWorkspaceView(content: RealServiceContent, profile: LayoutProfile) -> some View {
        VStack(alignment: .leading, spacing: theme.spacingSM) {
            Text(content.workspaceTitle)
                .font(.system(size: theme.calloutSize, weight: .semibold, design: activeFontDesign))
                .foregroundStyle(Color(hex: theme.scheme.textPrimary))
            let cols = horizontalSizeClass == .compact ? 1 : 2
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: theme.spacingSM), count: cols),
                spacing: theme.spacingSM
            ) {
                ForEach(Array(content.workspaceItems.enumerated()), id: \.offset) { _, item in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(item.status)
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(Color(hex: theme.scheme.accent))
                            Spacer()
                            Text(item.meta)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(Color(hex: theme.scheme.textSecondary))
                        }
                        Text(item.title)
                            .font(.system(size: theme.bodySize, weight: .semibold, design: activeFontDesign))
                            .foregroundStyle(Color(hex: theme.scheme.textPrimary))
                        Text(item.subtitle)
                            .font(.system(size: theme.captionSize, design: activeFontDesign))
                            .foregroundStyle(Color(hex: theme.scheme.textSecondary))
                            .lineLimit(2)
                    }
                    .padding(theme.spacingMD)
                    .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
                    .modifier(SpecimenCardStyle(theme: theme, profile: profile, wireframe: store.previewGrayscaleWireframe))
                }
            }
        }
    }

    private func canvasStageHeroView(content: RealServiceContent, profile: LayoutProfile) -> some View {
        VStack(alignment: .leading, spacing: theme.spacingMD) {
            // Dominant >=50% central stage block
            VStack(alignment: .leading, spacing: theme.spacingSM) {
                HStack {
                    Label(content.workspaceTitle, systemImage: "viewfinder")
                        .font(.system(size: theme.captionSize, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Color(hex: theme.scheme.accent))
                    Spacer()
                    if let first = content.workspaceItems.first {
                        Text(first.meta)
                            .font(.system(size: theme.captionSize, design: .monospaced))
                            .foregroundStyle(Color(hex: theme.scheme.textSecondary))
                    }
                }
                Spacer(minLength: 24)
                if let first = content.workspaceItems.first {
                    Text(first.title)
                        .font(.system(size: theme.displaySize, weight: .semibold, design: activeFontDesign))
                        .foregroundStyle(Color(hex: theme.scheme.textPrimary))
                    Text(first.subtitle)
                        .font(.system(size: theme.bodySize, design: activeFontDesign))
                        .foregroundStyle(Color(hex: theme.scheme.textSecondary))
                }
                Spacer(minLength: 24)
                HStack(spacing: theme.spacingSM) {
                    ForEach(Array(content.workspaceItems.dropFirst().enumerated()), id: \.offset) { _, item in
                        HStack(spacing: 6) {
                            Text(item.title)
                                .font(.system(size: theme.captionSize, weight: .medium, design: activeFontDesign))
                                .lineLimit(1)
                            Text(item.status)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(Color(hex: theme.scheme.accent))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(Color(hex: theme.scheme.surface)))
                        .overlay(Capsule().strokeBorder(Color(hex: theme.scheme.border), lineWidth: 0.75))
                    }
                }
            }
            .padding(theme.spacingLG)
            .frame(maxWidth: .infinity, minHeight: 210, alignment: .leading)
            .modifier(SpecimenCardStyle(theme: theme, profile: profile, wireframe: store.previewGrayscaleWireframe))
        }
    }

    private func editorialSingleColumnView(content: RealServiceContent, profile: LayoutProfile) -> some View {
        VStack(alignment: .leading, spacing: theme.spacingMD) {
            Text(content.workspaceTitle)
                .font(.system(size: theme.headlineSize, weight: .semibold, design: activeFontDesign))
                .foregroundStyle(Color(hex: theme.scheme.textPrimary))

            if profile.surfaceTreatment == .insetGrouped {
                VStack(spacing: 0) {
                    ForEach(Array(content.workspaceItems.enumerated()), id: \.offset) { idx, item in
                        if idx > 0 { Divider().padding(.leading, theme.spacingMD) }
                        editorialRow(item)
                            .padding(theme.spacingMD)
                    }
                }
                .background(
                    RoundedRectangle(cornerRadius: theme.radiusMD)
                        .fill(Color(hex: theme.scheme.surfaceElevated))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: theme.radiusMD)
                        .strokeBorder(Color(hex: theme.scheme.border), lineWidth: theme.borderWidth)
                )
            } else {
                VStack(alignment: .leading, spacing: theme.rowGap + 4) {
                    ForEach(Array(content.workspaceItems.enumerated()), id: \.offset) { idx, item in
                        editorialRow(item)
                            .padding(profile.surfaceTreatment == .tonalFlat ? theme.spacingSM : theme.spacingMD)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .modifier(SpecimenCardStyle(theme: theme, profile: profile, wireframe: store.previewGrayscaleWireframe))
                        if profile.surfaceTreatment == .tonalFlat && idx < content.workspaceItems.count - 1 {
                            Divider()
                        }
                    }
                }
            }
        }
        .frame(maxWidth: 620, alignment: .leading)
    }

    private func editorialRow(_ item: WorkspaceItem) -> some View {
        HStack(alignment: .top, spacing: theme.spacingSM) {
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(.system(size: theme.bodySize, weight: .semibold, design: activeFontDesign))
                    .foregroundStyle(Color(hex: theme.scheme.textPrimary))
                Text(item.subtitle)
                    .font(.system(size: theme.captionSize, design: activeFontDesign))
                    .foregroundStyle(Color(hex: theme.scheme.textSecondary))
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 3) {
                Text(item.status)
                    .font(.system(size: theme.captionSize, weight: .medium, design: activeFontDesign))
                    .foregroundStyle(Color(hex: theme.scheme.accent))
                Text(item.meta)
                    .font(.system(size: theme.captionSize, design: .monospaced))
                    .foregroundStyle(Color(hex: theme.scheme.textSecondary))
            }
        }
    }

    // MARK: - Metrics & Stress States

    private func metricsSection(content: RealServiceContent, profile: LayoutProfile) -> some View {
        let metricColumns = horizontalSizeClass == .compact ? 1 : max(1, min(3, content.metrics.count))
        return LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: theme.spacingSM), count: metricColumns),
            spacing: theme.spacingSM
        ) {
            ForEach(Array(content.metrics.enumerated()), id: \.offset) { _, metric in
                VStack(alignment: .leading, spacing: theme.spacingXS) {
                    Text(metric.label)
                        .font(.system(size: theme.captionSize, design: activeFontDesign))
                        .foregroundStyle(Color(hex: theme.scheme.textSecondary))
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(metric.value)
                            .font(.system(size: theme.headlineSize, weight: .semibold, design: profile.contentLayout == .denseTable ? .monospaced : activeFontDesign))
                            .foregroundStyle(Color(hex: theme.scheme.textPrimary))
                        if let delta = metric.delta {
                            Text(delta)
                                .font(.system(size: theme.captionSize, weight: .medium, design: activeFontDesign))
                                .foregroundStyle(Color(hex: theme.scheme.success))
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(theme.spacingMD)
                .modifier(SpecimenCardStyle(theme: theme, profile: profile, wireframe: store.previewGrayscaleWireframe))
            }
        }
    }

    private func compactInlineMetricsFooter(content: RealServiceContent) -> some View {
        HStack(spacing: theme.spacingLG) {
            ForEach(Array(content.metrics.enumerated()), id: \.offset) { _, metric in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(metric.label)
                        .font(.system(size: theme.captionSize, design: activeFontDesign))
                        .foregroundStyle(Color(hex: theme.scheme.textSecondary))
                    Text(metric.value)
                        .font(.system(size: theme.calloutSize, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Color(hex: theme.scheme.textPrimary))
                }
            }
            Spacer()
        }
        .padding(.top, 4)
    }

    @ViewBuilder
    private func stressStateBody(content: RealServiceContent, profile: LayoutProfile) -> some View {
        switch store.stressState {
        case .normal:
            EmptyView()
        case .longCopy:
            VStack(alignment: .leading, spacing: theme.spacingSM) {
                Text("Long Copy & Dynamic Type Stress")
                    .font(.system(size: theme.calloutSize, weight: .semibold, design: activeFontDesign))
                    .foregroundStyle(Color(hex: theme.scheme.textPrimary))
                Text(content.longStringSample)
                    .font(.system(size: theme.bodySize, design: activeFontDesign))
                    .foregroundStyle(Color(hex: theme.scheme.textSecondary))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(theme.spacingMD)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(SpecimenCardStyle(theme: theme, profile: profile, wireframe: store.previewGrayscaleWireframe))
        case .empty:
            VStack(alignment: .leading, spacing: theme.spacingSM) {
                Text(content.emptyState.title)
                    .font(.system(size: theme.headlineSize, weight: .semibold, design: activeFontDesign))
                    .foregroundStyle(Color(hex: theme.scheme.textPrimary))
                Text(content.emptyState.body)
                    .font(.system(size: theme.bodySize, design: activeFontDesign))
                    .foregroundStyle(Color(hex: theme.scheme.textSecondary))
                primaryActionButton(content.emptyState.action, profile: profile)
            }
            .padding(theme.spacingLG)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(SpecimenCardStyle(theme: theme, profile: profile, wireframe: store.previewGrayscaleWireframe))
        case .error:
            VStack(alignment: .leading, spacing: theme.spacingSM) {
                Text(content.errorState.title)
                    .font(.system(size: theme.headlineSize, weight: .semibold, design: activeFontDesign))
                    .foregroundStyle(Color(hex: theme.scheme.danger))
                Text(content.errorState.body)
                    .font(.system(size: theme.bodySize, design: activeFontDesign))
                    .foregroundStyle(Color(hex: theme.scheme.textPrimary))
                Button(content.errorState.retryLabel) {}
                    .buttonStyle(.plain)
                    .font(.system(size: theme.calloutSize, weight: .semibold, design: activeFontDesign))
                    .foregroundStyle(Color(hex: theme.scheme.textPrimary))
                    .padding(.horizontal, theme.spacingMD)
                    .padding(.vertical, theme.spacingSM)
                    .background(RoundedRectangle(cornerRadius: theme.radiusSM).fill(Color(hex: theme.scheme.surface)))
                    .overlay(RoundedRectangle(cornerRadius: theme.radiusSM).strokeBorder(Color(hex: theme.scheme.danger), lineWidth: theme.strongBorderWidth))
            }
            .padding(theme.spacingLG)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: theme.radiusMD).fill(Color(hex: theme.scheme.surfaceElevated)))
            .overlay(RoundedRectangle(cornerRadius: theme.radiusMD).strokeBorder(Color(hex: theme.scheme.danger), lineWidth: theme.borderWidth))
        }
    }

    private func primaryActionButton(_ title: String, profile: LayoutProfile) -> some View {
        Button(title) {}
            .buttonStyle(.plain)
            .font(.system(size: theme.calloutSize, weight: .semibold, design: activeFontDesign))
            .foregroundStyle(Color(hex: theme.scheme.accentForeground))
            .padding(.horizontal, theme.spacingMD)
            .padding(.vertical, theme.spacingSM)
            .background(
                RoundedRectangle(cornerRadius: theme.radiusSM * profile.surfaceTreatment.radiusMultiplier)
                    .fill(Color(hex: theme.scheme.accent))
            )
            .scaleEffect(motionPulse ? 1.05 : 1)
    }

    private func secondaryActionButton(_ title: String, profile: LayoutProfile) -> some View {
        Button(title) {}
            .buttonStyle(.plain)
            .font(.system(size: theme.calloutSize, weight: .medium, design: activeFontDesign))
            .foregroundStyle(Color(hex: theme.scheme.textPrimary))
            .padding(.horizontal, theme.spacingMD)
            .padding(.vertical, theme.spacingSM)
            .background(
                RoundedRectangle(cornerRadius: theme.radiusSM * profile.surfaceTreatment.radiusMultiplier)
                    .fill(Color(hex: theme.scheme.surfaceElevated))
            )
            .overlay(
                RoundedRectangle(cornerRadius: theme.radiusSM * profile.surfaceTreatment.radiusMultiplier)
                    .strokeBorder(Color(hex: theme.scheme.borderStrong), lineWidth: theme.borderWidth)
            )
    }

    private var paletteSwatches: some View {
        let items: [(String, String)] = [
            ("Canvas", theme.scheme.canvas),
            ("Surface", theme.scheme.surface),
            ("Elevated", theme.scheme.surfaceElevated),
            ("Accent", theme.scheme.accent),
            ("Text", theme.scheme.textPrimary),
            ("Border", theme.scheme.borderStrong)
        ]

        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: theme.spacingSM) {
                ForEach(items, id: \.0) { label, hex in
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(Color(hex: hex))
                            .frame(width: 16, height: 16)
                            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.secondary.opacity(0.4), lineWidth: 0.5))
                        Text("\(label) \(hex)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Color(hex: theme.scheme.textSecondary))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: theme.radiusSM)
                            .fill(Color(hex: theme.scheme.surface))
                    )
                }
            }
        }
    }
}

private struct SpecimenCardStyle: ViewModifier {
    let theme: ResolvedStudioTheme
    let profile: LayoutProfile
    let wireframe: Bool

    func body(content: Content) -> some View {
        let radius: CGFloat = switch profile.surfaceTreatment {
        case .hairlineGrid: theme.radiusSM * 0.5
        case .tonalFlat: theme.radiusSM
        case .insetGrouped, .elevatedCards: theme.radiusMD
        }
        let fillHex: String = switch profile.surfaceTreatment {
        case .tonalFlat: theme.scheme.surface
        case .hairlineGrid, .insetGrouped, .elevatedCards: theme.scheme.surfaceElevated
        }
        let borderWidth: CGFloat = switch profile.surfaceTreatment {
        case .tonalFlat: wireframe ? max(1, theme.borderWidth) : max(0.5, theme.borderWidth * 0.65)
        case .hairlineGrid: max(1, theme.borderWidth)
        case .insetGrouped, .elevatedCards: theme.borderWidth
        }

        content
            .background(RoundedRectangle(cornerRadius: radius).fill(Color(hex: fillHex)))
            .overlay(
                RoundedRectangle(cornerRadius: radius)
                    .strokeBorder(
                        Color(hex: wireframe ? theme.scheme.borderStrong : theme.scheme.border)
                            .opacity(profile.surfaceTreatment == .tonalFlat && !wireframe ? theme.tonalBorderOpacity : 1),
                        lineWidth: borderWidth
                    )
            )
            .shadow(
                color: profile.surfaceTreatment == .elevatedCards && !wireframe ? .black.opacity(0.06) : .clear,
                radius: 8,
                y: 3
            )
    }
}

private extension LayoutSurfaceTreatment {
    /// Preserves archetype character: hairline grids stay tighter than other treatments but still follow Roundness.
    var radiusMultiplier: CGFloat { self == .hairlineGrid ? 0.5 : 1 }
}

private extension ResolvedStudioTheme {
    /// Tonal-flat borders fade in smoothly with Border Clarity (0.15 → 0.95).
    var tonalBorderOpacity: Double { 0.15 + borderClarityFactor * 0.80 }
}
#endif
