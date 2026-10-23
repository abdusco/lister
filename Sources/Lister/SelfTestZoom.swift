import AppKit
import ListerCore

extension SelfTest {
    /// Display zoom: ⌘= / ⌘- / ⌘0 scale the file display, and ⌥= / ⌥- are
    /// Select and Deselect by Pattern. Run in a folder with `fresh.txt`.
    static func verifyZoom(_ controller: MainWindowController) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
        var failed = false
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "ok" : "FAIL")\t\(message)")
            if !condition { failed = true }
        }
        func settle() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3)) }
        if NSApp.mainMenu == nil { AppMenu.install() }
        func menuItem(_ action: Selector) -> NSMenuItem? {
            func search(_ menu: NSMenu) -> NSMenuItem? {
                for item in menu.items {
                    if item.action == action { return item }
                    if let sub = item.submenu, let found = search(sub) { return found }
                }
                return nil
            }
            return NSApp.mainMenu.flatMap(search)
        }
        func bound(_ action: Selector, _ key: String, _ modifiers: NSEvent.ModifierFlags) -> Bool {
            guard let item = menuItem(action) else { print("note\tno menu item for \(action)"); return false }
            if item.keyEquivalent != key || item.keyEquivalentModifierMask != modifiers {
                print("note\t\(action) is \(item.keyEquivalentModifierMask.rawValue) \(item.keyEquivalent)")
            }
            return item.keyEquivalent == key && item.keyEquivalentModifierMask == modifiers
        }

        check(bound(#selector(FileCommandActions.zoomIn(_:)), "=", [.command])
              && bound(#selector(FileCommandActions.zoomOut(_:)), "-", [.command])
              && bound(#selector(FileCommandActions.zoomReset(_:)), "0", [.command]),
              "zoom is on ⌘= ⌘- ⌘0")
        check(bound(#selector(FileCommandActions.selectByPattern(_:)), "=", [.option])
              && bound(#selector(FileCommandActions.deselectByPattern(_:)), "-", [.option]),
              "select and deselect by pattern are on ⌥= ⌥-")

        let details = controller.activePaneRef.detailsView!
        let baseHeight = details.rowHeightForTesting
        let baseFont = details.labelAppearance(named: "fresh.txt")?.cell.nameFontForTesting?.pointSize ?? 0

        controller.zoomIn(nil)
        controller.zoomIn(nil)
        settle()
        check(Preferences.shared.displayZoom == 1.25, "zoom in steps the saved zoom")
        check(details.rowHeightForTesting > baseHeight, "zooming in makes rows taller")
        let zoomedFont = details.labelAppearance(named: "fresh.txt")?.cell.nameFontForTesting?.pointSize ?? 0
        check(zoomedFont > baseFont, "zooming in makes names larger")

        controller.zoomOut(nil)
        settle()
        check(Preferences.shared.displayZoom == 1.125, "zoom out steps back")

        controller.zoomReset(nil)
        settle()
        check(Preferences.shared.displayZoom == 1 && details.rowHeightForTesting == baseHeight,
              "actual size restores the standard rows")
        if failed { exit(1) }
    }
}
