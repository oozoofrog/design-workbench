#if os(macOS)
import AppKit

/// Builds the native `NSApp.mainMenu` (replaces SwiftUI `.commands`). All custom items target `MacStudioActions`;
/// standard editing and app items use responder-chain selectors (nil target).
@MainActor
enum MacMainMenuBuilder {
    static func install(actions: MacStudioActions) {
        let main = NSMenu(title: "Main")
        let windowMenu = NSMenu(title: "Window")

        main.addItem(submenuItem(appMenu(actions: actions)))
        main.addItem(submenuItem(fileMenu(actions: actions)))
        main.addItem(submenuItem(editMenu(actions: actions)))
        main.addItem(submenuItem(canvasMenu(actions: actions)))
        main.addItem(submenuItem(configureWindowMenu(windowMenu, actions: actions)))

        NSApp.mainMenu = main
        NSApp.windowsMenu = windowMenu
    }

    // MARK: Menus

    private static func appMenu(actions: MacStudioActions) -> NSMenu {
        let menu = NSMenu(title: "Design Studio")
        menu.addItem(item("About Design Studio", #selector(MacStudioActions.showAbout(_:)), "", actions))
        menu.addItem(.separator())
        menu.addItem(item("Pairing…", #selector(MacStudioActions.showPairing(_:)), ",", actions))
        menu.addItem(.separator())
        let services = NSMenuItem(title: "Services", action: nil, keyEquivalent: "")
        let servicesMenu = NSMenu(title: "Services")
        services.submenu = servicesMenu
        NSApp.servicesMenu = servicesMenu
        menu.addItem(services)
        menu.addItem(.separator())
        menu.addItem(responder("Hide Design Studio", #selector(NSApplication.hide(_:)), "h"))
        let hideOthers = responder("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        menu.addItem(hideOthers)
        menu.addItem(responder("Show All", #selector(NSApplication.unhideAllApplications(_:)), ""))
        menu.addItem(.separator())
        menu.addItem(item("Quit Design Studio", #selector(MacStudioActions.quit(_:)), "q", actions))
        return menu
    }

    private static func fileMenu(actions: MacStudioActions) -> NSMenu {
        let menu = NSMenu(title: "File")
        let openFolder = item("Open Project Folder…", #selector(MacStudioActions.openProjectFolder(_:)), "o", actions)
        openFolder.keyEquivalentModifierMask = [.command, .option]
        menu.addItem(openFolder)
        menu.addItem(.separator())
        let newCanvas = item("New Canvas", #selector(MacStudioActions.newCanvas(_:)), "n", actions)
        newCanvas.keyEquivalentModifierMask = [.command, .shift]
        menu.addItem(newCanvas)
        menu.addItem(item("Open Canvas…", #selector(MacStudioActions.openCanvas(_:)), "o", actions))
        menu.addItem(item("Save Canvas", #selector(MacStudioActions.saveCanvas(_:)), "s", actions))
        menu.addItem(item("Export…", #selector(MacStudioActions.exportCanvas(_:)), "e", actions))
        menu.addItem(.separator())
        menu.addItem(responder("Close Window", #selector(NSWindow.performClose(_:)), "w"))
        return menu
    }

    private static func editMenu(actions: MacStudioActions) -> NSMenu {
        let menu = NSMenu(title: "Edit")
        menu.addItem(item("Undo", #selector(MacStudioActions.undoAction(_:)), "z", actions))
        let redo = item("Redo", #selector(MacStudioActions.redoAction(_:)), "z", actions)
        redo.keyEquivalentModifierMask = [.command, .shift]
        menu.addItem(redo)
        menu.addItem(.separator())
        menu.addItem(responder("Cut", #selector(NSText.cut(_:)), "x"))
        menu.addItem(responder("Copy", #selector(NSText.copy(_:)), "c"))
        menu.addItem(responder("Paste", #selector(NSText.paste(_:)), "v"))
        menu.addItem(responder("Select All", #selector(NSText.selectAll(_:)), "a"))
        return menu
    }

    private static func canvasMenu(actions: MacStudioActions) -> NSMenu {
        let menu = NSMenu(title: "Canvas")
        menu.addItem(item("Group Selection", #selector(MacStudioActions.groupSelection(_:)), "g", actions))
        let ungroup = item("Ungroup Selection", #selector(MacStudioActions.ungroupSelection(_:)), "g", actions)
        ungroup.keyEquivalentModifierMask = [.command, .shift]
        menu.addItem(ungroup)
        let autoLayout = item("Add Auto Layout", #selector(MacStudioActions.addAutoLayout(_:)), "a", actions)
        autoLayout.keyEquivalentModifierMask = [.shift]
        menu.addItem(autoLayout)
        let component = item("Create Component", #selector(MacStudioActions.createComponent(_:)), "k", actions)
        component.keyEquivalentModifierMask = [.command, .option]
        menu.addItem(component)
        // ⌘E now belongs to File ▸ Export, so Flatten has no shortcut.
        menu.addItem(item("Flatten to Vector", #selector(MacStudioActions.flattenSelection(_:)), "", actions))
        menu.addItem(.separator())
        menu.addItem(item("Zoom to 100%", #selector(MacStudioActions.zoomTo100(_:)), "0", actions))
        menu.addItem(item("Zoom to Fit", #selector(MacStudioActions.zoomToFit(_:)), "1", actions))
        return menu
    }

    private static func configureWindowMenu(_ menu: NSMenu, actions: MacStudioActions) -> NSMenu {
        menu.addItem(responder("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"))
        menu.addItem(responder("Zoom", #selector(NSWindow.performZoom(_:)), ""))
        menu.addItem(.separator())
        menu.addItem(item("Design Studio", #selector(MacStudioActions.openMainWindow(_:)), "0", actions, modifiers: [.command, .option]))
        menu.addItem(.separator())
        menu.addItem(responder("Bring All to Front", #selector(NSApplication.arrangeInFront(_:)), ""))
        return menu
    }

    // MARK: Helpers

    private static func submenuItem(_ menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }

    private static func item(
        _ title: String,
        _ action: Selector,
        _ key: String,
        _ actions: MacStudioActions,
        modifiers: NSEvent.ModifierFlags = [.command]
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = actions
        item.keyEquivalentModifierMask = key.isEmpty ? [] : modifiers
        return item
    }

    /// Standard responder-chain item (nil target).
    private static func responder(_ title: String, _ action: Selector, _ key: String) -> NSMenuItem {
        NSMenuItem(title: title, action: action, keyEquivalent: key)
    }
}
#endif
