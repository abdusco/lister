import AppKit
import ListerCore

extension SelfTest {
    /// Viewer pane: hidden by default, toggled from the View menu, and its
    /// visibility and width are saved.
    static func verifyViewerPane(_ controller: MainWindowController) {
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

        let toggle = #selector(FileCommandActions.toggleViewerPane(_:))
        check(menuItem(toggle) != nil, "viewer pane is in the View menu")
        check(!controller.isViewerPaneVisible && !Preferences.shared.viewerPaneVisible,
              "the viewer pane starts hidden")

        controller.toggleViewerPane(nil)
        settle()
        check(controller.isViewerPaneVisible && Preferences.shared.viewerPaneVisible,
              "toggling shows the viewer pane and saves it")
        let width = Double(controller.viewerPaneWidth)
        check(MainWindowController.viewerPaneWidthRange.contains(controller.viewerPaneWidth),
              "the viewer pane's width is within its range")
        check(abs(width - Preferences.shared.viewerPaneWidth) < 2,
              "the viewer pane opens at its saved width")

        controller.toggleViewerPane(nil)
        settle()
        check(!controller.isViewerPaneVisible && !Preferences.shared.viewerPaneVisible,
              "toggling again hides the viewer pane and saves it")

        print(failed ? "FAIL\tviewer pane" : "ok\tviewer pane checks passed")
    }
}
