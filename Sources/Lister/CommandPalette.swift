import AppKit
import ListerCore

/// One entry in the command palette. The entry keeps the menu item it came
/// from, so represented objects (tags, group keys, flat-view modes) survive the
/// trip through the palette.
struct CommandPaletteEntry {
    let id: String
    let title: String
    let detail: String
    let shortcut: String
    let keywords: String
    let image: NSImage?
    let run: (MainWindowController) -> Bool
}

/// Builds the palette's command list from the menu bar, the same source the
/// menu itself uses, and adds the file-display commands that only exist as
/// keys. A command added to a menu is therefore searchable straight away.
enum CommandCatalog {
    /// Extra words for commands whose menu title is not what a person is
    /// likely to type. They do not change the visible title.
    private static let aliases: [String: String] = [
        "showPreferences:": "preferences settings",
        "renameSelection:": "batch multiple",
        "copyPath:": "copy folder path clipboard",
        "trashSelection:": "delete recycle bin",
        "deleteSelection:": "erase permanent",
        "getInfo:": "properties inspector",
        "toggleQuickLook:": "preview peek",
        "findFiles:": "search",
        "selectByPattern:": "wildcard",
        "synchronize:": "sync mirror",
        "toggleFolderSizes:": "calculate size",
        "openInTerminal:": "shell console",
        "toggleCheckboxMode:": "checkboxes",
        "toggleHidden:": "dotfiles invisible",
        "refresh:": "reload",
        "showDebugLog:": "output errors diagnostics console problems",
    ]

    static func build(for controller: MainWindowController) -> [CommandPaletteEntry] {
        var result: [CommandPaletteEntry] = []
        var seen = Set<String>()
        if let mainMenu = NSApp.mainMenu {
            for top in mainMenu.items {
                guard let submenu = top.submenu else { continue }
                if submenu.title == "Services" { continue }
                collect(submenu, category: submenu.title, prefix: "", seen: &seen, into: &result)
            }
        }

        // Commands that live only in the file display: tab cycling, find next,
        // and the arrow-key expansion commands. Their keys come from the same
        // registry the rest of the app uses, so custom keys show up here too.
        for entry in HotkeyRegistry.shared.entries where entry.menuItem == nil {
            let id = "pane:" + entry.info.id
            guard seen.insert(id).inserted else { continue }
            let shortcut = HotkeyRegistry.shared.bindings(for: entry.info.id)
                .first(where: \.enabled)?.chord.display ?? ""
            result.append(CommandPaletteEntry(
                id: id,
                title: entry.info.title,
                detail: "File Display",
                shortcut: shortcut,
                keywords: "File Display \(entry.info.title)",
                image: nil,
                run: entry.run))
        }

        // A few operations live only in item context menus. Offer the ones that
        // make sense for the current selection so the palette can reach them
        // without opening a menu first.
        let pane = controller.activePaneRef
        let selected = pane.selectedItems
        func add(_ id: String, _ title: String, _ detail: String, _ keywords: String,
                 _ image: String?, _ run: @escaping (MainWindowController) -> Void) {
            guard seen.insert(id).inserted else { return }
            result.append(CommandPaletteEntry(
                id: id,
                title: title,
                detail: detail,
                shortcut: "",
                keywords: "\(detail) \(title) \(keywords)",
                image: image.flatMap { Symbol.image($0, size: 16) },
                run: { controller in
                    run(controller)
                    return true
                }))
        }
        if !selected.isEmpty {
            for format in ArchiveSupport.Format.allCases {
                add("extra.archive.\(format.rawValue)", "Add to Archive (\(format.displayName))",
                    "File Operations", "archive compress \(format.fileExtension)", nil) { controller in
                    controller.activePaneRef.perform(.archive(format), on: nil)
                }
            }
        }
        if !selected.isEmpty && selected.allSatisfy({ !$0.isDirectory && ArchiveSupport.isArchive($0.url) }) {
            add("extra.extractHere", "Extract Here", "File Operations",
                "archive unzip unpack", "archivebox") { controller in
                controller.activePaneRef.perform(.extractHere, on: nil)
            }
            add("extra.extractOther", "Extract to Other Pane", "File Operations",
                "archive unzip unpack destination", "archivebox") { controller in
                controller.activePaneRef.perform(.extractToOtherPane, on: nil)
            }
        }
        if selected.contains(where: { VolumeEjector.ejectableVolume($0.url) != nil }) {
            add("extra.eject", "Eject", "Volumes", "unmount disk volume", "eject") { controller in
                controller.activePaneRef.perform(.eject, on: nil)
            }
        }

        return result
    }

