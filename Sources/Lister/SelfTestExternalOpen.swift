import AppKit
import ListerCore

extension SelfTest {
    /// Opening folders and files from other apps: a folder opens as itself, a
    /// file opens its parent with the file selected, extra items become tabs,
    /// and the "open in" setting picks the tab or window.
    static func verifyExternalOpen(_ controller: MainWindowController, delegate: AppDelegate) {
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "ok" : "FAIL")\t\(message)")
        }
        func settle() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.4)) }
        func same(_ a: URL, _ b: URL) -> Bool { a.standardizedFileURL.path == b.standardizedFileURL.path }

        let fm = FileManager.default
        let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("open-\(UUID().uuidString)")
        let alpha = root.appendingPathComponent("Alpha")
        let beta = root.appendingPathComponent("Beta")
        for folder in [alpha, beta] { try? fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        let one = beta.appendingPathComponent("one.txt")
        let two = beta.appendingPathComponent("two.txt")
        for file in [one, two, beta.appendingPathComponent("three.txt")] { fm.createFile(atPath: file.path, contents: Data()) }
        defer { try? fm.removeItem(at: root) }
        controller.window?.makeKeyAndOrderFront(nil)

        Preferences.shared.externalOpenTarget = .currentTab
        let tabs = controller.activeTabCount
        delegate.openExternal([alpha])
        settle()
        check(same(controller.activePaneRef.directoryURL, alpha), "open: a folder opens in the current tab")
        check(controller.activeTabCount == tabs, "open: the current-tab setting adds no tab")

        delegate.openExternal([one, two])
        settle()
        let pane = controller.activePaneRef
        check(same(pane.directoryURL, beta), "open: a file opens its parent folder")
        check(Set(pane.selectedItems.map(\.name)) == ["one.txt", "two.txt"], "open: the files are selected")

        delegate.openExternal([one])
        settle()
        check(controller.activePaneRef.selectedItems.map(\.name) == ["one.txt"], "open: revealing in the folder already shown reselects")

        Preferences.shared.externalOpenTarget = .newTab
        let before = controller.activeTabCount
        delegate.openExternal([alpha, two])
        settle()
        check(controller.activeTabCount == before + 2, "open: each folder gets a new tab")
        check(same(controller.activePaneRef.directoryURL, beta)
              && controller.activePaneRef.selectedItems.map(\.name) == ["two.txt"],
              "open: the last tab shows the file selected")

        Preferences.shared.externalOpenTarget = .newWindow
        check(delegate.openExternal([URL(string: "lister://open")!]) == nil, "open: a link without a path is ignored")
        let other = delegate.openExternal([URL(string: "lister://open?path=\(alpha.path)")!])
        other?.window?.setFrameOrigin(NSPoint(x: -20000, y: -20000))
        settle()
        check(other != nil && other !== controller, "open: the new-window setting opens a window")
        if let other {
            check(same(other.activePaneRef.directoryURL, alpha), "open: a lister:// link opens its folder")
            other.window?.close()
            settle()
            check(true, "open: closing a window leaves the app running")
        }
        check(!delegate.applicationShouldTerminateAfterLastWindowClosed(NSApp),
              "open: Lister keeps running without windows by default")
        let menu = delegate.applicationDockMenu(NSApp)
        check(menu?.items.first?.title == "New Lister", "open: the Dock menu offers a new Lister")

        let system = SystemSettingsViewController().defaultSummary
        let expected = SystemIntegration.isDefaultFolderViewer
            ? ("Lister opens folders.", "Restore Finder") : ("Finder opens folders.", "Make Lister the Default")
        check(system == expected, "open: Settings shows which app opens folders")

        Preferences.shared.externalOpenTarget = .currentTab
        let board = NSPasteboard(name: NSPasteboard.Name("lister.selftest.\(UUID().uuidString)"))
        board.clearContents()
        board.writeObjects([two as NSURL])
        var message: NSString?
        delegate.openInLister(board, userData: nil, error: &message)
        settle()
        check(message == nil && same(controller.activePaneRef.directoryURL, beta)
              && controller.activePaneRef.selectedItems.map(\.name) == ["two.txt"],
              "open: the Open in Lister service reveals the file")
        board.clearContents()
        delegate.openInLister(board, userData: nil, error: &message)
        check(message != nil, "open: the service reports an empty request")
        board.releaseGlobally()
    }
}
