#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

struct CanvasToolbarView: View {
    @Bindable var editor: CanvasEditorStore
    var viewportSize: CGSize
    var theme: ResolvedStudioTheme?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                toolButton(.select)
                toolButton(.hand)

                Divider().frame(height: 18)

                // Frame tool + Preset menu
                HStack(spacing: 2) {
                    toolButton(.frame)
                    Menu {
                        ForEach(FramePreset.allCases.filter { $0 != .custom }, id: \.rawValue) { preset in
                            Button(preset.displayTitle) {
                                editor.createPresetFrame(preset, viewportSize: viewportSize, theme: theme)
                            }
                        }
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 6)
                    }
                    .menuStyle(.borderlessButton)
                }

                // Shapes menu + quick buttons
                toolButton(.rectangle)
                toolButton(.ellipse)
                toolButton(.line)
                Menu {
                    Button("Polygon (5각형)") {
                        editor.activePolygonSides = 5
                        editor.activeStarInnerRatio = nil
                        editor.activeTool = .polygon
                    }
                    Button("Hexagon (6각형)") {
                        editor.activePolygonSides = 6
                        editor.activeStarInnerRatio = nil
                        editor.activeTool = .polygon
                    }
                    Button("Star (5각 별)") {
                        editor.activePolygonSides = 5
                        editor.activeStarInnerRatio = 0.45
                        editor.activeTool = .polygon
                    }
                } label: {
                    Image(systemName: editor.activeStarInnerRatio == nil ? "hexagon" : "star")
                        .font(.system(size: 13, weight: .medium))
                        .padding(6)
                        .background(editor.activeTool == .polygon ? Color.accentColor.opacity(0.18) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                }
                .menuStyle(.borderlessButton)
                .help("Polygon / Star (Y)")

                Divider().frame(height: 18)

                toolButton(.pen)
                toolButton(.pencil)
                toolButton(.text)
                Button {
                    editor.activeTool = .image
                    editor.showImagePicker = true
                } label: {
                    Image(systemName: CanvasTool.image.systemImage)
                        .font(.system(size: 13, weight: .medium))
                        .padding(6)
                        .background(editor.activeTool == .image ? Color.accentColor.opacity(0.18) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .help("Image (I)")

                if !editor.selectedNodeIds.isEmpty {
                    Divider().frame(height: 18)

                    if editor.selectedNodes.count >= 2 {
                        Menu {
                            ForEach(BooleanOpKind.allCases, id: \.rawValue) { op in
                                Button {
                                    editor.applyBoolean(op)
                                } label: {
                                    Label(op.displayTitle, systemImage: op.systemImage)
                                }
                            }
                        } label: {
                            Label("Boolean", systemImage: "square.on.square")
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 5)
                        }
                        .menuStyle(.borderlessButton)
                    }

                    Button {
                        editor.wrapSelectionInAutoLayout()
                    } label: {
                        Label("Auto Layout", systemImage: "square.split.1x2")
                            .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Wrap in Auto Layout (⇧A)")

                    Button {
                        editor.createComponentFromSelection()
                    } label: {
                        Image(systemName: "diamond.fill")
                            .font(.system(size: 12))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Create Component (⌥⌘K)")

                    Button {
                        editor.flattenSelection()
                    } label: {
                        Image(systemName: "squareshape.split.2x2")
                            .font(.system(size: 12))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Flatten to Vector (⌘E)")
                }

                if !editor.activePenPoints.isEmpty {
                    Divider().frame(height: 18)
                    Button("패스 완료") {
                        editor.commitPenPath(closed: false)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button("닫기") {
                        editor.commitPenPath(closed: true)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                if editor.editingVectorNodeId != nil {
                    Divider().frame(height: 18)
                    Button("벡터 편집 종료") {
                        editor.exitVectorEditMode()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }

                Divider().frame(height: 18)

                Button {
                    editor.undo()
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.plain)
                .disabled(!editor.history.canUndo)
                .help("Undo (⌘Z)")

                Button {
                    editor.redo()
                } label: {
                    Image(systemName: "arrow.uturn.forward")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.plain)
                .disabled(!editor.history.canRedo)
                .help("Redo (⇧⌘Z)")

                Divider().frame(height: 18)

                Button {
                    editor.showExportSheet = true
                } label: {
                    Label("Export", systemImage: "square.and.arrow.up")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.quaternary, lineWidth: 1))
        .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
        .sheet(isPresented: $editor.showExportSheet) {
            CanvasExportSheet(editor: editor, theme: theme)
        }
    }

    private func toolButton(_ tool: CanvasTool) -> some View {
        let active = editor.activeTool == tool
        return Button {
            if !editor.activePenPoints.isEmpty && tool != .pen {
                editor.commitPenPath(closed: false)
            }
            editor.activeTool = tool
        } label: {
            Image(systemName: tool.systemImage)
                .font(.system(size: 13, weight: active ? .semibold : .regular))
                .foregroundStyle(active ? Color.accentColor : Color.primary)
                .frame(width: 26, height: 26)
                .background(active ? Color.accentColor.opacity(0.16) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .help("\(tool.title) (\(tool.shortcutHint))")
    }
}

// MARK: - Multi-Format Export Sheet (SVG, PNG, PDF, SwiftUI, CSS)

struct CanvasExportSheet: View {
    @Environment(\.dismiss) private var dismiss
    var editor: CanvasEditorStore
    var theme: ResolvedStudioTheme?

    @State private var format: CanvasExporters.ExportFormat = .svg
    @State private var pngScale: Double = 2.0
    @State private var exportSelectionOnly: Bool = false
    @State private var copiedFeedback: Bool = false
    @State private var exportError: String?
    @State private var showFileExporter: Bool = false
    @State private var pendingExportData: Data = Data()

    private var targetNodeIds: Set<UUID>? {
        (exportSelectionOnly && !editor.selectedNodeIds.isEmpty) ? editor.selectedNodeIds : nil
    }

    private var generatedTextPreview: String {
        switch format {
        case .svg:
            return CanvasExporters.exportSVG(page: editor.activePage, nodeIds: targetNodeIds, theme: theme)
        case .swiftUI:
            return CanvasExporters.exportSwiftUI(page: editor.activePage, nodeIds: targetNodeIds, theme: theme)
        case .css:
            let out = CanvasExporters.exportCSS(page: editor.activePage, nodeIds: targetNodeIds, theme: theme)
            return "/* HTML */\n\(out.html)\n/* CSS */\n\(out.css)"
        case .png, .pdf:
            return ""
        }
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Picker("형식", selection: $format) {
                        ForEach(CanvasExporters.ExportFormat.allCases) { f in
                            Text(f.rawValue).tag(f)
                        }
                    }
                    .pickerStyle(.segmented)

                    if format == .png {
                        Picker("배율", selection: $pngScale) {
                            Text("1x").tag(1.0)
                            Text("2x").tag(2.0)
                            Text("3x").tag(3.0)
                        }
                        .frame(width: 110)
                    }
                }

                Toggle("선택한 레이어만 내보내기 (\(editor.selectedNodeIds.count)개)", isOn: $exportSelectionOnly)
                    .disabled(editor.selectedNodeIds.isEmpty)
                    .font(.subheadline)

                if let exportError {
                    Text(exportError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                previewContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.quaternary))

                HStack {
                    if format == .svg || format == .swiftUI || format == .css {
                        Button {
                            copyString(generatedTextPreview)
                            copiedFeedback = true
                        } label: {
                            Label(copiedFeedback ? "복사됨" : "코드 복사", systemImage: copiedFeedback ? "checkmark" : "doc.on.doc")
                        }
                        .buttonStyle(.bordered)
                    }

                    Spacer()

                    Button("파일로 저장...") {
                        prepareFileSave()
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding(16)
            .navigationTitle("캔버스 내보내기")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기") { dismiss() }
                }
            }
            .fileExporter(
                isPresented: $showFileExporter,
                document: CanvasFileDocument(data: pendingExportData),
                contentType: exportUTType,
                defaultFilename: defaultFilename
            ) { result in
                if case let .failure(err) = result {
                    exportError = err.localizedDescription
                }
            }
        }
        .frame(minWidth: 540, minHeight: 440)
    }

    @ViewBuilder
    private var previewContent: some View {
        switch format {
        case .svg, .swiftUI, .css:
            ScrollView {
                Text(generatedTextPreview)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
        case .png:
            if let data = try? CanvasExporters.exportPNG(page: editor.activePage, nodeIds: targetNodeIds, theme: theme, scale: pngScale),
               let swiftUIImage = platformImage(from: data) {
                ScrollView([.horizontal, .vertical]) {
                    swiftUIImage
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .frame(maxWidth: 480, maxHeight: 340)
                        .padding(16)
                }
            } else {
                ContentUnavailableView("미리보기 생성 실패", systemImage: "photo")
            }
        case .pdf:
            if let data = try? CanvasExporters.exportPDF(page: editor.activePage, nodeIds: targetNodeIds, theme: theme) {
                VStack(spacing: 8) {
                    Image(systemName: "doc.richtext")
                        .font(.system(size: 36))
                        .foregroundStyle(.secondary)
                    Text("벡터 PDF 준비 완료 (\(ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)))")
                        .font(.subheadline)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView("PDF 생성 실패", systemImage: "doc.richtext")
            }
        }
    }

    private var exportUTType: UTType {
        switch format {
        case .svg: .svg
        case .png: .png
        case .pdf: .pdf
        case .swiftUI: .swiftSource
        case .css: .plainText
        }
    }

    private var defaultFilename: String {
        let base = editor.activePage.name.replacingOccurrences(of: " ", with: "-").lowercased()
        switch format {
        case .svg: return "\(base).svg"
        case .png: return "\(base)@\(Int(pngScale))x.png"
        case .pdf: return "\(base).pdf"
        case .swiftUI: return "GeneratedCanvasView.swift"
        case .css: return "\(base).html"
        }
    }

    private func prepareFileSave() {
        exportError = nil
        do {
            switch format {
            case .svg, .swiftUI, .css:
                pendingExportData = Data(generatedTextPreview.utf8)
            case .png:
                pendingExportData = try CanvasExporters.exportPNG(page: editor.activePage, nodeIds: targetNodeIds, theme: theme, scale: pngScale)
            case .pdf:
                pendingExportData = try CanvasExporters.exportPDF(page: editor.activePage, nodeIds: targetNodeIds, theme: theme)
            }
            showFileExporter = true
        } catch {
            exportError = error.localizedDescription
        }
    }

    private func copyString(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #elseif os(iOS)
        UIPasteboard.general.string = text
        #endif
    }

    private func platformImage(from data: Data) -> Image? {
        #if os(macOS)
        return NSImage(data: data).map { Image(nsImage: $0) }
        #elseif os(iOS)
        return UIImage(data: data).map { Image(uiImage: $0) }
        #else
        return nil
        #endif
    }
}
#endif
