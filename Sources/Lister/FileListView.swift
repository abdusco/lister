import AppKit
import ListerCore

/// Column identifiers for details mode. Exposed so the header can stay in sync
/// with the model's `SortKey`.
enum DetailsColumn: String, CaseIterable {
    case name
    case ext
    case size
    /// Opus's "Relative Size" bar graph.
    case relativeSize
    case modified
    case modifiedRelative
    case created
    case createdRelative
    case added
    case addedRelative
    case lastOpened
    case lastOpenedRelative
    case kind
    /// Flat View's folder-relative location; shown only while flattened.
    case location
    case tags
    case permissions
    case owner
    case group
    case dimensions
    case width
    case height
    case aspectRatio
    case duration
    case codecs
    case title
    case album
    case authors
    case year
    case genre
    case track
    case rating
    case comments

    var title: String {
        switch self {
        case .name: return "Name"
        case .ext: return "Ext"
        case .size: return "Size"
        case .relativeSize: return "Relative Size"
        case .modified: return "Date Modified"
        case .modifiedRelative: return "Date Modified (Relative)"
        case .created: return "Date Created"
        case .createdRelative: return "Date Created (Relative)"
        case .added: return "Date Added"
        case .addedRelative: return "Date Added (Relative)"
        case .lastOpened: return "Date Last Opened"
        case .lastOpenedRelative: return "Date Last Opened (Relative)"
        case .kind: return "Kind"
        case .location: return "Location"
        case .tags: return "Tags"
        case .permissions: return "Permissions"
        case .owner: return "Owner"
        case .group: return "Group"
        case .dimensions: return "Dimensions"
        case .width: return "Width"
        case .height: return "Height"
        case .aspectRatio: return "Aspect Ratio"
        case .duration: return "Duration"
        case .codecs: return "Codecs"
        case .title: return "Title"
        case .album: return "Album"
        case .authors: return "Authors"
        case .year: return "Year Recorded"
        case .genre: return "Musical Genre"
        case .track: return "Track Number"
        case .rating: return "Rating"
        case .comments: return "Comments"
        }
    }

    /// Columns shown in a new Details view.
    static let defaultVisible: Set<DetailsColumn> = [.name, .ext, .size, .modified, .created, .kind]

    /// Columns read lazily from `FileMetadataCache`.
    var needsMetadata: Bool {
        switch self {
        case .name, .ext, .size, .relativeSize, .modified, .modifiedRelative, .created, .createdRelative,
             .added, .addedRelative, .kind, .location, .tags:
            return false
        default:
            return true
        }
    }

    var width: CGFloat {
        switch self {
        case .name: return 260
        case .ext: return 52
        case .size: return 84
        case .relativeSize: return 100
        case .modified, .created, .added, .lastOpened: return 148
        case .modifiedRelative, .createdRelative, .addedRelative, .lastOpenedRelative: return 110
        case .kind: return 150
        case .location: return 180
        case .tags, .title, .album, .authors, .comments: return 140
        case .permissions: return 90
        case .owner, .group, .dimensions, .codecs, .genre: return 100
        case .duration, .year, .track, .rating, .width, .height, .aspectRatio: return 70
        }
    }

    var minWidth: CGFloat {
        switch self {
        case .name: return 120
        case .ext: return 40
        case .size, .relativeSize: return 60
        case .duration, .year, .track, .rating, .width, .height, .aspectRatio: return 50
        default: return 90
        }
    }

    var sortKey: SortKey? {
        switch self {
        case .name: return .name
        case .ext: return .extensionName
        case .size, .relativeSize: return .size
        case .modified, .modifiedRelative: return .modified
        case .created, .createdRelative: return .created
        case .added, .addedRelative: return .added
        case .kind: return .kind
        default: return nil
        }
    }
}

// MARK: - Details view

/// A column header where double-clicking the divider at a column's right edge
/// reports that column, so it can be sized to fit. A double-click elsewhere on
/// the header behaves as usual.
final class DividerAwareHeaderView: NSTableHeaderView {
    var onFitColumn: ((NSTableColumn) -> Void)?
    var onResizeColumn: (() -> Void)?
    private var resizeDrag: (column: NSTableColumn, startX: CGFloat, width: CGFloat)?

    /// How far either side of a divider still counts as on it.
    static let grabWidth: CGFloat = 6

    func dividerColumn(at point: NSPoint) -> NSTableColumn? {
        guard let table = tableView else { return nil }
        for index in 0..<table.numberOfColumns {
            let column = table.tableColumns[index]
            if column.isHidden || !column.resizingMask.contains(.userResizingMask) { continue }
            let edge = headerRect(ofColumn: index).maxX
            if abs(point.x - edge) <= Self.grabWidth { return column }
        }
        return nil
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        guard let table = tableView, table.allowsColumnResizing else { return }
        for index in 0..<table.numberOfColumns {
            let column = table.tableColumns[index]
            guard !column.isHidden, column.resizingMask.contains(.userResizingMask) else { continue }
            let edge = headerRect(ofColumn: index).maxX
            addCursorRect(NSRect(x: edge - Self.grabWidth, y: bounds.minY,
                                 width: 2 * Self.grabWidth, height: bounds.height), cursor: .resizeLeftRight)
        }
    }

    override func mouseDown(with event: NSEvent) {
        if let table = tableView {
            (table as? PaneActivating)?.onPaneActivate?()
            window?.makeFirstResponder(table)
        }
        let point = convert(event.locationInWindow, from: nil)
        if tableView?.allowsColumnResizing == true, let column = dividerColumn(at: point) {
            if event.clickCount == 2 {
                onFitColumn?(column)
            } else {
                resizeDrag = (column, point.x, column.width)
            }
            return
        }
        super.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let drag = resizeDrag else { super.mouseDragged(with: event); return }
        let x = convert(event.locationInWindow, from: nil).x
        drag.column.width = min(drag.column.maxWidth, max(drag.column.minWidth, drag.width + x - drag.startX))
        window?.invalidateCursorRects(for: self)
    }

    override func mouseUp(with event: NSEvent) {
        guard resizeDrag != nil else { super.mouseUp(with: event); return }
        resizeDrag = nil
        onResizeColumn?()
    }
}

/// Multi-column table view, opened by double-click and dragged to Finder.
final class FileDetailsView: NSView, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate, PaneActivating, TableContextMenuProvider {
    let tableView = ActivatingTableView()
    private let scroll = NSScrollView()

    var showsHorizontalGridLines: Bool {
        get { tableView.gridStyleMask.contains(.solidHorizontalGridLineMask) }
        set { setGridLine(.solidHorizontalGridLineMask, on: newValue) }
    }

    var showsVerticalGridLines: Bool {
        get { tableView.gridStyleMask.contains(.solidVerticalGridLineMask) }
        set { setGridLine(.solidVerticalGridLineMask, on: newValue) }
    }

    private func setGridLine(_ line: NSTableView.GridLineStyle, on: Bool) {
        if on { tableView.gridStyleMask.insert(line) } else { tableView.gridStyleMask.remove(line) }
    }

    var onPaneActivate: (() -> Void)? {
        get { tableView.onPaneActivate }
        set { tableView.onPaneActivate = newValue }
    }

    /// Folder that this view is currently listing; used to build drag images.
    var baseURL: URL = PathUtil.normalize(URL(fileURLWithPath: NSHomeDirectory()))
    private var items: [FileItem] = []
    private var sortOrder: ListingSort = .default

    var onOpen: ((FileItem) -> Void)?
    var onFolderSizeRequested: ((URL) -> Void)?
    /// Called after the user clicks a column header so the owner can persist and re-sort.
    var onSortRequested: ((ListingSort) -> Void)?
    /// Fired for context-menu actions; the pane resolves the target.
    var onContextAction: ((PaneAction, FileItem) -> Void)?
    /// Fired when the filter field text changes.
    var onFilterChanged: ((String) -> Void)?
    var showsCheckboxes = false
    var checkedURLs: Set<URL> = []
    var onToggleCheck: ((FileItem) -> Void)?
    var previewURLs: Set<URL> = []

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

