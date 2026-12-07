import SwiftUI

struct InspectorPanelView: View {
    @Bindable var store: StudioAppStore
    @State private var customRejectedPattern: String = ""
    @State private var showApproveConfirm: Bool = false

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
        .confirmationDialog(
            "Approve & Compile Design Tokens?",
            isPresented: $showApproveConfirm,
            titleVisibility: .visible
        ) {
            Button("Approve & Compile") {
                Task { await store.approveAndCompile() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Writes .design-env/decisions.json and compiles target tokens into the project.")
        }
    }

    @ViewBuilder
    private var candidateSummaryCard: some View {
        if let candidate = store.selectedCandidate {
            GroupBox {
                VStack(alignment: .leading, spacing: 6) {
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
                    if let notes = candidate.appleNotes, !notes.isEmpty {
                        Text(notes)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } label: {
                Label("Direction", systemImage: "sparkles")
            }
        }
    }

    private var dialsSection: some View {
        GroupBox {
            VStack(spacing: 12) {
                dialSlider(title: "Density", leftLabel: "Spacious", rightLabel: "Dense", value: $store.dials.density)
                dialSlider(title: "Warmth", leftLabel: "Cool", rightLabel: "Warm", value: $store.dials.warmth)
                dialSlider(title: "Border Clarity", leftLabel: "Soft", rightLabel: "Crisp", value: $store.dials.borderClarity)
                dialSlider(title: "Roundness", leftLabel: "Sharp", rightLabel: "Pill", value: $store.dials.roundness)
                dialSlider(title: "Motion", leftLabel: "Immediate", rightLabel: "Spring", value: $store.dials.motion)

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
                Text("Sample preview mode is local only. Connect a live review URL to submit decisions.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack(spacing: 10) {
                Button {
                    Task { await store.submitRound2Feedback() }
                } label: {
                    Label("Round 2", systemImage: "arrow.triangle.2.circlepath")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(store.isSamplePreview || store.activeTarget == nil || store.isSubmitting)

                Button {
                    showApproveConfirm = true
                } label: {
                    Label("Approve", systemImage: "checkmark.seal.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(store.isSamplePreview || store.activeTarget == nil || store.isSubmitting)
            }
        }
    }

    private func dialSlider(
        title: String,
        leftLabel: String,
        rightLabel: String,
        value: Binding<Double>
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.caption.weight(.medium))
                Spacer()
                Text("\(Int(value.wrappedValue.rounded()))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Slider(value: value, in: 0...100, step: 1)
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
}
