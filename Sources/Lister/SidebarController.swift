import AppKit
import ListerCore

/// Left-hand places sidebar: favourites, standard folders and mounted volumes.
///
/// Implemented as an `NSOutlineView` with three top-level groups so the user can
/// collapse "Volumes" independently, and so the hierarchy matches Finder's.
final class SidebarController: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate {
    /// Identifies a favourite dragged within the sidebar, so dropping it there
    /// reorders the list instead of copying a folder.
    private static let favouriteDragType = NSPasteboard.PasteboardType("dev.abdus.app.lister.sidebar.favourite")

    private let outline = SidebarOutlineView()
    private let scroll = NSScrollView()
    private var sections: [SidebarSection] = []

    /// Invoked when the user picks a location.
    var onSelect: ((URL) -> Void)?

    override func loadView() {
        let container = ActivatingView()
        container.translatesAutoresizingMaskIntoConstraints = false
        // The sidebar must resist being stretched by the split view; without
        // this it takes half the window and never gives the space back.
        container.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        container.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        // A real column (with `.autoresizingMask`) is required or no cell views
        // are ever requested. A *zero* initial width keeps the outline view's
        // intrinsic width small so it cannot force the sidebar divider open.
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("main"))
        column.resizingMask = .autoresizingMask
        column.width = 0
        column.minWidth = 0
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        outline.headerView = nil
        outline.rowSizeStyle = .default
        outline.floatsGroupRows = false
        outline.indentationPerLevel = 12
        outline.selectionHighlightStyle = .regular
        outline.allowsEmptySelection = true
        outline.allowsMultipleSelection = false
        outline.dataSource = self
        outline.delegate = self
        outline.autoresizingMask = [.width, .height]
        outline.style = .sourceList
        outline.columnAutoresizingStyle = .uniformColumnAutoresizingStyle

        scroll.documentView = outline
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true
        scroll.translatesAutoresizingMaskIntoConstraints = false

