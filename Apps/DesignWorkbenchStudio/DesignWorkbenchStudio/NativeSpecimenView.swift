import SwiftUI

struct NativeSpecimenView: View {
    @Bindable var store: StudioAppStore
    let theme: ResolvedStudioTheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        let session = store.session
        ScrollView {
            VStack(alignment: .leading, spacing: theme.spacingLG) {
                if let session {
                    candidateBar(candidates: session.candidates)
                    stressModePicker
                    specimenSurface(session: session)
                    paletteSwatches
                }
            }
            .padding(theme.panelPadding)
        }
        .background(Color(hex: theme.scheme.canvas))
        .animation(
            .spring(response: theme.springResponse, dampingFraction: theme.springDamping),
            value: store.selectedCandidateId
        )
        .animation(
            .spring(response: theme.springResponse, dampingFraction: theme.springDamping),
            value: store.dials
        )
    }

    private func candidateBar(candidates: [CandidateDirection]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: theme.spacingSM) {
                ForEach(candidates) { candidate in
                    let isSelected = candidate.id == (store.selectedCandidate?.id ?? "")
                    Button {
                        store.selectedCandidateId = candidate.id
                    } label: {
                        HStack(spacing: 10) {
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(Color(hex: candidate.palette.light.canvas))
                                    .frame(width: 12, height: 12)
                                    .overlay(Circle().strokeBorder(.secondary.opacity(0.4), lineWidth: 0.5))
                                Circle()
                                    .fill(Color(hex: candidate.palette.light.accent))
                                    .frame(width: 12, height: 12)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(candidate.name)
                                    .font(.system(size: theme.bodySize, weight: .semibold, design: theme.fontDesign))
                                Text(candidate.tagline)
                                    .font(.system(size: theme.captionSize, design: theme.fontDesign))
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
        HStack {
            Text("Surface State")
                .font(.system(size: theme.captionSize, weight: .medium, design: theme.fontDesign))
                .foregroundStyle(Color(hex: theme.scheme.textSecondary))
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

    private func specimenSurface(session: SessionSpec) -> some View {
        let content = session.realContent
        return VStack(alignment: .leading, spacing: theme.spacingMD) {
            // App Chrome Header
            HStack(spacing: theme.spacingSM) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(content.appTitle)
                        .font(.system(size: theme.titleSize, weight: .semibold, design: theme.fontDesign))
                        .foregroundStyle(Color(hex: theme.scheme.textPrimary))
                    if let candidate = store.selectedCandidate {
                        Text(candidate.referenceMetaphor)
                            .font(.system(size: theme.captionSize, design: theme.fontDesign))
                            .foregroundStyle(Color(hex: theme.scheme.textSecondary))
                    }
                }
                Spacer()
                HStack(spacing: theme.spacingSM) {
                    Button(content.secondaryAction) {}
                        .buttonStyle(.plain)
                        .font(.system(size: theme.calloutSize, weight: .medium, design: theme.fontDesign))
                        .foregroundStyle(Color(hex: theme.scheme.textPrimary))
                        .padding(.horizontal, theme.spacingMD)
                        .padding(.vertical, theme.spacingSM)
                        .background(
                            RoundedRectangle(cornerRadius: theme.radiusSM)
                                .fill(Color(hex: theme.scheme.surfaceElevated))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: theme.radiusSM)
                                .strokeBorder(Color(hex: theme.scheme.borderStrong), lineWidth: theme.borderWidth)
                        )

                    Button(content.primaryAction) {}
                        .buttonStyle(.plain)
                        .font(.system(size: theme.calloutSize, weight: .semibold, design: theme.fontDesign))
                        .foregroundStyle(Color(hex: theme.scheme.accentForeground))
                        .padding(.horizontal, theme.spacingMD)
                        .padding(.vertical, theme.spacingSM)
                        .background(
                            RoundedRectangle(cornerRadius: theme.radiusSM)
                                .fill(Color(hex: theme.scheme.accent))
                        )
                }
            }

            // Navigation Pills
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: theme.spacingXS) {
                    ForEach(Array(content.navItems.enumerated()), id: \.offset) { index, item in
                        Text(item)
                            .font(.system(size: theme.captionSize, weight: index == 0 ? .semibold : .regular, design: theme.fontDesign))
                            .foregroundStyle(Color(hex: index == 0 ? theme.scheme.textPrimary : theme.scheme.textSecondary))
                            .padding(.horizontal, theme.spacingSM)
                            .padding(.vertical, theme.spacingXS + 2)
                            .background(
                                RoundedRectangle(cornerRadius: theme.radiusSM)
                                    .fill(index == 0 ? Color(hex: theme.scheme.surfaceElevated) : .clear)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: theme.radiusSM)
                                    .strokeBorder(
                                        index == 0 ? Color(hex: theme.scheme.border) : .clear,
                                        lineWidth: theme.borderWidth
                                    )
                            )
                    }
                }
            }

            // Metrics Strip
            let metricColumns = horizontalSizeClass == .compact ? 1 : max(1, min(3, content.metrics.count))
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: theme.spacingSM), count: metricColumns),
                spacing: theme.spacingSM
            ) {
                ForEach(Array(content.metrics.enumerated()), id: \.offset) { _, metric in
                    VStack(alignment: .leading, spacing: theme.spacingXS) {
                        Text(metric.label)
                            .font(.system(size: theme.captionSize, design: theme.fontDesign))
                            .foregroundStyle(Color(hex: theme.scheme.textSecondary))
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(metric.value)
                                .font(.system(size: theme.headlineSize, weight: .semibold, design: theme.fontDesign))
                                .foregroundStyle(Color(hex: theme.scheme.textPrimary))
                            if let delta = metric.delta {
                                Text(delta)
                                    .font(.system(size: theme.captionSize, weight: .medium, design: theme.fontDesign))
                                    .foregroundStyle(Color(hex: theme.scheme.success))
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(theme.spacingMD)
                    .background(
                        RoundedRectangle(cornerRadius: theme.radiusMD)
                            .fill(Color(hex: theme.scheme.surfaceElevated))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: theme.radiusMD)
                            .strokeBorder(Color(hex: theme.scheme.border), lineWidth: theme.borderWidth)
                    )
                }
            }

            // Active Specimen State Body
            switch store.stressState {
            case .normal:
                workspaceList(content: content)
            case .longCopy:
                VStack(alignment: .leading, spacing: theme.spacingSM) {
                    Text("Long Copy & Dynamic Type Stress")
                        .font(.system(size: theme.calloutSize, weight: .semibold, design: theme.fontDesign))
                        .foregroundStyle(Color(hex: theme.scheme.textPrimary))
                    Text(content.longStringSample)
                        .font(.system(size: theme.bodySize, design: theme.fontDesign))
                        .foregroundStyle(Color(hex: theme.scheme.textSecondary))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(theme.spacingMD)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: theme.radiusMD).fill(Color(hex: theme.scheme.surfaceElevated)))
                .overlay(RoundedRectangle(cornerRadius: theme.radiusMD).strokeBorder(Color(hex: theme.scheme.border), lineWidth: theme.borderWidth))
            case .empty:
                VStack(alignment: .leading, spacing: theme.spacingSM) {
                    Text(content.emptyState.title)
                        .font(.system(size: theme.headlineSize, weight: .semibold, design: theme.fontDesign))
                        .foregroundStyle(Color(hex: theme.scheme.textPrimary))
                    Text(content.emptyState.body)
                        .font(.system(size: theme.bodySize, design: theme.fontDesign))
                        .foregroundStyle(Color(hex: theme.scheme.textSecondary))
                    Button(content.emptyState.action) {}
                        .buttonStyle(.plain)
                        .font(.system(size: theme.calloutSize, weight: .semibold, design: theme.fontDesign))
                        .foregroundStyle(Color(hex: theme.scheme.accentForeground))
                        .padding(.horizontal, theme.spacingMD)
                        .padding(.vertical, theme.spacingSM)
                        .background(RoundedRectangle(cornerRadius: theme.radiusSM).fill(Color(hex: theme.scheme.accent)))
                }
                .padding(theme.spacingLG)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: theme.radiusMD).fill(Color(hex: theme.scheme.surfaceElevated)))
                .overlay(RoundedRectangle(cornerRadius: theme.radiusMD).strokeBorder(Color(hex: theme.scheme.borderStrong), lineWidth: theme.borderWidth))
            case .error:
                VStack(alignment: .leading, spacing: theme.spacingSM) {
                    Text(content.errorState.title)
                        .font(.system(size: theme.headlineSize, weight: .semibold, design: theme.fontDesign))
                        .foregroundStyle(Color(hex: theme.scheme.danger))
                    Text(content.errorState.body)
                        .font(.system(size: theme.bodySize, design: theme.fontDesign))
                        .foregroundStyle(Color(hex: theme.scheme.textPrimary))
                    Button(content.errorState.retryLabel) {}
                        .buttonStyle(.plain)
                        .font(.system(size: theme.calloutSize, weight: .semibold, design: theme.fontDesign))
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
        .padding(theme.panelPadding)
        .background(
            RoundedRectangle(cornerRadius: theme.radiusLG)
                .fill(Color(hex: theme.scheme.surface))
        )
        .overlay(
            RoundedRectangle(cornerRadius: theme.radiusLG)
                .strokeBorder(Color(hex: theme.scheme.borderStrong), lineWidth: theme.borderWidth)
        )
    }

    private func workspaceList(content: RealServiceContent) -> some View {
        VStack(alignment: .leading, spacing: theme.rowGap) {
            Text(content.workspaceTitle)
                .font(.system(size: theme.calloutSize, weight: .semibold, design: theme.fontDesign))
                .foregroundStyle(Color(hex: theme.scheme.textPrimary))

            ForEach(Array(content.workspaceItems.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .top, spacing: theme.spacingSM) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.title)
                            .font(.system(size: theme.bodySize, weight: .medium, design: theme.fontDesign))
                            .foregroundStyle(Color(hex: theme.scheme.textPrimary))
                        Text(item.subtitle)
                            .font(.system(size: theme.captionSize, design: theme.fontDesign))
                            .foregroundStyle(Color(hex: theme.scheme.textSecondary))
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 3) {
                        Text(item.status)
                            .font(.system(size: theme.captionSize, weight: .medium, design: theme.fontDesign))
                            .foregroundStyle(Color(hex: theme.scheme.accent))
                        Text(item.meta)
                            .font(.system(size: theme.captionSize, design: .monospaced))
                            .foregroundStyle(Color(hex: theme.scheme.textSecondary))
                    }
                }
                .padding(theme.spacingMD)
                .background(
                    RoundedRectangle(cornerRadius: theme.radiusMD)
                        .fill(Color(hex: theme.scheme.surfaceElevated))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: theme.radiusMD)
                        .strokeBorder(Color(hex: theme.scheme.border), lineWidth: theme.borderWidth)
                )
            }
        }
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
