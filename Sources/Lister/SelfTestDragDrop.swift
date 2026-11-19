import AppKit
import ListerCore

/// Minimal dragging info for exercising the real drop handlers without a mouse.
private final class TestDraggingInfo: NSObject, NSDraggingInfo {
    let draggingPasteboard: NSPasteboard
    var draggingLocation: NSPoint
    let draggingSourceOperationMask: NSDragOperation
    let draggingDestinationWindow: NSWindow?

    init(urls: [URL], location: NSPoint, operation: NSDragOperation, window: NSWindow?,
         source: Any? = nil) {
        draggingPasteboard = NSPasteboard(name: NSPasteboard.Name("ListerDragTest-\(UUID().uuidString)"))
        draggingPasteboard.clearContents()
        draggingPasteboard.writeObjects(urls.map { FileDropTarget.writer(for: $0) })
        draggingLocation = location
        draggingSourceOperationMask = operation
        draggingDestinationWindow = window
        draggingSource = source
        super.init()
    }

    init(tabIndex: Int, location: NSPoint, window: NSWindow?, source: Any?) {
        draggingPasteboard = NSPasteboard(name: NSPasteboard.Name("ListerTabDragTest-\(UUID().uuidString)"))
        draggingPasteboard.clearContents()
        draggingPasteboard.setString(String(tabIndex), forType: FolderTabBar.tabDragType)
        draggingLocation = location
        draggingSourceOperationMask = .move
        draggingDestinationWindow = window
        draggingSource = source
        super.init()
    }

    var draggedImageLocation: NSPoint { draggingLocation }
    var draggedImage: NSImage? { nil }
    var draggingSequenceNumber: Int { 1 }
    let draggingSource: Any?
    var draggingFormation: NSDraggingFormation = .stack
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }

    func slideDraggedImage(to screenPoint: NSPoint) {}
    func resetSpringLoading() {}
    func enumerateDraggingItems(options enumOpts: NSDraggingItemEnumerationOptions = [],
                                for view: NSView?, classes classArray: [AnyClass],
                                searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
                                using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}

    deinit { draggingPasteboard.releaseGlobally() }
}

