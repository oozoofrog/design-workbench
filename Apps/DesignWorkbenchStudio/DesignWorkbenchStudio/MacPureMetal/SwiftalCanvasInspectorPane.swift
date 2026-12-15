#if os(macOS)
import AppKit
import Foundation
import Observation
import Swiftal

// Pure-Metal Canvas Inspector (Swiftal v0.7.0). Replaces `CanvasInspectorView` on macOS:
// `Design | Tokens` segmented header (Tokens only with a project session), a Swiftal `Design` pane inside
// `ScrollView(id: "canvasInspector.scroll")`, and a `Tokens` slot filled by an injected view controller.

// MARK: - Model

struct CanvasInspectorModel: Sendable, Equatable {
    struct PaintRow: Sendable, Equatable, Identifiable {
        var index: Int
        var enabled: Bool
        var hex: String
        var color: ColorRGBA
        var tokenLabel: String?
        var id: Int { index }
    }

    struct StrokeRow: Sendable, Equatable, Identifiable {
        var index: Int
        var enabled: Bool
        var hex: String
        var color: ColorRGBA
        var width: Double
        var id: Int { index }
    }

    struct NodeDetail: Sendable, Equatable {
        var id: UUID
        var name: String
        var systemImage: String
        var frame: CanvasRect
        var rotation: Double
        var opacity: Double
        var cornerRadius: Double
        var maxCornerRadius: Double
        var visible: Bool
        var locked: Bool
        var clipsContent: Bool
        var fills: [PaintRow]
        var strokes: [StrokeRow]
        var autoLayout: AutoLayoutConfig?
        var selectionCount: Int
    }

    var pageName: String
    var pageBackground: ColorRGBA
    var pageBackgroundHex: String
    var showGrid: Bool
    var showRulers: Bool
    var snapEnabled: Bool
    var node: NodeDetail?

    static let empty = CanvasInspectorModel(
        pageName: "", pageBackground: .white, pageBackgroundHex: "#FFFFFF", showGrid: true, showRulers: true,
        snapEnabled: true, node: nil
    )

    @MainActor
    static func make(editor: CanvasEditorStore, theme: ResolvedStudioTheme?) -> CanvasInspectorModel {
        let page = editor.activePage
        var detail: NodeDetail?
        if let node = editor.primarySelectedNode {
            let fills = node.fills.enumerated().map { index, fill in
                let color = CanvasRenderer.firstColor(of: CanvasTokenBinding.resolvePaint(fill, theme: theme))
                return PaintRow(index: index, enabled: fill.enabled, hex: color.hexString, color: color.swiftalColor,
                                tokenLabel: fill.tokenRef.map { "$\($0.rawValue)" })
            }
            let strokes = node.strokes.enumerated().map { index, stroke in
                let color = CanvasRenderer.firstColor(of: CanvasTokenBinding.resolvePaint(stroke.paint, theme: theme))
                return StrokeRow(index: index, enabled: stroke.enabled, hex: color.hexString, color: color.swiftalColor,
                                 width: stroke.width)
            }
            detail = NodeDetail(
                id: node.id,
                name: node.name,
                systemImage: node.kind.systemImage,
                frame: node.frame,
                rotation: node.rotation,
                opacity: node.opacity,
                cornerRadius: node.cornerRadius.topLeft,
                maxCornerRadius: max(1, min(node.frame.width, node.frame.height) / 2),
                visible: node.visible,
                locked: node.locked,
                clipsContent: node.clipsContent,
                fills: fills,
                strokes: strokes,
                autoLayout: node.autoLayout,
                selectionCount: editor.selectedNodeIds.count
            )
        }
        return CanvasInspectorModel(
            pageName: page.name,
            pageBackground: page.backgroundColor.swiftalColor,
            pageBackgroundHex: page.backgroundColor.hexString,
            showGrid: editor.showGrid,
            showRulers: editor.showRulers,
            snapEnabled: editor.snapEnabled,
            node: detail
        )
    }
}

