import AppKit
import ListerCore

extension SelfTest {
    static func verifyNavigationLock(_ controller: MainWindowController) {
        var failed = false
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "ok" : "FAIL")\t\(message)")
            if !condition { failed = true }
        }
        func settle() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3)) }
        func same(_ a: URL, _ b: URL) -> Bool {
            PathUtil.normalize(a) == PathUtil.normalize(b)
        }

        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("navlock-\(UUID().uuidString)")
        let left = root.appendingPathComponent("Left")
        let right = root.appendingPathComponent("Right")
        for folder in [left.appendingPathComponent("Alpha/Beta"),
                       right.appendingPathComponent("Alpha/Beta"),
                       right.appendingPathComponent("Alpha/Inner"),
                       left.appendingPathComponent("Extra/Inner")] {
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        defer { try? fm.removeItem(at: root) }

        let panes = controller.allPanes()
        panes[0].navigate(to: left)
        panes[1].navigate(to: right)
        settle()

        let runner = OpusRunner(controller: controller)
        _ = runner.run("Set NAVLOCK=on")
        check(controller.isNavigationLockOn, "navlock: Set NAVLOCK=on enables it")

        panes[0].navigate(to: left.appendingPathComponent("Alpha"))
        settle()
        check(same(panes[1].directoryURL, right.appendingPathComponent("Alpha")),
              "navlock: navigation is replayed relative to the sync base")

        panes[0].navigate(to: left.appendingPathComponent("Alpha/Beta"))
        settle()
        check(same(panes[1].directoryURL, right.appendingPathComponent("Alpha/Beta")),
              "navlock: deeper folders stay in sync")

        panes[1].navigate(to: right.appendingPathComponent("Alpha"))
        settle()
        check(same(panes[0].directoryURL, left.appendingPathComponent("Alpha")),
              "navlock: either pane can lead the navigation")

        panes[0].navigate(to: left.appendingPathComponent("Extra"))
        settle()
        check(controller.navigationLockDesynced,
              "navlock: a missing counterpart marks the displays out of sync")
        check(same(panes[1].directoryURL, right.appendingPathComponent("Alpha")),
              "navlock: a missing counterpart leaves the other pane alone")

        controller.resetNavigationLockSync()
        panes[0].navigate(to: left.appendingPathComponent("Extra/Inner"))
        settle()
        check(same(panes[1].directoryURL, right.appendingPathComponent("Alpha/Inner")),
              "navlock: reset uses the current folders as the new base")
        check(!controller.navigationLockDesynced, "navlock: reset clears the out-of-sync state")

        _ = runner.run("Set NAVLOCK=off")
        check(!controller.isNavigationLockOn, "navlock: Set NAVLOCK=off disables it")
        panes[0].navigate(to: left)
        settle()
        check(same(panes[1].directoryURL, right.appendingPathComponent("Alpha/Inner")),
              "navlock: navigation is independent after it is off")

        _ = runner.run("Set DUAL=off,left")
        settle()
        _ = runner.run("Set NAVLOCK=on")
        check(!controller.isNavigationLockOn, "navlock: single display cannot enable it")

        if failed { exit(1) }
    }
}
