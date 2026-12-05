import AppKit
import ListerCore

extension SelfTest {
    /// Open With: the context menu lists apps with the default first, and
    /// holding Option turns it into Open by Default With. Only the menu is
    /// checked; the system's default apps are never changed. Run in a folder
    /// holding `note.txt`.
    static func verifyOpenWith(_ controller: MainWindowController) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.6))
        var failed = false
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "ok" : "FAIL")\topenWith: \(message)")
            if !condition { failed = true }
        }
        let pane = controller.activePaneRef
        guard let item = pane.allItems.first(where: { $0.name == "note.txt" }) else {
            print("FAIL\topenWith: the fixture file is listed")
            exit(1)
        }
        let menu = ContextMenuBuilder.build(hasSelection: true, items: [item]) { _ in }
        let open = menu.items.first { $0.title == "Open With" }
        let always = menu.items.first { $0.title == "Open by Default With" }
        check(open?.submenu != nil && !(open?.isAlternate ?? true), "Open With is a submenu")
        if let sub = open?.submenu { sub.delegate?.menuNeedsUpdate?(sub) }
        check(open?.submenu?.items.first?.title.hasSuffix("(default)") == true, "the default app comes first")
        check(open?.submenu?.items.last?.title == "Other…", "Other… chooses any app")
        check(always?.isAlternate == true && always?.keyEquivalentModifierMask == .option, "Option turns it into Open by Default With")
        MenuIcons.apply(to: menu)
        check(open?.image != nil && always?.image != nil, "both titles keep the Open With icon")
        if let index = open.flatMap(menu.items.firstIndex(of:)) {
            check(menu.items.indices.contains(index + 1) && menu.items[index + 1] === always, "the alternate sits right after Open With")
        }
        if let sub = always?.submenu { sub.delegate?.menuNeedsUpdate?(sub) }
        check(always?.submenu?.items.first?.title.hasPrefix("For all ") == true, "the default submenu names the file type")
        check(always?.submenu?.items.contains { $0.state == NSControl.StateValue.on } == true, "the current default is ticked")

        let folderOnly = pane.allItems.first { $0.isDirectory }
        if let folderOnly {
            let folderMenu = ContextMenuBuilder.build(hasSelection: true, items: [folderOnly]) { _ in }
            check(!folderMenu.items.contains { $0.title.hasPrefix("Open With") || $0.title.hasPrefix("Open by Default") },
                  "folders have no Open With")
        }
        if failed { exit(1) }
    }
}