        for column in DetailsColumn.allCases {
            let tableColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(column.rawValue))
            tableColumn.title = column.title
            tableColumn.width = column.width
            tableColumn.minWidth = column.minWidth
            if column.sortKey != nil {
                tableColumn.sortDescriptorPrototype = NSSortDescriptor(key: column.rawValue, ascending: true)
            }
            tableColumn.isHidden = !DetailsColumn.defaultVisible.contains(column)
            tableView.addTableColumn(tableColumn)
        }
        syncScriptColumns()
        scriptColumnsObserver = NotificationCenter.default.addObserver(forName: .scriptColumnsChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.syncScriptColumns()
                self?.tableView.reloadData()
            }
        }

        tableView.dataSource = self
        tableView.delegate = self
        tableView.allowsMultipleSelection = true
        tableView.allowsColumnReordering = true
        tableView.allowsColumnResizing = true
        tableView.usesAlternatingRowBackgroundColors = false
        tableView.backgroundColor = .clear
        tableView.rowHeight = Zoom.size(20)
        tableView.usesAutomaticRowHeights = false
        tableView.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        tableView.setDraggingSourceOperationMask(.copy, forLocal: true)
        tableView.registerForDraggedTypes([.fileURL])
        tableView.target = self
        tableView.doubleAction = #selector(doubleClicked)
        let header = DividerAwareHeaderView(frame: tableView.headerView?.frame ?? .zero)
        header.onFitColumn = { [weak self] column in self?.fitColumn(column) }
        header.onResizeColumn = { [weak self] in self?.onColumnsChanged?() }
        let columnMenu = NSMenu()
        columnMenu.delegate = self
        header.menu = columnMenu
        tableView.headerView = header

        scroll.documentView = tableView
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.horizontalScrollElasticity = .none
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.borderType = .noBorder

        addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    // MARK: Data

    /// Redraws cells after a display preference such as friendly dates changed.
    func redisplay() {
        tableView.reloadData()
    }

    /// Rows show a picture of the file in place of its icon.
    var showsThumbnails = false

    /// Redraws the rows, keeping the selection.
    func refreshAppearance() {
        let selection = tableView.selectedRowIndexes
        tableView.rowHeight = Zoom.size(20)
        tableView.reloadData()
        tableView.selectRowIndexes(selection, byExtendingSelection: false)
    }

    /// Updates the cut dimming on the rows on screen, without a full reload.
    func refreshCutDisplay() {
        tableView.enumerateAvailableRowViews { rowView, _ in
            for case let cell as FileNameCell in rowView.subviews { cell.applyCutDimming() }
        }
    }

    func refreshGhostDisplay() {
        tableView.enumerateAvailableRowViews { rowView, _ in
            for case let cell as FileNameCell in rowView.subviews { cell.applyGhost() }
        }
    }

    /// Repaints the checkboxes on visible rows without rebuilding the table.
    /// Checkbox state is cheap, and a full reload here made a multi-row Space
    /// press wait on icon and cell creation.
    func refreshCheckboxDisplay(for urls: Set<URL>? = nil) {
        let nameColumn = tableView.column(withIdentifier: NSUserInterfaceItemIdentifier(DetailsColumn.name.rawValue))
        guard nameColumn >= 0 else { return }
        tableView.enumerateAvailableRowViews { [weak self] _, row in
            guard let self, let itemIndex = self.itemIndex(row: row) else { return }
            let item = self.items[itemIndex]
            if let urls, !urls.contains(item.url) { return }
            guard let cell = self.tableView.view(atColumn: nameColumn, row: row, makeIfNecessary: false) as? FileNameCell else {
                return
            }
            cell.setCheckbox(visible: self.showsCheckboxes, checked: self.checkedURLs.contains(item.url)) { [weak self] in
                self?.onToggleCheck?(item)
            }
        }
    }

    /// Folder totals as they are calculated; folders without one show "—".
    private(set) var folderSizes: [URL: Int64] = [:]

    /// Replaces every folder total at once, e.g. when sizing is switched off.
    func setFolderSizes(_ sizes: [URL: Int64]) {
        guard folderSizes != sizes else { return }
        folderSizes = sizes
        relativeMaxima = nil
        refreshVisibleSizeCells()
    }

    func setFolderSize(_ bytes: Int64, for url: URL) {
        guard folderSizes[url] != bytes else { return }
        folderSizes[url] = bytes
        relativeMaxima = nil
        refreshVisibleSizeCells()
    }

    func addFolderSizes(_ additions: [URL: Int64]) {
        var changed = false
        for (url, bytes) in additions where folderSizes[url] != bytes {
            folderSizes[url] = bytes
            changed = true
        }
        guard changed else { return }
        relativeMaxima = nil
        refreshVisibleSizeCells()
    }

    /// Keep the existing cells (and any name editor) alive while scales change.
    private func refreshVisibleSizeCells() {
        let sizeColumn = tableView.column(withIdentifier: NSUserInterfaceItemIdentifier(DetailsColumn.size.rawValue))
        let relativeColumn = tableView.column(withIdentifier: NSUserInterfaceItemIdentifier(DetailsColumn.relativeSize.rawValue))
        tableView.enumerateAvailableRowViews { _, row in
            guard let index = self.itemIndex(row: row) else { return }
            let item = self.items[index]
            if sizeColumn >= 0, !self.tableView.tableColumns[sizeColumn].isHidden,
               let cell = self.tableView.view(atColumn: sizeColumn, row: row, makeIfNecessary: false) as? DetailTextCell {
                let text = self.cellText(.size, item).0
                if cell.textField?.stringValue != text { cell.textField?.stringValue = text }
                let graph = self.graphsBehindSize ? self.relativeSize(of: item).map { ($0, item.isDirectory) } : nil
                if cell.graph?.fraction != graph?.0 || cell.graph?.isFolder != graph?.1 { cell.graph = graph }
            }
            if relativeColumn >= 0, !self.tableView.tableColumns[relativeColumn].isHidden,
               let cell = self.tableView.view(atColumn: relativeColumn, row: row, makeIfNecessary: false) as? RelativeSizeCell {
                let fraction = self.relativeSize(of: item)
                if cell.fraction != fraction { cell.fraction = fraction }
                if cell.isFolder != item.isDirectory { cell.isFolder = item.isDirectory }
                cell.toolTip = fraction.map { "\(Int(($0 * 100).rounded()))%" }
            }
        }
    }

    /// Largest file and largest sized folder in each listed folder; files are
    /// measured against files and folders against folders, as in Opus.
    private var relativeMaxima: [String: (files: Int64, folders: Int64)]?

    /// How full an item's Relative Size bar is, or nil when it has no size yet.
    func relativeSize(of item: FileItem) -> Double? {
        let maxima: [String: (files: Int64, folders: Int64)]
        if let cached = relativeMaxima {
            maxima = cached
        } else {
            var built: [String: (files: Int64, folders: Int64)] = [:]
            for other in items {
                let parent = other.url.deletingLastPathComponent().standardizedFileURL.path
                var entry = built[parent] ?? (0, 0)
                if other.isDirectory {
                    entry.folders = max(entry.folders, folderSizes[other.url] ?? 0)
                } else {
                    entry.files = max(entry.files, other.size)
                }
                built[parent] = entry
            }
            relativeMaxima = built
            maxima = built
        }
        let parent = item.url.deletingLastPathComponent().standardizedFileURL.path
        guard let entry = maxima[parent] else { return nil }
        let separate = graphsSeparate
        if item.isDirectory {
            guard let bytes = folderSizes[item.url] else { return nil }
            let largest = separate ? entry.folders : max(entry.files, entry.folders)
            return largest > 0 ? Double(bytes) / Double(largest) : 0
        }
        let largest = separate ? entry.files : max(entry.files, entry.folders)
        return largest > 0 ? Double(item.size) / Double(largest) : 0
    }

    private var graphsSeparate = Preferences.shared.graphsSeparateFilesFolders
    private var graphsBehindSize = Preferences.shared.sizeGraphsBehindSize

    /// Picks up the relative size graph settings, redrawing only on a change.
    func syncGraphPreferences() {
        let preferences = Preferences.shared
        guard graphsSeparate != preferences.graphsSeparateFilesFolders
                || graphsBehindSize != preferences.sizeGraphsBehindSize else { return }
        graphsSeparate = preferences.graphsSeparateFilesFolders
        graphsBehindSize = preferences.sizeGraphsBehindSize
        refreshVisibleSizeCells()
    }

    /// Test access: whether the Size cell of an item draws a graph behind it.
    func sizeCellGraph(named name: String) -> Double? {
        guard let index = items.firstIndex(where: { $0.name == name }), let row = itemRows[index] else { return nil }
        let column = tableView.column(withIdentifier: NSUserInterfaceItemIdentifier(DetailsColumn.size.rawValue))
        return (tableView.view(atColumn: column, row: row, makeIfNecessary: true) as? DetailTextCell)?.graph?.fraction
    }

    /// Test access to the existing visible cell, without creating one.
    func visibleSizeCell(named name: String, column: DetailsColumn) -> NSView? {
        guard let index = items.firstIndex(where: { $0.name == name }), let row = itemRows[index] else { return nil }
        let columnIndex = tableView.column(withIdentifier: NSUserInterfaceItemIdentifier(column.rawValue))
        guard columnIndex >= 0 else { return nil }
        return tableView.view(atColumn: columnIndex, row: row, makeIfNecessary: false)
    }

    /// Test access: the bar fraction for a listed item.
    func relativeSize(named name: String) -> Double? {
        items.first { $0.name == name }.flatMap(relativeSize(of:))
    }

    // MARK: Column menu

    /// Right-clicking the header lists the columns that can be shown or hidden.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for column in DetailsColumn.allCases where column != .name && column != .location {
            let item = NSMenuItem(title: column.title, action: #selector(toggleColumn(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = column.rawValue
            item.state = tableView.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier(column.rawValue))?.isHidden == false ? .on : .off
            menu.addItem(item)
        }
        let scripted = ScriptColumns.shared.columns
        if !scripted.isEmpty { menu.addItem(.separator()) }
        for column in scripted {
            let item = NSMenuItem(title: column.title, action: #selector(toggleColumn(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = column.identifier
            item.state = tableView.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier(column.identifier))?.isHidden == false ? .on : .off
            menu.addItem(item)
        }
    }

    private var scriptColumnsObserver: NSObjectProtocol?

    /// Adds a (hidden) table column for each script column and removes the
    /// ones whose script went away. Visible ones stay where they are.
    private func syncScriptColumns() {
        let wanted = ScriptColumns.shared.columns
        let ids = Set(wanted.map(\.identifier))
        for column in tableView.tableColumns where ScriptColumns.isScriptColumn(column.identifier.rawValue)
            && !ids.contains(column.identifier.rawValue) {
            tableView.removeTableColumn(column)
        }
        for script in wanted {
            let identifier = NSUserInterfaceItemIdentifier(script.identifier)
            if let existing = tableView.tableColumn(withIdentifier: identifier) {
                existing.title = script.title
                continue
            }
            let column = NSTableColumn(identifier: identifier)
            column.title = script.title
            column.width = script.width
            column.minWidth = 30
            column.isHidden = true
            tableView.addTableColumn(column)
        }
        if !pendingScriptLayout.isEmpty, wanted.contains(where: { s in pendingScriptLayout.contains { $0.id == s.identifier } }) {
            let layout = pendingScriptLayout
            pendingScriptLayout = []
            applyColumnLayout(layout)
        }
    }

    /// The last layout asked for, kept when it names script columns that are
    /// not loaded yet, so they appear once the scripts are.
    private var pendingScriptLayout: [FormatColumn] = []

    @objc private func toggleColumn(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let column = tableView.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier(raw)) else { return }
        pendingScriptLayout = []
        column.isHidden.toggle()
        onColumnsChanged?()
    }

    /// Called when the person shows, hides, moves or resizes a column.
    var onColumnsChanged: (() -> Void)?
    private var applyingLayout = false

    /// The visible columns in order, as a folder format keeps them. Location
    /// belongs to Flat View, so it is left out.
    var columnLayout: [FormatColumn] {
        tableView.tableColumns.filter { !$0.isHidden && $0.identifier.rawValue != DetailsColumn.location.rawValue }
            .map { FormatColumn(id: $0.identifier.rawValue, width: Double($0.width)) }
    }

    static var defaultColumnLayout: [FormatColumn] {
        DetailsColumn.allCases.filter { DetailsColumn.defaultVisible.contains($0) }
            .map { FormatColumn(id: $0.rawValue, width: Double($0.width)) }
    }

    func applyColumnLayout(_ layout: [FormatColumn]) {
        applyingLayout = true
        defer { applyingLayout = false }
        let wanted = layout.filter {
            (DetailsColumn(rawValue: $0.id) != nil || ScriptColumns.isScriptColumn($0.id)) && $0.id != DetailsColumn.location.rawValue
        }
        let present = wanted.filter { tableView.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier($0.id)) != nil }
        pendingScriptLayout = present.count < wanted.count ? layout : []
        let ids = Set(present.map(\.id))
        for column in tableView.tableColumns {
            let id = column.identifier.rawValue
            guard id != DetailsColumn.location.rawValue else { continue }
            column.isHidden = !(ids.contains(id) || id == DetailsColumn.name.rawValue)
        }
        for (target, spec) in present.enumerated() {
            let identifier = NSUserInterfaceItemIdentifier(spec.id)
            guard let current = tableView.tableColumns.firstIndex(where: { $0.identifier == identifier }) else { continue }
            if current != target { tableView.moveColumn(current, toColumn: target) }
            tableView.tableColumns[target].width = CGFloat(max(spec.width, Double(tableView.tableColumns[target].minWidth)))
        }
    }

    func tableViewColumnDidMove(_ notification: Notification) {
        if !applyingLayout { onColumnsChanged?() }
    }

    func tableViewColumnDidResize(_ notification: Notification) {
        // Only a drag on the header counts; the table also resizes the last
        // column itself whenever the pane changes size.
        guard !applyingLayout, NSApp.currentEvent?.type == .leftMouseDragged || NSApp.currentEvent?.type == .leftMouseUp else { return }
        onColumnsChanged?()
    }

    /// Shows or hides a column by name. Used by `Set COLUMNS`-style commands and tests.
    func setColumn(_ column: DetailsColumn, visible: Bool) {
        tableView.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier(column.rawValue))?.isHidden = !visible
    }

    func isColumnVisible(_ column: DetailsColumn) -> Bool {
        tableView.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier(column.rawValue))?.isHidden == false
    }

    func setLocationVisible(_ visible: Bool) {
        guard let column = tableView.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier(DetailsColumn.location.rawValue)),
              column.isHidden == visible else { return }
        column.isHidden = !visible
    }

    private var appliedLabelGeneration = LabelRendering.generation

    /// Opt-in CPU phase timings for the off-screen stress diagnostic.
    var onUpdatePhaseForTesting: ((String, Double) -> Void)?

    func update(items: [FileItem], baseURL: URL, sortOrder: ListingSort, groups: [ItemGroup] = []) {
        var phaseStart = onUpdatePhaseForTesting == nil ? 0 : ProcessInfo.processInfo.systemUptime
        func phase(_ name: String) {
            guard let report = onUpdatePhaseForTesting else { return }
            let now = ProcessInfo.processInfo.systemUptime
            report(name, (now - phaseStart) * 1000)
            phaseStart = now
        }
        // File metadata can stay identical while Settings changes its styling.
        let labelsChanged = appliedLabelGeneration != LabelRendering.generation
        appliedLabelGeneration = LabelRendering.generation
        let sameFolder = baseURL == self.baseURL
        let previous = self.items
        let wasGrouped = !self.groups.isEmpty
        let expansionNeedsReload = expansionChanged
        expansionChanged = false
        self.items = items
        self.groups = groups
        relativeMaxima = nil
        self.baseURL = baseURL
        self.sortOrder = sortOrder
        applySortIndicator()
        rebuildRows()
        phase("row-mapping")
        // reloadData throws every cell away and builds new ones, which made a
        // re-sort or a Settings toggle slow. Refreshing the rows on screen
        // reuses their cells instead, and only the rows whose file changed.
        guard sameFolder, !wasGrouped, groups.isEmpty, tableView.numberOfRows > 0 else {
            tableView.reloadData()
            phase("full-reload")
            return
        }
        let edits = rowEdits(from: previous, to: items)
        phase("row-diff")
        if let edits, !edits.removed.isEmpty || !edits.inserted.isEmpty {
            tableView.beginUpdates()
            tableView.removeRows(at: edits.removed, withAnimation: [])
            tableView.insertRows(at: edits.inserted, withAnimation: [])
            tableView.endUpdates()
        } else if tableView.numberOfRows != rows.count {
            tableView.noteNumberOfRowsChanged()
        }
        var loaded = IndexSet()
        tableView.enumerateAvailableRowViews { _, row in if row >= 0, row < self.rows.count { loaded.insert(row) } }
        phase("apply-row-edits")
        guard !loaded.isEmpty else { return }
        let changed = expansionNeedsReload || labelsChanged
            ? loaded : changedRows(from: previous, rows: loaded, edits: edits)
        phase("visible-diff")
        if !changed.isEmpty {
            tableView.reloadData(forRowIndexes: changed, columnIndexes: IndexSet(integersIn: 0..<tableView.numberOfColumns))
        }
        // Relative date text changes as time passes even when the file's
        // metadata is identical, so refresh those visible cells on every list update.
        refreshRelativeDateCells(in: loaded)
        for row in changed {
            guard let view = tableView.rowView(atRow: row, makeIfNecessary: false) as? TintedTableRowView else { continue }
            view.isPreviewed = itemIndex(row: row).map { previewURLs.contains(self.items[$0].url) } ?? false
            view.labelBackground = itemIndex(row: row).flatMap { LabelRendering.background(for: self.items[$0]) }
        }
        // Only relative graphs depend on changes outside the loaded rows.
        // Don't deep-compare a whole folder to refresh hidden graph columns.
        let relativeColumn = tableView.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier(DetailsColumn.relativeSize.rawValue))
        let sizeColumn = tableView.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier(DetailsColumn.size.rawValue))
        let showsGraphs = relativeColumn?.isHidden == false || (graphsBehindSize && sizeColumn?.isHidden == false)
        if showsGraphs, previous != items {
            refreshVisibleSizeCells()
        }
        phase("cells")
    }

    /// Redraws visible relative-date cells even when the underlying file data
    /// did not change (for example, after an explicit Refresh).
    private func refreshRelativeDateCells(in visibleRows: IndexSet) {
        let dateColumns = [DetailsColumn.modifiedRelative, .createdRelative, .addedRelative, .lastOpenedRelative]
        let columns = IndexSet(dateColumns.compactMap { column -> Int? in
            let index = tableView.column(withIdentifier: NSUserInterfaceItemIdentifier(column.rawValue))
            return index >= 0 && !tableView.tableColumns[index].isHidden ? index : nil
        })
        guard !columns.isEmpty else { return }
        let itemRows = IndexSet(visibleRows.filter { itemIndex(row: $0) != nil })
        guard !itemRows.isEmpty else { return }
        tableView.reloadData(forRowIndexes: itemRows, columnIndexes: columns)
    }

    // MARK: Expandable folders

    private var expansionEnabled = false
    private var expandedPaths: Set<String> = []
    private var depths: [String: Int] = [:]
    private var expansionChanged = false
    var onToggleExpansion: ((FileItem) -> Void)?

    /// Which folders are open inline, and how deep each listed item sits.
    func setExpansion(enabled: Bool, expanded: Set<String>, depths: [String: Int]) {
        expansionChanged = expansionChanged || expansionEnabled != enabled || expandedPaths != expanded || self.depths != depths
        expansionEnabled = enabled
        expandedPaths = expanded
        self.depths = depths
    }

    // MARK: Groups

    private enum Row { case header(Int), item(Int) }
    private var groups: [ItemGroup] = []
    private var collapsed: Set<String> = []
    private var rows: [Row] = []
    private var itemRows: [Int: Int] = [:]

    /// One header row per group, then the items of the groups that are open.
    private func rebuildRows() {
        rows = []
        itemRows = [:]
        if groups.isEmpty {
            rows = items.indices.map { .item($0) }
            for index in items.indices { itemRows[index] = index }
            return
        }
        for (g, group) in groups.enumerated() {
            rows.append(.header(g))
            if collapsed.contains(group.title) { continue }
            for index in group.range {
                itemRows[index] = rows.count
                rows.append(.item(index))
            }
        }
    }

    func itemIndex(row: Int) -> Int? {
        guard row >= 0, row < rows.count, case .item(let index) = rows[row] else { return nil }
        return index
    }

    /// The rows on screen whose file is not the one they showed before, so a
    /// refresh that added or removed a file elsewhere leaves their cells alone.
    private func changedRows(from previous: [FileItem], rows loaded: IndexSet,
                             edits: (removed: IndexSet, inserted: IndexSet)?) -> IndexSet {
        var changed = IndexSet()
        for row in loaded {
            guard let index = itemIndex(row: row) else { continue }
            var oldIndex = index
            if let edits {
                if edits.inserted.contains(index) {
                    changed.insert(row)
                    continue
                }
                // Edits preserve the order of surviving items. Translate just
                // the loaded rows back into the old snapshot, instead of
                // hashing every file into a temporary URL dictionary.
                oldIndex -= edits.inserted.count(in: 0..<index)
                for range in edits.removed.rangeView {
                    guard range.lowerBound <= oldIndex else { break }
                    oldIndex += range.count
                }
            }
            if oldIndex >= previous.count || previous[oldIndex] != items[index] {
                changed.insert(row)
            }
        }
        return changed
    }

    /// Reuse rows only when the common items keep their order. Re-sorts and
    /// ambiguous duplicate identities fall back to visible-row comparisons.
    private func rowEdits(from old: [FileItem], to new: [FileItem]) -> (removed: IndexSet, inserted: IndexSet)? {
        // Most refreshes keep the same identities or change one contiguous
        // span. Compare their stable edges before allocating whole-folder sets.
        let shared = min(old.count, new.count)
        var prefix = 0
        while prefix < shared, old[prefix].url == new[prefix].url { prefix += 1 }
        var suffix = 0
        while suffix < shared - prefix,
              old[old.count - suffix - 1].url == new[new.count - suffix - 1].url { suffix += 1 }
        if prefix + suffix == shared {
            return (IndexSet(integersIn: prefix..<(old.count - suffix)),
                    IndexSet(integersIn: prefix..<(new.count - suffix)))
        }
        let oldURLs = old.map(\.url), newURLs = new.map(\.url)
        let oldSet = Set(oldURLs), newSet = Set(newURLs)
        guard oldSet.count == old.count, newSet.count == new.count,
              oldURLs.filter({ newSet.contains($0) }) == newURLs.filter({ oldSet.contains($0) }) else { return nil }
        return (IndexSet(oldURLs.indices.filter { !newSet.contains(oldURLs[$0]) }),
                IndexSet(newURLs.indices.filter { !oldSet.contains(newURLs[$0]) }))
    }

    func toggleGroup(_ index: Int) {
        guard index < groups.count else { return }
        let title = groups[index].title
        if !collapsed.insert(title).inserted { collapsed.remove(title) }
        relayoutKeepingSelection()
    }

    func collapseAllGroups() { collapsed = Set(groups.map(\.title)); relayoutKeepingSelection() }
    func expandAllGroups() { collapsed = []; relayoutKeepingSelection() }
    var collapsedGroupCount: Int { collapsed.count }

    private func relayoutKeepingSelection() {
        let selected = Set(selectedItems.map(\.url))
        rebuildRows()
        tableView.reloadData()
        let rows = IndexSet(items.indices.filter { selected.contains(items[$0].url) }.compactMap { itemRows[$0] })
        tableView.selectRowIndexes(rows, byExtendingSelection: false)
    }

    /// Selects every item of a group (clicking its header).
    func selectGroup(_ index: Int) {
        guard index < groups.count else { return }
        if collapsed.contains(groups[index].title) { toggleGroup(index) }
        selectRows(IndexSet(groups[index].range))
    }

    /// Test hook: row count including headers.
    var rowCount: Int { rows.count }

    /// Test hook: the names the Name cells actually show, top to bottom.
    var displayedNames: [String] {
        let column = tableView.column(withIdentifier: NSUserInterfaceItemIdentifier(DetailsColumn.name.rawValue))
        guard column >= 0 else { return [] }
        return (0..<tableView.numberOfRows).compactMap {
            (tableView.view(atColumn: column, row: $0, makeIfNecessary: true) as? NSTableCellView)?.textField?.stringValue
        }
    }

    var selectedItems: [FileItem] {
        tableView.selectedRowIndexes.compactMap { itemIndex(row: $0).map { items[$0] } }
    }

    var selectionCount: Int { selectedItems.count }

    var allItems: [FileItem] { items }

    func columnWidth(_ column: DetailsColumn) -> CGFloat {
        tableView.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier(column.rawValue))?.width ?? 0
    }

    /// Test hook: what a double-click on the divider after `column` does.
    @discardableResult
    func doubleClickDivider(after column: DetailsColumn) -> Bool {
        guard let header = tableView.headerView as? DividerAwareHeaderView,
              let index = tableView.tableColumns.firstIndex(where: { $0.identifier.rawValue == column.rawValue }) else { return false }
        let point = NSPoint(x: header.headerRect(ofColumn: index).maxX + 2, y: header.bounds.midY)
        guard let hit = header.dividerColumn(at: point) else { return false }
        header.onFitColumn?(hit)
        return true
    }

    func selectAll() {
        tableView.selectRowIndexes(IndexSet(rows.indices.filter { itemIndex(row: $0) != nil }), byExtendingSelection: false)
    }

    /// Starts editing the name of the item at `index` in place.
    @discardableResult
    func beginRename(at index: Int, commit: @escaping (String) -> Void, cancel: @escaping () -> Void) -> Bool {
        guard index >= 0, index < items.count else { return false }
        if let group = groups.firstIndex(where: { $0.range.contains(index) }), collapsed.contains(groups[group].title) {
            toggleGroup(group)
        }
        guard let row = itemRows[index] else { return false }
        tableView.scrollRowToVisible(row)
        tableView.layoutSubtreeIfNeeded()
        guard let cell = tableView.view(atColumn: tableView.column(withIdentifier: NSUserInterfaceItemIdentifier(DetailsColumn.name.rawValue)),
                                        row: row, makeIfNecessary: true) as? FileNameCell else { return false }
        cell.beginRename(commit: commit, cancel: cancel)
        keepRowInView(row)
        return true
    }

    /// Holding Down through a run of rename rows must keep the edited row on
    /// screen; scroll now and again once the editor has taken focus.
    private func keepRowInView(_ row: Int) {
        tableView.scrollToVisible(tableView.rect(ofRow: row))
        DispatchQueue.main.async { [weak self] in
            guard let self, row < self.tableView.numberOfRows else { return }
            self.tableView.scrollToVisible(self.tableView.rect(ofRow: row))
        }
    }

    func scrollAnchor() -> ScrollAnchor? {
        tableView.scrollAnchor { self.itemIndex(row: $0).map { self.items[$0].url } }
    }

    func restore(_ anchor: ScrollAnchor) {
        guard let index = items.firstIndex(where: { $0.url.standardizedFileURL.path == anchor.path }),
              let row = itemRows[index] else { return }
        tableView.restore(anchor, row: row)
    }

    /// Selects the items at these positions in the arranged item list.
    func selectRows(_ indexes: IndexSet) {
        let rows = IndexSet(indexes.compactMap { itemRows[$0] })
        tableView.selectRowIndexes(rows, byExtendingSelection: false)
        if let first = rows.first { tableView.scrollRowToVisible(first) }
    }

    func focusTable() {
        viewWindow?.makeFirstResponder(tableView)
    }

    private var viewWindow: NSWindow? { window }

    private func applySortIndicator() {
        for column in tableView.tableColumns {
            let matches = DetailsColumn(rawValue: column.identifier.rawValue)?.sortKey == sortOrder.key
            tableView.setIndicatorImage(matches ? NSImage(named: sortOrder.ascending
                ? "NSAscendingSortIndicator" : "NSDescendingSortIndicator") : nil,
                in: column)
        }
    }

    // MARK: Actions

    /// The text a cell shows for a column, and how it is aligned.
    private func cellText(_ column: DetailsColumn, _ item: FileItem) -> (String, NSTextAlignment) {
        switch column {
        case .ext:
            return (item.extensionKey, .left)
        case .size:
            if item.isDirectory {
                return (folderSizes[item.url].map(Format.bytesShort) ?? "—", .right)
            }
            return (Format.bytesShort(item.size), .right)
        case .relativeSize:
            return ("", .left)
        case .modified:
            return (Format.date(item.modified, friendly: Preferences.shared.friendlyDates), .left)
        case .modifiedRelative:
            return (Format.relativeDate(item.modified) ?? "—", .left)
        case .created:
            return (Format.date(item.created, friendly: Preferences.shared.friendlyDates), .left)
        case .createdRelative:
            return (Format.relativeDate(item.created) ?? "—", .left)
        case .added:
            return (Format.date(item.added, friendly: Preferences.shared.friendlyDates), .left)
        case .addedRelative:
            return (Format.relativeDate(item.added) ?? "—", .left)
        case .lastOpened, .lastOpenedRelative, .permissions, .owner, .group, .dimensions, .width, .height,
             .aspectRatio, .duration, .codecs, .title, .album, .authors, .year, .genre, .track, .rating, .comments:
            let numeric: Set<DetailsColumn> = [.duration, .track, .width, .height, .aspectRatio]
            return (metadataText(column, item), numeric.contains(column) ? .right : .left)
        case .kind:
            return (item.kind, .left)
        case .name:
            return (item.name, .left)
        case .location:
            return (item.location(relativeTo: baseURL), .left)
        case .tags:
            return (item.tags.joined(separator: ", "), .left)
        }
    }

    /// Text for a column read from Spotlight or file ownership. The first
    /// request starts a background read; the row is redrawn when it arrives.
    private func metadataText(_ column: DetailsColumn, _ item: FileItem) -> String {
        let url = item.url
        guard let meta = FileMetadataCache.shared.metadata(for: item, ready: { [weak self] in
            self?.metadataArrived(for: url)
        }) else { return "" }
        switch column {
        case .lastOpened: return Format.date(meta.lastOpened, friendly: Preferences.shared.friendlyDates)
        case .lastOpenedRelative: return Format.relativeDate(meta.lastOpened) ?? "—"
        case .permissions: return meta.permissions
        case .owner: return meta.owner
        case .group: return meta.group
        case .dimensions: return meta.dimensions
        case .width: return meta.pixelWidth.map(String.init) ?? ""
        case .height: return meta.pixelHeight.map(String.init) ?? ""
        case .aspectRatio: return meta.aspectRatio
        case .duration: return meta.duration
        case .codecs: return meta.codecs
        case .title: return meta.title
        case .album: return meta.album
        case .authors: return meta.authors
        case .year: return meta.year
        case .genre: return meta.genre
        case .track: return meta.track
        case .rating: return meta.rating
        case .comments: return meta.comments
        default: return ""
        }
    }

    private var metadataRefresh: Set<URL> = []

    /// Coalesces redraws as metadata for many rows arrives together.
    private func metadataArrived(for url: URL) {
        let first = metadataRefresh.isEmpty
        metadataRefresh.insert(url)
        guard first else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let urls = self.metadataRefresh
            self.metadataRefresh = []
            let rows = IndexSet(self.items.indices.filter { urls.contains(self.items[$0].url) }.compactMap { self.itemRows[$0] })
            let columns = IndexSet(self.tableView.tableColumns.indices.filter {
                DetailsColumn(rawValue: self.tableView.tableColumns[$0].identifier.rawValue)?.needsMetadata == true
            })
            guard !rows.isEmpty, !columns.isEmpty else { return }
            self.tableView.reloadData(forRowIndexes: rows, columnIndexes: columns)
        }
    }

    /// Sizes a column to fit its widest cell or its title, whichever is wider
    /// (double-clicking the divider after it in the header).
    func fitColumn(_ tableColumn: NSTableColumn) {
        guard let column = DetailsColumn(rawValue: tableColumn.identifier.rawValue) else { return }
        let bodyFont = Zoom.font(ofSize: column == .name ? 12 : 11)
        let boldFont = Zoom.font(ofSize: 12, weight: .medium)
        // On huge folders, measure visible rows + longest-named items instead of
        // running CoreText layout on every single row synchronously.
        let candidates: [FileItem]
        if items.count <= 400 {
            candidates = items
        } else {
            var picked: [FileItem] = []
            picked.reserveCapacity(400)
            let visible = tableView.rows(in: tableView.visibleRect)
            if visible.length > 0 {
                for row in visible.location..<(visible.location + visible.length) {
                    if let idx = itemIndex(row: row) { picked.append(items[idx]) }
                }
            }
            let byLength = items.sorted { $0.name.count > $1.name.count }
            picked.append(contentsOf: byLength.prefix(200))
            candidates = picked
        }
        var widest: CGFloat = 0
        for item in candidates {
            let font = column == .name && item.isDirectory ? boldFont : bodyFont
            let width = (cellText(column, item).0 as NSString).size(withAttributes: [.font: font]).width
            widest = max(widest, width)
        }
        // Cell padding: 4 each side, or icon (3 + 16 + 5) and 4 for names.
        let padding: CGFloat = column == .name ? 12 + Zoom.size(16) : 8
        let title = (tableColumn.title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11, weight: .medium)]).width + 24
        let target = max(widest + padding + 2, title)
        tableColumn.width = min(max(target.rounded(.up), tableColumn.minWidth), 700)
    }

    @objc private func doubleClicked() {
        let row = tableView.clickedRow
        guard let index = itemIndex(row: row) else { return }
        onOpen?(items[index])
    }

    func tableView(_ tableView: NSTableView, didClick tableColumn: NSTableColumn) {
        guard var key = DetailsColumn(rawValue: tableColumn.identifier.rawValue)?.sortKey else { return }
        var order = sortOrder
        if order.key == key {
            order.ascending.toggle()
        } else {
            order.key = key
            order.ascending = true
        }
        key = order.key
        sortOrder = order
        applySortIndicator()
        onSortRequested?(order)
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        NotificationCenter.default.post(name: .paneSelectionChanged, object: self)
    }

    func tableView(_ tableView: NSTableView, menuFor event: NSEvent) -> NSMenu? {
        let row = tableView.row(at: tableView.convert(event.locationInWindow, from: nil))
        if case .header(let group)? = row >= 0 && row < rows.count ? rows[row] : nil {
            return groupMenu(for: group)
        }
        if row >= 0, !tableView.selectedRowIndexes.contains(row) {
            tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        if row < 0 { tableView.deselectAll(nil) }
        return ContextMenuBuilder.build(hasSelection: tableView.selectedRowIndexes.count > 0,
                                        items: selectedItems, folder: baseURL) { [weak self] action in
            guard let self else { return }
            if action == .newFolder || action == .paste || action == .selectAll || action == .refresh {
                self.onContextAction?(action, FileItem(url: self.baseURL, values: URLResourceValues()))
                return
            }
            let item = self.itemIndex(row: row).map { self.items[$0] }
                ?? FileItem(url: self.baseURL, values: URLResourceValues())
            self.onContextAction?(action, item)
        }
    }

    // MARK: Drag source

    func dropLocation(at point: NSPoint) -> FileDropLocation {
        let row = tableView.row(at: tableView.convert(point, from: nil))
        if let index = itemIndex(row: row), items[index].isBrowsable {
            return FileDropLocation(url: items[index].url, rect: tableView.rect(ofRow: row),
                                    springLoads: true, highlight: .row)
        }
        return FileDropLocation(url: baseURL, rect: tableView.visibleRect)
    }

    func dropLocation(named name: String) -> FileDropLocation? {
        guard let index = items.firstIndex(where: { $0.name == name }),
              let row = itemRows[index] else { return nil }
        let rect = tableView.rect(ofRow: row)
        return dropLocation(at: tableView.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil))
    }

    func pasteboardWriter(named name: String) -> NSPasteboardWriting? {
        guard let index = items.firstIndex(where: { $0.name == name }),
              let row = itemRows[index] else { return nil }
        return tableView(tableView, pasteboardWriterForRow: row)
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard let index = itemIndex(row: row) else { return nil }
        // Multi-file drags are assembled by the table from each row's writer.
        return FileDropTarget.writer(for: items[index].url)
    }

    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
        if case .header? = row < rows.count ? rows[row] : nil { return true }
        return false
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        itemIndex(row: row) != nil
    }

    private func groupMenu(for group: Int) -> NSMenu {
        let menu = NSMenu()
        let isCollapsed = collapsed.contains(groups[group].title)
        for (title, action) in [(isCollapsed ? "Expand Group" : "Collapse Group", #selector(groupMenuToggle(_:))),
                                ("Select Group", #selector(groupMenuSelect(_:))),
                                ("Collapse All Groups", #selector(groupMenuCollapseAll(_:))),
                                ("Expand All Groups", #selector(groupMenuExpandAll(_:)))] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.tag = group
            menu.addItem(item)
        }
        return menu
    }

    @objc private func groupMenuToggle(_ sender: NSMenuItem) { toggleGroup(sender.tag) }
    @objc private func groupMenuSelect(_ sender: NSMenuItem) { selectGroup(sender.tag) }
    @objc private func groupMenuCollapseAll(_ sender: NSMenuItem) { collapseAllGroups() }
    @objc private func groupMenuExpandAll(_ sender: NSMenuItem) { expandAllGroups() }

    /// Rows are populated from `viewFor` rather than cell-based tables, so the
    /// table must be told each row exists. Omitting this yields a correctly
    /// sized table full of empty rows.
    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView,
                   draggingSession session: NSDraggingSession,
                   willBeginAt screenPoint: NSPoint,
                   forRowIndexes rowIndexes: IndexSet) {
        session.draggingFormation = .stack
    }

    // MARK: Views

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        // Reused like the cells: a fresh row view on every reload also threw
        // away the cells inside it, which made each refresh rebuild the table.
        let identifier = NSUserInterfaceItemIdentifier("row")
        let view = tableView.makeView(withIdentifier: identifier, owner: self) as? TintedTableRowView ?? TintedTableRowView()
        view.identifier = identifier
        view.index = row
        view.isPreviewed = false
        view.labelBackground = nil
        if let itemRow = itemIndex(row: row) {
            view.isPreviewed = previewURLs.contains(items[itemRow].url)
            view.labelBackground = LabelRendering.background(for: items[itemRow])
        }
        return view
    }

    func setPreview(_ urls: Set<URL>) {
        previewURLs = urls
        tableView.enumerateAvailableRowViews { [weak self] rowView, row in
            guard let self, let view = rowView as? TintedTableRowView,
                  let itemRow = self.itemIndex(row: row) else { return }
            view.isPreviewed = urls.contains(self.items[itemRow].url)
        }
    }

    func scrollToRows(_ rows: IndexSet) {
        guard let first = rows.first, let row = itemRows[first] else { return }
        tableView.scrollRowToVisible(row)
    }

    /// Test access: the name cell and row an item is drawn in.
    var rowHeightForTesting: CGFloat { tableView.rowHeight }

    func labelAppearance(named name: String) -> (cell: FileNameCell, row: TintedTableRowView)? {
        guard let item = items.firstIndex(where: { $0.name == name }), let row = itemRows[item],
              let rowView = tableView.rowView(atRow: row, makeIfNecessary: true) as? TintedTableRowView,
              let column = tableView.tableColumns.firstIndex(where: { $0.identifier.rawValue == DetailsColumn.name.rawValue }),
              let cell = tableView.view(atColumn: column, row: row, makeIfNecessary: true) as? FileNameCell else {
            return nil
        }
        return (cell, rowView)
    }

    /// Test access: whether an item's row is showing the find preview edge.
    func isPreviewing(named name: String) -> Bool {
        guard let item = items.firstIndex(where: { $0.name == name }),
              let row = itemRows[item],
              let view = tableView.rowView(atRow: row, makeIfNecessary: false) as? TintedTableRowView else {
            return false
        }
        return view.isPreviewed
    }


    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        if case .header(let group)? = row < rows.count ? rows[row] : nil {
            let headerID = NSUserInterfaceItemIdentifier("groupHeader")
            let header = (tableView.makeView(withIdentifier: headerID, owner: self) as? GroupHeaderView)
                ?? GroupHeaderView()
            header.identifier = headerID
            let info = groups[group]
            header.configure(title: info.title, count: info.range.count, collapsed: collapsed.contains(info.title))
            header.onToggle = { [weak self] in self?.toggleGroup(group) }
            header.onSelect = { [weak self] in self?.selectGroup(group) }
            return header
        }
        guard let tableColumn, let itemRow = itemIndex(row: row) else { return nil }
        let item = items[itemRow]
        if ScriptColumns.isScriptColumn(tableColumn.identifier.rawValue),
           let script = ScriptColumns.shared.column(tableColumn.identifier.rawValue) {
            let cell = textCell(NSUserInterfaceItemIdentifier("cell.script"))
            let url = item.url, identifier = script.identifier
            cell.textField?.stringValue = ScriptColumns.shared.text(script, for: item) { [weak self] in
                self?.scriptValueArrived(for: url, column: identifier)
            }
            cell.textField?.font = Zoom.font(ofSize: 11)
            cell.textField?.alignment = script.alignment
            cell.normalTextColor = LabelRendering.textColor(for: LabelRendering.style(for: item),
                                                            default: item.isHidden ? .tertiaryLabelColor : .secondaryLabelColor)
            cell.toolTip = nil
            cell.graph = nil
            return cell
        }
        let column = DetailsColumn(rawValue: tableColumn.identifier.rawValue) ?? .name
        let identifier = NSUserInterfaceItemIdentifier("cell.\(column.rawValue)")

        if column == .name {
            let cell: FileNameCell
            if let reused = tableView.makeView(withIdentifier: identifier, owner: self) as? FileNameCell {
                cell = reused
            } else {
                cell = FileNameCell(identifier: identifier)
            }
            cell.configure(item: item, thumbnails: showsThumbnails, folderSize: { [weak self] in self?.folderSizes[$0] },
                           requestSize: { [weak self] in self?.onFolderSizeRequested?($0) })
            cell.setCheckbox(visible: showsCheckboxes, checked: checkedURLs.contains(item.url)) { [weak self] in
                self?.onToggleCheck?(item)
            }
            if expansionEnabled {
                let path = item.url.standardizedFileURL.path
                let state: FileNameCell.Expansion = item.isBrowsable && item.isDirectory
                    ? (expandedPaths.contains(path) ? .expanded : .collapsed) : .none
                cell.setExpansion(state, depth: depths[path] ?? 0, reserve: true) { [weak self] in
                    self?.onToggleExpansion?(item)
                }
            }
            return cell
        }

        if column == .relativeSize {
            let cell = tableView.makeView(withIdentifier: identifier, owner: self) as? RelativeSizeCell ?? RelativeSizeCell()
            cell.identifier = identifier
            cell.fraction = relativeSize(of: item)
            cell.isFolder = item.isDirectory
            cell.toolTip = cell.fraction.map { "\(Int(($0 * 100).rounded()))%" }
            return cell
        }

        let cell = textCell(identifier)

        let (text, alignment) = cellText(column, item)
        cell.textField?.stringValue = text
        cell.textField?.font = Zoom.font(ofSize: 11)
        cell.textField?.alignment = alignment
        cell.normalTextColor = LabelRendering.textColor(for: LabelRendering.style(for: item),
                                                        default: item.isHidden ? .tertiaryLabelColor : .secondaryLabelColor)
        cell.toolTip = column == .modified ? Format.relativeDate(item.modified)
            : column == .modifiedRelative ? Format.date(item.modified, friendly: .off) : nil
        cell.graph = column == .size && graphsBehindSize
            ? relativeSize(of: item).map { ($0, item.isDirectory) } : nil
        return cell
    }

    private func textCell(_ identifier: NSUserInterfaceItemIdentifier) -> DetailTextCell {
        if let reused = tableView.makeView(withIdentifier: identifier, owner: self) as? DetailTextCell {
            return reused
        }
        let cell = DetailTextCell()
        cell.identifier = identifier
        let label = NSTextField(labelWithString: "")
        label.translatesAutoresizingMaskIntoConstraints = false
        label.lineBreakMode = .byTruncatingTail
        label.font = .systemFont(ofSize: 11)
        cell.addSubview(label)
        cell.textField = label
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
            label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
            label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    private var scriptRefresh: [String: Set<URL>] = [:]

    /// Redraws script cells whose promised values arrived, coalesced, and never
    /// while the table is asking for the cell that triggered it.
    private func scriptValueArrived(for url: URL, column: String) {
        let first = scriptRefresh.isEmpty
        scriptRefresh[column, default: []].insert(url)
        guard first else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let pending = self.scriptRefresh
            self.scriptRefresh = [:]
            for (identifier, urls) in pending {
                let column = self.tableView.column(withIdentifier: NSUserInterfaceItemIdentifier(identifier))
                guard column >= 0 else { continue }
                let rows = IndexSet(self.items.indices.filter { urls.contains(self.items[$0].url) }.compactMap { self.itemRows[$0] })
                self.tableView.reloadData(forRowIndexes: rows, columnIndexes: IndexSet(integer: column))
            }
        }
    }

    /// Test hook: the text shown in column `identifier` for the item called `name`.
    func displayedText(column identifier: String, named name: String) -> String? {
        guard let index = items.firstIndex(where: { $0.name == name }), let row = itemRows[index],
              let column = tableView.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier(identifier)) else { return nil }
        return (tableView(tableView, viewFor: column, row: row) as? NSTableCellView)?.textField?.stringValue
    }

}

