import AppKit
import ListerCore

private final class DebugLogNSWindow: NSWindow {
    override func cancelOperation(_ sender: Any?) { performClose(sender) }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command,
           event.charactersIgnoringModifiers == "w" {
            performClose(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

/// A table that copies its selected log entries with Cmd-C.
private final class DebugLogTableView: NSTableView {
    var onCopy: (() -> Void)?
    @objc func copy(_ sender: Any?) { onCopy?() }
}

/// Window → Debug Log: recent problems and events, such as failed server
/// connections and commands that did nothing, with filters and copying.
final class DebugLogWindow: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate, NSSplitViewDelegate {
    static let shared = DebugLogWindow()

    static func present() { shared.show() }

    private let log: DebugLog
    private let levelPopup = NSPopUpButton()
    private let categoryPopup = NSPopUpButton()
    private let searchField = NSSearchField()
    private let countLabel = NSTextField(labelWithString: "")
    private let table = DebugLogTableView()
    private let tableScroll = NSScrollView()
    private let detail = NSTextView()
    private var observer: NSObjectProtocol?
    private var split: NSSplitView?
    private var reloadPending = false
    private var positioned = false

    private(set) var visibleEntries: [LogEntry] = []

    init(log: DebugLog = .shared) {
        self.log = log
        let window = DebugLogNSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 520),
                                      styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                      backing: .buffered, defer: false)
        window.title = "Debug Log"
        window.contentMinSize = NSSize(width: 560, height: 320)
        window.isReleasedWhenClosed = false
        super.init(window: window)
        buildContent()
        observer = NotificationCenter.default.addObserver(forName: .debugLogChanged, object: log, queue: nil) { [weak self] _ in
            DispatchQueue.main.async { self?.scheduleReload() }
        }
        reload()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    func show() {
        guard let window else { return }
        reload()
        if !positioned {
            window.center()
            if Interaction.automaticAnswer == nil {
                window.setFrameUsingName("ListerDebugLog.v1")
                window.setFrameAutosaveName("ListerDebugLog.v1")
            }
            if !NSScreen.screens.contains(where: { $0.visibleFrame.intersects(window.frame) }) { window.center() }
            positioned = true
            if let split {
                window.contentView?.layoutSubtreeIfNeeded()
                split.setPosition(max(split.bounds.height - 140, split.bounds.height * 0.6), ofDividerAt: 0)
            }
            scrollToEnd()
        }
        showWindow(nil)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(searchField)
    }

    // MARK: Layout

    private func buildContent() {
        guard let content = window?.contentView else { return }

        for level in LogLevel.allCases {
            levelPopup.addItem(withTitle: level == .debug ? "All Levels" : "\(level.title)s and Above")
            levelPopup.lastItem?.tag = level.rawValue
        }
        levelPopup.lastItem?.title = "Errors Only"
        levelPopup.target = self
        levelPopup.action = #selector(filtersChanged)
        levelPopup.toolTip = "Lowest level to show"

        categoryPopup.target = self
        categoryPopup.action = #selector(filtersChanged)
        categoryPopup.toolTip = "Show one kind of entry"
        rebuildCategories()

        searchField.placeholderString = "Search"
        searchField.delegate = self
        searchField.sendsSearchStringImmediately = true
        searchField.target = self
        searchField.action = #selector(filtersChanged)

        countLabel.textColor = .secondaryLabelColor
        countLabel.font = .systemFont(ofSize: 11)
        countLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)

        let copy = NSButton(title: "Copy", target: self, action: #selector(copyEntries))
        copy.toolTip = "Copy the selected entries, or every shown entry"
        let clear = NSButton(title: "Clear", target: self, action: #selector(clearLog))
        let bar = NSStackView(views: [levelPopup, categoryPopup, searchField, countLabel, copy, clear])
        bar.spacing = 8
        bar.alignment = .centerY
        countLabel.setContentHuggingPriority(.required, for: .vertical)
        // The list, not the filter bar, takes any spare height.
        bar.setHuggingPriority(.required, for: .vertical)
        searchField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        searchField.widthAnchor.constraint(greaterThanOrEqualToConstant: 160).isActive = true

        for (id, title, width) in [("time", "Time", 96.0), ("level", "Level", 70.0),
                                    ("category", "Category", 90.0), ("message", "Message", 520.0)] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.title = title
            column.width = width
            column.minWidth = 50
            table.addTableColumn(column)
        }
        table.dataSource = self
        table.delegate = self
        table.allowsMultipleSelection = true
        table.usesAlternatingRowBackgroundColors = false
        table.rowHeight = 18
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.onCopy = { [weak self] in self?.copyEntries() }
        tableScroll.documentView = table
        tableScroll.hasVerticalScroller = true
        tableScroll.hasHorizontalScroller = true
        tableScroll.autohidesScrollers = true

        detail.isEditable = false
        detail.isSelectable = true
        detail.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        detail.textContainerInset = NSSize(width: 4, height: 6)
        detail.isVerticallyResizable = true
        detail.autoresizingMask = [.width]
        detail.textContainer?.widthTracksTextView = true
        let detailScroll = NSScrollView()
        detailScroll.documentView = detail
        detailScroll.hasVerticalScroller = true

        let split = NSSplitView()
        split.isVertical = false
        split.dividerStyle = .thin
        split.delegate = self
        split.addArrangedSubview(tableScroll)
        split.addArrangedSubview(detailScroll)
        split.setHoldingPriority(.defaultLow, forSubviewAt: 0)
        split.setHoldingPriority(.defaultHigh, forSubviewAt: 1)

        for view in [bar, split] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: content.topAnchor, constant: 10),
            bar.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            bar.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            split.topAnchor.constraint(equalTo: bar.bottomAnchor, constant: 10),
            split.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            split.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            split.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        self.split = split

        window?.autorecalculatesKeyViewLoop = false
        FormKeyLoop.install(in: content, order: [searchField, levelPopup, categoryPopup, copy, clear, table, detail])
        window?.initialFirstResponder = searchField
    }

    // MARK: Filtering

    var minimumLevel: LogLevel {
        get { LogLevel(rawValue: levelPopup.selectedTag()) ?? .debug }
        set { levelPopup.selectItem(withTag: newValue.rawValue); reload() }
    }

    var category: String? {
        get { categoryPopup.indexOfSelectedItem > 0 ? categoryPopup.titleOfSelectedItem : nil }
        set {
            rebuildCategories(including: newValue)
            if let newValue { categoryPopup.selectItem(withTitle: newValue) } else { categoryPopup.selectItem(at: 0) }
            reload()
        }
    }

    var searchText: String {
        get { searchField.stringValue }
        set { searchField.stringValue = newValue; reload() }
    }

    private func rebuildCategories(including extra: String? = nil) {
        let selected = category
        var names = Set(log.entries.map(\.category))
        if let extra { names.insert(extra) }
        if let selected { names.insert(selected) }
        categoryPopup.removeAllItems()
        categoryPopup.addItem(withTitle: "All Categories")
        categoryPopup.addItems(withTitles: names.sorted())
        if let selected { categoryPopup.selectItem(withTitle: selected) }
    }

    @objc private func filtersChanged() { reload() }

    func controlTextDidChange(_ obj: Notification) { reload() }

    private func scheduleReload() {
        guard !reloadPending else { return }
        reloadPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.reloadPending = false
            self.reload()
        }
    }

