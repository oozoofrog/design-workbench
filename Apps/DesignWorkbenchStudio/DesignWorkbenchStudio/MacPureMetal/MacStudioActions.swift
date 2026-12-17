#if os(macOS)
import AppKit
import ServiceManagement

/// Single `@objc` action target shared by the main menu, the status-bar menu and the toolbar.
/// Validation reads live store state, so menu items enable/disable without extra bookkeeping.
@MainActor
final class MacStudioActions: NSObject, NSMenuItemValidation {
    let store: StudioAppStore
    /// Brings the main window forward (creating it if needed).
    var showMainWindow: () -> Void = {}
    /// Size of the center stage, for `Zoom to Fit`.
    var centerStageSize: () -> CGSize = { .zero }
    /// Terminates the app (the delegate performs the async hub shutdown first).
    var requestQuit: () -> Void = { NSApp.terminate(nil) }
    /// Runs the pure-AppKit export flow (set by the main window so it can supply the live theme).
    var presentExport: (() -> Void)?

    private var editor: CanvasEditorStore { store.canvasEditor }

    init(store: StudioAppStore) {
        self.store = store
        super.init()
    }

    // MARK: Window / app

    @objc func openMainWindow(_ sender: Any?) {
        showMainWindow()
    }

    @objc func showAbout(_ sender: Any?) {
        NSApp.orderFrontStandardAboutPanel(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc func showPairing(_ sender: Any?) {
        showMainWindow()
        store.showPairingSheet = true
    }

    @objc func quit(_ sender: Any?) {
        requestQuit()
    }

    @objc func openProject(_ sender: NSMenuItem) {
        guard let projectId = sender.representedObject as? String,
              let project = store.hubProjects.first(where: { $0.projectId == projectId }) else { return }
        showMainWindow()
        store.switchToHubProject(project)
    }

    @objc func toggleLaunchAtLogin(_ sender: Any?) {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            store.actionError = "로그인 항목 설정 실패: \(error.localizedDescription)"
        }
    }

    // MARK: File

    @objc func openProjectFolder(_ sender: Any?) {
        showMainWindow()
        store.macHub?.promptAndRegisterProjectFolder()
    }

    @objc func newCanvas(_ sender: Any?) {
        showMainWindow()
        store.newStandaloneCanvas()
    }

    @objc func openCanvas(_ sender: Any?) {
        showMainWindow()
        editor.promptAndOpenStandaloneFile()
    }

    @objc func saveCanvas(_ sender: Any?) {
        editor.promptAndSaveStandaloneFile(saveAs: false)
    }

    @objc func exportCanvas(_ sender: Any?) {
        if let presentExport {
            presentExport()
        } else {
            SwiftalCanvasExportFlow.present(editor: editor, theme: editor.currentTheme)
        }
    }

    // MARK: Edit

    /// Text fields keep their own undo; otherwise Undo/Redo drive the canvas history.
    @objc func undoAction(_ sender: Any?) {
        if let manager = textUndoManager(), manager.canUndo { manager.undo(); return }
        editor.undo()
    }

    @objc func redoAction(_ sender: Any?) {
        if let manager = textUndoManager(), manager.canRedo { manager.redo(); return }
        editor.redo()
    }

    private func textUndoManager() -> UndoManager? {
        guard let text = NSApp.keyWindow?.firstResponder as? NSText else { return nil }
        return text.undoManager
    }

    // MARK: Canvas

    @objc func groupSelection(_ sender: Any?) { editor.groupSelection() }
    @objc func ungroupSelection(_ sender: Any?) { editor.ungroupSelection() }
    @objc func addAutoLayout(_ sender: Any?) { editor.wrapSelectionInAutoLayout() }
    @objc func createComponent(_ sender: Any?) { editor.createComponentFromSelection() }
    @objc func flattenSelection(_ sender: Any?) { editor.flattenSelection() }
    @objc func zoomTo100(_ sender: Any?) { editor.zoomTo100() }
    @objc func zoomToFit(_ sender: Any?) { editor.zoomToFit(viewportSize: centerStageSize()) }

    // MARK: Toolbar

    @objc func returnToProjectBrowser(_ sender: Any?) {
        if store.session != nil {
            store.returnToProjectList()
        } else if editor.isStandaloneMode {
            editor.closeStandalone()
        }
    }

    // MARK: Validation

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let hasSelection = !editor.selectedNodeIds.isEmpty
        let hasWorkspace = store.session != nil || editor.isStandaloneMode
        let canvasActive = hasWorkspace && store.centerStageMode != .nativePreview
        switch item.action {
        case #selector(saveCanvas(_:)):
            return editor.isStandaloneMode
        case #selector(exportCanvas(_:)), #selector(zoomTo100(_:)), #selector(zoomToFit(_:)):
            return canvasActive
        case #selector(undoAction(_:)):
            if let manager = textUndoManager() { return manager.canUndo }
            return canvasActive && editor.history.canUndo
        case #selector(redoAction(_:)):
            if let manager = textUndoManager() { return manager.canRedo }
            return canvasActive && editor.history.canRedo
        case #selector(groupSelection(_:)), #selector(ungroupSelection(_:)), #selector(addAutoLayout(_:)),
             #selector(createComponent(_:)), #selector(flattenSelection(_:)):
            return canvasActive && hasSelection
        case #selector(openProjectFolder(_:)):
            return store.macHub != nil
        case #selector(toggleLaunchAtLogin(_:)):
            item.state = SMAppService.mainApp.status == .enabled ? .on : .off
            return true
        case #selector(returnToProjectBrowser(_:)):
            return hasWorkspace
        default:
            return true
        }
    }
}
#endif
