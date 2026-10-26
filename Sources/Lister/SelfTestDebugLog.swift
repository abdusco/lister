import AppKit
import ListerCore

extension SelfTest {
    static func verifyDebugLog(_ controller: MainWindowController) {
        var failed = false
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "ok" : "FAIL")\tdebug log: \(message)")
            if !condition { failed = true }
        }
        func settle() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2)) }

        if NSApp.mainMenu == nil { AppMenu.install() }
        let windowMenu = NSApp.mainMenu?.items.first { $0.submenu?.title == "Window" }?.submenu
        let item = windowMenu?.items.first { $0.title == "Debug Log" }
        check(item?.action == #selector(AppDelegate.showDebugLog(_:))
              && item?.keyEquivalent == "l" && item?.keyEquivalentModifierMask == [.command, .option],
              "Window has Debug Log on Option-Command-L")
        let paletteEntry = CommandCatalog.build(for: controller).first { $0.title == "Debug Log" }
        check(paletteEntry?.keywords.contains("errors") == true, "the command palette finds it")

        let log = DebugLog.shared
        log.clear()
        OpusRunner(controller: controller).run("Frobnicate NOW")
        check(log.entries.last.map { $0.level == .warning && $0.category == "Function" && $0.message.contains("Frobnicate") } == true,
              "an unimplemented command is logged as a warning")

        let sessions = RemoteSessions()
        sessions.connector = { _, _ in throw RemoteError.connection("Host key verification failed.") }
        _ = try? sessions.resolve(URL(string: "sftp://tester@selftest.invalid/")!)
        check(log.entries.contains { $0.level == .error && $0.category == "Remote" && $0.message.contains("Host key verification failed.") },
              "a failed server connection is logged as an error")
        log.debug("Remote", "ssh exited with status 255", detail: "debug1: connecting\nPermission denied (publickey).")

        _ = paletteEntry?.run(controller)
        settle()
        let window = DebugLogWindow.shared
        window.window?.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
        check(window.window?.isVisible == true, "the palette command opens the window")
        check(window.layoutIsSound, "the filter bar is at the top, the list below it, details at the bottom")
        window.minimumLevel = .debug
        window.category = nil
        window.searchText = ""
        check(window.visibleEntries.count == log.entries.count && window.visibleEntries.count >= 3, "every entry is listed")

        window.minimumLevel = .error
        check(!window.visibleEntries.isEmpty && window.visibleEntries.allSatisfy { $0.level == .error }, "the level filter hides lesser entries")
        window.minimumLevel = .debug
        window.category = "Function"
        check(window.visibleEntries.allSatisfy { $0.category == "Function" } && window.visibleEntries.count == 1, "the category filter")
        window.category = nil
        window.searchText = "permission denied"
        check(window.visibleEntries.count == 1 && window.visibleEntries[0].level == .debug, "search looks inside the detail")
        window.selectRows(IndexSet(integer: 0))
        check(window.copyText.contains("    Permission denied (publickey)."), "Copy includes the indented detail")
        window.searchText = ""

        log.info("Test", "arrives while open")
        settle()
        check(window.visibleEntries.last?.message == "arrives while open", "new entries appear while it is open")

        log.clear()
        settle()
        check(window.visibleEntries.isEmpty, "Clear empties the list")
        window.close()

        if failed { exit(1) }
    }
}