    private static func collect(_ menu: NSMenu,
                                category: String,
                                prefix: String,
                                seen: inout Set<String>,
                                into result: inout [CommandPaletteEntry]) {
        // The Recent Folders menu is rebuilt in its delegate when the menu opens.
        // Do the same before reading it, or those commands would be missing.
        if menu.title == "Recent Folders" || menu.title == "Workspaces" {
            menu.delegate?.menuNeedsUpdate?(menu)
        }

        for item in menu.items {
            if item.isSeparatorItem || item.isHidden { continue }
            if let submenu = item.submenu {
                collect(submenu,
                        category: category,
                        prefix: prefix + item.title + " ▸ ",
                        seen: &seen,
                        into: &result)
                continue
            }
            guard let action = item.action,
                  action != #selector(FileCommandActions.showCommandPalette(_:)) else {
                continue
            }

            let selector = NSStringFromSelector(action)
            let represented = item.representedObject.map { String(describing: $0) } ?? ""
            let id = represented.isEmpty ? selector : "\(selector)|\(represented)"
            guard seen.insert(id).inserted else { continue }

            let path = prefix.hasSuffix(" ▸ ") ? String(prefix.dropLast(3)) : prefix
            let detail = [category, path].filter { !$0.isEmpty }.joined(separator: " ▸ ")
            let title = item.title
            let shortcut = HotkeyRegistry.chord(of: item)?.display ?? ""
            let image = item.image
            let alias = aliases[selector] ?? ""

            result.append(CommandPaletteEntry(
                id: id,
                title: title,
                detail: detail,
                shortcut: shortcut,
                keywords: "\(detail) \(title) \(alias)",
                image: image,
                run: { controller in
                    if item.target == nil {
                        controller.window?.makeKey()
                        controller.activePaneRef.focusContent()
                    }
                    if NSApp.sendAction(action, to: item.target, from: item) { return true }
                    // A headless or otherwise keyless run may have no key window
                    // for the responder chain to start from; the controller is
                    // still the command's natural target.
                    return item.target == nil && NSApp.sendAction(action, to: controller, from: item)
                }))
        }
    }
}

