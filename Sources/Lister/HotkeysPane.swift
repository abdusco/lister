import AppKit
import ListerCore

/// Captures the next key press, swallowing it so a ⌘ combination is recorded
/// instead of running a menu command. Esc cancels.
enum HotkeyRecorder {
    nonisolated(unsafe) private static var monitor: Any?

    static var isRecording: Bool { monitor != nil }

    static func begin(_ done: @escaping (KeyChord?) -> Void) {
        cancel()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let chord = HotkeyRegistry.chord(for: event)
            let isEscape = event.keyCode == 53 && chord?.hasMenuModifier == false && chord?.shift == false
            end()
            done(isEscape ? nil : chord)
            return nil
        }
    }

    static func cancel() { end() }

    private static func end() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

/// Settings ▸ Hotkeys: Opus's Keys page, cut down to what the clone has.
///
/// One row per key, as in Opus, with an enable box so a key can be switched off
/// without losing it; commands with no key get a row of their own to set one.
/// Conflicts are marked and have their own category.
final class HotkeysViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {

    private struct Row {
        var id: String
        var title: String
        var category: String
        var index: Int?
        var chord: KeyChord?
        var enabled: Bool
        var toast: Bool
        var conflictWith: [String]
        /// A second or later key of the same command: its name is not repeated.
        var continuation = false
    }

    private let registry = HotkeyRegistry.shared
    private var rows: [Row] = []
    private let table = NSTableView()
    private let categoryPopup = NSPopUpButton()
    private let search = NSSearchField()
    private let status = NSTextField(labelWithString: "")
    private let addButton = NSButton(title: "Add Alternative", target: nil, action: nil)
    private let removeButton = NSButton(title: "Remove Key", target: nil, action: nil)
    private let resetButton = NSButton(title: "Reset Command", target: nil, action: nil)
    private var recordingRow: (id: String, index: Int?)?

    private static let allKeys = "All Keys"
    private static let conflictsCategory = "Conflicts"

