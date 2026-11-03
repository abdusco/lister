import AppKit
import ListerCore

extension SelfTest {
    /// Folder Format (⌘J): the panel changes the active pane at once, and a
    /// format can be saved for a folder and its sub-folders, made the default,
    /// and reset. Run in a folder holding `Saved/Deep`, `Other` and `Plain`.
    static func verifyFolderFormat(_ controller: MainWindowController) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
        var failed = false
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "ok" : "FAIL")\tformat: \(message)")
            if !condition { failed = true }
        }
        func settle() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3)) }
        if NSApp.mainMenu == nil { AppMenu.install() }
        func menuItem(_ menu: NSMenu) -> NSMenuItem? {
            for item in menu.items {
                if item.action == #selector(FileCommandActions.showFolderFormat(_:)) { return item }
                if let sub = item.submenu, let found = menuItem(sub) { return found }
            }
            return nil
        }
        let item = NSApp.mainMenu.flatMap(menuItem)
        check(item?.keyEquivalent == "j" && item?.keyEquivalentModifierMask == [.command], "Folder Format is on ⌘J")

        let pane = controller.activePaneRef
        let root = pane.currentURL
        let saved = root.appendingPathComponent("Saved")
        let deep = saved.appendingPathComponent("Deep")
        let other = root.appendingPathComponent("Other")
        let plain = root.appendingPathComponent("Plain")
        let panel = controller.folderFormat

        pane.setViewMode(.details)
        controller.showFolderFormat(nil)
        settle()
        check(panel.window?.isVisible == true, "⌘J opens the panel")
        if let window = panel.window {
            check(NSApp.activationPolicy() != .prohibited || (window.alphaValue == 0 && !NSScreen.screens.contains { $0.frame.intersects(window.frame) }), "the panel stays off-screen during tests")
        } else { check(false, "the panel stays off-screen during tests") }
        check(panel.viewPopup.titleOfSelectedItem == "Details", "the panel shows the pane's view")

        let long = root.appendingPathComponent(String(repeating: "A very long folder name ", count: 6))
            .appendingPathComponent(String(repeating: "Deeper still ", count: 8))
        try? FileManager.default.createDirectory(at: long, withIntermediateDirectories: true)
        let width = panel.window?.frame.width ?? 0
        pane.navigate(to: long)
        settle()
        panel.window?.contentView?.layoutSubtreeIfNeeded()
        let bounds = panel.window?.contentView?.bounds ?? .zero
        check(panel.window?.frame.width == width
              && bounds.contains(panel.folderLabel.frame) && bounds.contains(panel.pathLabel.frame),
              "a long path truncates instead of widening the panel")
        check(panel.folderLabel.stringValue == long.lastPathComponent && panel.pathLabel.stringValue.hasSuffix(long.lastPathComponent),
              "the title is the folder's name and the subtitle its path")
        if let path = ProcessInfo.processInfo.environment["LISTER_FORMAT_SHOT"],
           let view = panel.window?.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }

        pane.navigate(to: saved)
        settle()
        panel.viewPopup.selectItem(withTitle: "Icons")
        panel.viewChanged(nil)
        check(pane.viewMode == .icons, "choosing a view changes the pane at once")
        panel.sortPopup.selectItem(withTitle: SortKey.size.displayName)
        panel.orderPopup.selectItem(withTitle: "Descending")
        panel.sortChanged(nil)
        check(pane.currentSortOrder.key == .size && !pane.currentSortOrder.ascending, "the sort follows the panel")
        if let tags = panel.columnBoxes[.tags] {
            tags.state = .on
            panel.columnToggled(tags)
        }
        check(pane.detailsView.isColumnVisible(.tags), "ticking a column shows it")
        pane.navigate(to: deep)
        settle()
        pane.goBack()
        settle()
        check(pane.currentURL == saved && pane.detailsView.isColumnVisible(.tags),
              "returning from a sub-folder restores the remembered columns")
        let thumbnailDefault = Preferences.shared.listThumbnails
        check(panel.thumbnails.state == (thumbnailDefault ? .on : .off), "the thumbnails box starts at the Settings default")
        panel.thumbnails.state = thumbnailDefault ? .off : .on
        panel.thumbnailsChanged(nil)
        check(pane.showsRowThumbnails == !thumbnailDefault && pane.detailsView.showsThumbnails == !thumbnailDefault
              && pane.listView.showsThumbnails == !thumbnailDefault, "ticking thumbnails changes this folder's rows")
        check(pane.currentFormat.thumbnails == !thumbnailDefault, "the thumbnails choice is part of the format")
        panel.includeSubfolders.state = .on
        panel.saveForFolder(nil)
        check(Preferences.shared.savedFormats.match(for: deep)?.path == saved.standardizedFileURL.path, "Save for This Folder keeps the format")
        check(Preferences.shared.autoFormats.format(for: saved) == nil, "saving replaces the remembered format")

        pane.navigate(to: other)
        settle()
        pane.setViewMode(.list)
        if let tags = panel.columnBoxes[.tags] {
            tags.state = .off
            panel.columnToggled(tags)
        }
        pane.navigate(to: deep)
        settle()
        check(pane.viewMode == .icons && pane.detailsView.isColumnVisible(.tags), "a sub-folder gets the saved format")
        check(pane.formatSource == .saved(path: saved.standardizedFileURL.path, inherited: true), "the source names the folder it came from")
        check(panel.viewPopup.titleOfSelectedItem == "Icons", "the panel follows navigation")

        pane.navigate(to: root)
        settle()
        pane.setViewMode(.columns)
        let declined = Preferences.shared.defaultFormat
        panel.useAsDefault(nil)
        check(Preferences.shared.defaultFormat == declined, "declining the prompt leaves the default alone")
        pane.saveFormatAsDefault(clearOthers: false)
        check(Preferences.shared.defaultFormat?.viewMode == .columns, "Use as Default saves the format for all folders")
        pane.navigate(to: plain)
        settle()
        check(pane.viewMode == .columns && pane.formatSource == .userDefault, "a folder with no format of its own uses the default")

        pane.navigate(to: other)
        settle()
        check(pane.viewMode == .list, "a remembered format still beats the default")
        panel.resetToDefault(nil)
        check(pane.viewMode == .columns && pane.formatSource == .userDefault, "Reset to Default goes back to the default")
        check(Preferences.shared.autoFormats.format(for: other) == nil, "reset forgets the folder's own format")

        pane.navigate(to: saved)
        settle()
        panel.resetToDefault(nil)
        check(Preferences.shared.savedFormats.count == 0 && pane.viewMode == .columns, "reset removes a saved format too")

        pane.setViewMode(.icons)
        controller.openInNewTab(url: plain)
        settle()
        check(controller.activePaneRef.viewMode == .columns && controller.activePaneRef.formatSource == .userDefault,
              "a new tab shows its folder's format, not the previous tab's")
        controller.openInNewTab(url: saved)
        settle()
        check(controller.activePaneRef.viewMode == .icons, "a new tab shows its folder's remembered format")
        controller.closeCurrentTab()
        controller.closeCurrentTab()
        settle()

        controller.showFolderFormat(nil)
        settle()
        check(panel.window?.isVisible == false, "⌘J again closes the panel")
        if failed { exit(1) }
    }
}
