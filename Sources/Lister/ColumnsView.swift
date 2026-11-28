import AppKit
import ListerCore

/// A table that hands Left and Right to the columns view, which moves between
/// columns the way Finder does.
final class ColumnTableView: ActivatingTableView {
    var onHorizontalMove: ((Int) -> Bool)?

    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty {
            if event.keyCode == 124, onHorizontalMove?(1) == true { return }
            if event.keyCode == 123, onHorizontalMove?(-1) == true { return }
        }
        super.keyDown(with: event)
    }
}

/// Finder's column view: the folder's contents in the first column, and each
/// selected folder opening its own contents in a new column to the right. A
/// selected file shows a small preview instead.
final class FileColumnsView: NSView, PaneActivating {
    static let columnWidth: CGFloat = 230

    private final class Column: NSObject, NSTableViewDataSource, NSTableViewDelegate, TableContextMenuProvider {
        let url: URL
        var items: [FileItem]
        let table = ColumnTableView()
        let scroll = NSScrollView()
        unowned let owner: FileColumnsView

        init(url: URL, items: [FileItem], owner: FileColumnsView) {
            self.url = url
            self.items = items
            self.owner = owner
            super.init()
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
            column.resizingMask = .autoresizingMask
            table.addTableColumn(column)
            table.headerView = nil
            table.rowHeight = Zoom.size(22)
            table.allowsMultipleSelection = true
            table.usesAlternatingRowBackgroundColors = false
            table.backgroundColor = .clear
            table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
            table.style = .fullWidth
            table.dataSource = self
            table.delegate = self
            table.doubleAction = #selector(doubleClicked)
            table.target = self
            let target = FileDropTarget(view: table, location: { [weak self] point in
                self?.dropLocation(at: point)
            }, perform: { [weak owner] urls, destination, kind in
                owner?.onFileDrop?(urls, destination, kind)
            })
            target.springOpen = { [weak self] url in
                guard let self, let row = self.items.firstIndex(where: { $0.url.standardizedFileURL == url.standardizedFileURL })
                else { return false }
                self.table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                return true
            }
            table.fileDropTarget = target
            table.onPaneActivate = { [weak owner, weak self] in
                if let owner, let self, let index = owner.columns.firstIndex(where: { $0 === self }) { owner.active = index }
                owner?.onPaneActivate?()
            }
            table.onHorizontalMove = { [weak self] step in
                guard let self else { return false }
                return owner.move(from: self, by: step)
            }
            scroll.documentView = table
            scroll.hasVerticalScroller = true
            scroll.drawsBackground = false
            scroll.borderType = .noBorder
        }

