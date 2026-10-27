import AppKit
import ListerCore

extension SelfTest {
    static func verifyCommandPalette(_ controller: MainWindowController) {
        var failed = false
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "ok" : "FAIL")\t\(message)")
            if !condition { failed = true }
        }

        if NSApp.mainMenu == nil { AppMenu.install() }

        let tools = NSApp.mainMenu?.items.first { $0.submenu?.title == "Tools" }?.submenu
        let paletteItem = tools?.items.first { $0.title == "Command Palette…" }
        check(paletteItem?.action == #selector(FileCommandActions.showCommandPalette(_:)),
              "Tools has a Command Palette command")
        check(paletteItem?.keyEquivalent == "p"
              && paletteItem?.keyEquivalentModifierMask.contains(.command) == true
              && paletteItem?.keyEquivalentModifierMask.contains(.shift) == true,
              "Command Palette uses Shift-Command-P")

        let entries = CommandCatalog.build(for: controller)
        func entry(_ title: String, detail contains: String? = nil) -> CommandPaletteEntry? {
            entries.first {
                $0.title == title && (contains == nil || $0.detail.contains(contains!))
            }
        }

        check(entries.count > 40, "the palette indexes the whole menu (\(entries.count) commands)")
        check(entry("New Folder", detail: "File") != nil, "a file command is in the palette")
        check(entry("Checkbox Mode", detail: "View") != nil, "a view command is in the palette")
        check(entry("Name", detail: "Group By") != nil, "a submenu command is in the palette")
        check(entry("Next Tab", detail: "File Display") != nil, "a file-display-only command is in the palette")
        check(!entries.contains { $0.id.contains("showCommandPalette:") },
              "the palette does not list itself")
        check(entry("New Folder")?.shortcut == "⇧⌘N", "the palette shows the command key")
        check(entry("Refresh")?.shortcut == "⌘R", "the palette shows a plain Command key")

        let palette = CommandPalette(controller: controller)
        _ = palette.view
        palette.setQueryForTesting("nf")
        check(palette.selectedTitleForTesting == "New Folder",
              "fuzzy initials select New Folder")
        palette.setQueryForTesting("group by name")
        check(palette.selectedTitleForTesting == "Name",
              "the menu path is searchable too")
        palette.setQueryForTesting("recycle bin")
        check(palette.selectedTitleForTesting == "Move to Trash",
              "common alternate words reach the command")
        palette.setQueryForTesting("zzzz")
        check(palette.visibleTitlesForTesting.isEmpty, "a query with no match shows no commands")

        let savedUsage = Preferences.shared.commandUsage
        defer { Preferences.shared.commandUsage = savedUsage }
        var usage = CommandUsageBook()
        let now = Date()
        for _ in 0..<8 { usage.record("refresh:", at: now) }
        Preferences.shared.commandUsage = usage
        palette.setQueryForTesting("re")
        check(palette.selectedTitleForTesting == "Refresh",
              "frequently used commands rank ahead of equal matches")
        palette.setQueryForTesting("")
        check(palette.selectedTitleForTesting == "Refresh",
              "an empty search starts with the most-used command")

        if let refresh = entry("Refresh") {
            check(refresh.run(controller), "a palette command runs through the responder chain")
        } else {
            check(false, "the Refresh command is available")
        }

        CommandPalette.present(for: controller)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
        if let sheet = controller.window?.attachedSheet,
           let palette = sheet.contentViewController as? CommandPalette {
            check(true, "the palette opens as a sheet")
            check(sheet.firstResponder is NSTextView, "the search field takes keyboard focus")
            palette.setQueryForTesting("")
            for _ in 0..<100 { palette.moveSelectionForTesting(by: 1) }
            check(palette.selectedRowIsVisibleForTesting,
                  "holding Down keeps the highlight in view")
            for _ in 0..<100 { palette.moveSelectionForTesting(by: -1) }
            check(palette.selectedRowIsVisibleForTesting,
                  "holding Up keeps the highlight in view")
            sheet.sheetParent?.endSheet(sheet)
        } else {
            check(false, "the palette opens as a sheet")
        }

        // The sheet gives key focus back to the file display while it closes,
        // so a held arrow key can move the selection before the command runs.
        // The command must still act on the file that was selected when it was
        // chosen.
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("palette-tag-\(UUID().uuidString)")
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        fm.createFile(atPath: root.appendingPathComponent("one.txt").path, contents: Data("one".utf8))
        fm.createFile(atPath: root.appendingPathComponent("two.txt").path, contents: Data("two".utf8))
        defer { try? fm.removeItem(at: root) }

        let pane = controller.activePaneRef
        pane.navigate(to: root)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.6))
        func select(_ name: String) {
            pane.selectRows(IndexSet(integer: pane.allItems.firstIndex { $0.name == name } ?? 0))
        }
        func tags(_ name: String) -> [String] {
            pane.allItems.first { $0.name == name }?.tags ?? []
        }

        select("one.txt")
        CommandPalette.present(for: controller)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
        if let sheet = controller.window?.attachedSheet,
           let palette = sheet.contentViewController as? CommandPalette {
            palette.setQueryForTesting("red")
            check(palette.selectedTitleForTesting == "Red", "the palette finds the Red tag")
            palette.runSelectedForTesting()
            // The arrow key that lands before the queued command runs.
            select("two.txt")
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.8))
            check(tags("one.txt") == ["Red"],
                  "the palette tags the file that was selected when it was chosen")
            check(tags("two.txt").isEmpty,
                  "a key press while the palette closes does not retarget the tag")
            check(pane.selectedItems.map(\.name) == ["two.txt"],
                  "tagging leaves the selection where it has moved to")
        } else {
            check(false, "the palette opens as a sheet")
        }

        if failed { exit(1) }
    }
}
