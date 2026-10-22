import AppKit
import ListerCore

private final class CheckboxActionProbe: NSObject {
    var fired = false
    @objc func fire(_ sender: Any?) { fired = true }
}

extension SelfTest {
    static func verifyCheckboxMode(_ controller: MainWindowController) {
        var failed = false
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "ok" : "FAIL")\t\(message)")
            if !condition { failed = true }
        }
        func settle() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3)) }

        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("checkbox-\(UUID().uuidString)")
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        for name in ["a.txt", "b.txt"] {
            fm.createFile(atPath: root.appendingPathComponent(name).path, contents: Data(name.utf8))
        }
        defer { try? fm.removeItem(at: root) }

        let pane = controller.activePaneRef
        pane.setViewMode(.details)
        pane.navigate(to: root)
        settle()
        let runner = OpusRunner(controller: controller)

        _ = runner.run("Set CHECKBOXMODE=on")
        check(pane.isShowingCheckboxes, "checkbox: Set CHECKBOXMODE=on enables it")
        let column = pane.detailsView.tableView.column(
            withIdentifier: NSUserInterfaceItemIdentifier(DetailsColumn.name.rawValue))
        func cell() -> FileNameCell? {
            pane.detailsView.tableView.view(atColumn: column, row: 0, makeIfNecessary: true) as? FileNameCell
        }
        check(cell()?.checkboxVisibleForTesting == true, "checkbox: every row has a visible checkbox")

        pane.selectRows(IndexSet(integer: 0))
        controller.toggleQuickLook(nil)
        check(pane.checkedCount == 1 && cell()?.checkboxCheckedForTesting == true,
              "checkbox: Space checks the selected row")

        pane.selectAll()
        check(pane.checkedCount == 2, "checkbox: Select All checks every item")
        pane.invertSelection()
        check(pane.checkedCount == 0, "checkbox: Invert Selection changes the check states")
        pane.selectRows(IndexSet(integer: 0))
        controller.toggleQuickLook(nil)
        pane.checkboxesToSelection()
        check(pane.selectedItems.map(\.name) == ["a.txt"],
              "checkbox: Checkboxes to Selection selects the checked rows")
        pane.selectionToCheckboxes()
        check(pane.checkedCount == 1, "checkbox: Selection to Checkboxes copies the selection")

        Preferences.shared.checkboxModeExit = .select
        _ = runner.run("Set CHECKBOXMODE=off")
        check(!pane.isShowingCheckboxes && pane.checkedCount == 0,
              "checkbox: turning it off clears the checks")
        check(pane.selectedItems.map(\.name) == ["a.txt"],
              "checkbox: turning it off selects the checked items")
        check(cell()?.checkboxVisibleForTesting == false, "checkbox: the checkboxes disappear")

        let probe = CheckboxActionProbe()
        let button = ImmediateCheckboxButton(checkboxWithTitle: "", target: probe,
                                             action: #selector(CheckboxActionProbe.fire(_:)))
        let event = NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [],
                                       timestamp: 0, windowNumber: controller.window?.windowNumber ?? 0,
                                       context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        button.mouseDown(with: event)
        check(button.state == .on && probe.fired,
              "checkbox: a checkbox toggles on mouse-down, not mouse-up")

        _ = runner.run("Set CHECKBOXMODE=toggle")
        check(pane.isShowingCheckboxes, "checkbox: CHECKBOXMODE=toggle enables it again")
        pane.selectRows(IndexSet(integer: 0))
        controller.toggleQuickLook(nil)
        check(pane.checkedCount == 1, "checkbox: the row is checked before switching views")

        pane.setViewMode(.list)
        settle()
        let listCell = pane.listView.tableView.view(atColumn: 0, row: 0, makeIfNecessary: true) as? FileNameCell
        check(listCell?.checkboxVisibleForTesting == true, "checkbox: list mode also shows checkboxes")
        check(listCell?.checkboxCheckedForTesting == true, "checkbox: switching views keeps the checked state")

        pane.setViewMode(.icons)
        settle()
        pane.iconsView.collectionView.layoutSubtreeIfNeeded()
        let iconCell = pane.iconsView.collectionView.item(at: IndexPath(item: 0, section: 0)) as? IconItem
        check(iconCell?.checkboxVisibleForTesting == true, "checkbox: icon mode also shows checkboxes")
        check(iconCell?.checkboxCheckedForTesting == true, "checkbox: icon mode keeps the checked state")

        // Space must repaint the chosen rows, not rebuild every hidden view.
        // A large folder makes the difference between the two obvious.
        let many = root.appendingPathComponent("many")
        try? fm.createDirectory(at: many, withIntermediateDirectories: true)
        for index in 0..<600 {
            fm.createFile(atPath: many.appendingPathComponent("item-\(index).txt").path, contents: Data())
        }
        pane.setViewMode(.details)
        pane.navigate(to: many)
        settle()
        pane.selectRows(IndexSet(integersIn: 0..<600))
        let started = Date()
        controller.toggleQuickLook(nil)
        let elapsed = Date().timeIntervalSince(started)
        check(pane.checkedCount == 600, "checkbox: Space checks a large selection")
        check(elapsed < 0.2, "checkbox: checking a multi-row selection is immediate (\(Int(elapsed * 1000)) ms)")

        if failed { exit(1) }
    }
}