/// A "Relative Size" bar: green for files, blue for folders, filled to the
/// item's share of the largest of its kind in the same folder.
final class RelativeSizeCell: NSTableCellView {
    var fraction: Double? { didSet { needsDisplay = true } }
    var isFolder = false { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        guard let fraction else { return }
        Self.drawBar(fraction: fraction, isFolder: isFolder, in: bounds)
    }

    static func drawBar(fraction: Double, isFolder: Bool, in bounds: NSRect, strength: CGFloat = 1) {
        let height = min(Zoom.size(12), bounds.height - 4)
        let track = NSRect(x: 4, y: (bounds.height - height) / 2, width: bounds.width - 8, height: height)
        guard track.width > 2 else { return }
        let fill: NSColor = isFolder ? .systemBlue : .systemGreen
        fill.withAlphaComponent(0.12 * strength).setFill()
        track.fill()
        var bar = track
        bar.size.width = (track.width * CGFloat(min(max(fraction, 0), 1))).rounded()
        if fraction > 0 { bar.size.width = max(bar.width, 2) }
        fill.withAlphaComponent(0.85 * strength).setFill()
        bar.fill()
        fill.withAlphaComponent(0.35 * strength).setStroke()
        let border = NSBezierPath(rect: track.insetBy(dx: 0.5, dy: 0.5))
        border.lineWidth = 1
        border.stroke()
    }
}