enum CanvasInspectorAction: Sendable {
    case fieldChanged(String, String)
    case fieldCommitted(String, String)
    case setShowGrid(Bool)
    case setShowRulers(Bool)
    case setSnap(Bool)
    case setOpacity(Double)
    case setCornerRadius(Double)
    case setVisible(Bool)
    case setLocked(Bool)
    case setClipsContent(Bool)
    case toggleFill(Int)
    case addFill
    case removeFill(Int)
    case toggleStroke(Int)
    case addStroke
    case removeStroke(Int)
    case addAutoLayout
    case wrapInAutoLayout
    case removeAutoLayout
    case setAutoLayoutAxis(AutoLayoutAxis)
    case setAutoLayoutWrap(Bool)
    case setAutoLayoutGap(Double)
    case export
}

/// Text field identifiers of the Design pane (commit-on-Return / end-of-editing).
enum CanvasInspectorField {
    static let pageBackground = "inspector.page.background"
    static let name = "inspector.name"
    static let x = "inspector.x"
    static let y = "inspector.y"
    static let width = "inspector.w"
    static let height = "inspector.h"
    static let rotation = "inspector.rotation"
    static let fillPrefix = "inspector.fill."
    static let strokePrefix = "inspector.stroke."
    static let strokeWidthPrefix = "inspector.strokeWidth."
    static let gap = "inspector.al.gap"
    static let paddingPrefix = "inspector.al.pad."
}

// MARK: - Design view

/// Every row / section is boxed in `AnySwiftalView`: deeply nested generic view values otherwise overflow the
/// layout queue's worker-thread stack in debug builds.
struct SwiftalCanvasInspectorDesignView: SwiftalView {
    static let scrollID = "canvasInspector.scroll"
    static let exportTitle = "내보내기 (SVG · PNG · PDF · SwiftUI · CSS)"

    typealias Send = @Sendable (CanvasInspectorAction) -> Void

    let model: CanvasInspectorModel
    let send: Send

    var body: some SwiftalView {
        let content: [AnySwiftalView] = (model.node.map { Self.nodeSections($0, send: send) }
            ?? [Self.pageSection(model, send: send)]) + [Self.exportButton(send: send)]
        return ScrollView(.vertical, id: Self.scrollID) {
            VStack(alignment: .leading, spacing: 12) {
                content
            }
            .padding(14)
        }
    }

    // MARK: Building blocks