extension SelfTest {
    static func verifyDragDrop(_ controller: MainWindowController) {
        var failed = false
        func check(_ value: Bool, _ message: String) {
            print("\(value ? "ok" : "FAIL")\t\(message)")
            if !value { failed = true }
        }
        func settle(_ seconds: TimeInterval = 0.8) {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
        }
        func names(_ url: URL) -> Set<String> {
            Set((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? [])
        }
        func writerIsFileURL(_ writer: NSPasteboardWriting?) -> Bool {
            (writer as? NSURL)?.isFileURL == true
        }

        // Modifier policy: Option copies, Command moves, both make an alias.
        // With no modifier the same volume moves and another volume copies.
        let all: NSDragOperation = [.copy, .move, .link]
        check(FileDragPolicy.operation(modifiers: [], allowed: all, sameVolume: true) == .move,
              "drag: same-volume drags move by default")
        check(FileDragPolicy.operation(modifiers: [], allowed: all, sameVolume: false) == .copy,
              "drag: cross-volume drags copy by default")
        check(FileDragPolicy.operation(modifiers: .option, allowed: all, sameVolume: true) == .copy,
              "drag: Option forces a copy")
        check(FileDragPolicy.operation(modifiers: .command, allowed: all, sameVolume: false) == .move,
              "drag: Command forces a move")
        check(FileDragPolicy.operation(modifiers: [.command, .option], allowed: all, sameVolume: true) == .link,
              "drag: Command-Option creates an alias")
        check(FileDragPolicy.operation(modifiers: .option, allowed: [.move], sameVolume: true) == [],
              "drag: a source that forbids copying gets no copy cursor")

        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("lister-drag-\(UUID().uuidString)")
        let left = root.appendingPathComponent("left")
        let folder = left.appendingPathComponent("Folder")
        let secondFolder = left.appendingPathComponent("Second Folder")
        let right = root.appendingPathComponent("right")
        do {
            for path in [folder, secondFolder, right] {
                try fm.createDirectory(at: path, withIntermediateDirectories: true)
            }
            for name in ["one.txt", "two.txt"] {
                try Data(name.utf8).write(to: left.appendingPathComponent(name))
            }
            try Data("inside".utf8).write(to: folder.appendingPathComponent("existing.txt"))
        } catch {
            check(false, "drag fixture: \(error.localizedDescription)")
            exit(1)
        }
        defer { try? fm.removeItem(at: root) }

        check(!FileDragPolicy.accepts([left.appendingPathComponent("one.txt")],
                                      destination: left.appendingPathComponent("one.txt"), operation: .copy),
              "drag: a file cannot be dropped onto itself")
        check(!FileDragPolicy.accepts([folder], destination: folder.appendingPathComponent("existing.txt"), operation: .copy),
              "drag: a non-folder is not a drop target")
        check(!FileDragPolicy.accepts([folder], destination: folder, operation: .copy),
              "drag: a folder cannot be dropped inside itself")
        let nested = folder.appendingPathComponent("nested")
        try? fm.createDirectory(at: nested, withIntermediateDirectories: true)
        check(!FileDragPolicy.accepts([folder], destination: nested, operation: .move),
              "drag: a folder cannot be dropped into its own descendant")
        check(!FileDragPolicy.accepts([left.appendingPathComponent("one.txt")], destination: left, operation: .move),
              "drag: moving a file into the folder it already belongs to is a no-op")
        check(FileDragPolicy.accepts([left.appendingPathComponent("one.txt")], destination: folder, operation: .move),
              "drag: a file can move into a child folder")
        check(FileDragPolicy.accepts([left.appendingPathComponent("one.txt")], destination: left, operation: .copy),
              "drag: Option-copy into the original folder is allowed")

        let pane = controller.activePaneRef
        pane.navigate(to: left)
        settle(0.4)
        let table = pane.listView!.tableView
        check(table.fileDropTarget != nil && pane.detailsView.tableView.fileDropTarget != nil
              && pane.iconsView.collectionView.fileDropTarget != nil && pane.columnsView.fileDropTarget != nil,
              "drag: every listing mode is a drop target")

        pane.setViewMode(.list)
        pane.view.layoutSubtreeIfNeeded()
        let list = pane.listView!
        check(writerIsFileURL(list.pasteboardWriter(named: "one.txt")), "drag: list view drags a file URL out")
        check(list.dropLocation(named: "Folder")?.url.standardizedFileURL == folder.standardizedFileURL
              && list.dropLocation(named: "Folder")?.springLoads == true,
              "drag: list view targets the folder under the pointer")
        check(list.dropLocation(named: "one.txt")?.url.standardizedFileURL == left.standardizedFileURL
              && list.dropLocation(named: "one.txt")?.highlight == .pane,
              "drag: background drops target the current folder without tinting rows")
        check(list.dropLocation(named: "Folder")?.highlight == .row,
              "drag: folder rows use a row highlight")

        let outside = root.appendingPathComponent("outside.txt")
        try? Data("outside".utf8).write(to: outside)
        let blankRect = table.visibleRect
        let background = TestDraggingInfo(
            urls: [outside],
            location: table.convert(NSPoint(x: blankRect.midX, y: blankRect.maxY - 5), to: nil),
            operation: all, window: controller.window, source: table)
        check(table.draggingUpdated(background) == .move && pane.isShowingPaneDropFeedback,
              "drag: a background drop shows the pane-level outline")
        table.draggingExited(background)
        check(!pane.isShowingPaneDropFeedback, "drag: leaving the pane hides its drop outline")
        try? fm.removeItem(at: outside)

        guard let destinationSlot = list.dropLocation(named: "Folder") else {
            check(false, "drag: folder row is addressable"); exit(1)
        }
        // Hovering over a folder opens it (spring-loaded folders).
        let hoverPoint = table.convert(NSPoint(x: destinationSlot.rect.midX, y: destinationSlot.rect.midY), to: nil)
        let hover = TestDraggingInfo(urls: [left.appendingPathComponent("one.txt")],
                                     location: hoverPoint, operation: all, window: controller.window)
        // A conflict prompt can run a nested event loop inside the drop callback.
        var openedDuringDrop = false
        let modalTarget = FileDropTarget(view: NSView(), location: { _ in destinationSlot },
                                         perform: { _, _, _ in settle(FileDragPolicy.springLoadDelay + 0.2) })
        modalTarget.springOpen = { _ in openedDuringDrop = true; return true }
        _ = modalTarget.update(hover)
        check(modalTarget.accept(hover) && !openedDuringDrop,
              "drag: a pending folder hover is cancelled before a drop callback runs")
        _ = table.draggingUpdated(hover)
        settle(1.0)
        check(pane.currentURL.standardizedFileURL == left.standardizedFileURL,
              "drag: a brief hover does not spring-load a folder")
        settle(FileDragPolicy.springLoadDelay + 0.4)
        check(pane.currentURL.standardizedFileURL == folder.standardizedFileURL,
              "drag: hovering over a folder opens it after the spring-load delay")
        table.draggingExited(hover)
        pane.navigate(to: left)
        settle(0.4)
        pane.setViewMode(.list)
        pane.view.layoutSubtreeIfNeeded()

        // AppKit narrows the source mask when a modifier is held. A local
        // Lister drag must keep its feedback rather than looking like a no-drop.
        let one = left.appendingPathComponent("one.txt")
        let windowPoint = table.convert(NSPoint(x: destinationSlot.rect.midX, y: destinationSlot.rect.midY), to: nil)
        let narrowed = TestDraggingInfo(urls: [one], location: windowPoint, operation: [.copy],
                                        window: controller.window, source: table)
        check(table.draggingUpdated(narrowed) == .move,
              "drag: a local drag keeps its feedback when AppKit narrows the mask")
        table.draggingExited(narrowed)

        // A real drop through the table's drag handler, with no modifier: move.
        let info = TestDraggingInfo(urls: [one], location: windowPoint, operation: all, window: controller.window)
        check(table.draggingUpdated(info) == .move, "drag: the drop cursor shows a move")
        check(table.performDragOperation(info), "drag: the table accepts the drop")
        settle()
        check(names(folder).contains("one.txt") && !names(left).contains("one.txt"),
              "drag: dropping on a folder row moves the file into it")

        pane.setViewMode(.details)
        pane.view.layoutSubtreeIfNeeded()
        check(writerIsFileURL(pane.detailsView.pasteboardWriter(named: "two.txt")),
              "drag: details view drags a file URL out")
        check(pane.detailsView.dropLocation(named: "Folder")?.url.standardizedFileURL == folder.standardizedFileURL,
              "drag: details view targets folder rows")
        let folderRows = pane.allItems.filter(\.isBrowsable).map(\.name)
        check(!folderRows.isEmpty && folderRows.allSatisfy {
            pane.detailsView.dropLocation(named: $0)?.springLoads == true
                && pane.detailsView.dropLocation(named: $0)?.highlight == .row
        }, "drag: every folder row is a drop target, including alternating rows")
        pane.setViewMode(.icons)
        pane.view.layoutSubtreeIfNeeded()
        check(writerIsFileURL(pane.iconsView.pasteboardWriter(named: "two.txt")),
              "drag: icon view drags a file URL out")
        check(pane.iconsView.dropLocation(named: "Folder")?.url.standardizedFileURL == folder.standardizedFileURL,
              "drag: icon view targets folder icons")
        pane.setViewMode(.columns)
        pane.view.layoutSubtreeIfNeeded()
        check(writerIsFileURL(pane.columnsView.pasteboardWriter(named: "two.txt")),
              "drag: column view drags a file URL out")
        check(pane.columnsView.dropLocation(named: "Folder")?.url.standardizedFileURL == folder.standardizedFileURL,
              "drag: column view targets folder rows")

        // Across panes: the right pane's background target receives the drop.
        let rightPane = pane === controller.leftPane ? controller.rightPane! : controller.leftPane!
        rightPane.navigate(to: right)
        settle(0.4)
        rightPane.setViewMode(.list)
        rightPane.view.layoutSubtreeIfNeeded()
        let rightTable = rightPane.listView!.tableView
        let blank = NSPoint(x: rightTable.bounds.midX, y: rightTable.bounds.maxY - 6)
        let remote = URL(string: "davs://example.com/files/remote.txt")!
        let remoteDrag = TestDraggingInfo(urls: [remote], location: rightTable.convert(blank, to: nil),
                                          operation: all, window: controller.window, source: table)
        check(FileDropTarget.urls(from: remoteDrag.draggingPasteboard, allowRemote: true) == [remote],
              "drag: server items survive the drag pasteboard")
        check(FileDropTarget.urls(from: remoteDrag.draggingPasteboard).isEmpty,
              "drag: external sources cannot provide private server items")
        check(rightTable.draggingUpdated(remoteDrag) == .copy,
              "drag: a server item offers a copy into a local pane")
        rightTable.draggingExited(remoteDrag)
        check(!FileDragPolicy.accepts([remote], destination: right, operation: .link),
              "drag: server items cannot make local aliases")
        let across = TestDraggingInfo(urls: [left.appendingPathComponent("two.txt")],
                                      location: rightTable.convert(blank, to: nil), operation: all,
                                      window: controller.window)
        check(rightTable.performDragOperation(across), "drag: dropping on another pane is accepted")
        settle()
        check(names(right).contains("two.txt") && !names(left).contains("two.txt"),
              "drag: a file moves across panes")

        // Command-Option through the pane's drop path creates an alias.
        let source = right.appendingPathComponent("two.txt")
        rightPane.acceptDrop(urls: [source], destination: folder, kind: .alias)
        settle()
        check(names(folder).contains("two.txt alias"), "drag: Command-Option creates an alias at the drop target")

        // The path bar targets an individual parent crumb.
        pane.navigate(to: folder)
        settle(0.4)
        let parent = pane.pathBar.dropLocation(for: left)
        check(parent?.url.standardizedFileURL == left.standardizedFileURL,
              "drag: a parent breadcrumb accepts drops into that folder")
        let back = TestDraggingInfo(urls: [folder.appendingPathComponent("one.txt")],
                                    location: pane.pathBar.convert(parent?.rect.center ?? .zero, to: nil),
                                    operation: all, window: controller.window)
        check(pane.pathBar.draggingUpdated(back) == .move, "drag: the path bar shows a same-volume move")
        check(pane.pathBar.performDragOperation(back), "drag: dropping on a breadcrumb moves the file there")
        settle()
        check(names(left).contains("one.txt") && !names(folder).contains("one.txt"),
              "drag: a breadcrumb drop moves a file out of a folder")

        // Tabs are drag sources and drop targets too. Add a second left tab so
        // one can be moved to the other strip without emptying its pane.
        pane.navigate(to: left)
        settle(0.4)
        controller.makeSource(pane)
        controller.newTabInActivePane()
        pane.navigate(to: secondFolder)
        settle(0.5)
        let destinationBar = rightPane.tabBar
        let tabPoint = NSPoint(x: destinationBar.bounds.midX, y: destinationBar.bounds.midY)
        let tabDrag = TestDraggingInfo(
            tabIndex: 1,
            location: destinationBar.convert(tabPoint, to: nil),
            window: controller.window,
            source: pane.tabBar)
        check(destinationBar.draggingUpdated(tabDrag) == .move,
              "drag: a tab shows a move cursor over the other strip")
        check(destinationBar.performDragOperation(tabDrag),
              "drag: dropping a tab on the other strip moves it")
        settle(0.6)
        check(controller.tabSummary.contains("tabs=1,2")
              && destinationBar.urlsForTesting.last?.standardizedFileURL == secondFolder.standardizedFileURL,
              "drag: a moved tab keeps its folder")
        check(pane.directoryURL.standardizedFileURL == left.standardizedFileURL,
              "drag: the source pane falls back to its neighbour")
        check(rightPane.directoryURL.standardizedFileURL == secondFolder.standardizedFileURL
              && controller.activePaneRef === rightPane,
              "drag: the moved tab is selected in the destination pane")

        // Dropping files on a tab targets that tab's folder and selects it.
        let tabDropFile = left.appendingPathComponent("tab-drop.txt")
        try? Data("tab drop".utf8).write(to: tabDropFile)
        guard let targetTab = rightPane.tabBar.tabFrameForTesting(0) else {
            check(false, "drag: the destination tab is addressable"); exit(1)
        }
        let beforeDropTab = rightPane.directoryURL.standardizedFileURL
        let fileDrop = TestDraggingInfo(
            urls: [tabDropFile],
            location: rightPane.tabBar.convert(targetTab.center, to: nil),
            operation: all,
            window: controller.window,
            source: pane.detailsView.tableView)
        check(rightPane.tabBar.draggingUpdated(fileDrop) == .move,
              "drag: files show a move cursor over a tab")
        check(rightPane.tabBar.performDragOperation(fileDrop),
              "drag: a tab accepts files")
        settle(0.8)
        check(names(right).contains("tab-drop.txt") && !names(left).contains("tab-drop.txt"),
              "drag: files dropped on a tab move into its folder")
        check(rightPane.directoryURL.standardizedFileURL == beforeDropTab,
              "drag: dropping files leaves the selected tab alone")

        // Hovering a tab with files springs to it after the same pause as a
        // folder row. Leaving before the pause must cancel it.
        guard let springTab = rightPane.tabBar.tabFrameForTesting(0) else {
            check(false, "drag: the tab strip is addressable"); exit(1)
        }
        let springFile = left.appendingPathComponent("spring-drop.txt")
        try? Data("spring".utf8).write(to: springFile)
        let briefHover = TestDraggingInfo(
            urls: [springFile],
            location: rightPane.tabBar.convert(springTab.center, to: nil),
            operation: all,
            window: controller.window,
            source: pane.detailsView.tableView)
        check(rightPane.tabBar.draggingUpdated(briefHover) == .move,
              "drag: files can hover a tab")
        settle(1.0)
        check(rightPane.directoryURL.standardizedFileURL == beforeDropTab,
              "drag: a brief tab hover does not switch")
        rightPane.tabBar.draggingExited(briefHover)
        settle(FileDragPolicy.springLoadDelay + 0.4)
        check(rightPane.directoryURL.standardizedFileURL == beforeDropTab,
              "drag: leaving a tab cancels the spring")

        let springHover = TestDraggingInfo(
            urls: [springFile],
            location: rightPane.tabBar.convert(springTab.center, to: nil),
            operation: all,
            window: controller.window,
            source: pane.detailsView.tableView)
        check(rightPane.tabBar.draggingUpdated(springHover) == .move,
              "drag: files can wait over a tab")
        settle(FileDragPolicy.springLoadDelay + 0.4)
        check(rightPane.directoryURL.standardizedFileURL == right.standardizedFileURL,
              "drag: hovering over a tab springs to it")
        rightPane.tabBar.draggingExited(springHover)

        // A tab can also be reordered inside its own strip.
        guard let firstTab = rightPane.tabBar.tabFrameForTesting(0) else {
            check(false, "drag: the tab strip is addressable"); exit(1)
        }
        let reorder = TestDraggingInfo(
            tabIndex: 1,
            location: rightPane.tabBar.convert(NSPoint(x: firstTab.minX + 1, y: firstTab.midY), to: nil),
            window: controller.window,
            source: rightPane.tabBar)
        check(rightPane.tabBar.draggingUpdated(reorder) == .move,
              "drag: a tab can be repositioned in its own strip")
        check(rightPane.tabBar.performDragOperation(reorder),
              "drag: reordering a tab is accepted")
        settle(0.4)
        check(rightPane.tabBar.urlsForTesting.map(\.lastPathComponent) == ["Second Folder", "right"]
              && rightPane.directoryURL.standardizedFileURL == right.standardizedFileURL,
              "drag: tabs reorder without changing the selected folder")

        let emptyPoint = NSPoint(x: rightPane.tabBar.bounds.maxX - 2, y: rightPane.tabBar.bounds.midY)
        let foldersDrop = TestDraggingInfo(
            urls: [folder, springFile, secondFolder],
            location: rightPane.tabBar.convert(emptyPoint, to: nil),
            operation: all, window: controller.window, source: pane.detailsView.tableView)
        check(rightPane.tabBar.draggingUpdated(foldersDrop) == .copy,
              "drag: folders show an open-as-tabs cursor over empty strip space")
        check(rightPane.tabBar.performDragOperation(foldersDrop),
              "drag: empty strip space accepts folders")
        let deadline = Date(timeIntervalSinceNow: 3)
        while rightPane.tabBar.urlsForTesting.count < 4 && Date() < deadline { settle(0.05) }
        check(rightPane.tabBar.urlsForTesting.map(\.lastPathComponent) == ["Second Folder", "right", "Folder", "Second Folder"]
              && rightPane.directoryURL.standardizedFileURL == secondFolder.standardizedFileURL,
              "drag: folders open in order as tabs in the destination pane and files are ignored")
        check(fm.fileExists(atPath: folder.path) && fm.fileExists(atPath: springFile.path),
              "drag: opening folders as tabs does not move the dragged items")

        pane.navigate(to: left)
        pane.setViewMode(.details)
        if failed { exit(1) }
        print("ok\tdrag checks passed")
    }
}

private extension NSRect {
    var center: NSPoint { NSPoint(x: midX, y: midY) }
}