    /// Re-reads the log, keeping the selection and following new entries when
    /// the list was already scrolled to the end.
    func reload() {
        let atEnd = isScrolledToEnd
        let selected = Set(table.selectedRowIndexes.compactMap { visibleEntries.indices.contains($0) ? visibleEntries[$0].id : nil })
        rebuildCategories()
        let minimum = minimumLevel, category = category, search = searchText
        let all = log.entries
        visibleEntries = all.filter { $0.matches(minimum: minimum, category: category, search: search) }
        table.reloadData()
        let rows = IndexSet(visibleEntries.indices.filter { selected.contains(visibleEntries[$0].id) })
        table.selectRowIndexes(rows, byExtendingSelection: false)
        countLabel.stringValue = visibleEntries.count == all.count
            ? "\(all.count) \(all.count == 1 ? "entry" : "entries")"
            : "\(visibleEntries.count) of \(all.count)"
        if atEnd { scrollToEnd() }
        updateDetail()
    }

    private var isScrolledToEnd: Bool {
        guard table.numberOfRows > 0 else { return true }
        return table.visibleRect.maxY >= table.bounds.maxY - table.rowHeight * 2
    }

    private func scrollToEnd() {
        if table.numberOfRows > 0 { table.scrollRowToVisible(table.numberOfRows - 1) }
    }