/// The Spotlight-style command palette. It searches every menu command plus the
/// file-display-only commands, previews the matches, and remembers how often
/// each command is run so the person's favourites rise to the top.
final class CommandPalette: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    private weak var controller: MainWindowController?
    private let searchField = NSSearchField()
    private let table = NSTableView()
    private let scroll = NSScrollView()
    private let countLabel = NSTextField(labelWithString: "")
    private var catalog: [CommandPaletteEntry] = []
    private var shownEntries: [CommandPaletteEntry] = []

    init(controller: MainWindowController) {
        self.controller = controller
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used; this UI is built in code")
    }

    /// Shows the palette as a sheet on the controller's window.
    static func present(for controller: MainWindowController) {
        guard let parent = controller.window else { return }
        let palette = CommandPalette(controller: controller)
        let sheet = NSWindow(contentViewController: palette)
        sheet.title = "Command Palette"
        sheet.styleMask = [.titled]
        sheet.autorecalculatesKeyViewLoop = false
        parent.beginSheet(sheet)
    }

    // MARK: - View

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 680, height: 470))

        searchField.placeholderString = "Type a command…"
        searchField.font = .systemFont(ofSize: 16)
        searchField.delegate = self
        searchField.sendsSearchStringImmediately = true
        searchField.target = self
        searchField.action = #selector(searchChanged)

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("command"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.rowHeight = 46
        table.intercellSpacing = NSSize(width: 0, height: 1)
        table.backgroundColor = .clear
        table.selectionHighlightStyle = .regular
        table.delegate = self
        table.dataSource = self
        table.target = self
        table.doubleAction = #selector(runSelected)

        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder

        countLabel.font = .systemFont(ofSize: 11)
        countLabel.textColor = .secondaryLabelColor

        let hint = NSTextField(labelWithString: "↑↓ choose    ↩ run    esc close")
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .tertiaryLabelColor
        hint.alignment = .right
        hint.setContentHuggingPriority(.required, for: .horizontal)
        countLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let footer = NSStackView(views: [countLabel, hint])
        footer.orientation = .horizontal
        footer.spacing = 12
        footer.translatesAutoresizingMaskIntoConstraints = false

        searchField.translatesAutoresizingMaskIntoConstraints = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(searchField)
        root.addSubview(scroll)
        root.addSubview(footer)

        NSLayoutConstraint.activate([
            searchField.topAnchor.constraint(equalTo: root.topAnchor, constant: 14),
            searchField.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            searchField.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            searchField.heightAnchor.constraint(equalToConstant: 28),

            scroll.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 10),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 8),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -8),
            scroll.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -8),

            footer.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            footer.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            footer.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -10),
            footer.heightAnchor.constraint(equalToConstant: 18),
        ])

        view = root
        preferredContentSize = root.frame.size
        catalog = controller.map { CommandCatalog.build(for: $0) } ?? []
        rebuildResults()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(searchField)
    }

    // MARK: - Searching

    @objc private func searchChanged() {
        rebuildResults()
    }

    func controlTextDidChange(_ notification: Notification) {
        rebuildResults()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.moveDown(_:)):
            moveSelection(by: 1)
            return true
        case #selector(NSResponder.moveUp(_:)):
            moveSelection(by: -1)
            return true
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
            runSelected()
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            dismiss()
            return true
        default:
            return false
        }
    }

    private func rebuildResults() {
        let items = catalog.map {
            CommandSearchItem(id: $0.id, title: $0.title, detail: $0.detail, keywords: $0.keywords)
        }
        let ranked = CommandSearch.rank(items,
                                        query: searchField.stringValue,
                                        usage: Preferences.shared.commandUsage)
        let byID = Dictionary(uniqueKeysWithValues: catalog.map { ($0.id, $0) })
        shownEntries = ranked.compactMap { byID[$0.item.id] }
        table.reloadData()
        if shownEntries.isEmpty {
            table.deselectAll(nil)
        } else {
            table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            table.scrollRowToVisible(0)
        }
        updateSelectionAppearance()
        countLabel.stringValue = "\(shownEntries.count) command\(shownEntries.count == 1 ? "" : "s")"
    }

    private func moveSelection(by offset: Int) {
        guard !shownEntries.isEmpty else { return }
        let current = table.selectedRow
        let next = min(max((current < 0 ? 0 : current + offset), 0), shownEntries.count - 1)
        table.selectRowIndexes(IndexSet(integer: next), byExtendingSelection: false)
        revealSelectedRow()
        updateSelectionAppearance()
    }

    /// Keeps the keyboard highlight fully inside the scroll view. Repeated
    /// moveDown/moveUp events can arrive faster than AppKit's row scrolling,
    /// which otherwise leaves the highlight just outside the viewport.
    private func revealSelectedRow() {
        let row = table.selectedRow
        guard row >= 0, row < shownEntries.count else { return }
        table.layoutSubtreeIfNeeded()
        let visible = table.visibleRect
        guard visible.height > 0 else { return }
        let rowRect = table.rect(ofRow: row)
        guard !visible.contains(rowRect) else { return }

        var origin = visible.origin
        if rowRect.minY < visible.minY {
            origin.y = rowRect.minY
        } else if rowRect.maxY > visible.maxY {
            origin.y = rowRect.maxY - visible.height
        }
        origin.y = min(max(0, origin.y), max(0, table.bounds.maxY - visible.height))
        scroll.contentView.scroll(to: origin)
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    // MARK: - Table

    func numberOfRows(in tableView: NSTableView) -> Int {
        shownEntries.count
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        PaletteRowView()
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row < shownEntries.count else { return nil }
        let identifier = NSUserInterfaceItemIdentifier("commandCell")
        let cell = tableView.makeView(withIdentifier: identifier, owner: self) as? CommandRowView
            ?? CommandRowView(identifier: identifier)
        cell.configure(shownEntries[row], selected: row == tableView.selectedRow)
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        updateSelectionAppearance()
    }

    private func updateSelectionAppearance() {
        for row in 0..<shownEntries.count {
            guard let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false) as? CommandRowView else { continue }
            cell.setSelected(row == table.selectedRow)
        }
    }

    // MARK: - Running

    @objc private func runSelected() {
        let row = table.selectedRow
        guard row >= 0, row < shownEntries.count else {
            NSSound.beep()
            return
        }
        let entry = shownEntries[row]
        Preferences.shared.recordCommandUsage(entry.id)
        let controller = controller
        // The sheet hands key focus back to the file display as it closes, so a
        // held arrow key can move the selection before the command runs. Keep
        // the files it was chosen with, or the command would act on whichever
        // row the arrow key landed on.
        let pane = controller?.activePaneRef
        let targets = pane.map { $0.checkboxMode && !$0.checkedItems.isEmpty ? $0.checkedItems : $0.selectedItems }
        dismiss()
        DispatchQueue.main.async {
            guard let controller else { return }
            guard let pane, let targets else {
                _ = entry.run(controller)
                return
            }
            pane.pendingCommandTargets = targets
            defer { pane.pendingCommandTargets = nil }
            _ = entry.run(controller)
        }
    }

    private func dismiss() {
        guard let window = view.window else { return }
        if let parent = window.sheetParent {
            parent.endSheet(window)
        } else {
            window.orderOut(nil)
        }
    }

    // MARK: - Test access

    /// Test access: the entries in menu order after the last query.
    var visibleTitlesForTesting: [String] { shownEntries.map(\.title) }

    /// Test access: the highlighted entry's title.
    var selectedTitleForTesting: String? {
        let row = table.selectedRow
        return row >= 0 && row < shownEntries.count ? shownEntries[row].title : nil
    }

    func setQueryForTesting(_ query: String) {
        searchField.stringValue = query
        rebuildResults()
    }

    func moveSelectionForTesting(by offset: Int) {
        moveSelection(by: offset)
    }

    /// Test access: runs the highlighted command as Return does.
    func runSelectedForTesting() {
        runSelected()
    }

    var selectedRowIsVisibleForTesting: Bool {
        let row = table.selectedRow
        guard row >= 0, row < shownEntries.count else { return false }
        table.layoutSubtreeIfNeeded()
        return table.visibleRect.contains(table.rect(ofRow: row))
    }
}

