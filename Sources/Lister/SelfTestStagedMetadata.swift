import AppKit
import ListerCore

extension SelfTest {
    static func verifyStagedMetadata(_ controller: MainWindowController) {
        var failed = false
        func check(_ value: Bool, _ message: String) {
            print("\(value ? "ok" : "FAIL")\tstaged: \(message)")
            if !value { failed = true }
        }
        func wait(_ condition: () -> Bool) {
            let deadline = Date().addingTimeInterval(10)
            while !condition(), Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.005))
            }
            check(condition(), "background work finishes")
        }
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("lister-staged-\(UUID().uuidString)")
        let other = root.appendingPathComponent("other")
        try! fm.createDirectory(at: other, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        for index in 0..<256 {
            try! Data().write(to: root.appendingPathComponent(String(format: "file-%03d.txt", index)))
        }
        _ = FinderTags.set(["Blue"], on: root.appendingPathComponent("file-100.txt"))
        let pane = controller.activePaneRef
        pane.setViewMode(.details)
        pane.setGrouping(nil)
        pane.setSortOrder(.default)
        pane.filterText = ""
        pane.setCheckboxMode(false)
        var firstDelivered = false
        var chosen: URL?
        var anchor: ScrollAnchor?
        pane.onEssentialListingForTesting = {
            pane.onEssentialListingForTesting = nil
            firstDelivered = true
            check(!pane.isLoaded && pane.allItems.count == 257, "files appear before rich metadata")
            check(pane.allItems.allSatisfy { $0.metadataState == .pending && $0.kind.isEmpty },
                  "unknown metadata is explicit, not approximate")
            let row = pane.allItems.firstIndex { $0.name == "file-100.txt" }!
            chosen = pane.allItems[row].url
            pane.selectRows(IndexSet(integer: row))
            check(pane.selectedItems.first?.url == chosen, "pending files can be selected")
            pane.filterText = "file-1"
            check(pane.allItems.count == 100, "name filtering works during enrichment")
            pane.setCheckboxMode(true)
            pane.toggleCheckedForSelection()
            pane.view.layoutSubtreeIfNeeded()
            pane.scrollToRowsForTesting(IndexSet(integer: 50))
            anchor = pane.currentScrollAnchor()
        }
        pane.navigate(to: root)
        wait { firstDelivered && pane.isLoaded }
        check(pane.selectedItems.first?.url == chosen, "enrichment preserves selection")
        check(pane.allItems.count == 100, "enrichment preserves the current filter")
        check(pane.checkedCount == 1, "enrichment preserves checkboxes")
        check(anchor != nil && anchor?.path == pane.currentScrollAnchor()?.path, "enrichment preserves the scroll anchor")
        check(pane.allItems.first { $0.name == "file-100.txt" }?.tags == ["Blue"], "tags arrive without a reload")
        check(pane.allItems.allSatisfy { !$0.kind.isEmpty && $0.metadataState == .complete }, "native metadata settles")

        pane.filterText = ""
        pane.setCheckboxMode(false)
        pane.setViewMode(.details)
        var editingStarted = false
        var editor: NSTextView?
        pane.onEssentialListingForTesting = {
            pane.onEssentialListingForTesting = nil
            editingStarted = true
            let row = pane.allItems.firstIndex { $0.name == "file-100.txt" }!
            pane.selectRows(IndexSet(integer: row))
            pane.beginInlineRename(pane.allItems[row])
            editor = pane.view.window?.firstResponder as? NSTextView
        }
        pane.reload()
        wait { editingStarted && pane.isLoaded }
        check(editor != nil && pane.view.window?.firstResponder === editor && InlineRenamer.isRenaming,
              "enrichment preserves the inline editor")
        editor?.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        wait { pane.allItems.allSatisfy { $0.metadataState == .complete } }

        for mode in [ViewMode.list, .icons, .thumbnails, .columns, .details] {
            pane.setViewMode(mode)
            var appeared = false
            pane.onEssentialListingForTesting = {
                pane.onEssentialListingForTesting = nil
                appeared = true
                let row = pane.allItems.firstIndex { $0.name == "file-100.txt" }!
                pane.selectRows(IndexSet(integer: row))
            }
            pane.reload()
            wait { appeared && pane.isLoaded }
            check(pane.selectedItems.map(\.name) == ["file-100.txt"], "\(mode.rawValue) preserves selection after enrichment")
        }

        var navigated = false
        pane.onEssentialListingForTesting = {
            pane.onEssentialListingForTesting = nil
            navigated = true
            pane.navigate(to: other)
        }
        pane.reload()
        wait { navigated && pane.currentURL == PathUtil.normalize(other) && pane.isLoaded }
        check(pane.allItems.isEmpty, "navigation discards stale enrichment")

        var changedSort = false
        pane.onEssentialListingForTesting = {
            pane.onEssentialListingForTesting = nil
            changedSort = true
            pane.setSortOrder(ListingSort(key: .kind, ascending: true))
        }
        pane.navigate(to: root)
        wait { changedSort && pane.isLoaded }
        check(pane.allItems.allSatisfy { $0.metadataState == .complete }, "Kind sorting waits for complete metadata")
        check(pane.allItems == FileSorter.sort(pane.allItems, by: pane.currentSortOrder), "Kind sort is correct")
        pane.onEssentialListingForTesting = nil
        if failed { exit(1) }
    }
}
