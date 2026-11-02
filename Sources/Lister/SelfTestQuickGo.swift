import AppKit
import ListerCore

extension SelfTest {
    static func verifyQuickGo(_ controller: MainWindowController) {
        var failed = false
        func check(_ value: Bool, _ message: String) {
            print("\(value ? "ok" : "FAIL")\tquick go: \(message)")
            if !value { failed = true }
        }
        func wait(_ condition: () -> Bool) {
            let deadline = Date().addingTimeInterval(3)
            while !condition() && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
        }
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("lister-quickgo-\(UUID().uuidString)")
        let folder = root.appendingPathComponent("Project")
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let prefs = Preferences.shared
        let saved = prefs.quickGoLocations
        let favourites = prefs.favourites
        let show = prefs.quickGoShowsFavourites
        defer { prefs.quickGoLocations = saved; prefs.favourites = favourites; prefs.quickGoShowsFavourites = show }
        prefs.quickGoLocations = [QuickGoLocation(name: "Project", path: folder.path, alias: "work")]
        prefs.favourites = [root.path]
        prefs.quickGoShowsFavourites = true
        let pane = controller.activePaneRef
        let bar = pane.pathBar
        controller.focusLocation(nil)
        check(bar.quickGoEditingForTesting, "Cmd-L action opens editor")
        check(bar.quickGoFocusedForTesting, "editor receives keyboard focus")
        if NSApp.mainMenu == nil { AppMenu.install() }
        let key = HotkeyRegistry.shared.commands.first { $0.id == "focusLocation:" }
        check(key?.defaults.contains(KeyChord("l", command: true)) == true, "Cmd-L is bound to Edit Location")
        bar.quickGoSetTextForTesting("@")
        check(bar.quickGoChoicesForTesting.contains(folder.path) && bar.quickGoChoicesForTesting.contains(root.path), "saved locations and favourites are suggested")
        check(bar.quickGoPanelVisibleForTesting && bar.quickGoPanelAlignedForTesting, "suggestions align below the path field")
        if let path = ProcessInfo.processInfo.environment["LISTER_QUICKGO_SNAPSHOT"] { bar.quickGoSnapshotForTesting(to: path) }
        if let path = ProcessInfo.processInfo.environment["LISTER_QUICKGO_SCREENSHOT"],
           let window = controller.window {
            bar.quickGoCommandForTesting(#selector(NSResponder.cancelOperation(_:)))
            controller.goToOtherPane(nil)
            let rightBar = controller.activePaneRef.pathBar
            rightBar.beginEditing(initial: "@")
            RunLoop.main.run(until: Date().addingTimeInterval(0.5))
            check(rightBar.quickGoPanelVisibleForTesting && rightBar.quickGoPanelAlignedForTesting, "right pane suggestions align below its path field")
            if let view = window.contentView?.superview,
               let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                if let data = rep.representation(using: .png, properties: [:]) { try? data.write(to: URL(fileURLWithPath: path)) }
            }
            rightBar.quickGoSnapshotForTesting(to: path + ".popover.png")
            rightBar.quickGoCommandForTesting(#selector(NSResponder.cancelOperation(_:)))
            controller.goToOtherPane(nil)
            bar.beginEditing(initial: "@")
        }
        prefs.quickGoShowsFavourites = false
        bar.quickGoSetTextForTesting("@")
        check(!bar.quickGoChoicesForTesting.contains(root.path), "favourites can be hidden")
        check(bar.quickGoPanelVisibleForTesting, "updating suggestions keeps the panel open")
        prefs.quickGoLocations = (0..<15).map { QuickGoLocation(name: "Folder \($0)", path: root.path, alias: "folder\($0)") }
        bar.quickGoSetTextForTesting("@")
        for _ in 0..<13 { bar.quickGoCommandForTesting(#selector(NSResponder.moveDown(_:))) }
        check(bar.quickGoSelectionVisibleForTesting, "keyboard selection scrolls into view")
        prefs.quickGoLocations = [QuickGoLocation(name: "Project", path: folder.path, alias: "work")]
        bar.quickGoSetTextForTesting("@project")
        check(bar.quickGoChoicesForTesting.contains(folder.path), "saved location names are searchable")
        check(bar.quickGoSelectedPathForTesting == folder.path, "a single saved location is selected")
        prefs.quickGoLocations.append(QuickGoLocation(name: "Project archive", path: root.path, alias: "work-archive"))
        bar.quickGoSetTextForTesting("@work")
        check(bar.quickGoChoicesForTesting.count == 2 && bar.quickGoSelectedPathForTesting == folder.path, "an exact alias is selected among multiple matches")
        bar.quickGoSetTextForTesting("@project")
        bar.quickGoCommandForTesting(#selector(NSResponder.moveDown(_:)))
        bar.quickGoCommandForTesting(#selector(NSResponder.moveUp(_:)))
        bar.quickGoCommandForTesting(#selector(NSResponder.insertTab(_:)))
        check(bar.quickGoTextForTesting == folder.path, "arrow and Tab insert the selected suggestion")
        bar.quickGoSetTextForTesting(root.path + "/Pro")
        wait { bar.quickGoChoicesForTesting.contains(folder.path + "/") }
        check(bar.quickGoChoicesForTesting.contains(folder.path + "/"), "local completion finds folders")
        check(bar.quickGoSelectedPathForTesting == folder.path + "/", "a single folder match is selected")
        bar.quickGoCommandForTesting(#selector(NSResponder.insertTab(_:)))
        check(bar.quickGoTextForTesting == folder.path + "/", "Tab completes one match")
        bar.quickGoSetTextForTesting("@missing")
        bar.quickGoCommandForTesting(#selector(NSResponder.insertNewline(_:)))
        check(bar.quickGoEditingForTesting && bar.quickGoProblemForTesting == "Unknown alias", "unknown alias leaves editor open")
        bar.quickGoSetTextForTesting("@work")
        bar.quickGoCommandForTesting(#selector(NSResponder.insertNewline(_:)))
        wait { !bar.quickGoEditingForTesting }
        check(!bar.quickGoEditingForTesting && pane.directoryURL.path == folder.path, "Return navigates to alias")
        bar.beginEditing(initial: "/")
        bar.quickGoCommandForTesting(#selector(NSResponder.cancelOperation(_:)))
        check(!bar.quickGoEditingForTesting && pane.directoryURL.path == folder.path, "Escape cancels without navigation")
        controller.goToFolder(nil)
        check(bar.quickGoEditingForTesting && bar.quickGoFocusedForTesting, "Shift-Cmd-G action focuses the same editor")
        bar.quickGoCommandForTesting(#selector(NSResponder.cancelOperation(_:)))
        if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                        windowNumber: pane.view.window?.windowNumber ?? 0, context: nil,
                                        characters: "/", charactersIgnoringModifiers: "/", isARepeat: false, keyCode: 44) {
            check(PaneKeys.handle(event) && bar.quickGoTextForTesting == "/", "slash opens the path editor")
            bar.quickGoCommandForTesting(#selector(NSResponder.cancelOperation(_:)))
        } else { check(false, "slash key event can be created") }
        let settings = FavouritesSettingsViewController()
        let testWindow = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 700, height: 760), styleMask: [.titled], backing: .buffered, defer: false)
        testWindow.contentViewController = settings
        testWindow.makeKeyAndOrderFront(nil)
        defer { testWindow.close() }
        let locations = settings.quickLocations
        let beforeSave = prefs.quickGoLocations.count
        let row = locations.add(url: root)
        check(prefs.quickGoLocations.count == beforeSave + 1, "adding a quick location saves it")
        check(locations.update(row: row, column: "alias", value: "@saved") && prefs.quickGoLocations[row].alias == "saved", "an alias can be edited inline")
        check(!locations.update(row: row, column: "alias", value: "WORK") && prefs.quickGoLocations[row].alias == "saved", "duplicate aliases are rejected")
        check(locations.update(row: row, column: "path", value: folder.path) && prefs.quickGoLocations[row].path == folder.path, "a folder can be edited inline")
        check(!locations.update(row: row, column: "path", value: "sftp://example.com/") && prefs.quickGoLocations[row].path == folder.path, "remote paths are rejected")
        settings.view.layoutSubtreeIfNeeded()
        if let path = ProcessInfo.processInfo.environment["LISTER_QUICKGO_SETTINGS_SHOT"],
           let rep = settings.view.bitmapImageRepForCachingDisplay(in: settings.view.bounds) {
            settings.view.cacheDisplay(in: settings.view.bounds, to: rep)
            if let data = rep.representation(using: .png, properties: [:]) { try? data.write(to: URL(fileURLWithPath: path)) }
        }
        let aliasField = locations.editCellForTesting(row: row, column: 1)
        check(aliasField?.currentEditor() != nil, "the alias cell opens a field editor")
        aliasField?.currentEditor()?.string = "@renamed"
        testWindow.makeFirstResponder(nil)
        check(prefs.quickGoLocations[row].alias == "renamed", "editing the alias cell persists its value")
        let pathField = locations.editCellForTesting(row: row, column: 2)
        check(pathField?.currentEditor() != nil, "the folder cell opens a field editor")
        pathField?.currentEditor()?.string = root.path
        testWindow.makeFirstResponder(nil)
        check(prefs.quickGoLocations[row].path == root.path, "editing the folder cell persists its value")
        // Check the actual Settings window's page width, not a standalone
        // page view: the two can lay out differently at wider sizes.
        let fullSettings = PreferencesWindow()
        if let window = fullSettings.window, let index = PreferencesWindow.tabs.firstIndex(where: { $0.id == "favourites" }) {
            window.setFrameOrigin(NSPoint(x: -4000, y: -4000))
            window.orderFront(nil)
            defer { window.close() }
            for (width, suffix) in [(940.0, "normal")] {
                var frame = window.frame
                frame.size.width = width
                window.setFrame(frame, display: true)
                RunLoop.main.run(until: Date().addingTimeInterval(0.15))
                fullSettings.selectPage(index)
                window.layoutIfNeeded()
                window.contentView?.layoutSubtreeIfNeeded()
                check(abs(window.contentView!.bounds.width - width) < 1, "settings window is \(suffix) width (content \(Int(window.contentView!.bounds.width)), frame \(Int(window.frame.width)))")
                if let page = fullSettings.viewController(for: "favourites") as? FavouritesSettingsViewController {
                    check(page.quickLocationsAlignedForTesting, "settings sections align at \(suffix) width")
                    check(page.quickLocationsVisibleForTesting, "quick locations fit at \(suffix) width")
                    check(page.quickLocationsSpacingForTesting >= 17, "settings sections have standard spacing")
                } else { check(false, "favourites settings page exists") }
                if let prefix = ProcessInfo.processInfo.environment["LISTER_QUICKGO_WINDOW_SHOT"],
                   let frame = window.contentView?.superview,
                   let rep = frame.bitmapImageRepForCachingDisplay(in: frame.bounds) {
                    frame.cacheDisplay(in: frame.bounds, to: rep)
                    if let data = rep.representation(using: .png, properties: [:]) {
                        try? data.write(to: URL(fileURLWithPath: "\(prefix)-\(suffix).png"))
                    }
                }
            }
        } else { check(false, "settings window exists") }
        if failed { exit(1) }
        print("ok\tquick go checks passed")
    }
}
