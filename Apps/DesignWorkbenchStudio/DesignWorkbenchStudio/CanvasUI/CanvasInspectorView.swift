#if os(iOS)
import SwiftUI
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

extension CanvasRGBA {
    var swiftUIColor: Color {
        Color(.sRGB, red: r, green: g, blue: b, opacity: a)
    }

    init(swiftUIColor: Color) {
        #if os(macOS)
        let cg: CGColor? = NSColor(swiftUIColor).usingColorSpace(.sRGB)?.cgColor
        #elseif os(iOS)
        let cg: CGColor? = UIColor(swiftUIColor).cgColor
        #endif
        if let cg, let srgb = cg.converted(to: CanvasRGBA.sRGBColorSpace, intent: .defaultIntent, options: nil),
           let comps = srgb.components, comps.count >= 3 {
            self.init(
                r: Double(comps[0]),
                g: Double(comps[1]),
                b: Double(comps[2]),
                a: comps.count >= 4 ? Double(comps[3]) : Double(cg.alpha)
            )
            return
        }
        self = .black
    }
}

struct CanvasInspectorView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case design = "Design"
        case tokens = "Tokens"
        var id: String { rawValue }
    }

    @Bindable var editor: CanvasEditorStore
    var studioStore: StudioAppStore?
    var theme: ResolvedStudioTheme?

    @State private var selectedTab: Tab = .design

    var body: some View {
        VStack(spacing: 0) {
            if studioStore != nil {
                Picker("Inspector Mode", selection: $selectedTab) {
                    ForEach(Tab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 14)
                .padding(.top, 10)
                .padding(.bottom, 6)
                Divider()
            }

            if selectedTab == .tokens, let studioStore {
                InspectorPanelView(store: studioStore)
            } else {
                designInspectorScroll
            }
        }
        .navigationTitle("Inspector")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private var designInspectorScroll: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let node = editor.primarySelectedNode {
                    alignmentSection
                    frameTransformSection(node: node)
                    autoLayoutSection(node: node)
                    constraintsSection(node: node)
                    componentSection(node: node)
                    typographySection(node: node)
                    fillsSection(node: node)
                    strokesSection(node: node)
                    effectsSection(node: node)
                    vectorQuickSection(node: node)
                } else {
                    pagePropertiesSection
                }

                Button {
                    editor.showExportSheet = true
                } label: {
                    Label("내보내기 (SVG · PNG · PDF · SwiftUI · CSS)", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(14)
        }
    }

    // MARK: - Page Properties (No Selection)

    private var pagePropertiesSection: some View {
        GroupBox("Page Canvas") {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("배경색")
                        .font(.caption)
                    Spacer()
                    ColorPicker(
                        "",
                        selection: Binding(
                            get: { editor.activePage.backgroundColor.swiftUIColor },
                            set: { newColor in
                                var page = editor.activePage
                                page.backgroundColor = CanvasRGBA(swiftUIColor: newColor)
                                editor.document.activePage = page
                                editor.document.revision += 1
                            }
                        )
                    )
                    .labelsHidden()
                }
                Toggle("그리드 점 표시", isOn: $editor.showGrid)
                    .font(.caption)
                Toggle("눈금자 표시", isOn: $editor.showRulers)
                    .font(.caption)
                Toggle("스마트 스냅 & 간격 측정", isOn: $editor.snapEnabled)
                    .font(.caption)
            }
        }
    }

    // MARK: - Alignment & Distribution

    private var alignmentSection: some View {
        GroupBox("Align & Distribute") {
            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    alignButton(.left, icon: "align.horizontal.left")
                    alignButton(.centerHorizontal, icon: "align.horizontal.center")
                    alignButton(.right, icon: "align.horizontal.right")
                    Spacer()
                    alignButton(.top, icon: "align.vertical.top")
                    alignButton(.centerVertical, icon: "align.vertical.center")
                    alignButton(.bottom, icon: "align.vertical.bottom")
                }
                if editor.selectedNodeIds.count >= 3 {
                    HStack(spacing: 8) {
                        Button {
                            editor.distributeSelection(.horizontal)
                        } label: {
                            Label("가로 균등", systemImage: "distribute.horizontal.center")
                                .font(.caption2)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)

                        Button {
                            editor.distributeSelection(.vertical)
                        } label: {
                            Label("세로 균등", systemImage: "distribute.vertical.center")
                                .font(.caption2)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }
            }
        }
    }

    private func alignButton(_ alignment: NodeAlignment, icon: String) -> some View {
        Button {
            editor.alignSelection(alignment)
        } label: {
            Image(systemName: icon)
                .font(.caption)
                .frame(width: 24, height: 22)
        }
        .buttonStyle(.bordered)
        .controlSize(.mini)
    }

    // MARK: - Position, Size, Rotation, Opacity & Corner Radius

    private func frameTransformSection(node: CanvasNode) -> some View {
        GroupBox("Layout & Appearance") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    numField("X", value: Binding(
                        get: { node.frame.x },
                        set: { val in editor.updateSelectedNodes("Move X", coalesceKey: "posX") { $0.frame.x = val } }
                    ))
                    numField("Y", value: Binding(
                        get: { node.frame.y },
                        set: { val in editor.updateSelectedNodes("Move Y", coalesceKey: "posY") { $0.frame.y = val } }
                    ))
                }
                HStack(spacing: 8) {
                    numField("W", value: Binding(
                        get: { node.frame.width },
                        set: { val in editor.updateSelectedNodes("Width", coalesceKey: "dimW") { $0.frame.width = max(1, val) } }
                    ))
                    numField("H", value: Binding(
                        get: { node.frame.height },
                        set: { val in editor.updateSelectedNodes("Height", coalesceKey: "dimH") { $0.frame.height = max(1, val) } }
                    ))
                }
                HStack(spacing: 8) {
                    numField("각도", value: Binding(
                        get: { node.rotation },
                        set: { val in editor.updateSelectedNodes("Rotate", coalesceKey: "rot") { $0.rotation = val } }
                    ))
                    numField("모서리", value: Binding(
                        get: { node.cornerRadius.topLeft },
                        set: { val in
                            editor.updateSelectedNodes("Corner Radius", coalesceKey: "radius") {
                                $0.radiusTokenRef = nil
                                $0.cornerRadius = .all(val)
                            }
                        }
                    ))
                }

                HStack {
                    Text("불투명도")
                        .font(.caption)
                    Slider(
                        value: Binding(
                            get: { node.opacity },
                            set: { val in editor.updateSelectedNodes("Opacity", coalesceKey: "opacity") { $0.opacity = val } }
                        ),
                        in: 0...1
                    )
                    Text("\(Int((node.opacity * 100).rounded()))%")
                        .font(.caption2.monospacedDigit())
                        .frame(width: 34, alignment: .trailing)
                }

                HStack {
                    Text("Radius 토큰")
                        .font(.caption)
                    Spacer()
                    Picker(
                        "Radius Token",
                        selection: Binding(
                            get: { node.radiusTokenRef },
                            set: { tok in editor.updateSelectedNodes("Bind Radius Token") { $0.radiusTokenRef = tok } }
                        )
                    ) {
                        Text("직접 입력").tag(Optional<RadiusTokenKey>.none)
                        ForEach(RadiusTokenKey.allCases, id: \.rawValue) { key in
                            Text(key.displayName).tag(Optional(key))
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                }

                if node.kind.isContainer {
                    Toggle(
                        "프레임 영역 자르기 (Clip Content)",
                        isOn: Binding(
                            get: { node.clipsContent },
                            set: { v in editor.updateSelectedNodes("Clip Content") { $0.clipsContent = v } }
                        )
                    )
                    .font(.caption)
                }
            }
        }
    }

    // MARK: - Auto Layout

    @ViewBuilder
    private func autoLayoutSection(node: CanvasNode) -> some View {
        if node.kind.isContainer || node.parentId != nil {
            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    if let al = node.autoLayout {
                        Picker("방향", selection: Binding(
                            get: { al.axis },
                            set: { axis in editor.updateSelectedNodes("Axis") { $0.autoLayout?.axis = axis } }
                        )) {
                            Text("가로 (Row)").tag(AutoLayoutAxis.horizontal)
                            Text("세로 (Col)").tag(AutoLayoutAxis.vertical)
                        }
                        .pickerStyle(.segmented)

                        HStack(spacing: 8) {
                            numField("간격", value: Binding(
                                get: { al.gap },
                                set: { g in
                                    editor.updateSelectedNodes("Gap", coalesceKey: "gap") {
                                        $0.autoLayout?.spacingTokenRef = nil
                                        $0.autoLayout?.gap = max(0, g)
                                    }
                                }
                            ))
                            Picker("간격 토큰", selection: Binding(
                                get: { al.spacingTokenRef },
                                set: { tok in editor.updateSelectedNodes("Spacing Token") { $0.autoLayout?.spacingTokenRef = tok } }
                            )) {
                                Text("고정").tag(Optional<SpacingTokenKey>.none)
                                ForEach(SpacingTokenKey.allCases, id: \.rawValue) { k in
                                    Text(k.rawValue).tag(Optional(k))
                                }
                            }
                            .controlSize(.small)
                        }

                        HStack(spacing: 6) {
                            numField("상", value: Binding(get: { al.padding.top }, set: { v in editor.updateSelectedNodes("Pad") { $0.autoLayout?.padding.top = max(0, v) } }))
                            numField("우", value: Binding(get: { al.padding.right }, set: { v in editor.updateSelectedNodes("Pad") { $0.autoLayout?.padding.right = max(0, v) } }))
                            numField("하", value: Binding(get: { al.padding.bottom }, set: { v in editor.updateSelectedNodes("Pad") { $0.autoLayout?.padding.bottom = max(0, v) } }))
                            numField("좌", value: Binding(get: { al.padding.left }, set: { v in editor.updateSelectedNodes("Pad") { $0.autoLayout?.padding.left = max(0, v) } }))
                        }

                        Toggle("줄바꿈 (Wrap)", isOn: Binding(
                            get: { al.wrap },
                            set: { w in editor.updateSelectedNodes("Wrap") { $0.autoLayout?.wrap = w } }
                        ))
                        .font(.caption)

                        HStack {
                            Picker("주축", selection: Binding(
                                get: { al.primaryAlign },
                                set: { v in editor.updateSelectedNodes("Primary Align") { $0.autoLayout?.primaryAlign = v } }
                            )) {
                                Text("Start").tag(PrimaryAxisAlignment.start)
                                Text("Center").tag(PrimaryAxisAlignment.center)
                                Text("End").tag(PrimaryAxisAlignment.end)
                                Text("Space").tag(PrimaryAxisAlignment.spaceBetween)
                            }
                            .controlSize(.small)

                            Picker("교차축", selection: Binding(
                                get: { al.crossAlign },
                                set: { v in editor.updateSelectedNodes("Cross Align") { $0.autoLayout?.crossAlign = v } }
                            )) {
                                Text("Start").tag(CrossAxisAlignment.start)
                                Text("Center").tag(CrossAxisAlignment.center)
                                Text("End").tag(CrossAxisAlignment.end)
                                Text("Stretch").tag(CrossAxisAlignment.stretch)
                            }
                            .controlSize(.small)
                        }
                    }

                    // Child Sizing inside parent Auto Layout (or self Hug)
                    HStack(spacing: 8) {
                        Picker("가로 크기", selection: Binding(
                            get: { node.layoutSizing.horizontal },
                            set: { v in editor.updateSelectedNodes("H Sizing") { $0.layoutSizing.horizontal = v } }
                        )) {
                            Text("Fixed").tag(AxisSizingMode.fixed)
                            Text("Hug").tag(AxisSizingMode.hug)
                            Text("Fill").tag(AxisSizingMode.fill)
                        }
                        .controlSize(.small)

                        Picker("세로 크기", selection: Binding(
                            get: { node.layoutSizing.vertical },
                            set: { v in editor.updateSelectedNodes("V Sizing") { $0.layoutSizing.vertical = v } }
                        )) {
                            Text("Fixed").tag(AxisSizingMode.fixed)
                            Text("Hug").tag(AxisSizingMode.hug)
                            Text("Fill").tag(AxisSizingMode.fill)
                        }
                        .controlSize(.small)
                    }
                }
            } label: {
                HStack {
                    Text("Auto Layout")
                    Spacer()
                    if node.kind.isContainer {
                        Button(node.autoLayout == nil ? "+" : "-") {
                            editor.updateSelectedNodes("Toggle Auto Layout") { n in
                                n.autoLayout = n.autoLayout == nil ? AutoLayoutConfig() : nil
                            }
                        }
                        .buttonStyle(.plain)
                        .font(.subheadline.weight(.bold))
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func constraintsSection(node: CanvasNode) -> some View {
        if let pid = node.parentId, editor.activePage.nodes[pid]?.autoLayout == nil {
            GroupBox("Constraints") {
                HStack(spacing: 8) {
                    Picker("가로", selection: Binding(
                        get: { node.constraints.horizontal },
                        set: { v in editor.updateSelectedNodes("H Constraint") { $0.constraints.horizontal = v } }
                    )) {
                        ForEach(HorizontalConstraint.allCases, id: \.rawValue) { c in
                            Text(c.rawValue).tag(c)
                        }
                    }
                    .controlSize(.small)

                    Picker("세로", selection: Binding(
                        get: { node.constraints.vertical },
                        set: { v in editor.updateSelectedNodes("V Constraint") { $0.constraints.vertical = v } }
                    )) {
                        ForEach(VerticalConstraint.allCases, id: \.rawValue) { c in
                            Text(c.rawValue).tag(c)
                        }
                    }
                    .controlSize(.small)
                }
            }
        }
    }

    // MARK: - Component Controls

    @ViewBuilder
    private func componentSection(node: CanvasNode) -> some View {
        switch node.kind {
        case .componentMaster:
            GroupBox("Component Master") {
                Button("새 인스턴스 생성") {
                    editor.instantiateComponent(node.id)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        case let .componentInstance(data):
            GroupBox("Component Instance") {
                VStack(alignment: .leading, spacing: 8) {
                    if let master = editor.activePage.nodes[data.masterId] {
                        ForEach(master.childIds, id: \.self) { cid in
                            if let child = editor.activePage.nodes[cid], case let .text(origText) = child.kind {
                                let currentText = data.overrides[cid]?.textContent ?? origText.content
                                TextField(
                                    child.name,
                                    text: Binding(
                                        get: { currentText },
                                        set: { val in
                                            editor.updateSelectedNodes("Override Text", coalesceKey: "ov-\(cid)") { n in
                                                if case var .componentInstance(inst) = n.kind {
                                                    var ov = inst.overrides[cid] ?? NodeOverride()
                                                    ov.textContent = val
                                                    inst.overrides[cid] = ov
                                                    n.kind = .componentInstance(inst)
                                                }
                                            }
                                        }
                                    )
                                )
                                .textFieldStyle(.roundedBorder)
                                .font(.caption)
                            }
                        }
                    }

                    HStack {
                        Button("인스턴스 분리") { editor.detachSelectedInstance() }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        Button("오버라이드 초기화") { editor.resetSelectedInstanceOverrides() }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                }
            }
        default:
            EmptyView()
        }
    }

    // MARK: - Typography

    @ViewBuilder
    private func typographySection(node: CanvasNode) -> some View {
        if case let .text(tData) = node.kind {
            GroupBox("Typography") {
                VStack(alignment: .leading, spacing: 8) {
                    TextField("내용", text: Binding(
                        get: { tData.content },
                        set: { val in editor.updateSelectedNodes("Edit Copy", coalesceKey: "txt") { n in
                            if case var .text(t) = n.kind { t.content = val; n.kind = .text(t) }
                        }}
                    ), axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .font(.caption)

                    HStack {
                        Picker("스타일 토큰", selection: Binding(
                            get: { tData.textStyleTokenRef },
                            set: { tok in editor.updateSelectedNodes("Text Token") { n in
                                if case var .text(t) = n.kind { t.textStyleTokenRef = tok; n.kind = .text(t) }
                            }}
                        )) {
                            Text("직접 지정").tag(Optional<TypographyTokenKey>.none)
                            ForEach(TypographyTokenKey.allCases, id: \.rawValue) { k in
                                Text(k.displayName).tag(Optional(k))
                            }
                        }
                        .controlSize(.small)

                        numField("pt", value: Binding(
                            get: { tData.fontSize },
                            set: { sz in editor.updateSelectedNodes("Font Size", coalesceKey: "fsize") { n in
                                if case var .text(t) = n.kind { t.textStyleTokenRef = nil; t.fontSize = max(6, sz); n.kind = .text(t) }
                            }}
                        ))
                        .frame(width: 72)
                    }

                    HStack {
                        Picker("Weight", selection: Binding(
                            get: { tData.fontWeight },
                            set: { w in editor.updateSelectedNodes("Weight") { n in
                                if case var .text(t) = n.kind { t.fontWeight = w; n.kind = .text(t) }
                            }}
                        )) {
                            ForEach(TextFontWeight.allCases, id: \.rawValue) { w in
                                Text(w.rawValue.capitalized).tag(w)
                            }
                        }
                        .controlSize(.small)

                        Picker("Align", selection: Binding(
                            get: { tData.horizontalAlign },
                            set: { a in editor.updateSelectedNodes("Text Align") { n in
                                if case var .text(t) = n.kind { t.horizontalAlign = a; n.kind = .text(t) }
                            }}
                        )) {
                            Image(systemName: "text.alignleft").tag(TextHorizontalAlign.leading)
                            Image(systemName: "text.aligncenter").tag(TextHorizontalAlign.center)
                            Image(systemName: "text.alignright").tag(TextHorizontalAlign.trailing)
                        }
                        .pickerStyle(.segmented)
                    }
                }
            }
        }
    }

    // MARK: - Fills, Strokes & Effects

    private func fillsSection(node: CanvasNode) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(node.fills.enumerated()), id: \.element.id) { idx, fill in
                    HStack(spacing: 6) {
                        Button {
                            editor.updateSelectedNodes("Toggle Fill") { n in
                                if idx < n.fills.count { n.fills[idx].enabled.toggle() }
                            }
                        } label: {
                            Image(systemName: fill.enabled ? "checkmark.square.fill" : "square")
                                .font(.caption)
                                .foregroundStyle(fill.enabled ? Color.accentColor : .secondary)
                        }
                        .buttonStyle(.plain)

                        ColorPicker("", selection: Binding(
                            get: { CanvasRenderer.firstColor(of: CanvasTokenBinding.resolvePaint(fill, theme: theme)).swiftUIColor },
                            set: { newC in
                                let rgba = CanvasRGBA(swiftUIColor: newC)
                                editor.updateSelectedNodes("Fill Color", coalesceKey: "fill-\(idx)") { n in
                                    if idx < n.fills.count {
                                        n.fills[idx].tokenRef = nil
                                        n.fills[idx].kind = .solid(rgba)
                                    }
                                }
                            }
                        ))
                        .labelsHidden()

                        Picker("Token", selection: Binding(
                            get: { fill.tokenRef },
                            set: { tok in editor.updateSelectedNodes("Bind Fill Token") { n in
                                if idx < n.fills.count { n.fills[idx].tokenRef = tok }
                            }}
                        )) {
                            Text("리터럴 색상").tag(Optional<SemanticColorTokenKey>.none)
                            ForEach(SemanticColorTokenKey.allCases, id: \.rawValue) { k in
                                Text("$\(k.rawValue)").tag(Optional(k))
                            }
                        }
                        .controlSize(.small)

                        Button {
                            editor.updateSelectedNodes("Remove Fill") { n in
                                if idx < n.fills.count { n.fills.remove(at: idx) }
                            }
                        } label: {
                            Image(systemName: "trash").font(.caption2).foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                if node.fills.isEmpty {
                    Text("채우기 없음").font(.caption2).foregroundStyle(.secondary)
                }
            }
        } label: {
            HStack {
                Text("Fill")
                Spacer()
                Button("+") {
                    editor.updateSelectedNodes("Add Fill") { n in
                        n.fills.append(.solid(CanvasRGBA(hex: "#2457D6")!, token: .accent))
                    }
                }
                .buttonStyle(.plain)
                .font(.subheadline.weight(.bold))
            }
        }
    }

    private func strokesSection(node: CanvasNode) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(node.strokes.enumerated()), id: \.element.id) { idx, stroke in
                    VStack(spacing: 4) {
                        HStack(spacing: 6) {
                            Toggle("", isOn: Binding(
                                get: { stroke.enabled },
                                set: { en in editor.updateSelectedNodes("Toggle Stroke") { n in
                                    if idx < n.strokes.count { n.strokes[idx].enabled = en }
                                }}
                            ))
                            .labelsHidden()

                            ColorPicker("", selection: Binding(
                                get: { CanvasRenderer.firstColor(of: CanvasTokenBinding.resolvePaint(stroke.paint, theme: theme)).swiftUIColor },
                                set: { newC in
                                    let rgba = CanvasRGBA(swiftUIColor: newC)
                                    editor.updateSelectedNodes("Stroke Color", coalesceKey: "strokeC-\(idx)") { n in
                                        if idx < n.strokes.count {
                                            n.strokes[idx].paint.tokenRef = nil
                                            n.strokes[idx].paint.kind = .solid(rgba)
                                        }
                                    }
                                }
                            ))
                            .labelsHidden()

                            numField("두께", value: Binding(
                                get: { stroke.width },
                                set: { w in editor.updateSelectedNodes("Stroke Width", coalesceKey: "strokeW-\(idx)") { n in
                                    if idx < n.strokes.count { n.strokes[idx].width = max(0, w) }
                                }}
                            ))

                            Picker("정렬", selection: Binding(
                                get: { stroke.align },
                                set: { a in editor.updateSelectedNodes("Stroke Align") { n in
                                    if idx < n.strokes.count { n.strokes[idx].align = a }
                                }}
                            )) {
                                Text("Inside").tag(StrokeAlign.inside)
                                Text("Center").tag(StrokeAlign.center)
                                Text("Outside").tag(StrokeAlign.outside)
                            }
                            .controlSize(.mini)

                            Button {
                                editor.updateSelectedNodes("Remove Stroke") { n in
                                    if idx < n.strokes.count { n.strokes.remove(at: idx) }
                                }
                            } label: {
                                Image(systemName: "trash").font(.caption2).foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                if node.strokes.isEmpty {
                    Text("테두리 없음").font(.caption2).foregroundStyle(.secondary)
                }
            }
        } label: {
            HStack {
                Text("Stroke")
                Spacer()
                Button("+") {
                    editor.updateSelectedNodes("Add Stroke") { n in
                        n.strokes.append(StrokeLayer(paint: .solid(CanvasRGBA(hex: "#B5BAC6")!, token: .borderStrong), width: 1.5))
                    }
                }
                .buttonStyle(.plain)
                .font(.subheadline.weight(.bold))
            }
        }
    }

    private func effectsSection(node: CanvasNode) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(node.effects.enumerated()), id: \.element.id) { idx, eff in
                    HStack(spacing: 6) {
                        Toggle("", isOn: Binding(
                            get: { eff.enabled },
                            set: { en in editor.updateSelectedNodes("Toggle Effect") { n in
                                if idx < n.effects.count { n.effects[idx].enabled = en }
                            }}
                        ))
                        .labelsHidden()

                        switch eff.kind {
                        case let .dropShadow(s):
                            Text("Drop Shadow").font(.caption2)
                            numField("Y", value: Binding(
                                get: { s.offsetY },
                                set: { v in editor.updateSelectedNodes("Shadow Y", coalesceKey: "shY-\(idx)") { n in
                                    if idx < n.effects.count, case var .dropShadow(sp) = n.effects[idx].kind {
                                        sp.offsetY = v
                                        n.effects[idx].kind = .dropShadow(sp)
                                    }
                                }}
                            ))
                            numField("Blur", value: Binding(
                                get: { s.blur },
                                set: { v in editor.updateSelectedNodes("Shadow Blur", coalesceKey: "shB-\(idx)") { n in
                                    if idx < n.effects.count, case var .dropShadow(sp) = n.effects[idx].kind {
                                        sp.blur = max(0, v)
                                        n.effects[idx].kind = .dropShadow(sp)
                                    }
                                }}
                            ))
                        case let .innerShadow(s):
                            Text("Inner Shadow (\(Int(s.blur))px)").font(.caption2)
                        case let .layerBlur(r):
                            Text("Layer Blur (\(Int(r))px)").font(.caption2)
                        case let .backgroundBlur(r):
                            Text("BG Blur (\(Int(r))px)").font(.caption2)
                        }

                        Spacer()
                        Button {
                            editor.updateSelectedNodes("Remove Effect") { n in
                                if idx < n.effects.count { n.effects.remove(at: idx) }
                            }
                        } label: {
                            Image(systemName: "trash").font(.caption2).foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                if node.effects.isEmpty {
                    Text("효과 없음").font(.caption2).foregroundStyle(.secondary)
                }
            }
        } label: {
            HStack {
                Text("Effects")
                Spacer()
                Button("+") {
                    editor.updateSelectedNodes("Add Drop Shadow") { n in
                        n.effects.append(EffectLayer(kind: .dropShadow(ShadowSpec(
                            offsetX: 0, offsetY: 8, blur: 20, spread: 0,
                            color: CanvasRGBA(r: 0, g: 0, b: 0, a: 0.14), tokenRef: nil
                        ))))
                    }
                }
                .buttonStyle(.plain)
                .font(.subheadline.weight(.bold))
            }
        }
    }

    @ViewBuilder
    private func vectorQuickSection(node: CanvasNode) -> some View {
        if case .vector = node.kind {
            GroupBox("Vector Path") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Button(editor.editingVectorNodeId == node.id ? "편집 종료" : "노드 점 편집") {
                            if editor.editingVectorNodeId == node.id {
                                editor.exitVectorEditMode()
                            } else {
                                editor.enterVectorEditMode(node.id)
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button("패스 닫기 전환") {
                            editor.toggleActiveVectorClosed()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    if editor.editingVectorNodeId == node.id && editor.selectedVectorPointId != nil {
                        HStack(spacing: 4) {
                            ForEach(HandleMode.allCases, id: \.rawValue) { mode in
                                Button(mode.rawValue) {
                                    editor.setSelectedVectorHandleMode(mode)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }
                        }
                    }
                }
            }
        }
    }

    private func numField(_ label: String, value: Binding<Double>) -> some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(minWidth: 16, alignment: .leading)
            TextField(label, value: value, format: .number.precision(.fractionLength(0...1)))
                .textFieldStyle(.roundedBorder)
                .font(.caption.monospacedDigit())
        }
    }
}
#endif