    // MARK: Actions

    private var selectedEntries: [LogEntry] {
        table.selectedRowIndexes.compactMap { visibleEntries.indices.contains($0) ? visibleEntries[$0] : nil }
    }

    /// The text Copy puts on the clipboard.
    var copyText: String {
        let entries = selectedEntries.isEmpty ? visibleEntries : selectedEntries
        return entries.map(\.text).joined(separator: "\n")
    }

    @objc private func copyEntries() {
        let text = copyText
        guard !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    @objc private func clearLog() {
        log.clear()
    }

    func selectRows(_ rows: IndexSet) {
        table.selectRowIndexes(rows, byExtendingSelection: false)
    }

    /// Test access: whether the filter bar sits at the top with the list
    /// directly beneath it and the details pane below that.
    var layoutIsSound: Bool {
        guard let content = window?.contentView, let split, split.subviews.count == 2 else { return false }
        content.layoutSubtreeIfNeeded()
        let bar = searchField.convert(searchField.bounds, to: content)
        let list = split.subviews[0].convert(split.subviews[0].bounds, to: content)
        let details = split.subviews[1].convert(split.subviews[1].bounds, to: content)
        let label = countLabel.convert(countLabel.bounds, to: content)
        return abs(label.midY - bar.midY) < 2 && content.bounds.maxY - bar.maxY < 20 && bar.minY - list.maxY < 20 && list.height >= 100
            && details.height >= 50 && details.maxY <= list.minY + 2
    }

    private func updateDetail() {
        let entries = selectedEntries
        detail.string = entries.isEmpty ? "" : entries.map(\.text).joined(separator: "\n\n")
        detail.textColor = .labelColor
    }

    func tableViewSelectionDidChange(_ notification: Notification) { updateDetail() }

    // MARK: Split

    // Minimum pane heights live here rather than in constraints: the split
    // view sizes its panes by frame, and height constraints on them conflict
    // with that and break the window's other constraints.
    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposedMinimumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        max(proposedMinimumPosition, 120)
    }

    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposedMaximumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        min(proposedMaximumPosition, splitView.bounds.height - 60)
    }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int { visibleEntries.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard visibleEntries.indices.contains(row), let id = tableColumn?.identifier else { return nil }
        let entry = visibleEntries[row]
        let field = tableView.makeView(withIdentifier: id, owner: self) as? NSTextField ?? {
            let field = NSTextField(labelWithString: "")
            field.identifier = id
            field.lineBreakMode = .byTruncatingTail
            field.font = .systemFont(ofSize: 11)
            return field
        }()
        field.textColor = .labelColor
        switch id.rawValue {
        case "time":
            field.stringValue = DebugLog.timestamp(entry.date)
            field.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            field.textColor = .secondaryLabelColor
        case "level":
            field.stringValue = entry.level.title
            field.textColor = Self.color(for: entry.level)
        case "category":
            field.stringValue = entry.category
            field.textColor = .secondaryLabelColor
        default:
            field.stringValue = entry.detail == nil ? entry.message : entry.message + "  …"
            field.toolTip = entry.message
            if entry.level == .debug { field.textColor = .secondaryLabelColor }
        }
        return field
    }

    private static func color(for level: LogLevel) -> NSColor {
        switch level {
        case .debug: return .tertiaryLabelColor
        case .info: return .secondaryLabelColor
        case .warning: return .systemOrange
        case .error: return .systemRed
        }
    }
}
