import SwiftUI

struct InspectorPanelView: View {
    @Bindable var store: StudioAppStore
    @State private var customRejectedPattern: String = ""
    @State private var motionThumbAtEnd = false
    @Environment(\.colorScheme) private var colorScheme

    private let suggestedRejections = [
        "Generic blue glassmorphic gradient",
        "Low-contrast muted grey body",
        "Crowded 4-column bento grid",
        "Floating explanatory wall of text"
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                candidateSummaryCard
                dialsSection
                if store.dials3D != nil {
                    dials3DSection
                }
                rejectedPatternsSection
                notesSection
                decisionActionsSection
            }
            .padding(16)
        }
        .navigationTitle("Inspector")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    @ViewBuilder
    private var candidateSummaryCard: some View {
        if let candidate = store.selectedCandidate {
            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    if let candidates = store.session?.candidates, candidates.count > 1 {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(candidates) { option in
                                    let active = option.id == candidate.id
                                    Button {
                                        store.selectedCandidateId = option.id
                                    } label: {
                                        HStack(spacing: 5) {
                                            Image(systemName: option.effectiveLayoutProfile.systemImage)
                                                .font(.caption2)
                                                .foregroundStyle(active ? Color.accentColor : .secondary)
                                            Circle()
                                                .fill(Color(hex: option.palette.light.accent))
                                                .frame(width: 7, height: 7)
                                            Text(option.name)
                                                .font(.caption.weight(active ? .semibold : .regular))
                                        }
                                    }
                                    .buttonStyle(.bordered)
                                    .tint(active ? .accentColor : .secondary)
                                    .controlSize(.mini)
                                }
                            }
                        }
                    }

                    HStack {
                        Text(candidate.name)
                            .font(.headline)
                        Spacer()
                        Text(candidate.typography.appleFontDesign.rawValue)
                            .font(.caption2.monospaced())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.quaternary, in: Capsule())
                    }
                    Text(candidate.rationale)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    let lp = candidate.effectiveLayoutProfile
                    HStack(spacing: 6) {
                        Image(systemName: lp.systemImage)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(lp.badgeSummary)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
                    if let notes = candidate.appleNotes, !notes.isEmpty {
                        Text(notes)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } label: {
                Label("후보 방향", systemImage: "sparkles")
            }
        }
    }

    private var dialsSection: some View {
        GroupBox {
            VStack(spacing: 12) {
                dialSlider(title: "Density", leftLabel: "Spacious", rightLabel: "Dense", value: $store.dials.density, readout: readout(for: "Density"))
                dialSlider(title: "Warmth", leftLabel: "Cool", rightLabel: "Warm", value: $store.dials.warmth, readout: readout(for: "Warmth"))
                dialSlider(title: "Border Clarity", leftLabel: "Soft", rightLabel: "Crisp", value: $store.dials.borderClarity, readout: readout(for: "Border Clarity"))
                dialSlider(title: "Roundness", leftLabel: "Sharp", rightLabel: "Pill", value: $store.dials.roundness, readout: readout(for: "Roundness"))
                dialSlider(title: "Motion", leftLabel: "Immediate", rightLabel: "Spring", value: $store.dials.motion, readout: readout(for: "Motion"))

                HStack {
                    Spacer()
                    Button("Reset Dials") {
                        store.resetDialsToCandidateDefault()
                    }
                    .font(.caption)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        } label: {
            Label("Design Dials", systemImage: "slider.horizontal.3")
        }
    }

    @ViewBuilder
    private var dials3DSection: some View {
        if store.dials3D != nil {
            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    Picker("Lighting", selection: binding3D(\.lightingMood, default: .studioSoftbox)) {
                        ForEach(LightingMood.allCases, id: \.self) { mood in
                            Text(mood.title).tag(mood)
                        }
                    }

                    Picker("Material", selection: binding3D(\.materialFeel, default: .matteCeramic)) {
                        ForEach(MaterialFeel.allCases, id: \.self) { feel in
                            Text(feel.title).tag(feel)
                        }
                    }

                    Picker("Camera", selection: binding3D(\.cameraPerspective, default: .productHero)) {
                        ForEach(CameraPerspective.allCases, id: \.self) { cam in
                            Text(cam.title).tag(cam)
                        }
                    }

                    Picker("Motion Budget", selection: binding3D(\.motionBudget, default: .interactive60fpsFallback)) {
                        ForEach(MotionBudget3D.allCases, id: \.self) { budget in
                            Text(budget.title).tag(budget)
                        }
                    }
                }
                .font(.caption)
            } label: {
                Label("3D Scene Dials", systemImage: "cube")
            }
        }
    }

    private var rejectedPatternsSection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                let allPatterns = Array(NSOrderedSet(array: suggestedRejections + store.rejectedPatterns)) as? [String] ?? suggestedRejections
                ForEach(allPatterns, id: \.self) { pattern in
                    let isRejected = store.rejectedPatterns.contains(pattern)
                    Button {
                        store.toggleRejectedPattern(pattern)
                    } label: {
                        HStack {
                            Image(systemName: isRejected ? "xmark.circle.fill" : "circle")
                                .foregroundStyle(isRejected ? .red : .secondary)
                            Text(pattern)
                                .font(.caption)
                                .multilineTextAlignment(.leading)
                            Spacer()
                        }
                        .padding(.vertical, 3)
                    }
                    .buttonStyle(.plain)
                }

                HStack {
                    TextField("Add anti-pattern...", text: $customRejectedPattern)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)
                    Button("Add") {
                        store.toggleRejectedPattern(customRejectedPattern)
                        customRejectedPattern = ""
                    }
                    .controlSize(.small)
                    .disabled(customRejectedPattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        } label: {
            Label("Reject Patterns", systemImage: "hand.raised")
        }
    }

    private var notesSection: some View {
        GroupBox {
            TextEditor(text: $store.notes)
                .font(.caption)
                .frame(minHeight: 84)
                .scrollContentBackground(.hidden)
        } label: {
            Label("Reviewer Notes", systemImage: "note.text")
        }
    }

    private var decisionActionsSection: some View {
        VStack(spacing: 10) {
            if store.isSamplePreview {
                Text("샘플 미리보기 모드입니다. 프로젝트 폴더나 캔버스를 열면 바로 결정을 저장할 수 있습니다.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            DecisionActionBarView(store: store, layout: .inspectorStack)
        }
    }

    private func dialSlider(
        title: String,
        leftLabel: String,
        rightLabel: String,
        value: Binding<Double>,
        readout: String? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.caption.weight(.medium))
                Spacer()
                if let readout {
                    Text(readout)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
                Text("\(Int(value.wrappedValue.rounded()))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Slider(value: value, in: 0...100, step: 1)
            if title == "Motion", let theme = liveTheme {
                motionPreviewTrack(theme: theme)
            }
            HStack {
                Text(leftLabel)
                Spacer()
                Text(rightLabel)
            }
            .font(.caption2)
            .foregroundStyle(.tertiary)
        }
    }

    private func binding3D<Value>(
        _ keyPath: WritableKeyPath<Dial3DSettings, Value>,
        default defaultValue: Value
    ) -> Binding<Value> {
        Binding(
            get: { store.dials3D?[keyPath: keyPath] ?? defaultValue },
            set: { newValue in
                guard var current = store.dials3D else { return }
                current[keyPath: keyPath] = newValue
                store.dials3D = current
            }
        )
    }

    // MARK: - Live dial readouts

    private var liveTheme: ResolvedStudioTheme? {
        guard let candidate = store.selectedCandidate else { return nil }
        return StudioTokenMath.resolveTheme(
            candidate: candidate, dials: store.dials, isDark: colorScheme == .dark, isHighContrast: false)
    }

    private func pt(_ value: CGFloat) -> String {
        let rounded = (Double(value) * 100).rounded() / 100
        return rounded == rounded.rounded() ? "\(Int(rounded))pt" : String(format: "%.2fpt", rounded)
    }

    private func readout(for title: String) -> String? {
        guard let theme = liveTheme else { return nil }
        switch title {
        case "Density": return "pad \(pt(theme.panelPadding))"
        case "Warmth":
            if theme.warmthDelta > 0.1 { return "Warm" }
            if theme.warmthDelta < -0.1 { return "Cool" }
            return "Neutral"
        case "Border Clarity": return pt(theme.borderWidth)
        case "Roundness": return pt(theme.radiusMD)
        case "Motion": return String(format: "%.2fs", Double(theme.durationBaseMs) / 1000)
        default: return nil
        }
    }

    /// Compact spring preview: the thumb springs between both ends using the live spring tokens.
    private func motionPreviewTrack(theme: ResolvedStudioTheme) -> some View {
        let spring = Animation.spring(response: theme.springResponse, dampingFraction: theme.springDamping)
        return GeometryReader { proxy in
            let thumbWidth: CGFloat = 28
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary).frame(height: 6)
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: thumbWidth, height: 12)
                    .offset(x: motionThumbAtEnd ? proxy.size.width - thumbWidth : 0)
                    .animation(spring, value: motionThumbAtEnd)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .onTapGesture { motionThumbAtEnd.toggle() }
        }
        .frame(height: 16)
        .onChange(of: store.dials.motion) { _, _ in motionThumbAtEnd.toggle() }
        .accessibilityLabel("Motion spring preview")
        .accessibilityHint("Tap to replay")
    }

}