/// A plain Details column cell whose label colour gives way to the selected
/// text colour on a focused selection.
final class DetailTextCell: NSTableCellView {
    /// A relative size bar drawn faintly behind the text (Size column).
    var graph: (fraction: Double, isFolder: Bool)? {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let graph else { return }
        RelativeSizeCell.drawBar(fraction: graph.fraction, isFolder: graph.isFolder, in: bounds, strength: 0.45)
    }

    var normalTextColor: NSColor = .secondaryLabelColor {
        didSet { applyTextColor() }
    }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { applyTextColor() }
    }

    private func applyTextColor() {
        textField?.textColor = backgroundStyle == .emphasized ? .alternateSelectedControlTextColor : normalTextColor
    }
}

/// A group's header row: chevron, title and item count. Clicking the chevron
/// folds the group; clicking the rest of the row selects its items.
final class GroupHeaderView: NSTableCellView {
    var onToggle: (() -> Void)?
    var onSelect: (() -> Void)?
    private let chevron = NSButton()
    private let label = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        chevron.isBordered = false
        chevron.imagePosition = .imageOnly
        chevron.contentTintColor = .secondaryLabelColor
        chevron.target = self
        chevron.action = #selector(toggle)
        chevron.translatesAutoresizingMaskIntoConstraints = false
        label.font = .systemFont(ofSize: 12, weight: .semibold)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(chevron)
        addSubview(label)
        NSLayoutConstraint.activate([
            chevron.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            chevron.centerYAnchor.constraint(equalTo: centerYAnchor),
            chevron.widthAnchor.constraint(equalToConstant: 16),
            label.leadingAnchor.constraint(equalTo: chevron.trailingAnchor, constant: 2),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -4),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(title: String, count: Int, collapsed: Bool) {
        label.font = .systemFont(ofSize: Zoom.size(12), weight: .semibold)
        label.stringValue = "\(title) (\(count))"
        chevron.image = Symbol.image(collapsed ? "chevron.right" : "chevron.down", size: 10)
        chevron.setAccessibilityLabel(collapsed ? "Expand group" : "Collapse group")
    }

    @objc private func toggle() { onToggle?() }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { onToggle?() } else { onSelect?() }
    }
}

