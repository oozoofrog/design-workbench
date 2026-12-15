#if os(iOS)
import SwiftUI

#if os(macOS)
import AppKit

/// Pass-through responder overlay on macOS: captures smooth trackpad scroll/pinch zoom
/// and Figma single-key / Cmd shortcuts without blocking SwiftUI pointer hit-testing
/// or stealing keystrokes from active text fields.
struct MacCanvasEventCaptureView: NSViewRepresentable {
    var editor: CanvasEditorStore
    var viewportSize: CGSize

    func makeCoordinator() -> Coordinator {
        Coordinator(editor: editor, viewportSize: viewportSize)
    }

    func makeNSView(context: Context) -> PassThroughNSView {
        let view = PassThroughNSView()
        context.coordinator.attach(to: view)
        return view
    }

    func updateNSView(_ nsView: PassThroughNSView, context: Context) {
        context.coordinator.editor = editor
        context.coordinator.viewportSize = viewportSize
    }

    static func dismantleNSView(_ nsView: PassThroughNSView, coordinator: Coordinator) {
        coordinator.detach()
    }

    final class PassThroughNSView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }
    }

    @MainActor
    final class Coordinator {
        var editor: CanvasEditorStore
        var viewportSize: CGSize
        private weak var hostView: NSView?
        private var monitors: [Any] = []

        init(editor: CanvasEditorStore, viewportSize: CGSize) {
            self.editor = editor
            self.viewportSize = viewportSize
        }

        func attach(to view: NSView) {
            hostView = view
            guard monitors.isEmpty else { return }

            let wheelMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self else { return event }
                return self.handleScrollWheel(event)
            }
            let magnifyMonitor = NSEvent.addLocalMonitorForEvents(matching: .magnify) { [weak self] event in
                guard let self else { return event }
                return self.handleMagnify(event)
            }
            let keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
                guard let self else { return event }
                return self.handleKey(event)
            }
            monitors = [wheelMonitor, magnifyMonitor, keyMonitor].compactMap { $0 }
        }

        func detach() {
            for monitor in monitors {
                NSEvent.removeMonitor(monitor)
            }
            monitors.removeAll()
        }

        private func isEventOverHostView(_ event: NSEvent) -> Bool {
            guard let hostView, let win = hostView.window, event.window === win else { return false }
            let ptInHost = hostView.convert(event.locationInWindow, from: nil)
            return hostView.bounds.contains(ptInHost)
        }

        private func localPoint(from event: NSEvent) -> CGPoint? {
            guard let hostView else { return nil }
            let pt = hostView.convert(event.locationInWindow, from: nil)
            // SwiftUI uses top-left Y-down, whereas unflipped NSView uses bottom-left Y-up
            let yDown = hostView.isFlipped ? pt.y : (hostView.bounds.height - pt.y)
            return CGPoint(x: pt.x, y: yDown)
        }

        private func handleScrollWheel(_ event: NSEvent) -> NSEvent? {
            guard isEventOverHostView(event) else { return event }
            if event.modifierFlags.contains(.command) || event.modifierFlags.contains(.option) {
                let factor = 1.0 + max(-0.4, min(0.4, Double(event.scrollingDeltaY) * 0.01))
                let anchor = localPoint(from: event) ?? CGPoint(x: viewportSize.width / 2, y: viewportSize.height / 2)
                editor.zoomBy(factor: factor, around: anchor, viewportSize: viewportSize)
            } else {
                let scale: CGFloat = event.hasPreciseScrollingDeltas ? 1.0 : 12.0
                editor.pan = CGSize(
                    width: editor.pan.width + event.scrollingDeltaX * scale,
                    height: editor.pan.height + event.scrollingDeltaY * scale
                )
            }
            return nil
        }

        private func handleMagnify(_ event: NSEvent) -> NSEvent? {
            guard isEventOverHostView(event) else { return event }
            let anchor = localPoint(from: event) ?? CGPoint(x: viewportSize.width / 2, y: viewportSize.height / 2)
            editor.zoomBy(factor: 1.0 + Double(event.magnification), around: anchor, viewportSize: viewportSize)
            return nil
        }

        private func isEditingTextFirstResponder() -> Bool {
            guard let responder = hostView?.window?.firstResponder else { return false }
            return responder is NSTextView || responder is NSTextField
        }

        private func handleKey(_ event: NSEvent) -> NSEvent? {
            guard let hostView, let win = hostView.window, event.window === win, win.isKeyWindow else {
                return event
            }
            if isEditingTextFirstResponder() || editor.editingTextNodeId != nil {
                if event.type == .keyDown && event.keyCode == 53 && editor.editingTextNodeId != nil {
                    editor.editingTextNodeId = nil
                    return nil
                }
                return event
            }

            // Spacebar hold for temporary Hand pan
            if event.keyCode == 49 {
                editor.spacebarPanActive = (event.type == .keyDown)
                return nil
            }
            guard event.type == .keyDown else { return event }

            let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let chars = (event.charactersIgnoringModifiers ?? "").lowercased()

            // Command shortcuts
            if mods.contains(.command) {
                switch chars {
                case "z":
                    if mods.contains(.shift) { editor.redo() } else { editor.undo() }
                    return nil
                case "d":
                    editor.duplicateSelection()
                    return nil
                case "c":
                    editor.copySelection()
                    return nil
                case "v":
                    editor.pasteClipboard()
                    return nil
                case "g":
                    if mods.contains(.shift) { editor.ungroupSelection() } else { editor.groupSelection() }
                    return nil
                case "e":
                    editor.flattenSelection()
                    return nil
                case "k" where mods.contains(.option):
                    editor.createComponentFromSelection()
                    return nil
                case "0":
                    editor.zoomTo100()
                    return nil
                case "1":
                    editor.zoomToFit(viewportSize: viewportSize)
                    return nil
                case "=", "+":
                    editor.zoomBy(factor: 1.25, around: CGPoint(x: viewportSize.width / 2, y: viewportSize.height / 2))
                    return nil
                case "-":
                    editor.zoomBy(factor: 0.8, around: CGPoint(x: viewportSize.width / 2, y: viewportSize.height / 2))
                    return nil
                case "s":
                    if editor.isStandaloneMode {
                        editor.promptAndSaveStandaloneFile(saveAs: mods.contains(.shift))
                        return nil
                    }
                default:
                    break
                }
                return event
            }

            // Shift + key shortcuts
            if mods == .shift {
                switch chars {
                case "a":
                    editor.wrapSelectionInAutoLayout()
                    return nil
                case "p":
                    editor.activeTool = .pencil
                    return nil
                default:
                    break
                }
            }

            // Single-key Figma shortcuts & navigation
            if mods.isEmpty || mods == .numericPad {
                switch event.keyCode {
                case 53: // Escape
                    if !editor.activePenPoints.isEmpty {
                        editor.commitPenPath(closed: false)
                    } else if editor.editingVectorNodeId != nil {
                        editor.exitVectorEditMode()
                    } else {
                        editor.selectedNodeIds = []
                        editor.activeTool = .select
                    }
                    return nil
                case 36, 76: // Return / Enter
                    if !editor.activePenPoints.isEmpty {
                        editor.commitPenPath(closed: false)
                        return nil
                    }
                    if let first = editor.selectedNodeIds.first, editor.selectedNodeIds.count == 1 {
                        editor.enterVectorEditMode(first)
                        return nil
                    }
                case 51, 117: // Delete / Forward delete
                    editor.deleteSelection()
                    return nil
                case 123: editor.nudgeSelection(dx: -1, dy: 0); return nil
                case 124: editor.nudgeSelection(dx: 1, dy: 0); return nil
                case 125: editor.nudgeSelection(dx: 0, dy: 1); return nil
                case 126: editor.nudgeSelection(dx: 0, dy: -1); return nil
                default: break
                }

                switch chars {
                case "v": editor.activeTool = .select; return nil
                case "h": editor.activeTool = .hand; return nil
                case "f": editor.activeTool = .frame; return nil
                case "r": editor.activeTool = .rectangle; return nil
                case "o": editor.activeTool = .ellipse; return nil
                case "l": editor.activeTool = .line; return nil
                case "y": editor.activeTool = .polygon; return nil
                case "p": editor.activeTool = .pen; return nil
                case "t": editor.activeTool = .text; return nil
                case "i":
                    editor.activeTool = .image
                    editor.showImagePicker = true
                    return nil
                default: break
                }
            }

            if mods == [.shift, .numericPad] || mods == [.shift] {
                switch event.keyCode {
                case 123: editor.nudgeSelection(dx: -10, dy: 0); return nil
                case 124: editor.nudgeSelection(dx: 10, dy: 0); return nil
                case 125: editor.nudgeSelection(dx: 0, dy: 10); return nil
                case 126: editor.nudgeSelection(dx: 0, dy: -10); return nil
                default: break
                }
            }

            return event
        }
    }
}
#elseif os(iOS)
/// iOS / iPadOS pinch-to-zoom & pan modifier mounted alongside single-finger / Apple Pencil gestures.
struct IOSCanvasPinchZoomModifier: ViewModifier {
    var editor: CanvasEditorStore
    var viewportSize: CGSize
    @State private var baseZoom: Double?

    func body(content: Content) -> some View {
        content.simultaneousGesture(
            MagnifyGesture()
                .onChanged { value in
                    if baseZoom == nil { baseZoom = editor.zoom }
                    let anchor = CGPoint(x: viewportSize.width / 2, y: viewportSize.height / 2)
                    let targetZoom = max(0.1, min(16.0, (baseZoom ?? editor.zoom) * Double(value.magnification)))
                    let factor = targetZoom / max(0.05, editor.zoom)
                    editor.zoomBy(factor: factor, around: anchor, viewportSize: viewportSize)
                }
                .onEnded { _ in
                    baseZoom = nil
                }
        )
    }
}
#endif
#endif