    override func loadView() {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 720, height: 500))
        self.view = view
        preferredContentSize = view.frame.size

        categoryPopup.target = self
        categoryPopup.action = #selector(filterChanged)
        search.placeholderString = "Search commands or keys"
        search.delegate = self
        search.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let top = NSStackView(views: [categoryPopup, search])
        top.orientation = .horizontal
        top.spacing = 8
        top.translatesAutoresizingMaskIntoConstraints = false

        func column(_ id: String, _ title: String, _ width: CGFloat, min: CGFloat = 20, flexible: Bool = false) -> NSTableColumn {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.title = title
            column.width = width
            column.minWidth = min
            if !flexible { column.maxWidth = max(width, min) * (id == "key" ? 2 : 1) }
            column.resizingMask = flexible ? .autoresizingMask : .userResizingMask
            return column
        }
        table.addTableColumn(column("on", "", 26, min: 26))
        table.addTableColumn(column("command", "Command", 300, min: 140, flexible: true))
        table.addTableColumn(column("category", "Menu", 90, min: 60))
        table.addTableColumn(column("key", "Key", 150, min: 110))
        table.addTableColumn(column("toast", "Toast", 44, min: 44))
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        table.rowHeight = 24
        table.usesAlternatingRowBackgroundColors = false
        table.allowsMultipleSelection = false
        table.setAccessibilityLabel("Hotkeys")

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false

        for (button, action) in [(addButton, #selector(addAlternative)), (removeButton, #selector(removeKey)),
                                 (resetButton, #selector(resetCommand))] {
            button.target = self
            button.action = action
            button.bezelStyle = .rounded
        }
        let resetAll = NSButton(title: "Reset All…", target: self, action: #selector(resetAll))
        let importButton = NSButton(title: "Import…", target: self, action: #selector(importKeys))
        let export = NSPopUpButton(title: "Export", target: nil, action: nil)
        export.pullsDown = true
        export.addItem(withTitle: "Export")
        for (title, action) in [("Importable List (JSON)…", #selector(exportJSON)), ("Comma-Separated List…", #selector(exportCSV)),
                                ("Text Format…", #selector(exportText))] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            export.menu?.addItem(item)
        }
        status.textColor = .secondaryLabelColor
        status.font = .systemFont(ofSize: 11)
        status.lineBreakMode = .byTruncatingTail
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let buttons = NSStackView(views: [addButton, removeButton, resetButton, spacer, resetAll, importButton, export])
        buttons.orientation = .horizontal
        buttons.spacing = 8
        buttons.translatesAutoresizingMaskIntoConstraints = false
        status.translatesAutoresizingMaskIntoConstraints = false

        let feedbackNote = SettingsLayout.note("Tick Toast for a key to show a short message when that key's file operation finishes, such as “Moved 3 items to the other pane” after F6.")
        let feedback = NSStackView(views: [feedbackNote])
        feedback.orientation = .vertical
        feedback.alignment = .leading
        feedback.spacing = 6
        feedback.translatesAutoresizingMaskIntoConstraints = false
        feedbackNote.widthAnchor.constraint(equalTo: feedback.widthAnchor).isActive = true

        view.addSubview(top)
        view.addSubview(scroll)
        view.addSubview(feedback)
        view.addSubview(status)
        view.addSubview(buttons)
        let margin: CGFloat = 20
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: view.topAnchor, constant: margin),
            top.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: margin),
            top.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -margin),
            scroll.topAnchor.constraint(equalTo: top.bottomAnchor, constant: 10),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: margin),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -margin),
            feedback.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 10),
            feedback.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: margin),
            feedback.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -margin),
            status.topAnchor.constraint(equalTo: feedback.bottomAnchor, constant: 8),
            status.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: margin),
            status.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -margin),
            buttons.topAnchor.constraint(equalTo: status.bottomAnchor, constant: 10),
            buttons.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: margin),
            buttons.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -margin),
            buttons.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -margin),
        ])
        rebuildCategories()
        reloadRows()
        FormKeyLoop.install(in: view)
    }

    override func viewDidDisappear() {
        HotkeyRecorder.cancel()
        recordingRow = nil
    }

    private func rebuildCategories() {
        let selected = categoryPopup.titleOfSelectedItem
        categoryPopup.removeAllItems()
        categoryPopup.addItems(withTitles: [Self.allKeys, Self.conflictsCategory])
        categoryPopup.menu?.addItem(.separator())
        var seen = Set<String>()
        for category in registry.commands.map(\.category) where seen.insert(category).inserted {
            categoryPopup.addItem(withTitle: category)
        }
        if let selected { categoryPopup.selectItem(withTitle: selected) }
    }

    // MARK: Rows

    private func reloadRows() {
        let conflicts = registry.conflicts()
        let titles = Dictionary(uniqueKeysWithValues: registry.entries.map { ($0.info.id, $0.info.title) })
        let category = categoryPopup.titleOfSelectedItem ?? Self.allKeys
        let query = search.stringValue.trimmingCharacters(in: .whitespaces).lowercased()
        let selection = selectedRow.map { ($0.id, $0.index) }
        rows = []
        for entry in registry.entries {
            if category != Self.allKeys, category != Self.conflictsCategory, entry.info.category != category { continue }
            let bindings = registry.bindings(for: entry.info.id)
            let candidates: [(Int?, HotkeyBinding?)] = bindings.isEmpty ? [(nil, nil)] : bindings.enumerated().map { ($0.offset, $0.element) }
            for (index, binding) in candidates {
                var others: [String] = []
                if let binding, binding.enabled, let users = conflicts[binding.chord] {
                    others = users.filter { $0 != entry.info.id }.compactMap { titles[$0] }
                }
                if category == Self.conflictsCategory, others.isEmpty { continue }
                if !query.isEmpty {
                    let hit = entry.info.title.lowercased().contains(query)
                        || (binding.map { $0.chord.display.lowercased().contains(query) || $0.chord.spelled.contains(query) } ?? false)
                    if !hit { continue }
                }
                rows.append(Row(id: entry.info.id, title: entry.info.title, category: entry.info.category, index: index,
                                chord: binding?.chord, enabled: binding?.enabled ?? true, toast: binding?.toast ?? false,
                                conflictWith: others, continuation: rows.last?.id == entry.info.id))
            }
        }
        rowShaded = []
        var shade = false
        for (index, row) in rows.enumerated() {
            if index > 0, !row.continuation { shade.toggle() }
            rowShaded.append(shade)
        }
        table.reloadData()
        if let (id, index) = selection, let row = rows.firstIndex(where: { $0.id == id && $0.index == index }) {
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        let conflictCount = conflicts.count
        status.stringValue = conflictCount == 0 ? "\(rows.count) keys" :
            "\(rows.count) keys · \(conflictCount) conflicting key\(conflictCount == 1 ? "" : "s"): only the first command listed will run."
        updateButtons()
    }

    private var selectedRow: Row? {
        let row = table.selectedRow
        return row >= 0 && row < rows.count ? rows[row] : nil
    }

    private func updateButtons() {
        let row = selectedRow
        addButton.isEnabled = row != nil
        removeButton.isEnabled = row?.index != nil
        resetButton.isEnabled = row.map { registry.map.isCustomized($0.id) } ?? false
    }

    func tableViewSelectionDidChange(_ notification: Notification) { updateButtons() }
    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    /// Rows are shaded per command rather than per row, so a command's extra
    /// keys read as part of it instead of as unnamed commands.
    private var rowShaded: [Bool] = []

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let view = NSTableRowView()
        if row < rowShaded.count, rowShaded[row] {
            view.backgroundColor = NSColor.labelColor.withAlphaComponent(0.05)
        }
        return view
    }

    /// The command text drawn in a row; extra keys repeat it with an arrow.
    private func commandText(_ item: Row) -> String {
        item.continuation ? "↳ " + item.title : item.title
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let id = tableColumn?.identifier.rawValue, row < rows.count else { return nil }
        let item = rows[row]
        switch id {
        case "on":
            let box = NSButton(checkboxWithTitle: "", target: self, action: #selector(toggleEnabled(_:)))
            box.tag = row
            box.state = item.enabled ? .on : .off
            box.isHidden = item.chord == nil
            box.setAccessibilityLabel("Enable \(item.chord?.display ?? "key") for \(item.title)")
            box.toolTip = "Turns only this key on or off; the command's other keys are unaffected"
            return box
        case "key":
            let recording = recordingRow.map { $0.id == item.id && $0.index == item.index } ?? false
            let button = NSButton(title: recording ? "Press a key…" : (item.chord?.display ?? "Set Key…"),
                                  target: self, action: #selector(recordKey(_:)))
            button.tag = row
            button.bezelStyle = .rounded
            button.controlSize = .small
            button.font = .systemFont(ofSize: 11)
            button.isEnabled = item.enabled || item.chord == nil
            if !item.conflictWith.isEmpty {
                button.contentTintColor = .systemRed
                button.toolTip = "Also used by: " + item.conflictWith.joined(separator: ", ")
            }
            return button
        case "toast":
            let box = NSButton(checkboxWithTitle: "", target: self, action: #selector(toggleToast(_:)))
            box.tag = row
            box.state = item.toast ? .on : .off
            box.isHidden = item.chord == nil
            box.isEnabled = item.enabled
            box.toolTip = "Show a toast when this key's file operation finishes"
            box.setAccessibilityLabel("Toast after \(item.title)")
            return box
        default:
            let text = id == "command" ? commandText(item) : (item.continuation ? "" : item.category)
            let label = NSTextField(labelWithString: text)
            label.lineBreakMode = .byTruncatingTail
            label.font = .systemFont(ofSize: 12)
            label.textColor = !item.enabled || item.continuation ? .tertiaryLabelColor
                : (id == "category" ? .secondaryLabelColor : .labelColor)
            label.toolTip = item.title
            label.translatesAutoresizingMaskIntoConstraints = false
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let cell = NSTableCellView()
            cell.addSubview(label)
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
                label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
                label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            return cell
        }
    }

    // MARK: Editing

    @objc private func filterChanged() { reloadRows() }
    func controlTextDidChange(_ obj: Notification) { reloadRows() }

    @objc private func toggleToast(_ sender: NSButton) {
        guard sender.tag < rows.count, let index = rows[sender.tag].index else { return }
        var bindings = registry.bindings(for: rows[sender.tag].id)
        bindings[index].toast = sender.state == .on
        registry.setBindings(bindings, for: rows[sender.tag].id)
        reloadRows()
    }

    @objc private func toggleEnabled(_ sender: NSButton) {
        guard sender.tag < rows.count, let index = rows[sender.tag].index else { return }
        var bindings = registry.bindings(for: rows[sender.tag].id)
        bindings[index].enabled = sender.state == .on
        registry.setBindings(bindings, for: rows[sender.tag].id)
        reloadRows()
    }

    @objc private func recordKey(_ sender: NSButton) {
        guard sender.tag < rows.count else { return }
        table.selectRowIndexes(IndexSet(integer: sender.tag), byExtendingSelection: false)
        startRecording(id: rows[sender.tag].id, index: rows[sender.tag].index)
    }

    @objc private func addAlternative() {
        guard let row = selectedRow else { return }
        startRecording(id: row.id, index: nil)
    }

    private func startRecording(id: String, index: Int?) {
        recordingRow = (id, index)
        reloadRows()
        HotkeyRecorder.begin { [weak self] chord in
            guard let self else { return }
            let target = self.recordingRow
            self.recordingRow = nil
            if let chord, let target { self.assign(chord, to: target.id, at: target.index) } else { self.reloadRows() }
        }
    }

    /// Gives a command a key: replaces the key at `index`, or adds one. Keys the
    /// system menus use cannot be taken.
    @discardableResult
    func assign(_ chord: KeyChord, to id: String, at index: Int?) -> Bool {
        if let owner = registry.reserved[chord] {
            let alert = NSAlert()
            alert.messageText = "\(chord.display) is used by \(owner)"
            alert.informativeText = "That key belongs to the system and cannot be reassigned."
            if Interaction.automaticAnswer == nil { alert.runModal() }
            reloadRows()
            return false
        }
        var bindings = registry.bindings(for: id)
        if let index, index < bindings.count { bindings[index] = HotkeyBinding(chord) } else { bindings.append(HotkeyBinding(chord)) }
        var seen = Set<KeyChord>()
        bindings = bindings.filter { seen.insert($0.chord).inserted }
        registry.setBindings(bindings, for: id)
        reloadRows()
        return true
    }

    @objc private func removeKey() {
        guard let row = selectedRow, let index = row.index else { return }
        var bindings = registry.bindings(for: row.id)
        bindings.remove(at: index)
        registry.setBindings(bindings, for: row.id)
        reloadRows()
    }

    @objc private func resetCommand() {
        guard let row = selectedRow else { return }
        registry.reset(row.id)
        reloadRows()
    }

    @objc private func resetAll() {
        let alert = NSAlert()
        alert.messageText = "Reset every hotkey to its default?"
        alert.informativeText = "Keys you have added, changed or switched off are lost."
        alert.addButton(withTitle: "Reset All")
        alert.addButton(withTitle: "Cancel")
        guard Interaction.confirm(alert) else { return }
        registry.resetAll()
        reloadRows()
    }

    // MARK: Import and export

    @objc private func exportJSON() { export(name: "Lister Hotkeys.json") { _ in self.registry.map.exportedJSON() } }

    @objc private func exportCSV() {
        export(name: "Lister Hotkeys.csv") { rows in HotkeyExport.csv(rows).data(using: .utf8) }
    }

    @objc private func exportText() {
        export(name: "Lister Hotkeys.txt") { rows in HotkeyExport.text(rows).data(using: .utf8) }
    }

    private func export(name: String, make: @escaping ([HotkeyExport.Row]) -> Data?) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        let finish: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self, response == .OK, let url = panel.url,
                  let data = make(HotkeyExport.rows(for: self.registry.commands, map: self.registry.map)) else { return }
            do { try data.write(to: url) } catch {
                NSAlert(error: error).runModal()
            }
        }
        if let window = view.window { panel.beginSheetModal(for: window, completionHandler: finish) }
        else { finish(panel.runModal()) }
    }

    @objc private func importKeys() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        let finish: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            guard let data = try? Data(contentsOf: url), let map = HotkeyMap.imported(from: data) else {
                let alert = NSAlert()
                alert.messageText = "That is not a hotkey list"
                alert.informativeText = "Choose a file made with Export ▸ Importable List."
                alert.runModal()
                return
            }
            self.registry.replace(with: map)
            self.reloadRows()
        }
        if let window = view.window { panel.beginSheetModal(for: window, completionHandler: finish) }
        else { finish(panel.runModal()) }
    }

    // MARK: Test hooks

    var visibleRows: [(title: String, key: String, conflict: Bool)] {
        rows.map { ($0.title, $0.chord?.display ?? "", !$0.conflictWith.isEmpty) }
    }

    /// Test access: the command text and shading drawn for each row.
    var drawnRows: [(command: String, shaded: Bool)] {
        rows.indices.map { (commandText(rows[$0]), rowShaded[$0]) }
    }

    /// Test access: the operation-toast switch and its checked state.
    var toastRows: [(title: String, key: String, toast: Bool)] {
        rows.compactMap { row in row.chord.map { (row.title, $0.display, row.toast) } }
    }

    @discardableResult
    func setToast(_ on: Bool, titled title: String, key: String? = nil) -> Bool {
        guard let row = rows.firstIndex(where: { $0.title == title && (key == nil || $0.chord?.display == key) }),
              let index = rows[row].index else { return false }
        var bindings = registry.bindings(for: rows[row].id)
        bindings[index].toast = on
        registry.setBindings(bindings, for: rows[row].id)
        reloadRows()
        return true
    }

    func show(category: String? = nil, search text: String = "") {
        _ = view
        if let category { categoryPopup.selectItem(withTitle: category) }
        search.stringValue = text
        reloadRows()
    }

    func selectRow(titled title: String, key: String? = nil) {
        guard let row = rows.firstIndex(where: { $0.title == title && (key == nil || $0.chord?.display == key) }) else { return }
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
    }
}
