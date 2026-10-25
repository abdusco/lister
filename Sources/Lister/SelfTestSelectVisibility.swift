import AppKit
import ListerCore

extension SelfTest {
    static func verifySelectVisibility(_ controller: MainWindowController) {
        var failed = false
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "ok" : "FAIL")\t\(message)")
            if !condition { failed = true }
        }
        func settle() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3)) }
        func names(_ pane: PaneView) -> [String] { pane.allItems.map(\.name).sorted() }

        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("select-hide-\(UUID().uuidString)")
        try? fm.createDirectory(at: root.appendingPathComponent("Folder"), withIntermediateDirectories: true)
        fm.createFile(atPath: root.appendingPathComponent("one.txt").path, contents: Data("one".utf8))
        fm.createFile(atPath: root.appendingPathComponent("two.txt").path, contents: Data("two".utf8))
        defer { try? fm.removeItem(at: root) }

        let pane = controller.activePaneRef
        pane.navigate(to: root)
        settle()
        let runner = OpusRunner(controller: controller)
        let expected = ["Folder", "one.txt", "two.txt"]

        pane.selectMatching("one", action: .select)
        _ = runner.run("Select HIDESEL NOPATTERN")
        check(names(pane) == ["Folder", "two.txt"] && pane.hiddenSelectionCount == 1,
              "select: HIDESEL hides the selection")
        _ = runner.run("Select SHOWHIDDEN")
        check(names(pane) == expected && pane.hiddenSelectionCount == 0,
              "select: SHOWHIDDEN reveals items hidden by Select")

        pane.deselectAll()
        pane.selectMatching("one", action: .select)
        _ = runner.run("Select NOPATTERN HIDEUNSEL")
        check(names(pane) == ["one.txt"], "select: HIDEUNSEL leaves only the selection showing")
        _ = runner.run("Select SHOWHIDDEN=files")
        check(names(pane) == ["one.txt", "two.txt"] && pane.hiddenSelectionCount == 1,
              "select: SHOWHIDDEN=files reveals files but leaves folders hidden")
        _ = runner.run("Select SHOWHIDDEN=dirs")
        check(names(pane) == expected, "select: SHOWHIDDEN=dirs reveals folder items")

        pane.deselectAll()
        _ = runner.run("Select *.txt HIDESEL")
        check(names(pane) == ["Folder"], "select: a pattern hides matching items")
        _ = runner.run("Select SHOWHIDDEN")

        pane.selectMatching("Folder", action: .select)
        _ = runner.run("Select HIDESEL=dirs NOPATTERN")
        check(names(pane) == ["one.txt", "two.txt"], "select: HIDESEL=dirs ignores files")

        pane.navigate(to: root.appendingPathComponent("Folder"))
        settle()
        pane.navigate(to: root)
        settle()
        check(pane.hiddenSelectionCount == 0, "select: re-reading the folder reveals hidden items")

        pane.deselectAll()
        pane.selectMatching("one", action: .select)
        _ = runner.run("Select NONE")
        check(pane.selectedItems.isEmpty, "select: NONE clears the selection")
        _ = runner.run("Select RESELECT")
        check(pane.selectedItems.map(\.name) == ["one.txt"], "select: RESELECT restores what the last command deselected")
        _ = runner.run("Select NOPATTERN MAKEVISIBLE")
        check(pane.selectedItems.map(\.name) == ["one.txt"], "select: MAKEVISIBLE keeps the selection")

        pane.navigate(to: root)
        settle()
        pane.selectMatching("*.txt", action: .select)
        // Sent to the controller: the off-screen test window is not always key.
        NSApp.sendAction(#selector(FileCommandActions.filterSelection(_:)), to: controller, from: nil)
        check(names(pane) == ["one.txt", "two.txt"], "filter selection: shows only the selected items")
        NSApp.sendAction(#selector(FileCommandActions.filterSelection(_:)), to: controller, from: nil)
        check(names(pane) == expected, "filter selection: a second use shows everything again")

        if failed { exit(1) }
    }
}
