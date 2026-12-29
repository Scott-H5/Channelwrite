// MainMenu.swift builds the menu bar. The window's commands name the main window's
// controller as their target, so a Command key shortcut reaches the controller directly,
// and the controller greys out a command whose button is greyed out.
// Undo, Cut, Copy, Paste and Select All have no target: they go to whichever text field has
// focus, including the fields in the editor.

import AppKit

@MainActor
enum MainMenu {
    static func install(for controller: MainWindowController) {
        NSApp.mainMenu = build(for: controller)
    }

    /// The menu bar, as a menu. Separate from install, so the menu check can read it.
    static func build(for controller: MainWindowController) -> NSMenu {
        let mainMenu = NSMenu()
        addMenu("Channelwrite", to: mainMenu, [aboutItem(), .separator()] + updateMenuItems() + [
            .separator(),
            item("Quit Channelwrite", #selector(NSApplication.terminate(_:)), "q"),
        ])
        addMenu("File", to: mainMenu, [
            item("Download from Radio", #selector(MainWindowController.downloadPressed), "d", target: controller),
            item("Open Backup or Memory File…", #selector(MainWindowController.openPressed), "o", target: controller),
            item("Plan Upload…", #selector(MainWindowController.planUploadPressed), "u", target: controller),
            item("Backup Manager…", #selector(MainWindowController.backupsPressed), target: controller),
            item("Import CSV…", #selector(MainWindowController.importPressed), target: controller),
            item("Save a Copy…", #selector(MainWindowController.saveCopyPressed), "s", target: controller),
        ])
        addMenu("Edit", to: mainMenu, [
            item("Undo", Selector(("undo:")), "z"),
            item("Redo", Selector(("redo:")), "z", modifiers: [.command, .shift]),
            .separator(),
            item("Cut", #selector(NSText.cut(_:)), "x"),
            item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Paste", #selector(NSText.paste(_:)), "v"),
            item("Select All", #selector(NSText.selectAll(_:)), "a"),
        ])
        addMenu("Memory", to: mainMenu, [
            item("Edit Channel…", #selector(MainWindowController.editPressed), "e", target: controller),
            item("Add Channel…", #selector(MainWindowController.addPressed), target: controller),
            regionMenuItem(for: controller),
            item("Custom Offsets…", #selector(MainWindowController.customOffsetsPressed), target: controller),
        ])
        addMenu("Help", to: mainMenu, [
            item("Channelwrite Help", #selector(AboutItems.showHelp), "?", target: AboutItems.shared),
        ])
        return mainMenu
    }

    /// Channelwrite > About Channelwrite.
    private static func aboutItem() -> NSMenuItem {
        item("About Channelwrite", #selector(AboutItems.showAbout), target: AboutItems.shared)
    }

    /// "Check for Updates…" and the "Automatic Updates" submenu, in the app menu as in Clearcopy.
    /// The update controller handles both (see Updates.swift).
    private static func updateMenuItems() -> [NSMenuItem] {
        let updates = Updates.shared
        let checkItem = item("Check for Updates…", #selector(Updates.checkForUpdates(_:)), target: updates)
        let modeMenu = NSMenu(title: "Automatic Updates")
        for mode in Updates.Mode.allCases {
            let modeItem = NSMenuItem(title: mode.title, action: #selector(Updates.setUpdateMode(_:)), keyEquivalent: "")
            modeItem.tag = mode.rawValue
            modeItem.target = updates
            modeMenu.addItem(modeItem)
        }
        let modeTop = NSMenuItem(title: "Automatic Updates", action: nil, keyEquivalent: "")
        modeTop.submenu = modeMenu
        return [checkItem, modeTop, .separator()]
    }

    /// "Region for Offsets" submenu: one item per region, with a check mark on the chosen one.
    /// Each item's tag is the region's raw value, so the window knows which one was picked.
    private static func regionMenuItem(for controller: MainWindowController) -> NSMenuItem {
        let regionMenu = NSMenu(title: "Region for Offsets")
        for region in OffsetRegion.allCases {
            let regionItem = NSMenuItem(title: region.title,
                                        action: #selector(MainWindowController.setRegionPressed(_:)),
                                        keyEquivalent: "")
            regionItem.tag = region.rawValue
            regionItem.target = controller
            regionMenu.addItem(regionItem)
        }
        let top = NSMenuItem(title: "Region for Offsets", action: nil, keyEquivalent: "")
        top.submenu = regionMenu
        return top
    }

    /// Adds a top-level menu with the given items.
    private static func addMenu(_ title: String, to mainMenu: NSMenu, _ items: [NSMenuItem]) {
        let top = NSMenuItem()
        let menu = NSMenu(title: title)
        for menuItem in items {
            menu.addItem(menuItem)
        }
        top.submenu = menu
        mainMenu.addItem(top)
    }

    /// A menu item, with a Command key shortcut unless `key` is empty. `target` is the object
    /// that performs the action; nil sends it along the responder chain instead.
    private static func item(_ title: String, _ action: Selector, _ key: String = "",
                             modifiers: NSEvent.ModifierFlags = .command, target: AnyObject? = nil) -> NSMenuItem {
        let menuItem = NSMenuItem(title: title, action: action, keyEquivalent: key)
        if !key.isEmpty {
            menuItem.keyEquivalentModifierMask = modifiers
        }
        menuItem.target = target
        return menuItem
    }
}