struct DecisionActionBarView: View {
    enum LayoutStyle {
        case inspectorStack
        case compactBar
    }

    @Bindable var store: StudioAppStore
    let layout: LayoutStyle

    @State private var showApproveConfirm: Bool = false
    @State private var showRejectConfirm: Bool = false

    private var actionsDisabled: Bool {
        store.isSamplePreview || store.activeTarget == nil || store.isSubmitting
    }

    var body: some View {
        Group {
            switch layout {
            case .inspectorStack:
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        Button {
                            Task { await store.submitDecision(.revise) }
                        } label: {
                            Label("수정 요청", systemImage: "arrow.triangle.2.circlepath")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .disabled(actionsDisabled)

                        Button {
                            showApproveConfirm = true
                        } label: {
                            Label("승인 · 확정", systemImage: "checkmark.seal.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(actionsDisabled)
                    }

                    HStack(spacing: 8) {
                        Button {
                            Task { await store.submitDecision(.hold) }
                        } label: {
                            Label("보류", systemImage: "pause.circle")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .disabled(actionsDisabled)

                        Button {
                            showRejectConfirm = true
                        } label: {
                            Label("반려", systemImage: "xmark.octagon")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(.red)
                        .disabled(actionsDisabled)
                    }
                }
            case .compactBar:
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        if let candidate = store.selectedCandidate {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(Color(hex: candidate.palette.light.accent))
                                    .frame(width: 8, height: 8)
                                Text(candidate.name)
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(.quaternary.opacity(0.6), in: Capsule())
                        }
                        if let status = store.reviewStatus?.status {
                            Text(status.badgeTitle)
                                .font(.caption2.weight(.medium))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(.quaternary, in: Capsule())
                        }
                        TextField("수정·반려·보류 메모 입력...", text: $store.notes)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption)
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            Button {
                                Task { await store.submitDecision(.hold) }
                            } label: {
                                Label("보류", systemImage: "pause.circle")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(actionsDisabled)

                            Button {
                                showRejectConfirm = true
                            } label: {
                                Label("반려", systemImage: "xmark.octagon")
                            }
                            .buttonStyle(.bordered)
                            .tint(.red)
                            .controlSize(.small)
                            .disabled(actionsDisabled)

                            Button {
                                Task { await store.submitDecision(.revise) }
                            } label: {
                                Label("수정 요청", systemImage: "arrow.triangle.2.circlepath")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(actionsDisabled)

                            Button {
                                showApproveConfirm = true
                            } label: {
                                Label("승인 · 확정", systemImage: "checkmark.seal.fill")
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(actionsDisabled)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.bar)
            }
        }
        .confirmationDialog(
            "현재 시안을 승인 · 확정하고 토큰을 컴파일할까요?",
            isPresented: $showApproveConfirm,
            titleVisibility: .visible
        ) {
            Button("승인 · 확정") {
                Task { await store.approveAndCompile() }
            }
            Button("취소", role: .cancel) {}
        } message: {
            Text(".design-env/decisions.json 을 저장하고 디자인 토큰을 생성합니다.")
        }
        .confirmationDialog(
            "현재 시안을 반려할까요?",
            isPresented: $showRejectConfirm,
            titleVisibility: .visible
        ) {
            Button("반려 제출", role: .destructive) {
                Task { await store.submitDecision(.reject) }
            }
            Button("취소", role: .cancel) {}
        } message: {
            Text("작성한 검토 메모와 제외 패턴을 .design-env/feedback.json 에 반려 사유로 기록합니다.")
        }
    }
}