/// A row that keeps the accent highlight visible while the search field holds
/// keyboard focus.
private final class PaletteRowView: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        guard isSelected else { return }
        NSColor.controlAccentColor.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 4, dy: 1), xRadius: 6, yRadius: 6).fill()
    }
}

private final class CommandRowView: NSTableCellView {
    private let titleLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(labelWithString: "")
    private let shortcutLabel = NSTextField(labelWithString: "")
    private let iconView = NSImageView()

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.imageScaling = .scaleProportionallyDown
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = .systemFont(ofSize: 13)
        titleLabel.lineBreakMode = .byTruncatingTail
        detailLabel.translatesAutoresizingMaskIntoConstraints = false
        detailLabel.font = .systemFont(ofSize: 11)
        detailLabel.lineBreakMode = .byTruncatingTail
        shortcutLabel.translatesAutoresizingMaskIntoConstraints = false
        shortcutLabel.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        shortcutLabel.alignment = .right
        shortcutLabel.setContentHuggingPriority(.required, for: .horizontal)

        addSubview(iconView)
        addSubview(titleLabel)
        addSubview(detailLabel)
        addSubview(shortcutLabel)

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 18),
            iconView.heightAnchor.constraint(equalToConstant: 18),

            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 10),
            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 7),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: shortcutLabel.leadingAnchor, constant: -10),

            detailLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            detailLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 1),
            detailLabel.trailingAnchor.constraint(lessThanOrEqualTo: shortcutLabel.leadingAnchor, constant: -10),

            shortcutLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            shortcutLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func configure(_ entry: CommandPaletteEntry, selected: Bool) {
        titleLabel.stringValue = entry.title
        detailLabel.stringValue = entry.detail
        shortcutLabel.stringValue = entry.shortcut
        iconView.image = entry.image ?? Symbol.image("command", size: 16)
        iconView.contentTintColor = .secondaryLabelColor
        setSelected(selected)
    }

    func setSelected(_ selected: Bool) {
        let foreground: NSColor = selected ? .white : .labelColor
        titleLabel.textColor = foreground
        detailLabel.textColor = selected ? NSColor.white.withAlphaComponent(0.8) : .secondaryLabelColor
        shortcutLabel.textColor = selected ? NSColor.white.withAlphaComponent(0.85) : .secondaryLabelColor
        iconView.contentTintColor = selected ? .white : .secondaryLabelColor
    }
}