    static func section(_ title: String, _ rows: [AnySwiftalView]) -> AnySwiftalView {
        let header = AnySwiftalView(
            Text(title)
                .font(FontSpec(size: 11, weight: .semibold))
                .foregroundColor(SwiftalStudioPalette.secondaryText)
        )
        return AnySwiftalView(
            VStack(alignment: .leading, spacing: 8) {
                [header] + rows
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(SwiftalStudioPalette.surface, cornerRadius: 8)
            .border(SwiftalStudioPalette.border, width: 1, cornerRadius: 8)
        )
    }

    static func row(spacing: Float = 8, _ items: [AnySwiftalView]) -> AnySwiftalView {
        AnySwiftalView(HStack(spacing: spacing) { items })
    }

    static func label(_ text: String, width: Float = 64) -> AnySwiftalView {
        AnySwiftalView(
            Text(text, lineLimit: 1)
                .font(FontSpec(size: 11))
                .foregroundColor(SwiftalStudioPalette.secondaryText)
                .frame(width: width, alignment: .leading)
        )
    }

    static func caption(_ text: String) -> AnySwiftalView {
        AnySwiftalView(
            Text(text, lineLimit: 1)
                .font(FontSpec(size: 11))
                .foregroundColor(SwiftalStudioPalette.secondaryText)
        )
    }

    static func field(_ id: String, _ text: String, placeholder: String = "", width: Float? = nil,
                      send: @escaping Send) -> AnySwiftalView {
        let input = TextField(
            id: id, text: text, placeholder: placeholder, font: FontSpec(size: 12, monospacedDigits: true),
            textColor: SwiftalStudioPalette.text, placeholderColor: SwiftalStudioPalette.secondaryText,
            backgroundColor: SwiftalStudioPalette.panel, borderColor: SwiftalStudioPalette.border, cornerRadius: 5,
            onChange: { send(.fieldChanged(id, $0)) },
            onCommit: { send(.fieldCommitted(id, $0)) }
        )
        if let width { return AnySwiftalView(input.frame(width: width)) }
        return AnySwiftalView(input)
    }

    static func labeledField(_ title: String, _ id: String, _ text: String, send: @escaping Send) -> AnySwiftalView {
        row(spacing: 6, [
            AnySwiftalView(
                Text(title, lineLimit: 1)
                    .font(FontSpec(size: 10, weight: .semibold))
                    .foregroundColor(SwiftalStudioPalette.secondaryText)
                    .frame(width: 14, alignment: .leading)
            ),
            field(id, text, send: send),
        ])
    }

    static func toggle(_ title: String, isOn: Bool, onChange: @escaping @Sendable (Bool) -> Void) -> AnySwiftalView {
        AnySwiftalView(
            Toggle(isOn: isOn, label: title, style: .switch, accentColor: SwiftalStudioPalette.accent, onChange: onChange)
                .font(FontSpec(size: 12))
                .foregroundColor(SwiftalStudioPalette.text)
        )
    }

    static func checkbox(isOn: Bool, onChange: @escaping @Sendable (Bool) -> Void) -> AnySwiftalView {
        AnySwiftalView(Toggle(isOn: isOn, label: "", style: .checkbox, accentColor: SwiftalStudioPalette.accent,
                              onChange: onChange))
    }

    static func swatch(_ color: ColorRGBA) -> AnySwiftalView {
        AnySwiftalView(
            RoundedRect(cornerRadius: 4, fill: color)
                .frame(width: 22, height: 22)
                .border(SwiftalStudioPalette.border, width: 1, cornerRadius: 4)
        )
    }

    static func slider(_ value: Double, in range: ClosedRange<Double>, step: Double, label: String,
                       onChange: @escaping @Sendable (Double) -> Void) -> AnySwiftalView {
        AnySwiftalView(Slider(value: min(range.upperBound, max(range.lowerBound, value)), in: range, step: step,
                              fillColor: SwiftalStudioPalette.accent, label: label, onChange: onChange))
    }

    static func readout(_ text: String) -> AnySwiftalView {
        AnySwiftalView(
            Text(text)
                .font(FontSpec(size: 11, monospacedDigits: true))
                .foregroundColor(SwiftalStudioPalette.text)
                .frame(width: 38, alignment: .trailing)
        )
    }

    static func smallButton(_ title: String, label: String? = nil, tint: ColorRGBA = SwiftalStudioPalette.text,
                            action: @escaping @Sendable () -> Void) -> AnySwiftalView {
        AnySwiftalView(
            Text(title)
                .font(FontSpec(size: 12, weight: .semibold))
                .foregroundColor(tint)
                .padding(horizontal: 8, vertical: 3)
                .background(SwiftalStudioPalette.surfaceRaised, cornerRadius: 5)
                .onTap(action)
                .accessibility(label: label ?? title, pressAction: action)
        )
    }

    static func spacer() -> AnySwiftalView { AnySwiftalView(Spacer()) }

    static func exportButton(send: @escaping Send) -> AnySwiftalView {
        AnySwiftalView(
            HStack(spacing: 6) {
                Spacer()
                ImageView(textureKey: SwiftalSymbolTextures.key("square.and.arrow.up"), contentMode: .fit, tint: .white)
                    .frame(width: 13, height: 13)
                Text(exportTitle)
                    .font(FontSpec(size: 12, weight: .semibold))
                    .foregroundColor(.white)
                Spacer()
            }
            .padding(horizontal: 10, vertical: 8)
            .frame(maxWidth: .infinity)
            .background(SwiftalStudioPalette.selection, cornerRadius: 7)
            .onTap { send(.export) }
            .accessibility(identifier: "inspector.export", label: exportTitle, pressAction: { send(.export) })
        )
    }

    // MARK: Sections

    static func pageSection(_ model: CanvasInspectorModel, send: @escaping Send) -> AnySwiftalView {
        section("Page Canvas", [
            row([
                label("배경색"),
                swatch(model.pageBackground),
                field(CanvasInspectorField.pageBackground, model.pageBackgroundHex, placeholder: "#RRGGBB", send: send),
            ]),
            toggle("그리드 점 표시", isOn: model.showGrid) { send(.setShowGrid($0)) },
            toggle("눈금자 표시", isOn: model.showRulers) { send(.setShowRulers($0)) },
            toggle("스마트 스냅 & 간격 측정", isOn: model.snapEnabled) { send(.setSnap($0)) },
        ])
    }

    static func nodeSections(_ node: CanvasInspectorModel.NodeDetail, send: @escaping Send) -> [AnySwiftalView] {
        [
            section(node.selectionCount > 1 ? "Selection (\(node.selectionCount))" : "Layer", [
                row([
                    AnySwiftalView(
                        ImageView(textureKey: SwiftalSymbolTextures.key(node.systemImage), contentMode: .fit,
                                  tint: SwiftalStudioPalette.secondaryText)
                            .frame(width: 14, height: 14)
                    ),
                    field(CanvasInspectorField.name, node.name, placeholder: "Layer name", send: send),
                ]),
            ]),
            geometrySection(node, send: send),
            appearanceSection(node, send: send),
            fillSection(node, send: send),
            strokeSection(node, send: send),
            autoLayoutSection(node, send: send),
        ]
    }

    static func geometrySection(_ node: CanvasInspectorModel.NodeDetail, send: @escaping Send) -> AnySwiftalView {
        section("Frame", [
            row([
                labeledField("X", CanvasInspectorField.x, swiftalFormatNumber(node.frame.x), send: send),
                labeledField("Y", CanvasInspectorField.y, swiftalFormatNumber(node.frame.y), send: send),
            ]),
            row([
                labeledField("W", CanvasInspectorField.width, swiftalFormatNumber(node.frame.width), send: send),
                labeledField("H", CanvasInspectorField.height, swiftalFormatNumber(node.frame.height), send: send),
            ]),
            row([
                labeledField("°", CanvasInspectorField.rotation, swiftalFormatNumber(node.rotation), send: send),
                spacer(),
            ]),
        ])
    }

    static func appearanceSection(_ node: CanvasInspectorModel.NodeDetail, send: @escaping Send) -> AnySwiftalView {
        section("Appearance", [
            row([
                label("Opacity"),
                slider(node.opacity, in: 0...1, step: 0.01, label: "Opacity") { send(.setOpacity($0)) },
                readout("\(Int((node.opacity * 100).rounded()))%"),
            ]),
            row([
                label("Radius"),
                slider(node.cornerRadius, in: 0...node.maxCornerRadius, step: 1, label: "Corner Radius") {
                    send(.setCornerRadius($0))
                },
                readout(swiftalFormatNumber(node.cornerRadius)),
            ]),
            toggle("Visible", isOn: node.visible) { send(.setVisible($0)) },
            toggle("Locked", isOn: node.locked) { send(.setLocked($0)) },
            toggle("Clips Content", isOn: node.clipsContent) { send(.setClipsContent($0)) },
        ])
    }

    static func fillSection(_ node: CanvasInspectorModel.NodeDetail, send: @escaping Send) -> AnySwiftalView {
        var rows: [AnySwiftalView] = node.fills.map { fill in
            let index = fill.index
            var items: [AnySwiftalView] = [
                checkbox(isOn: fill.enabled) { _ in send(.toggleFill(index)) },
                swatch(fill.color),
                field(CanvasInspectorField.fillPrefix + String(index), fill.hex, placeholder: "#RRGGBB", send: send),
            ]
            if let token = fill.tokenLabel {
                items.append(AnySwiftalView(
                    Text(token, lineLimit: 1)
                        .font(FontSpec(size: 10, monospaced: true))
                        .foregroundColor(SwiftalStudioPalette.secondaryText)
                ))
            }
            items.append(smallButton("−", label: "Remove Fill", tint: SwiftalStudioPalette.secondaryText) {
                send(.removeFill(index))
            })
            return row(spacing: 6, items)
        }
        if node.fills.isEmpty { rows.append(caption("채우기 없음")) }
        rows.append(smallButton("+ Fill", label: "Add Fill") { send(.addFill) })
        return section("Fill", rows)
    }

    static func strokeSection(_ node: CanvasInspectorModel.NodeDetail, send: @escaping Send) -> AnySwiftalView {
        var rows: [AnySwiftalView] = node.strokes.map { stroke in
            let index = stroke.index
            return row(spacing: 6, [
                checkbox(isOn: stroke.enabled) { _ in send(.toggleStroke(index)) },
                swatch(stroke.color),
                field(CanvasInspectorField.strokePrefix + String(index), stroke.hex, placeholder: "#RRGGBB", send: send),
                field(CanvasInspectorField.strokeWidthPrefix + String(index), swiftalFormatNumber(stroke.width),
                      placeholder: "1", width: 44, send: send),
                smallButton("−", label: "Remove Stroke", tint: SwiftalStudioPalette.secondaryText) {
                    send(.removeStroke(index))
                },
            ])
        }
        if node.strokes.isEmpty { rows.append(caption("선 없음")) }
        rows.append(smallButton("+ Stroke", label: "Add Stroke") { send(.addStroke) })
        return section("Stroke", rows)
    }

    static func autoLayoutSection(_ node: CanvasInspectorModel.NodeDetail, send: @escaping Send) -> AnySwiftalView {
        guard let layout = node.autoLayout else {
            return section("Auto Layout", [
                row(spacing: 6, [
                    smallButton("+ Auto Layout", label: "Add Auto Layout") { send(.addAutoLayout) },
                    smallButton("Wrap Selection (⇧A)", label: "Wrap Selection in Auto Layout") { send(.wrapInAutoLayout) },
                ]),
            ])
        }
        let pad = CanvasInspectorField.paddingPrefix
        return section("Auto Layout", [
            AnySwiftalView(
                SegmentedControl(
                    options: ["Vertical", "Horizontal"],
                    selectedIndex: layout.axis == .vertical ? 0 : 1,
                    accentColor: SwiftalStudioPalette.accent,
                    surfaceColor: SwiftalStudioPalette.panel,
                    textColor: SwiftalStudioPalette.text
                ) { index in
                    send(.setAutoLayoutAxis(index == 0 ? .vertical : .horizontal))
                }
            ),
            toggle("Wrap", isOn: layout.wrap) { send(.setAutoLayoutWrap($0)) },
            row([
                label("Spacing"),
                slider(layout.gap, in: 0...96, step: 1, label: "Spacing") { send(.setAutoLayoutGap($0)) },
                field(CanvasInspectorField.gap, swiftalFormatNumber(layout.gap), width: 44, send: send),
            ]),
            caption("Padding"),
            row(spacing: 6, [
                labeledField("T", pad + "top", swiftalFormatNumber(layout.padding.top), send: send),
                labeledField("R", pad + "right", swiftalFormatNumber(layout.padding.right), send: send),
            ]),
            row(spacing: 6, [
                labeledField("B", pad + "bottom", swiftalFormatNumber(layout.padding.bottom), send: send),
                labeledField("L", pad + "left", swiftalFormatNumber(layout.padding.left), send: send),
            ]),
            smallButton("Remove Auto Layout", tint: SwiftalStudioPalette.danger) { send(.removeAutoLayout) },
        ])
    }
}

/// `Design | Tokens` header.
struct SwiftalCanvasInspectorHeaderView: SwiftalView {
    static let tabs = ["Design", "Tokens"]