/// Name column cell: icon with a Finder-like tint plus the file name.
final class FileNameCell: NSTableCellView {
    private let icon = NSImageView()
    private let label = NSTextField(labelWithString: "")

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier

        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.imageScaling = .scaleProportionallyDown
        addSubview(icon)
        self.imageView = icon

        label.translatesAutoresizingMaskIntoConstraints = false
        label.lineBreakMode = .byTruncatingMiddle
        label.font = .systemFont(ofSize: 12)
        addSubview(label)
        self.textField = label

        dots.translatesAutoresizingMaskIntoConstraints = false
        addSubview(dots)
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        disclosure.isBordered = false
        disclosure.imagePosition = .imageOnly
        disclosure.contentTintColor = .secondaryLabelColor
        disclosure.target = self
        disclosure.action = #selector(disclosureClicked(_:))
        disclosure.translatesAutoresizingMaskIntoConstraints = false
        disclosure.isHidden = true
        addSubview(disclosure)
        disclosureLeading = disclosure.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2)
        iconLeading = icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 3)

        NSLayoutConstraint.activate([
            disclosureLeading,
            disclosure.centerYAnchor.constraint(equalTo: centerYAnchor),
            disclosure.widthAnchor.constraint(equalToConstant: 14),
            disclosure.heightAnchor.constraint(equalToConstant: 14),

            iconLeading,
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconWidth,
            iconHeight,

            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 5),
            label.trailingAnchor.constraint(lessThanOrEqualTo: dots.leadingAnchor, constant: -4),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            dots.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            dots.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private let disclosure = NSButton()
    /// Built on first use: a checkbox is slow to create and most panes never show one.
    private var checkButton: NSButton?
    private let dots = TagDotsView()
    private lazy var iconWidth = icon.widthAnchor.constraint(equalToConstant: 16)
    private lazy var iconHeight = icon.heightAnchor.constraint(equalToConstant: 16)
    private var iconLeading: NSLayoutConstraint!
    private var disclosureLeading: NSLayoutConstraint!
    private var checkboxLeading: NSLayoutConstraint?
    private var onToggleExpansion: (() -> Void)?
    private var onToggleCheck: (() -> Void)?
    private var showsCheckbox = false
    private var expansionDepth = 0
    private var expansionReserve = false

    @objc private func disclosureClicked(_ sender: NSButton) {
        onToggleExpansion?()
    }

    @objc private func checkClicked(_ sender: NSButton) {
        onToggleCheck?()
    }

    private func applyIndent() {
        let base = 2 + CGFloat(expansionDepth) * 16
        let checkboxShift: CGFloat = showsCheckbox ? 18 : 0
        if let checkboxLeading, checkboxLeading.constant != base { checkboxLeading.constant = base }
        let discConst = base + checkboxShift
        if disclosureLeading.constant != discConst { disclosureLeading.constant = discConst }
        let iconConst = 3 + checkboxShift + (expansionReserve ? 16 : 0) + CGFloat(expansionDepth) * 16
        if iconLeading.constant != iconConst { iconLeading.constant = iconConst }
    }

    /// Shows or hides the checkbox without disturbing the item's name.
    func setCheckbox(visible: Bool, checked: Bool, toggle: (() -> Void)?) {
        showsCheckbox = visible
        onToggleCheck = toggle
        if visible {
            let button = checkButton ?? makeCheckButton()
            button.isHidden = false
            button.state = checked ? .on : .off
        } else {
            checkButton?.isHidden = true
        }
        applyIndent()
    }

    private func makeCheckButton() -> NSButton {
        let button = NSButton(checkboxWithTitle: "", target: self, action: #selector(checkClicked))
        button.controlSize = .small
        button.translatesAutoresizingMaskIntoConstraints = false
        addSubview(button)
        let leading = button.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2)
        NSLayoutConstraint.activate([
            leading,
            button.centerYAnchor.constraint(equalTo: centerYAnchor),
            button.widthAnchor.constraint(equalToConstant: 14),
            button.heightAnchor.constraint(equalToConstant: 14),
        ])
        checkButton = button
        checkboxLeading = leading
        return button
    }

    /// Test access: the checkbox state drawn in this row.
    var checkboxVisibleForTesting: Bool { checkButton.map { !$0.isHidden } ?? false }
    var checkboxCheckedForTesting: Bool { checkButton?.state == .on }

    /// What the glyph in front of a folder shows when expandable folders are on.
    enum Expansion { case none, collapsed, expanded }

    /// Indents the row by its nesting depth. `reserve` keeps room for the glyph
    /// (expandable folders on) so names line up whether or not a row has one.
    func setExpansion(_ state: Expansion, depth: Int, reserve: Bool, toggle: (() -> Void)?) {
        onToggleExpansion = toggle
        disclosure.isHidden = state == .none
        if state != .none {
            disclosure.image = Symbol.image(state == .expanded ? "chevron.down" : "chevron.right", size: 9)
            disclosure.setAccessibilityLabel(state == .expanded ? "Collapse folder" : "Expand folder")
        }
        expansionDepth = depth
        expansionReserve = reserve
        applyIndent()
    }

    private var item: FileItem?
    private var normalTextColor: NSColor = .labelColor

    /// On a focused selection the label's colour gives way to the selected
    /// text colour so names stay readable; bold and italic stay.
    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { applyTextColor() }
    }

    private func applyTextColor() {
        guard !renamer.isEditing else { return }
        label.textColor = backgroundStyle == .emphasized ? .alternateSelectedControlTextColor : normalTextColor
    }
    /// The filter labels this cell is drawn with, for checks.
    private(set) var labelStyle: LabelStyle?
    var nameColorForTesting: NSColor? { label.textColor }
    var nameFontForTesting: NSFont? { label.font }
    private let renamer = InlineRenamer()

    /// Edits the name in place.
    func beginRename(commit: @escaping (String) -> Void, cancel: @escaping () -> Void) {
        guard let item else { return }
        renamer.begin(on: label, name: item.name, isDirectory: item.isDirectory,
                      commit: commit, cancel: cancel)
    }
    private var folderSize: ((URL) -> Int64?)?
    private var requestSize: ((URL) -> Void)?

    /// Showing a folder's tooltip counts its contents, as in Opus.
    @objc func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        guard let item, item.isDirectory else { return "" }
        guard let bytes = folderSize?(item.url) else {
            requestSize?(item.url)
            return "\(item.name)\nSize: calculating…"
        }
        return "\(item.name)\nSize: \(Format.bytes(bytes))"
    }

    private var hasFolderToolTip = false
    private var thumbnailToken: FileIconProvider.ThumbnailToken?

    override func prepareForReuse() {
        super.prepareForReuse()
        thumbnailToken?.cancel()
        thumbnailToken = nil
    }

    func configure(item: FileItem, thumbnails: Bool = false, folderSize: @escaping (URL) -> Int64? = { _ in nil }, requestSize: @escaping (URL) -> Void = { _ in }) {
        thumbnailToken?.cancel()
        thumbnailToken = nil
        self.item = item
        self.folderSize = folderSize
        self.requestSize = requestSize
        if item.isDirectory {
            if !hasFolderToolTip {
                addToolTip(NSRect(x: 0, y: 0, width: 10_000, height: 200), owner: self, userData: nil)
                hasFolderToolTip = true
            }
        } else if hasFolderToolTip {
            removeAllToolTips()
            hasFolderToolTip = false
        }
        label.stringValue = item.name
        let style = LabelRendering.style(for: item)
        labelStyle = style
        normalTextColor = LabelRendering.textColor(for: style, default: item.isHidden ? .tertiaryLabelColor : .labelColor)
        applyTextColor()
        label.font = LabelRendering.font(Zoom.font(ofSize: 12, weight: item.isDirectory ? .medium : .regular), style: style)
        let iconSize = Zoom.size(16)
        if iconWidth.constant != iconSize { iconWidth.constant = iconSize }
        if iconHeight.constant != iconSize { iconHeight.constant = iconSize }
        icon.image = FileIconProvider.icon(for: item, size: iconSize)
        icon.alphaValue = item.isHidden ? 0.5 : 1.0
        if thumbnails, FileIconProvider.wantsRowThumbnail(item) {
            // Twice the row icon's size, so the picture stays sharp.
            thumbnailToken = FileIconProvider.thumbnail(for: item.url, size: iconSize * 2) { [weak self] image in
                guard let self, let image, self.item?.url == item.url else { return }
                self.icon.image = image
            }
        }
        // Files waiting to be moved (cut) are dimmed.
        alphaValue = FileClipboard.isCut(item.url) ? 0.4 : 1.0
        dots.tags = item.tags
        setExpansion(.none, depth: 0, reserve: false, toggle: nil)
        ghostFraction = nil
        applyGhost()
    }

    /// How far a copy into this item has got, while it is still being written.
    private(set) var ghostFraction: Double?

    /// Items still being copied are dimmed, with a thin bar under the name.
    func applyGhost() {
        guard let item else { return }
        let fraction = JobQueue.shared.ghostFraction(for: item.url)
        guard fraction != ghostFraction else { return }
        ghostFraction = fraction
        alphaValue = fraction != nil ? 0.45 : (FileClipboard.isCut(item.url) ? 0.4 : 1.0)
        needsDisplay = true
    }

    /// Re-applies the cut dimming after the clipboard changed.
    func applyCutDimming() {
        guard let item else { return }
        alphaValue = ghostFraction != nil ? 0.45 : (FileClipboard.isCut(item.url) ? 0.4 : 1.0)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let ghostFraction else { return }
        let start = label.frame.minX
        let track = NSRect(x: start, y: 1, width: max(0, bounds.width - start - 8), height: 2)
        NSColor.tertiaryLabelColor.setFill()
        NSBezierPath(roundedRect: track, xRadius: 1, yRadius: 1).fill()
        NSColor.controlAccentColor.setFill()
        var done = track
        done.size.width *= CGFloat(ghostFraction)
        NSBezierPath(roundedRect: done, xRadius: 1, yRadius: 1).fill()
    }
}