        container.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: container.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        ])

        self.view = container
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        reload()
        outline.onDelete = { [weak self] in self?.removeSelectedFavourite() ?? false }
        outline.registerForDraggedTypes([.fileURL, Self.favouriteDragType])
        outline.setDraggingSourceOperationMask(.move, forLocal: true)
        outline.setDraggingSourceOperationMask(.copy, forLocal: false)
        let menu = NSMenu()
        menu.delegate = self
        outline.menu = menu
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification,
                     NSWorkspace.didRenameVolumeNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reload() }
            }
        }
    }

    func reload() {
        sections = SidebarModel.sections()
        outline.reloadData()
        for section in sections { outline.expandItem(section) }

        if ProcessInfo.processInfo.environment["LISTER_DIAGNOSTICS"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [self] in
                var report = "[lister] sidebar rows=\(outline.numberOfRows) " +
                    "cols=\(outline.tableColumns.count) " +
                    "outlineFrame=\(outline.frame) " +
                    "scroll=\(scroll.frame) " +
                    "container=\(view.frame) " +
                    "sections=\(sections.count)"
                if let column = outline.tableColumns.first {
                    report += " columnWidth=\(column.width)"
                }
                for row in 0..<min(outline.numberOfRows, 5) {
                    if let cell = outline.view(atColumn: 0, row: row, makeIfNecessary: false) {
                        report += " | row\(row)=\(type(of: cell)) frame=\(cell.frame)"
                    } else {
                        report += " | row\(row)=nil"
                    }
                }
                NSLog("%@", report)
                FileHandle.standardError.write(Data((report + "\n").utf8))
            }
        }
    }

    // MARK: - Favourites editing

    private var favouriteSection: SidebarSection? {
        sections.first { $0.id == "favourites" }
    }

    /// Adds folders at `index` (appending when it is `nil`) and saves the list.
    /// Dropping a folder is an add operation, never a copy of the folder itself.
    func addFavourites(_ urls: [URL], at index: Int? = nil) {
        let folders = urls.filter { url in
            (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
        }
        guard !folders.isEmpty else { return }
        let updated = FavouritesModel.adding(folders.map(\.path),
                                             to: Preferences.shared.favourites, at: index)
        saveFavourites(updated)
    }

    /// Reorders a favourite. `index` is the destination in the resulting list.
    func moveFavourite(path: String, to index: Int) {
        let updated = FavouritesModel.moving(path, to: index, in: Preferences.shared.favourites)
        saveFavourites(updated)
    }

    /// Removes a folder from the list. The folder itself is left untouched.
    func removeFavourite(_ url: URL) {
        let updated = FavouritesModel.removing(url.path, from: Preferences.shared.favourites)
        guard updated != Preferences.shared.favourites else { return }
        saveFavourites(updated)
    }

    @discardableResult
    private func removeSelectedFavourite() -> Bool {
        guard outline.selectedRow >= 0,
              let entry = outline.item(atRow: outline.selectedRow) as? SidebarEntry,
              entry.kind == .favourite else { return false }
        removeFavourite(entry.url)
        return true
    }

    /// Test access: the icon currently shown for a favourite row.
    func favouriteIconForTesting(path: String) -> NSImage? {
        let target = PathUtil.normalize(path: path).path
        guard let section = favouriteSection,
              let entry = section.entries.first(where: {
                  PathUtil.normalize(path: $0.url.path).path == target
              }) else { return nil }
        let row = outline.row(forItem: entry)
        guard row >= 0 else { return nil }
        return (outline.view(atColumn: 0, row: row, makeIfNecessary: true) as? NSTableCellView)?
            .imageView?.image
    }

    private func saveFavourites(_ paths: [String]) {
        Preferences.shared.favourites = paths
        var reloaded = false
        for window in NSApp.windows {
            guard let controller = window.windowController as? MainWindowController else { continue }
            controller.reloadSidebar()
            reloaded = true
        }
        if !reloaded { reload() }
    }

    /// Highlights the row matching `url` so the sidebar tracks pane navigation.
    /// A row that already matches stays selected, so clicking a Places entry
    /// does not jump the highlight to an identical favourite.
    func select(url: URL) {
        let target = url.standardizedFileURL
        if outline.selectedRow >= 0,
           let current = outline.item(atRow: outline.selectedRow) as? SidebarEntry,
           current.url.standardizedFileURL == target { return }
        for section in sections {
            for entry in section.entries where entry.url.standardizedFileURL == target {
                let row = outline.row(forItem: entry)
                if row >= 0 { outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false) }
                return
            }
        }
        outline.deselectAll(nil)
    }

    // MARK: - Data source

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        guard let item else { return sections.count }
        if let section = item as? SidebarSection { return section.entries.count }
        return 0
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        guard let item else { return sections[index] }
        return (item as! SidebarSection).entries[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        item is SidebarSection
    }

    // MARK: - Dragging

    func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
        guard let entry = item as? SidebarEntry, entry.kind == .favourite else { return nil }
        let writer = NSPasteboardItem()
        writer.setString(entry.url.path, forType: Self.favouriteDragType)
        return writer
    }

    /// The favourites section and insertion index for a proposed drop. Dropping
    /// on a favourite row inserts before it; dropping on the section or its empty
    /// space appends.
    private func dropDestination(item: Any?, childIndex index: Int) -> (SidebarSection, Int)? {
        guard let section = favouriteSection else { return nil }
        if let target = item as? SidebarSection {
            guard target === section else { return nil }
            let child = index == NSOutlineViewDropOnItemIndex ? section.entries.count : index
            return (section, min(max(child, 0), section.entries.count))
        }
        if let entry = item as? SidebarEntry {
            guard entry.kind == .favourite else { return nil }
            let child = section.entries.firstIndex { $0 === entry } ?? section.entries.count
            return (section, child)
        }
        // A root-level proposal means the pointer is below the last row.
        return (section, section.entries.count)
    }

    func outlineView(_ outlineView: NSOutlineView, validateDrop info: NSDraggingInfo,
                     proposedItem item: Any?, proposedChildIndex index: Int) -> NSDragOperation {
        guard let destination = dropDestination(item: item, childIndex: index) else { return [] }
        if let path = info.draggingPasteboard.string(forType: Self.favouriteDragType) {
            guard FavouritesModel.contains(path, in: Preferences.shared.favourites) else { return [] }
            outlineView.setDropItem(destination.0, dropChildIndex: destination.1)
            return .move
        }
        let folders = FileDropTarget.urls(from: info.draggingPasteboard).filter {
            (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
        }
        guard !folders.isEmpty else { return [] }
        outlineView.setDropItem(destination.0, dropChildIndex: destination.1)
        return .copy
    }

    func outlineView(_ outlineView: NSOutlineView, acceptDrop info: NSDraggingInfo,
                     item: Any?, childIndex index: Int) -> Bool {
        guard let destination = dropDestination(item: item, childIndex: index) else { return false }
        if let path = info.draggingPasteboard.string(forType: Self.favouriteDragType) {
            let existing = Preferences.shared.favourites
            var destinationIndex = destination.1
            // AppKit's insertion index is in the list as it is now; moving a row
            // down shifts every later position left by one.
            if let source = FavouritesModel.index(of: path, in: existing), source < destinationIndex {
                destinationIndex -= 1
            }
            moveFavourite(path: path, to: destinationIndex)
            return true
        }
        let folders = FileDropTarget.urls(from: info.draggingPasteboard).filter {
            (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
        }
        guard !folders.isEmpty else { return false }
        addFavourites(folders, at: destination.1)
        return true
    }

    // MARK: - Delegate

    func outlineView(_ outlineView: NSOutlineView, isGroupItem item: Any) -> Bool {
        item is SidebarSection
    }

    func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
        !(item is SidebarSection)
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        if let section = item as? SidebarSection {
            let cell = NSTableCellView()
            let label = NSTextField(labelWithString: section.title.uppercased())
            label.font = .systemFont(ofSize: 11, weight: .semibold)
            label.textColor = .secondaryLabelColor
            label.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(label)
            cell.textField = label
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            return cell
        }

        guard let entry = item as? SidebarEntry else { return nil }
        let identifier = NSUserInterfaceItemIdentifier("entry")
        let cell: NSTableCellView
        if let reused = outlineView.makeView(withIdentifier: identifier, owner: self) as? NSTableCellView {
            cell = reused
        } else {
            cell = NSTableCellView()
            cell.identifier = identifier

            let image = NSImageView()
            image.translatesAutoresizingMaskIntoConstraints = false
            image.imageScaling = .scaleProportionallyDown
            cell.addSubview(image)
            cell.imageView = image

            let label = NSTextField(labelWithString: "")
            label.translatesAutoresizingMaskIntoConstraints = false
            label.lineBreakMode = .byTruncatingMiddle
            cell.addSubview(label)
            cell.textField = label

            let eject = EjectButton()
            eject.translatesAutoresizingMaskIntoConstraints = false
            eject.isBordered = false
            eject.imagePosition = .imageOnly
            eject.image = Symbol.image("eject.fill", size: 11)
            eject.contentTintColor = .secondaryLabelColor
            eject.toolTip = "Eject"
            eject.target = self
            eject.action = #selector(ejectClicked(_:))
            cell.addSubview(eject)

            NSLayoutConstraint.activate([
                eject.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
                eject.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                eject.widthAnchor.constraint(equalToConstant: 18),
                eject.heightAnchor.constraint(equalToConstant: 18),
                image.leadingAnchor.constraint(equalTo: cell.leadingAnchor),
                image.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                image.widthAnchor.constraint(equalToConstant: 16),
                image.heightAnchor.constraint(equalToConstant: 16),

                label.leadingAnchor.constraint(equalTo: image.trailingAnchor, constant: 6),
                label.trailingAnchor.constraint(equalTo: eject.leadingAnchor, constant: -2),
                label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
        }

        cell.textField?.stringValue = entry.title
        if entry.kind == .favourite {
            // Use the file's own icon so folders with a custom Finder icon keep
            // it here, exactly as they do in the file display.
            let exists = FileManager.default.fileExists(atPath: entry.url.path)
            cell.imageView?.image = exists
                ? NSWorkspace.shared.icon(forFile: entry.url.path)
                : Symbol.image("questionmark.folder", size: 14)
            cell.imageView?.contentTintColor = exists ? nil : .systemOrange
            cell.toolTip = entry.url.path
        } else {
            cell.imageView?.image = Symbol.image(entry.symbolName, size: 13)
            cell.imageView?.contentTintColor = .controlAccentColor
            cell.toolTip = nil
        }
        if let button = cell.subviews.compactMap({ $0 as? EjectButton }).first {
            let volume = entry.kind == .volume ? VolumeEjector.ejectableVolume(entry.url) : nil
            button.volume = volume
            button.isHidden = volume == nil
        }
        return cell
    }

    @objc private func ejectClicked(_ sender: EjectButton) {
        guard let volume = sender.volume else { return }
        VolumeEjector.eject(volume)
    }

    func menu(forRow row: Int) -> NSMenu? {
        guard row >= 0, let entry = outline.item(atRow: row) as? SidebarEntry else { return nil }
        let menu = NSMenu()
        switch entry.kind {
        case .favourite:
            let remove = NSMenuItem(title: "Remove from Favourites",
                                    action: #selector(removeFromMenu(_:)), keyEquivalent: "")
            remove.target = self
            remove.representedObject = entry.url
            menu.addItem(remove)
        case .volume:
            guard let volume = VolumeEjector.ejectableVolume(entry.url) else { return nil }
            let item = NSMenuItem(title: "Eject “\(entry.title)”", action: #selector(ejectFromMenu(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = volume
            menu.addItem(item)
        case .special:
            return nil
        }
        return menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard let built = self.menu(forRow: outline.clickedRow) else { return }
        for item in built.items {
            built.removeItem(item)
            menu.addItem(item)
        }
    }

    @objc private func ejectFromMenu(_ sender: NSMenuItem) {
        if let volume = sender.representedObject as? URL { VolumeEjector.eject(volume) }
    }

    @objc private func removeFromMenu(_ sender: NSMenuItem) {
        if let url = sender.representedObject as? URL { removeFavourite(url) }
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        let row = outline.selectedRow
        guard row >= 0, let entry = outline.item(atRow: row) as? SidebarEntry else { return }
        onSelect?(entry.url)
    }
}

/// The sidebar's outline view, with Delete removing the selected favourite
/// instead of beeping. Returning `false` leaves non-favourites to AppKit.
final class SidebarOutlineView: NSOutlineView {
    var onDelete: (() -> Bool)?

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 51 || event.keyCode == 117, onDelete?() == true { return }
        super.keyDown(with: event)
    }
}
