import AppKit
import ListerCore

/// Builds the main menu bar programmatically.
///
/// Menu items use `target: nil` so AppKit walks the responder chain; that makes
/// the currently focused pane the implicit target of every file command, which
/// is how Opus decides between its source and destination sides.
enum AppMenu {
    /// NSMenu keeps its delegate weakly, so this stays alive for the app.
    static let recentMenuDelegate = RecentFoldersMenuDelegate()
    static let workspaceMenuDelegate = WorkspaceMenuDelegate()

    static func install() {
        let mainMenu = NSMenu()
        mainMenu.addItem(appMenu())
        mainMenu.addItem(fileMenu())
        mainMenu.addItem(editMenu())
        mainMenu.addItem(viewMenu())
        mainMenu.addItem(goMenu())
        mainMenu.addItem(commandsMenu())
        mainMenu.addItem(windowMenu())
        // Do not add icons to the top-level menu-bar titles.
        for item in mainMenu.items {
            if let submenu = item.submenu { MenuIcons.apply(to: submenu) }
        }
        NSApp.mainMenu = mainMenu
        HotkeyRegistry.shared.build(from: mainMenu)
    }

    // MARK: - Menus

    private static func appMenu() -> NSMenuItem {
        let item = NSMenuItem()
        let menu = NSMenu(title: "Lister")

        let name = ProcessInfo.processInfo.processName
        menu.addItem(withTitle: "About \(name)", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        menu.addItem(.separator())

        let preferences = NSMenuItem(title: "Settings…", action: Selector(("showPreferences:")), keyEquivalent: ",")
        menu.addItem(preferences)
        let fullDisk = NSMenuItem(title: "Full Disk Access…",
                                  action: #selector(AppDelegate.showFullDiskAccess(_:)), keyEquivalent: "")
        fullDisk.target = NSApp.delegate
        menu.addItem(fullDisk)
        menu.addItem(.separator())

        let services = NSMenuItem(title: "Services", action: nil, keyEquivalent: "")
        let servicesMenu = NSMenu(title: "Services")
        services.submenu = servicesMenu
        NSApp.servicesMenu = servicesMenu
        menu.addItem(services)
        menu.addItem(.separator())

        menu.addItem(withTitle: "Hide \(name)", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = NSMenuItem(title: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        menu.addItem(hideOthers)
        menu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit \(name)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        item.submenu = menu
        return item
    }

    private static func fileMenu() -> NSMenuItem {
        let item = NSMenuItem()
        let menu = NSMenu(title: "File")

        menu.addItem(entry("New Window", #selector(FileCommandActions.newWindow(_:)), "n"))
        menu.addItem(entry("New Folder", #selector(FileCommandActions.newFolder(_:)), "N", [.command, .shift]))
        menu.addItem(entry("New Tab", #selector(FileCommandActions.newTab(_:)), "t"))
        let workspaces = NSMenuItem(title: "Workspaces", action: nil, keyEquivalent: "")
        let workspaceMenu = NSMenu(title: "Workspaces")
        workspaceMenu.delegate = workspaceMenuDelegate
        workspaceMenuDelegate.menuNeedsUpdate(workspaceMenu)
        workspaces.submenu = workspaceMenu
        menu.addItem(workspaces)
        menu.addItem(.separator())

        menu.addItem(entry("Open", #selector(FileCommandActions.openSelection(_:)), "o"))
        menu.addItem(entry("Open in New Tab", #selector(FileCommandActions.openSelectionInNewTab(_:)), "o", [.command, .option]))
        menu.addItem(entry("Open With…", #selector(FileCommandActions.openWith(_:)), "o", [.command, .option, .shift]))
        menu.addItem(entry("Quick Look", #selector(MainWindowController.toggleQuickLook(_:)), "y"))
        menu.addItem(.separator())

        menu.addItem(entry("Rename…", #selector(FileCommandActions.renameSelection(_:)), ""))
        menu.addItem(entry("Batch Inline Rename…", #selector(FileCommandActions.renameInlineSelection(_:)), ""))
        menu.addItem(entry("Duplicate", #selector(FileCommandActions.duplicateSelection(_:)), "d"))
        let links = NSMenuItem(title: "Make Link", action: nil, keyEquivalent: "")
        let linkMenu = NSMenu(title: "Make Link")
        linkMenu.addItem(entry("Make Alias", #selector(FileCommandActions.makeAlias(_:)), "a", [.command, .control]))
        linkMenu.addItem(entry("Make Symbolic Link", #selector(FileCommandActions.makeSymbolicLink(_:)), ""))
        linkMenu.addItem(.separator())
        linkMenu.addItem(entry("Make Alias in Other Pane", #selector(FileCommandActions.makeAliasInOtherPane(_:)), ""))
        linkMenu.addItem(entry("Make Symbolic Link in Other Pane", #selector(FileCommandActions.makeSymbolicLinkInOtherPane(_:)), ""))
        links.submenu = linkMenu
        menu.addItem(links)
        menu.addItem(entry("Show Original", #selector(FileCommandActions.showOriginal(_:)), ""))
        menu.addItem(.separator())

        let archive = NSMenuItem(title: "Add to Archive", action: nil, keyEquivalent: "")
        let archiveMenu = NSMenu(title: "Add to Archive")
        for format in ArchiveSupport.Format.allCases {
            let option = entry(format.displayName, #selector(FileCommandActions.addToArchive(_:)), "")
            option.representedObject = format.rawValue
            archiveMenu.addItem(option)
        }
        archive.submenu = archiveMenu
        menu.addItem(archive)
        menu.addItem(entry("Extract Here", #selector(FileCommandActions.extractHere(_:)), ""))
        menu.addItem(entry("Extract to Other Pane", #selector(FileCommandActions.extractToOtherPane(_:)), ""))
        menu.addItem(entry("Eject", #selector(FileCommandActions.ejectSelection(_:)), ""))
        menu.addItem(.separator())

        menu.addItem(entry("Move to Trash", #selector(FileCommandActions.trashSelection(_:)), "\u{8}", [.command]))
        menu.addItem(entry("Delete Immediately…", #selector(FileCommandActions.deleteSelection(_:)), "\u{8}", [.command, .option]))
        menu.addItem(.separator())

        menu.addItem(entry("Get Info", #selector(FileCommandActions.getInfo(_:)), "i"))
        menu.addItem(entry("Change Attributes…", #selector(FileCommandActions.changeAttributes(_:)), ""))
        let tags = NSMenuItem(title: "Tags", action: nil, keyEquivalent: "")
        let tagMenu = NSMenu(title: "Tags")
        for tag in FinderTags.standard {
            let option = entry(tag.name, #selector(FileCommandActions.tagSelection(_:)), "")
            option.representedObject = tag.name
            option.image = TagStyle.swatch(for: tag.name)
            tagMenu.addItem(option)
        }
        tagMenu.addItem(.separator())
        tagMenu.addItem(entry("Clear Tags", #selector(FileCommandActions.clearTags(_:)), ""))
        tags.submenu = tagMenu
        menu.addItem(tags)
        menu.addItem(entry("Reveal in Finder", #selector(FileCommandActions.revealInFinder(_:)), "r", [.command, .shift]))
        menu.addItem(.separator())

        menu.addItem(entry("Close Tab", #selector(FileCommandActions.closeTab(_:)), "w"))
        menu.addItem(entry("Reopen Closed Tab", #selector(FileCommandActions.reopenClosedTab(_:)), "t", [.command, .shift]))
        menu.addItem(entry("Close Window", #selector(NSWindow.performClose(_:)), "w", [.command, .shift]))

        item.submenu = menu
        return item
    }

    private static func editMenu() -> NSMenuItem {
        let item = NSMenuItem()
        let menu = NSMenu(title: "Edit")

        menu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        menu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        menu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        menu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        menu.addItem(entry("Paste Into Folder", #selector(FileCommandActions.pasteIntoFolder(_:)), ""))
        menu.addItem(.separator())
        menu.addItem(entry("Select All", #selector(FileCommandActions.selectAll(_:)), "a"))
        menu.addItem(entry("Invert Selection", #selector(FileCommandActions.invertSelection(_:)), "a", [.command, .option]))
        menu.addItem(entry("Select by Pattern…", #selector(FileCommandActions.selectByPattern(_:)), "=", [.option]))
        menu.addItem(entry("Deselect by Pattern…", #selector(FileCommandActions.deselectByPattern(_:)), "-", [.option]))
        menu.addItem(entry("Selection to Checkboxes", #selector(FileCommandActions.selectionToCheckboxes(_:)), ""))
        menu.addItem(entry("Checkboxes to Selection", #selector(FileCommandActions.checkboxesToSelection(_:)), ""))
        menu.addItem(.separator())
        menu.addItem(entry("Select Items Missing from Other Pane", #selector(FileCommandActions.selectUnmatched(_:)), ""))
        menu.addItem(entry("Select Items Newer than Other Pane", #selector(FileCommandActions.selectNewer(_:)), ""))
        menu.addItem(entry("Select Duplicate Files", #selector(FileCommandActions.selectDuplicates(_:)), ""))
        menu.addItem(entry("Select Items Different from Other Pane", #selector(FileCommandActions.selectDifferent(_:)), ""))
        menu.addItem(.separator())
        menu.addItem(entry("Copy to Clipboard as Paths", #selector(FileCommandActions.copyPath(_:)), "c", [.command, .option]))
        menu.addItem(entry("Move to Folder…", #selector(FileCommandActions.moveToFolder(_:)), "m", [.command, .shift]))

        item.submenu = menu
        return item
    }

    private static func viewMenu() -> NSMenuItem {
        let item = NSMenuItem()
        let menu = NSMenu(title: "View")

        menu.addItem(entry("Details", #selector(FileCommandActions.viewDetails(_:)), "1"))
        menu.addItem(entry("List", #selector(FileCommandActions.viewList(_:)), "2"))
        menu.addItem(entry("Icons", #selector(FileCommandActions.viewIcons(_:)), "3"))
        menu.addItem(entry("Columns", #selector(FileCommandActions.viewColumns(_:)), "4"))
        menu.addItem(entry("Thumbnails", #selector(FileCommandActions.viewThumbnails(_:)), "3", [.command, .control]))
        menu.addItem(entry("Larger Thumbnails", #selector(FileCommandActions.largerThumbnails(_:)), "=", [.command, .control]))
        menu.addItem(entry("Smaller Thumbnails", #selector(FileCommandActions.smallerThumbnails(_:)), "-", [.command, .control]))
        menu.addItem(.separator())

        menu.addItem(entry("Sort by Name", #selector(FileCommandActions.sortByName(_:)), "1", [.command, .option]))
        menu.addItem(entry("Sort by Extension", #selector(FileCommandActions.sortByExtension(_:)), "2", [.command, .option]))
        menu.addItem(entry("Sort by Size", #selector(FileCommandActions.sortBySize(_:)), "3", [.command, .option]))
        menu.addItem(entry("Sort by Date Modified", #selector(FileCommandActions.sortByDate(_:)), "4", [.command, .option]))
        menu.addItem(entry("Sort by Kind", #selector(FileCommandActions.sortByKind(_:)), "5", [.command, .option]))
        menu.addItem(entry("Reverse Sort Order", #selector(FileCommandActions.reverseSort(_:)), ""))
        let group = NSMenuItem(title: "Group By", action: nil, keyEquivalent: "")
        let groupMenu = NSMenu(title: "Group By")
        for key in GroupKey.allCases {
            let option = entry(key.displayName, #selector(FileCommandActions.groupBy(_:)), "")
            option.representedObject = key.rawValue
            groupMenu.addItem(option)
        }
        groupMenu.addItem(.separator())
        groupMenu.addItem(entry("Folders in Their Own Group", #selector(FileCommandActions.groupFolders(_:)), ""))
        groupMenu.addItem(entry("Collapse All Groups", #selector(FileCommandActions.collapseGroups(_:)), ""))
        groupMenu.addItem(entry("Expand All Groups", #selector(FileCommandActions.expandGroups(_:)), ""))
        groupMenu.addItem(.separator())
        groupMenu.addItem(entry("No Grouping", #selector(FileCommandActions.groupOff(_:)), ""))
        group.submenu = groupMenu
        menu.addItem(group)
        menu.addItem(.separator())

        menu.addItem(entry("Show Hidden Files", #selector(FileCommandActions.toggleHidden(_:)), "h", [.command, .shift]))
        menu.addItem(entry("Checkbox Mode", #selector(FileCommandActions.toggleCheckboxMode(_:)), "c", [.command, .option, .shift]))
        menu.addItem(entry("Show Everything", #selector(FileCommandActions.toggleShowEverything(_:)), "e", [.command, .option]))
        menu.addItem(entry("Format Lock", #selector(FileCommandActions.toggleFormatLock(_:)), ""))
        menu.addItem(entry("Folder Format…", #selector(FileCommandActions.showFolderFormat(_:)), "j"))
        let flat = NSMenuItem(title: "Flat View", action: nil, keyEquivalent: "")
        let flatMenu = NSMenu(title: "Flat View")
        for mode in FlatView.allCases {
            let option = entry(mode.title, #selector(FileCommandActions.setFlatView(_:)), "")
            option.representedObject = mode.rawValue
            flatMenu.addItem(option)
        }
        flatMenu.addItem(.separator())
        flatMenu.addItem(entry("Cycle Flat View", #selector(FileCommandActions.cycleFlatView(_:)), "f", [.command, .option]))
        flat.submenu = flatMenu
        menu.addItem(flat)
        menu.addItem(entry("Refresh", #selector(FileCommandActions.refresh(_:)), "r"))
        menu.addItem(.separator())

        menu.addItem(entry("Zoom In", #selector(FileCommandActions.zoomIn(_:)), "="))
        menu.addItem(entry("Zoom Out", #selector(FileCommandActions.zoomOut(_:)), "-"))
        menu.addItem(entry("Actual Size", #selector(FileCommandActions.zoomReset(_:)), "0"))
        menu.addItem(.separator())

        menu.addItem(entry("Show Sidebar", #selector(FileCommandActions.toggleSidebar(_:)), "s", [.command, .option]))
        menu.addItem(entry("Show Viewer Pane", #selector(FileCommandActions.toggleViewerPane(_:)), "v", [.command, .option]))
        menu.addItem(entry("Customize Toolbar…", #selector(FileCommandActions.customizeToolbar(_:)), ""))
        menu.addItem(entry("Dual Pane", #selector(MainWindowController.toggleDualPane(_:)), ""))
        menu.addItem(entry("Navigation Lock", #selector(MainWindowController.toggleNavigationLock(_:)), ""))
        menu.addItem(entry("Focus Filter Field", #selector(FileCommandActions.focusFilter(_:)), "f", [.command, .shift]))
        menu.addItem(.separator())
        let fullScreen = menu.addItem(withTitle: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
        fullScreen.keyEquivalentModifierMask = [.command, .control]

        item.submenu = menu
        return item
    }

    private static func goMenu() -> NSMenuItem {
        let item = NSMenuItem()
        let menu = NSMenu(title: "Go")

        menu.addItem(entry("Back", #selector(FileCommandActions.goBack(_:)), "["))
        menu.addItem(entry("Forward", #selector(FileCommandActions.goForward(_:)), "]"))
        menu.addItem(entry("Enclosing Folder", #selector(FileCommandActions.goUp(_:)), "\u{1b}", [.command]))
        menu.addItem(.separator())

        menu.addItem(entry("Home", #selector(FileCommandActions.goHome(_:)), "h", [.command, .shift, .option]))
        menu.addItem(entry("Desktop", #selector(FileCommandActions.goDesktop(_:)), "d", [.command, .shift, .option]))
        menu.addItem(entry("Downloads", #selector(FileCommandActions.goDownloads(_:)), "l", [.command, .shift, .option]))
        menu.addItem(entry("Applications", #selector(FileCommandActions.goApplications(_:)), "a", [.command, .shift, .option]))
        menu.addItem(.separator())

        menu.addItem(entry("Go to Folder…", #selector(FileCommandActions.goToFolder(_:)), "g", [.command, .shift]))
        menu.addItem(entry("Edit Location", #selector(FileCommandActions.focusLocation(_:)), "l"))
        menu.addItem(entry("Save Quick Location…", #selector(FileCommandActions.saveQuickGoLocation(_:)), ""))
        menu.addItem(entry("Connect to Server…", #selector(FileCommandActions.connectToServer(_:)), "k"))
        menu.addItem(entry("Disconnect from Server", #selector(FileCommandActions.disconnectFromServer(_:)), ""))
        let recent = NSMenuItem(title: "Recent Folders", action: nil, keyEquivalent: "")
        let recentMenu = NSMenu(title: "Recent Folders")
        recentMenu.delegate = recentMenuDelegate
        recent.submenu = recentMenu
        menu.addItem(recent)
        menu.addItem(entry("Swap Panes", #selector(FileCommandActions.swapPanes(_:)), "u", [.command, .shift]))
        menu.addItem(.separator())
        menu.addItem(entry("Copy to Other Pane", #selector(FileCommandActions.copyToOtherPane(_:)), "5"))
        menu.addItem(entry("Move to Other Pane", #selector(FileCommandActions.moveToOtherPane(_:)), "6"))
        menu.addItem(entry("Go to Other Pane", #selector(FileCommandActions.goToOtherPane(_:)), "7"))

        item.submenu = menu
        return item
    }

    private static func commandsMenu() -> NSMenuItem {
        let item = NSMenuItem()
        let menu = NSMenu(title: "Tools")

        menu.addItem(entry("Command Palette…", #selector(FileCommandActions.showCommandPalette(_:)), "p", [.command, .shift]))
        menu.addItem(entry("Run Function…", #selector(FileCommandActions.runFunction(_:)), "l", [.command, .shift]))
        menu.addItem(.separator())
        menu.addItem(entry("Find Files…", #selector(FileCommandActions.findFiles(_:)), "f"))
        menu.addItem(entry("Synchronize…", #selector(FileCommandActions.synchronize(_:)), ""))
        menu.addItem(entry("Filter Selection", #selector(FileCommandActions.filterSelection(_:)), ""))
        menu.addItem(entry("Toggle Folder Sizes", #selector(FileCommandActions.toggleFolderSizes(_:)), ""))
        menu.addItem(.separator())
        menu.addItem(entry("Open in Terminal", #selector(FileCommandActions.openInTerminal(_:)), "t", [.command, .option]))

        item.submenu = menu
        return item
    }

    private static func windowMenu() -> NSMenuItem {
        let item = NSMenuItem()
        let menu = NSMenu(title: "Window")
        menu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        menu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(entry("Debug Log", #selector(AppDelegate.showDebugLog(_:)), "l", [.command, .option]))
        menu.addItem(.separator())
        menu.addItem(withTitle: "Bring All to Front", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        item.submenu = menu
        NSApp.windowsMenu = menu
        return item
    }

    // MARK: - Helpers

    private static func entry(_ title: String,
                              _ action: Selector,
                              _ key: String,
                              _ modifiers: NSEvent.ModifierFlags = [.command]) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        return item
    }
}

/// Rebuilds the Go ▸ Recent Folders menu from preferences each time it opens.
final class RecentFoldersMenuDelegate: NSObject, NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let folders = Preferences.shared.recentFolders
        if folders.isEmpty {
            let empty = NSMenuItem(title: "No Recent Folders", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
            return
        }
        for path in folders {
            let title = (path as NSString).abbreviatingWithTildeInPath
            let item = NSMenuItem(title: title, action: #selector(FileCommandActions.openRecentFolder(_:)), keyEquivalent: "")
            item.target = nil
            item.representedObject = path
            item.toolTip = path
            item.image = Symbol.image("folder", size: 14)
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let clear = NSMenuItem(title: "Clear Menu", action: #selector(FileCommandActions.clearRecentFolders(_:)), keyEquivalent: "")
        clear.target = nil
        menu.addItem(clear)
    }
}