        func numberOfRows(in tableView: NSTableView) -> Int { items.count }

        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            let view = TintedTableRowView()
            view.index = row
            if row < items.count {
                view.isPreviewed = owner.previewURLs.contains(items[row].url)
                view.labelBackground = LabelRendering.background(for: items[row])
            }
            return view
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard row < items.count else { return nil }
            let identifier = NSUserInterfaceItemIdentifier("columnCell")
            let cell = (tableView.makeView(withIdentifier: identifier, owner: self) as? FileNameCell)
                ?? FileNameCell(identifier: identifier)
            let item = items[row]
            cell.configure(item: item)
            cell.setCheckbox(visible: owner.showsCheckboxes,
                             checked: owner.checkedURLs.contains(item.url)) { [weak owner] in
                owner?.onToggleCheck?(item)
            }
            return cell
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            owner.selectionChanged(in: self)
        }

        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
            row < items.count ? FileDropTarget.writer(for: items[row].url) : nil
        }


        func tableView(_ tableView: NSTableView, menuFor event: NSEvent) -> NSMenu? {
            let row = tableView.row(at: tableView.convert(event.locationInWindow, from: nil))
            if row >= 0, !tableView.selectedRowIndexes.contains(row) {
                tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            }
            if row < 0 { tableView.deselectAll(nil) }
            return ContextMenuBuilder.build(hasSelection: !tableView.selectedRowIndexes.isEmpty,
                                            items: selectedItems, folder: url) { [weak self] action in
                guard let self else { return }
                if action == .newFolder || action == .paste || action == .selectAll || action == .refresh {
                    self.owner.onContextAction?(action, FileItem(url: self.url, values: URLResourceValues()))
                } else if row >= 0, row < self.items.count {
                    self.owner.onContextAction?(action, self.items[row])
                } else {
                    self.owner.onContextAction?(action, FileItem(url: self.url, values: URLResourceValues()))
                }
            }
        }

        @objc func doubleClicked() {
            let row = table.clickedRow
            guard row >= 0, row < items.count else { return }
            owner.onOpen?(items[row])
        }

        var selectedItems: [FileItem] {
            table.selectedRowIndexes.compactMap { $0 < items.count ? items[$0] : nil }
        }

        func dropLocation(at point: NSPoint) -> FileDropLocation {
            let row = table.row(at: table.convert(point, from: nil))
            if items.indices.contains(row), items[row].isBrowsable {
                return FileDropLocation(url: items[row].url, rect: table.rect(ofRow: row),
                                        springLoads: true, highlight: .row)
            }
            return FileDropLocation(url: url, rect: table.visibleRect)
        }

        func dropLocation(named name: String) -> FileDropLocation? {
            guard let row = items.firstIndex(where: { $0.name == name }) else { return nil }
            let rect = table.rect(ofRow: row)
            return dropLocation(at: table.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil))
        }

        func pasteboardWriter(named name: String) -> NSPasteboardWriting? {
            guard let row = items.firstIndex(where: { $0.name == name }) else { return nil }
            return tableView(table, pasteboardWriterForRow: row)
        }
    }

    var onFileDrop: (([URL], URL, FileOperationKind) -> Void)?
    var onPaneActivate: (() -> Void)?
    var onOpen: ((FileItem) -> Void)?
    var onContextAction: ((PaneAction, FileItem) -> Void)?
    var showsCheckboxes = false
    var checkedURLs: Set<URL> = []
    var onToggleCheck: ((FileItem) -> Void)?
    var previewURLs: Set<URL> = []
    /// How a folder's contents are listed for a new column.
    var loader: ((URL) -> [FileItem])?

    private let scroll = NSScrollView()
    private let canvas = FlippedView()
    private var columns: [Column] = []
    private var active = 0
    private var preview: NSView?
    private var previewURL: URL?
    private(set) var baseURL = PathUtil.normalize(URL(fileURLWithPath: NSHomeDirectory()))
    var fileDropTarget: FileDropTarget?

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { fileDropTarget?.update(sender) ?? [] }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { fileDropTarget?.update(sender) ?? [] }
    override func draggingExited(_ sender: NSDraggingInfo?) { fileDropTarget?.clear() }
    override func draggingEnded(_ sender: NSDraggingInfo) { fileDropTarget?.clear() }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { fileDropTarget?.accept(sender) ?? false }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        fileDropTarget?.drawRowHighlight()
    }

    func dropLocation(named name: String) -> FileDropLocation? {
        columns.first?.dropLocation(named: name)
    }

    func pasteboardWriter(named name: String) -> NSPasteboardWriting? {
        columns.first?.pasteboardWriter(named: name)
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        build()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        build()
    }

    private func build() {
        translatesAutoresizingMaskIntoConstraints = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasHorizontalScroller = true
        scroll.hasVerticalScroller = false
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.documentView = canvas
        addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    override func layout() {
        super.layout()
        layoutColumns()
    }

    // MARK: Content

    func scrollAnchor() -> ScrollAnchor? {
        guard columns.indices.contains(active) else { return nil }
        let column = columns[active]
        return column.table.scrollAnchor { row in
            column.items.indices.contains(row) ? column.items[row].url : nil
        }
    }

    func restore(_ anchor: ScrollAnchor) {
        guard columns.indices.contains(active) else { return }
        let column = columns[active]
        guard let row = column.items.firstIndex(where: { $0.url.standardizedFileURL.path == anchor.path }) else { return }
        column.table.restore(anchor, row: row)
    }

    /// Shows `items` as the first column. A reload keeps the selected path.
    func update(items: [FileItem], baseURL: URL) {
        let path = columns.map { $0.selectedItems.map(\.url.standardizedFileURL.path) }
        let sameFolder = self.baseURL == baseURL
        self.baseURL = baseURL
        removeColumns(from: 0)
        appendColumn(url: baseURL, items: items)
        if sameFolder { restore(path: path) }
    }

    private func restore(path: [[String]]) {
        for (index, paths) in path.enumerated() where index < columns.count && !paths.isEmpty {
            let wanted = Set(paths)
            let rows = IndexSet(columns[index].items.indices.filter { wanted.contains(columns[index].items[$0].url.standardizedFileURL.path) })
            columns[index].table.selectRowIndexes(rows, byExtendingSelection: false)
        }
    }

    func refreshAppearance() {
        for column in columns {
            let selection = column.table.selectedRowIndexes
            column.table.rowHeight = Zoom.size(22)
            column.table.reloadData()
            column.table.selectRowIndexes(selection, byExtendingSelection: false)
        }
    }

    func refreshCutDisplay() {
        for column in columns {
            column.table.enumerateAvailableRowViews { rowView, _ in
                for case let cell as FileNameCell in rowView.subviews { cell.applyCutDimming() }
            }
        }
    }

    func refreshCheckboxDisplay(for urls: Set<URL>? = nil) {
        for column in columns {
            for (row, item) in column.items.enumerated() {
                if let urls, !urls.contains(item.url) { continue }
                guard let cell = column.table.view(atColumn: 0, row: row, makeIfNecessary: false) as? FileNameCell else {
                    continue
                }
                cell.setCheckbox(visible: showsCheckboxes, checked: checkedURLs.contains(item.url)) { [weak self] in
                    self?.onToggleCheck?(item)
                }
            }
        }
    }

    private func appendColumn(url: URL, items: [FileItem]) {
        let column = Column(url: url, items: items, owner: self)
        columns.append(column)
        canvas.addSubview(column.scroll)
        layoutColumns()
        scrollToEnd()
    }

    private func removeColumns(from index: Int) {
        removePreview()
        guard index < columns.count else { return }
        for column in columns[index...] { column.scroll.removeFromSuperview() }
        columns.removeSubrange(index...)
        removePreview()
        active = min(active, max(columns.count - 1, 0))
    }

    private func removePreview() {
        preview?.removeFromSuperview()
        preview = nil
        previewURL = nil
    }

    private func layoutColumns() {
        let height = max(scroll.contentSize.height, 100)
        for (index, column) in columns.enumerated() {
            column.scroll.frame = NSRect(x: CGFloat(index) * Self.columnWidth, y: 0, width: Self.columnWidth, height: height)
        }
        var right = CGFloat(columns.count) * Self.columnWidth
        if let preview {
            preview.frame = NSRect(x: right, y: 0, width: Self.columnWidth + 40, height: height)
            right += Self.columnWidth + 40
        }
        canvas.frame = NSRect(x: 0, y: 0, width: max(right, scroll.contentSize.width), height: height)
    }

    private func scrollToEnd() {
        layoutSubtreeIfNeeded()
        canvas.scrollToVisible(NSRect(x: max(canvas.frame.width - 1, 0), y: 0, width: 1, height: 1))
    }

    // MARK: Selection

    private func selectionChanged(in column: Column) {
        guard let index = columns.firstIndex(where: { $0 === column }) else { return }
        active = index
        removeColumns(from: index + 1)
        active = index
        let selected = column.selectedItems
        if selected.count == 1, let item = selected.first {
            if item.isBrowsable {
                appendColumn(url: item.url, items: loader?(item.url) ?? [])
            } else {
                showPreview(for: item)
            }
        }
        NotificationCenter.default.post(name: .paneSelectionChanged, object: self)
    }

    private func showPreview(for item: FileItem) {
        let view = NSView()
        view.wantsLayer = true
        previewURL = item.url
        let icon = NSImageView(image: FileIconProvider.icon(for: item, size: 192) ?? NSImage())
        icon.imageScaling = .scaleProportionallyUpOrDown
        if !item.isDirectory && item.url.isFileURL {
            FileIconProvider.thumbnail(for: item.url, size: 192) { [weak self, weak icon] image in
                guard let image, let icon, self?.previewURL == item.url else { return }
                icon.image = image
            }
        }
        let name = NSTextField(wrappingLabelWithString: item.name)
        name.font = .systemFont(ofSize: 13, weight: .semibold)
        name.alignment = .center
        let details = NSTextField(wrappingLabelWithString:
            "\(item.kind)\n\(Format.bytes(item.size))\nModified \(Format.date(item.modified, friendly: Preferences.shared.friendlyDates))")
        details.font = .systemFont(ofSize: 11)
        details.textColor = .secondaryLabelColor
        details.alignment = .center
        let stack = NSStackView(views: [icon, name, details])
        stack.orientation = .vertical
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 96),
            icon.heightAnchor.constraint(equalToConstant: 96),
            stack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 24),
            stack.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -24),
        ])
        canvas.addSubview(view)
        preview = view
        layoutColumns()
        scrollToEnd()
    }

    /// Left and Right move between columns: Right enters the open folder's
    /// column, Left goes back to the one before.
    private func move(from column: Column, by step: Int) -> Bool {
        guard let index = columns.firstIndex(where: { $0 === column }) else { return false }
        let target = index + step
        guard target >= 0, target < columns.count else { return step < 0 ? false : true }
        let next = columns[target]
        if step > 0, next.table.selectedRowIndexes.isEmpty, !next.items.isEmpty {
            next.table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        }
        active = target
        window?.makeFirstResponder(next.table)
        return true
    }

    private var activeColumn: Column? {
        if active < columns.count, !columns[active].table.selectedRowIndexes.isEmpty { return columns[active] }
        return columns.last { !$0.table.selectedRowIndexes.isEmpty } ?? columns.first
    }

    /// The column the person is working in: where keys and index-based
    /// commands (find as you type, select, invert) act.
    private var focusedColumn: Column? {
        active < columns.count ? columns[active] : columns.first
    }

    var selectedItems: [FileItem] { activeColumn?.selectedItems ?? [] }
    var selectionCount: Int { activeColumn?.table.selectedRowIndexes.count ?? 0 }
    var allItems: [FileItem] { focusedColumn?.items ?? [] }

    func selectAll() { focusedColumn?.table.selectAll(nil) }

    func selectRows(_ indexes: IndexSet) {
        guard let column = focusedColumn else { return }
        column.table.selectRowIndexes(indexes, byExtendingSelection: false)
        if let row = indexes.first { column.table.scrollRowToVisible(row) }
    }

    func setPreview(_ urls: Set<URL>) {
        previewURLs = urls
        for column in columns {
            for row in 0..<column.table.numberOfRows {
                guard let view = column.table.rowView(atRow: row, makeIfNecessary: false) as? TintedTableRowView,
                      row < column.items.count else { continue }
                view.isPreviewed = urls.contains(column.items[row].url)
            }
        }
    }

    func scrollToRows(_ rows: IndexSet) {
        guard let first = rows.first, let column = focusedColumn else { return }
        column.table.scrollRowToVisible(first)
    }

    func focusTable() {
        window?.makeFirstResponder(activeColumn?.table)
    }

    /// Edits the name of `item` in place, wherever it is among the columns.
    @discardableResult
    func beginRename(item: FileItem, commit: @escaping (String) -> Void, cancel: @escaping () -> Void) -> Bool {
        let path = item.url.standardizedFileURL.path
        for column in columns {
            guard let row = column.items.firstIndex(where: { $0.url.standardizedFileURL.path == path }) else { continue }
            column.table.scrollRowToVisible(row)
            column.table.layoutSubtreeIfNeeded()
            guard let cell = column.table.view(atColumn: 0, row: row, makeIfNecessary: true) as? FileNameCell else { return false }
            cell.beginRename(commit: commit, cancel: cancel)
            return true
        }
        return false
    }

    /// Test hook: how many columns are open (not counting a preview).
    var columnCount: Int { columns.count }
    var hasPreview: Bool { preview != nil }
    /// How many preview panels are in the view; there must never be more than one.
    var previewCount: Int { canvas.subviews.filter { $0 !== preview && !($0 is NSScrollView) }.count + (preview == nil ? 0 : 1) }
    func selectItem(named name: String, inColumn index: Int) {
        guard index < columns.count, let row = columns[index].items.firstIndex(where: { $0.name == name }) else { return }
        columns[index].table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
    }
}

/// A plain view whose origin is the top left, so columns lay out from the top.
final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}