/// A failure to report when attributes could not be changed.
struct AttributeFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

extension Notification.Name {
    static let paneSelectionChanged = Notification.Name("lister.paneSelectionChanged")
    static let paneDidActivate = Notification.Name("lister.paneDidActivate")
    /// Posted when a pane finishes loading a folder, so the window title can
    /// follow navigation as well as focus changes.
    static let paneDidNavigate = Notification.Name("lister.paneDidNavigate")
    /// Posted once when a pane first shows a different folder (not on refreshes).
    static let paneDidShowFolder = Notification.Name("lister.paneDidShowFolder")
    /// The pane's folder format changed or was saved.
    static let paneFormatChanged = Notification.Name("lister.paneFormatChanged")
    /// A folder tab opened or closed; `object` is the pane, `userInfo` has `index` and `url`.
    static let paneTabOpened = Notification.Name("lister.paneTabOpened")
    static let paneTabClosed = Notification.Name("lister.paneTabClosed")
}

/// An item and how far below the top of the visible area it sits, so a
/// refreshed listing can put it back in the same place on screen.
struct ScrollAnchor {
    let path: String
    let offset: CGFloat
}

extension NSScrollView {
    func scrollDocument(toY y: CGFloat) {
        let clip = contentView
        let target = NSRect(origin: NSPoint(x: clip.bounds.minX, y: y), size: clip.bounds.size)
        clip.setBoundsOrigin(clip.constrainBoundsRect(target).origin)
        reflectScrolledClipView(clip)
    }
}

extension NSTableView {
    /// The first selected row on screen, else the top visible row.
    func scrollAnchor(url: (Int) -> URL?) -> ScrollAnchor? {
        guard let clip = enclosingScrollView?.contentView, numberOfRows > 0 else { return nil }
        let range = rows(in: clip.documentVisibleRect)
        guard range.length > 0 else { return nil }
        let visible = range.location..<(range.location + range.length)
        let candidates = selectedRowIndexes.filter { visible.contains($0) } + Array(visible)
        for row in candidates {
            if let url = url(row) {
                return ScrollAnchor(path: url.standardizedFileURL.path, offset: rect(ofRow: row).minY - clip.bounds.minY)
            }
        }
        return nil
    }

    func restore(_ anchor: ScrollAnchor, row: Int) {
        guard let scroll = enclosingScrollView, row < numberOfRows else { return }
        scroll.scrollDocument(toY: rect(ofRow: row).minY - anchor.offset)
    }
}
