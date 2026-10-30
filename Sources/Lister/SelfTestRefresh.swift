import AppKit
import ListerCore

extension SelfTest {
    static func verifyExternalRefresh(_ controller: MainWindowController) {
        var failed = false
        func check(_ value: Bool, _ message: String) {
            print("\(value ? "ok" : "FAIL")\t\(message)")
            if !value { failed = true }
        }
        func settle(_ seconds: TimeInterval) {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
        }
        func wait(_ condition: @autoclosure () -> Bool, timeout: TimeInterval = 4) -> Bool {
            let deadline = Date(timeIntervalSinceNow: timeout)
            while !condition(), Date() < deadline {
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
            }
            return condition()
        }
        func external(_ tool: String, _ arguments: [String]) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tool)
            process.arguments = arguments
            do { try process.run() } catch {
                check(false, "external \(tool): \(error.localizedDescription)")
                return
            }
            process.waitUntilExit()
            check(process.terminationStatus == 0, "external \(tool) succeeded")
        }

        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("lister-refresh-\(UUID().uuidString)")
        do {
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
            try Data("existing".utf8).write(to: root.appendingPathComponent("existing.txt"))
            try Data("second".utf8).write(to: root.appendingPathComponent("second.txt"))
        } catch {
            check(false, "refresh fixture: \(error.localizedDescription)")
            exit(1)
        }
        defer { try? fm.removeItem(at: root) }

        let pane = controller.activePaneRef
        pane.setViewMode(.details)
        pane.navigate(to: root)
        settle(0.6)
        check(pane.isWatchingDirectory, "refresh: the pane watches the folder it shows")

        pane.selectRows(IndexSet(integer: pane.allItems.firstIndex { $0.name == "existing.txt" } ?? 0))
        check(pane.selectedItems.map(\.name) == ["existing.txt"], "refresh: a file can be selected before the external change")
        let existingCell = pane.detailsView.labelAppearance(named: "existing.txt")?.cell

        // Another process adds, renames and removes a file.
        external("/usr/bin/touch", [root.appendingPathComponent("added.txt").path])
        check(wait(pane.allItems.contains { $0.name == "added.txt" }),
              "refresh: a file added by another process appears without Refresh")
        check(pane.selectedItems.map(\.name) == ["existing.txt"],
              "refresh: an external addition keeps the selection")
        check(existingCell != nil && existingCell === pane.detailsView.labelAppearance(named: "existing.txt")?.cell,
              "refresh: inserting before a visible file keeps its cell")

        let added = root.appendingPathComponent("added.txt")
        let renamed = root.appendingPathComponent("renamed.txt")
        external("/bin/mv", [added.path, renamed.path])
        check(wait(pane.allItems.contains { $0.name == "renamed.txt" }
                   && !pane.allItems.contains { $0.name == "added.txt" }),
              "refresh: an external rename is reflected")
        check(pane.selectedItems.map(\.name) == ["existing.txt"],
              "refresh: an external rename keeps the selection")

        external("/bin/rm", [renamed.path])
        check(wait(!pane.allItems.contains { $0.name == "renamed.txt" }),
              "refresh: an external removal disappears")
        check(pane.selectedItems.map(\.name) == ["existing.txt"],
              "refresh: an external removal keeps the selection")

        // A find bar stays open across an external change: the listing is
        // refreshed underneath it, so new matches are found, and what was
        // typed is left alone.
        pane.beginFind(initial: "w")
        let typedBefore = pane.findBarForTesting.text
        external("/usr/bin/touch", [root.appendingPathComponent("while-finding.txt").path])
        check(wait(pane.allItems.contains { $0.name == "while-finding.txt" }),
              "refresh: external changes appear while find-as-you-type is open")
        check(pane.findBarForTesting.text == typedBefore,
              "refresh: an external change keeps the find text")
        check(pane.previewedRowCount == 1,
              "refresh: the find preview is recomputed against the new listing")
        pane.commitFind()
        check(wait(pane.allItems.contains { $0.name == "while-finding.txt" }),
              "refresh: the added file stays after find closes")
        try? fm.removeItem(at: root.appendingPathComponent("while-finding.txt"))

        // Moving the selection while a refresh is still reading must keep the
        // item reached, not jump back to the one selected when the read began.
        // Quick Look follows this selection, so a stale snapshot would preview
        // files already passed.
        pane.selectRows(IndexSet(integer: pane.allItems.firstIndex { $0.name == "existing.txt" } ?? 0))
        check(pane.selectedItems.map(\.name) == ["existing.txt"],
              "refresh: a file is selected before an in-place read")
        pane.refreshFromDiskForTesting()
        pane.selectRows(IndexSet(integer: pane.allItems.firstIndex { $0.name == "second.txt" } ?? 0))
        check(wait(pane.isLoaded), "refresh: the in-place read finishes")
        check(pane.selectedItems.map(\.name) == ["second.txt"],
              "refresh: a selection made while the read runs is kept")

        let nested = root.appendingPathComponent("Nested")
        try? fm.createDirectory(at: nested, withIntermediateDirectories: true)
        pane.navigate(to: nested)
        check(pane.detailsDisplayedNames.isEmpty,
              "refresh: navigation clears the old folder before the new read finishes")
        settle(0.6)
        external("/usr/bin/touch", [root.appendingPathComponent("parent-only.txt").path])
        settle(1.0)
        check(!pane.allItems.contains { $0.name == "parent-only.txt" },
              "refresh: a pane ignores changes in folders above the one shown")
        external("/usr/bin/touch", [nested.appendingPathComponent("inside.txt").path])
        check(wait(pane.allItems.contains { $0.name == "inside.txt" }),
              "refresh: navigation moves the watch to the new folder")

        if failed { exit(1) }
    }
}