    let selectedIndex: Int
    let onSelect: @Sendable (Int) -> Void

    var body: some SwiftalView {
        HStack(spacing: 0) {
            SegmentedControl(
                options: Self.tabs,
                selectedIndex: selectedIndex,
                accentColor: SwiftalStudioPalette.accent,
                surfaceColor: SwiftalStudioPalette.surface,
                textColor: SwiftalStudioPalette.text,
                onSelect: onSelect
            )
            Spacer()
        }
        .padding(horizontal: 12, vertical: 7)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

// MARK: - View controller

/// Pure AppKit / Swiftal Canvas Inspector. `Tokens` mode embeds the controller returned by `tokensContentProvider`.
@MainActor
final class SwiftalCanvasInspectorViewController: NSViewController {
    enum Mode: Int {
        case design = 0
        case tokens = 1
    }

    static let headerHeight: CGFloat = 40

    let store: StudioAppStore
    let bridge: StudioViewStateBridge
    let tokensContentProvider: (@MainActor () -> NSViewController)?

    var editor: CanvasEditorStore { bridge.canvasEditor }

    private(set) var mode: Mode = .design
    private(set) var model: CanvasInspectorModel = .empty
    private(set) var designHostView: SwiftalHostView?
    private(set) var headerHostView: SwiftalHostView?
    private(set) var tokensController: NSViewController?
    private(set) var lastChrome: CanvasChromeSnapshot?

    private let modelSignal = Signal(CanvasInspectorModel.empty)
    private let headerSignal = Signal(0)
    private var designContainer: NSView = NSView()
    private let contentContainer = NSView()
    private var headerContainer = NSView()
    private var headerHeightConstraint: NSLayoutConstraint?
    private var observationGeneration = 0
    private var showsTabs = false
    /// Latest uncommitted text per field id (applied on Return or when editing ends).
    private var fieldDrafts: [String: String] = [:]

    init(
        store: StudioAppStore,
        bridge: StudioViewStateBridge,
        tokensContentProvider: (@MainActor () -> NSViewController)? = nil
    ) {
        self.store = store
        self.bridge = bridge
        self.tokensContentProvider = tokensContentProvider
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 640))
        root.setAccessibilityIdentifier("canvasInspector.root")

        let headerSignal = self.headerSignal
        let onSelect: @Sendable (Int) -> Void = { [weak self] index in
            MainActor.assumeIsolated { self?.setMode(Mode(rawValue: index) ?? .design) }
        }
        let signal = modelSignal
        let send = makeSend()

        do {
            let context = try SwiftalMetalContext.shared()
            let header = try SwiftalHostView(clearColor: SwiftalStudioPalette.panel, context: context) {
                SwiftalCanvasInspectorHeaderView(selectedIndex: headerSignal.value, onSelect: onSelect)
            }
            header.acceptsFirstMouseClick = true
            headerHostView = header
            headerContainer = header

            let design = try SwiftalHostView(clearColor: SwiftalStudioPalette.panel, context: context) {
                SwiftalCanvasInspectorDesignView(model: signal.value, send: send)
            }
            design.acceptsFirstMouseClick = true
            design.setAccessibilityIdentifier("canvasInspector.design.host")
            designHostView = design
            designContainer = design
        } catch {
            designContainer = SwiftalCanvasStageViewController.fallbackView(
                message: "Metal을 사용할 수 없습니다.\n\(error.localizedDescription)")
        }

        for sub in [headerContainer, contentContainer] {
            sub.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(sub)
        }
        let headerHeight = headerContainer.heightAnchor.constraint(equalToConstant: 0)
        headerHeightConstraint = headerHeight
        NSLayoutConstraint.activate([
            headerContainer.topAnchor.constraint(equalTo: root.topAnchor),
            headerContainer.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            headerContainer.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            headerHeight,
            contentContainer.topAnchor.constraint(equalTo: headerContainer.bottomAnchor),
            contentContainer.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            contentContainer.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            contentContainer.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        embed(designContainer)
        view = root
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        if let design = designHostView {
            SwiftalSymbolTextures.ensure(["square.and.arrow.up"], in: design.textures)
            let previousEnd = design.engine.onEndTextEditing
            design.engine.onEndTextEditing = { [weak self] id in
                previousEnd?(id)
                Task { @MainActor [weak self] in self?.fieldEditingEnded(id) }
            }
        }
        refreshAndObserve()
    }

    // MARK: Public surface

    /// Applies the bridge's latest chrome snapshot.
    func update(_ chrome: CanvasChromeSnapshot) {
        lastChrome = chrome
        refresh()
    }

    /// Switches between the Design pane and the injected Tokens controller.
    func setMode(_ next: Mode) {
        let resolved: Mode = showsTabs ? next : .design
        guard resolved != mode || (resolved == .tokens && tokensController?.view.superview == nil) else { return }
        mode = resolved
        headerSignal.value = resolved.rawValue
        switch resolved {
        case .design:
            embed(designContainer)
        case .tokens:
            if tokensController == nil {
                let controller = tokensContentProvider?() ?? Self.makeTokensPlaceholder()
                addChild(controller)
                tokensController = controller
            }
            if let controller = tokensController { embed(controller.view) }
        }
    }

    // MARK: Layout

    private func embed(_ content: NSView) {
        for sub in contentContainer.subviews where sub !== content { sub.removeFromSuperview() }
        guard content.superview !== contentContainer else { return }
        content.translatesAutoresizingMaskIntoConstraints = false
        contentContainer.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: contentContainer.topAnchor),
            content.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
            content.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor),
        ])
    }

    private static func makeTokensPlaceholder() -> NSViewController {
        let controller = NSViewController()
        controller.view = SwiftalCanvasStageViewController.fallbackView(message: "Tokens 인스펙터가 연결되지 않았습니다.")
        return controller
    }

    // MARK: Observation

    private func refreshAndObserve() {
        observationGeneration &+= 1
        let token = observationGeneration
        withObservationTracking {
            refresh()
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, token == self.observationGeneration else { return }
                self.refreshAndObserve()
            }
        }
    }

    private func refresh() {
        let hasSession = store.session != nil
        if hasSession != showsTabs {
            showsTabs = hasSession
            headerHeightConstraint?.constant = hasSession ? Self.headerHeight : 0
            headerContainer.isHidden = !hasSession
            if !hasSession { setMode(.design) }
        }
        let theme = editor.currentTheme ?? store.resolvedTheme(isSystemDark: bridge.isSystemDark)
        let next = CanvasInspectorModel.make(editor: editor, theme: theme)
        if let design = designHostView, let symbol = next.node?.systemImage {
            SwiftalSymbolTextures.ensure([symbol], in: design.textures)
        }
        if next != model {
            if next.node?.id != model.node?.id { fieldDrafts.removeAll() }
            model = next
            modelSignal.value = next
        }
    }

    // MARK: Actions

    private func makeSend() -> @Sendable (CanvasInspectorAction) -> Void {
        { [weak self] action in
            MainActor.assumeIsolated { self?.perform(action) }
        }
    }

    /// Applies an inspector action to the canvas editor (exposed for tests).
    func perform(_ action: CanvasInspectorAction) {
        let editor = self.editor
        switch action {
        case let .fieldChanged(id, text):
            fieldDrafts[id] = text
        case let .fieldCommitted(id, text):
            fieldDrafts[id] = nil
            applyField(id, text)
        case let .setShowGrid(value):
            editor.showGrid = value
        case let .setShowRulers(value):
            editor.showRulers = value
        case let .setSnap(value):
            editor.snapEnabled = value
        case let .setOpacity(value):
            editor.updateSelectedNodes("Opacity", coalesceKey: "opacity") { $0.opacity = max(0, min(1, value)) }
        case let .setCornerRadius(value):
            editor.updateSelectedNodes("Corner Radius", coalesceKey: "radius") {
                $0.radiusTokenRef = nil
                $0.cornerRadius = .all(max(0, value))
            }
        case let .setVisible(value):
            editor.updateSelectedNodes("Visibility") { $0.visible = value }
        case let .setLocked(value):
            editor.updateSelectedNodes("Lock") { $0.locked = value }
        case let .setClipsContent(value):
            editor.updateSelectedNodes("Clip Content") { $0.clipsContent = value }
        case let .toggleFill(index):
            editor.updateSelectedNodes("Toggle Fill") { node in
                if index < node.fills.count { node.fills[index].enabled.toggle() }
            }
        case .addFill:
            editor.updateSelectedNodes("Add Fill") { node in
                node.fills.append(.solid(CanvasRGBA(hex: "#2457D6") ?? .black, token: .accent))
            }
        case let .removeFill(index):
            editor.updateSelectedNodes("Remove Fill") { node in
                if index < node.fills.count { node.fills.remove(at: index) }
            }
        case let .toggleStroke(index):
            editor.updateSelectedNodes("Toggle Stroke") { node in
                if index < node.strokes.count { node.strokes[index].enabled.toggle() }
            }
        case .addStroke:
            editor.updateSelectedNodes("Add Stroke") { node in
                node.strokes.append(StrokeLayer(paint: .solid(CanvasRGBA(hex: "#B5BAC6") ?? .black, token: .borderStrong), width: 1.5))
            }
        case let .removeStroke(index):
            editor.updateSelectedNodes("Remove Stroke") { node in
                if index < node.strokes.count { node.strokes.remove(at: index) }
            }
        case .addAutoLayout:
            editor.updateSelectedNodes("Toggle Auto Layout") { node in
                if node.autoLayout == nil { node.autoLayout = AutoLayoutConfig() }
            }
        case .wrapInAutoLayout:
            editor.wrapSelectionInAutoLayout()
        case .removeAutoLayout:
            editor.updateSelectedNodes("Toggle Auto Layout") { $0.autoLayout = nil }
        case let .setAutoLayoutAxis(axis):
            editor.updateSelectedNodes("Axis") { $0.autoLayout?.axis = axis }
        case let .setAutoLayoutWrap(wrap):
            editor.updateSelectedNodes("Wrap") { $0.autoLayout?.wrap = wrap }
        case let .setAutoLayoutGap(gap):
            editor.updateSelectedNodes("Gap", coalesceKey: "gap") {
                $0.autoLayout?.spacingTokenRef = nil
                $0.autoLayout?.gap = max(0, gap)
            }
        case .export:
            SwiftalCanvasExportFlow.present(editor: editor, theme: editor.currentTheme)
        }
    }

    private func fieldEditingEnded(_ id: String) {
        guard let draft = fieldDrafts.removeValue(forKey: id) else { return }
        applyField(id, draft)
    }

    /// Parses and applies a committed text field value.
    func applyField(_ id: String, _ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let editor = self.editor
        let number = Double(text.replacingOccurrences(of: ",", with: "."))

        switch id {
        case CanvasInspectorField.pageBackground:
            guard let color = Self.parseHex(text) else { return }
            var page = editor.activePage
            guard page.backgroundColor != color else { return }
            page.backgroundColor = color
            editor.document.activePage = page
            editor.document.revision += 1
            return
        case CanvasInspectorField.name:
            guard let node = editor.primarySelectedNode, node.name != text else { return }
            editor.renameNode(node.id, name: text)
            return
        case CanvasInspectorField.x:
            if let v = number { editor.updateSelectedNodes("Move X", coalesceKey: "posX") { $0.frame.x = v } }
            return
        case CanvasInspectorField.y:
            if let v = number { editor.updateSelectedNodes("Move Y", coalesceKey: "posY") { $0.frame.y = v } }
            return
        case CanvasInspectorField.width:
            if let v = number { editor.updateSelectedNodes("Width", coalesceKey: "dimW") { $0.frame.width = max(1, v) } }
            return
        case CanvasInspectorField.height:
            if let v = number { editor.updateSelectedNodes("Height", coalesceKey: "dimH") { $0.frame.height = max(1, v) } }
            return
        case CanvasInspectorField.rotation:
            if let v = number { editor.updateSelectedNodes("Rotate", coalesceKey: "rot") { $0.rotation = v } }
            return
        case CanvasInspectorField.gap:
            if let v = number {
                editor.updateSelectedNodes("Gap", coalesceKey: "gap") {
                    $0.autoLayout?.spacingTokenRef = nil
                    $0.autoLayout?.gap = max(0, v)
                }
            }
            return
        default:
            break
        }

        if id.hasPrefix(CanvasInspectorField.strokeWidthPrefix),
           let index = Int(id.dropFirst(CanvasInspectorField.strokeWidthPrefix.count)), let v = number {
            editor.updateSelectedNodes("Stroke Width", coalesceKey: "strokeW-\(index)") { node in
                if index < node.strokes.count { node.strokes[index].width = max(0, v) }
            }
        } else if id.hasPrefix(CanvasInspectorField.strokePrefix),
                  let index = Int(id.dropFirst(CanvasInspectorField.strokePrefix.count)), let color = Self.parseHex(text) {
            editor.updateSelectedNodes("Stroke Color", coalesceKey: "strokeC-\(index)") { node in
                if index < node.strokes.count {
                    node.strokes[index].paint.tokenRef = nil
                    node.strokes[index].paint.kind = .solid(color)
                }
            }
        } else if id.hasPrefix(CanvasInspectorField.fillPrefix),
                  let index = Int(id.dropFirst(CanvasInspectorField.fillPrefix.count)), let color = Self.parseHex(text) {
            editor.updateSelectedNodes("Fill Color", coalesceKey: "fill-\(index)") { node in
                if index < node.fills.count {
                    node.fills[index].tokenRef = nil
                    node.fills[index].kind = .solid(color)
                }
            }
        } else if id.hasPrefix(CanvasInspectorField.paddingPrefix), let v = number {
            let edge = String(id.dropFirst(CanvasInspectorField.paddingPrefix.count))
            editor.updateSelectedNodes("Pad") { node in
                guard node.autoLayout != nil else { return }
                switch edge {
                case "top": node.autoLayout?.padding.top = max(0, v)
                case "right": node.autoLayout?.padding.right = max(0, v)
                case "bottom": node.autoLayout?.padding.bottom = max(0, v)
                case "left": node.autoLayout?.padding.left = max(0, v)
                default: break
                }
            }
        }
    }

    /// `#RGB`, `#RRGGBB` or `RRGGBB` (alpha preserved at 1).
    static func parseHex(_ text: String) -> CanvasRGBA? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return CanvasRGBA(hex: trimmed.hasPrefix("#") ? trimmed : "#" + trimmed)
    }
}
#endif
