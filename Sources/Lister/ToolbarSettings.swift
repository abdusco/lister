import AppKit
import ListerCore

/// Settings → Toolbars. The person defines the button's id and appearance;
/// scripts bind the click and decide when the button is visible.
final class ToolbarsSettingsViewController: NSViewController, NSTableViewDataSource,
                                            NSTableViewDelegate, NSPopoverDelegate {
    private let table = NSTableView()
    private var buttons: [ToolbarButton] = []
    private var selectedID: String?
    private var editorPopover: NSPopover?

    private let addButton = SettingsLayout.footerButton("+", "Add Button", target: nil, action: nil)
    private let removeButton = SettingsLayout.footerButton("-", "Remove", target: nil, action: nil)
    private let customizeButton = NSButton(title: "Customize Toolbar…", target: nil, action: nil)

    override func loadView() {
        for (id, title, width) in [("icon", "Icon", 40.0), ("title", "Button", 230.0), ("id", "ID", 190.0)] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.title = title
            column.width = width
            table.addTableColumn(column)
        }
        table.rowHeight = 24
        table.allowsMultipleSelection = false
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(editSelected)
        table.setAccessibilityLabel("Toolbar buttons")
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 220).isActive = true

        addButton.target = self
        addButton.action = #selector(addClicked)
        removeButton.target = self
        removeButton.action = #selector(removeClicked)
        let list = SettingsLayout.listWithFooter(scroll, buttons: [addButton, removeButton])

        customizeButton.target = self
        customizeButton.action = #selector(customizeClicked)
        let actions = NSStackView(views: [customizeButton, NSView()])
        actions.orientation = .horizontal
        actions.spacing = 8
        actions.translatesAutoresizingMaskIntoConstraints = false

        let size = NSSize(width: 560, height: 480)
        view = SettingsLayout.page([
            SettingsLayout.header("Toolbar buttons"),
            SettingsLayout.note("Define a button here, then add it to the toolbar with View → Customize Toolbar. "
                + "It stays disabled until a script handles it with lister.toolbar.on. "
                + "Double-click a button to edit its title, tooltip or icon."),
            list,
            actions,
            SettingsLayout.note("Scripts can show or hide a defined button with lister.toolbar.show and lister.toolbar.hide."),
        ], size: size)
        list.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20).isActive = true
        preferredContentSize = size
        FormKeyLoop.install(in: view, order: [table, addButton, removeButton, customizeButton])
        reload(selecting: nil)
    }

    override func viewWillAppear() {
        reload(selecting: selectedID)
    }

    // MARK: - List

    private func reload(selecting id: String?) {
        buttons = ToolbarRegistry.shared.allDefinitions
        table.reloadData()
        if let wanted = id ?? selectedID,
           let row = buttons.firstIndex(where: { $0.id == wanted }) {
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        } else {
            selectedID = nil
        }
        updateButtons()
    }

    private func updateButtons() {
        let selected = table.selectedRow
        removeButton.isEnabled = selected >= 0 && selected < buttons.count
    }

    private var selectedButton: ToolbarButton? {
        let row = table.selectedRow
        guard row >= 0, row < buttons.count else { return nil }
        return buttons[row]
    }

    // MARK: - Table

    func numberOfRows(in tableView: NSTableView) -> Int { buttons.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row < buttons.count else { return nil }
        let button = buttons[row]
        let cell = NSTableCellView()
        if tableColumn?.identifier.rawValue == "icon" {
            let image = NSImageView()
            image.image = Symbol.image(button.symbol, size: 16) ?? Symbol.image("questionmark.square", size: 16)
            image.imageScaling = .scaleProportionallyDown
            image.toolTip = button.symbol
            image.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(image)
            cell.imageView = image
            NSLayoutConstraint.activate([
                image.widthAnchor.constraint(equalToConstant: 16),
                image.heightAnchor.constraint(equalToConstant: 16),
                image.centerXAnchor.constraint(equalTo: cell.centerXAnchor),
                image.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            return cell
        }
        let text = tableColumn?.identifier.rawValue == "id" ? button.id : button.displayTitle
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 12)
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
            label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
            label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        selectedID = selectedButton?.id
        updateButtons()
    }

    // MARK: - Editing

    @objc private func editSelected() {
        guard let button = selectedButton else { return }
        edit(button.id)
    }

    private func edit(_ id: String) {
        guard let row = buttons.firstIndex(where: { $0.id == id }) else { return }
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        selectedID = id
        let editor = ToolbarButtonEditorViewController(button: buttons[row])
        editor.onChange = { [weak self] changed in self?.apply(changed) }
        editor.onDone = { [weak self] in self?.closeEditor() }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.delegate = self
        popover.contentViewController = editor
        editorPopover?.close()
        editorPopover = popover
        popover.show(relativeTo: table.rect(ofRow: row), of: table, preferredEdge: .maxX)
    }

    private func apply(_ changed: ToolbarButton) {
        var all = ToolbarRegistry.shared.allDefinitions
        guard let index = all.firstIndex(where: { $0.id == changed.id }) else { return }
        all[index] = changed
        buttons = all
        ToolbarRegistry.shared.setDefinitions(all)
        table.reloadData()
        if let row = buttons.firstIndex(where: { $0.id == changed.id }) {
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
    }

    private func closeEditor() {
        editorPopover?.performClose(nil)
        editorPopover = nil
    }

    func popoverDidClose(_ notification: Notification) {
        guard notification.object as? NSPopover === editorPopover else { return }
        editorPopover = nil
    }

    // MARK: - Actions

    @objc private func addClicked() {
        let alert = NSAlert()
        alert.messageText = "Add a toolbar button"
        alert.informativeText = "Give it an id. Scripts use the same id with lister.toolbar.on."
        alert.addButton(withTitle: "Add")
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(string: uniqueID())
        field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        alert.accessoryView = field
        FormKeyLoop.prepare(alert)
        guard Interaction.confirm(alert) else { return }
        let id = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ToolbarButton.isValidID(id) else {
            announce("The id may contain only letters, digits, “.”, “_” and “-”.")
            return
        }
        var all = ToolbarRegistry.shared.allDefinitions
        guard !all.contains(where: { $0.id == id }) else {
            announce("A toolbar button with the id “\(id)” already exists.")
            return
        }
        all.append(ToolbarButton(id: id))
        buttons = all
        ToolbarRegistry.shared.setDefinitions(all)
        reload(selecting: id)
        edit(id)
    }

    @objc private func removeClicked() {
        guard let button = selectedButton else { return }
        let alert = NSAlert()
        alert.messageText = "Remove the toolbar button “\(button.displayTitle)”?"
        alert.informativeText = "Its definition is removed. Scripts that handle this id stop working until it is defined again."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")
        guard Interaction.confirm(alert) else { return }
        closeEditor()
        var all = ToolbarRegistry.shared.allDefinitions
        all.removeAll { $0.id == button.id }
        buttons = all
        ToolbarRegistry.shared.setDefinitions(all)
        reload(selecting: nil)
    }

    @objc private func customizeClicked() {
        guard let window = NSApp.windows.first(where: { $0.windowController is MainWindowController }) else {
            return
        }
        window.makeKeyAndOrderFront(nil)
        window.toolbar?.runCustomizationPalette(nil)
    }

    private func uniqueID() -> String {
        let current = ToolbarRegistry.shared.allDefinitions
        let base = "button"
        guard current.contains(where: { $0.id == base }) else { return base }
        var number = 2
        while current.contains(where: { $0.id == "\(base)-\(number)" }) { number += 1 }
        return "\(base)-\(number)"
    }

    private func announce(_ message: String) {
        let alert = NSAlert()
        alert.messageText = message
        alert.addButton(withTitle: "OK")
        _ = Interaction.confirm(alert)
    }

    // MARK: - Test hooks

    var buttonsForTesting: [ToolbarButton] { Preferences.shared.toolbarButtons }

    func addForTesting(id: String, title: String? = nil, symbol: String = "command") {
        var all = ToolbarRegistry.shared.allDefinitions
        guard ToolbarButton.isValidID(id), !all.contains(where: { $0.id == id }) else { return }
        all.append(ToolbarButton(id: id, title: title, symbol: symbol))
        buttons = all
        ToolbarRegistry.shared.setDefinitions(all)
        reload(selecting: id)
    }
}

/// The small editor shown when a toolbar button row is double-clicked.
private final class ToolbarButtonEditorViewController: NSViewController, NSTextFieldDelegate,
                                                         NSComboBoxDelegate, NSComboBoxDataSource {
    private var button: ToolbarButton
    var onChange: ((ToolbarButton) -> Void)?
    var onDone: (() -> Void)?

    private let titleField = NSTextField(string: "")
    private let tooltipField = NSTextField(string: "")
    private let symbolField = NSComboBox()
    private let symbolPreview = NSImageView()
    private var filteredSymbols = SFSymbolCatalog.names
    /// Selecting with the arrow keys also changes the combo box's text; do not
    /// treat that as a new search that would collapse the list to one result.
    private var suppressNextTextChange = false

    init(button: ToolbarButton) {
        self.button = button
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = NSSize(width: 440, height: 180)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func loadView() {
        for field in [titleField, tooltipField, symbolField] {
            field.delegate = self
            field.translatesAutoresizingMaskIntoConstraints = false
            field.setContentHuggingPriority(.defaultLow, for: .horizontal)
            field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        titleField.stringValue = button.title
        titleField.placeholderString = "Title"
        tooltipField.stringValue = button.tooltip
        tooltipField.placeholderString = "Optional tooltip"
        symbolField.stringValue = button.symbol
        symbolField.placeholderString = "SF Symbol name"
        symbolField.isEditable = true
        symbolField.usesDataSource = true
        symbolField.dataSource = self
        symbolField.completes = false
        symbolField.numberOfVisibleItems = 12

        symbolPreview.imageScaling = .scaleProportionallyUpOrDown
        symbolPreview.setAccessibilityLabel("Icon preview")
        symbolPreview.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            symbolPreview.widthAnchor.constraint(equalToConstant: 64),
            symbolPreview.heightAnchor.constraint(equalToConstant: 64),
        ])

        func row(_ title: String, _ control: NSView) -> NSStackView {
            let label = NSTextField(labelWithString: title)
            label.alignment = .right
            label.widthAnchor.constraint(equalToConstant: 58).isActive = true
            let row = NSStackView(views: [label, control])
            row.orientation = .horizontal
            row.alignment = .centerY
            row.distribution = .fill
            row.spacing = 8
            return row
        }
        let idValue = NSTextField(labelWithString: button.id)
        idValue.textColor = .secondaryLabelColor
        idValue.isSelectable = true
        let rows = [
            row("ID", idValue),
            row("Title", titleField),
            row("Tooltip", tooltipField),
            row("Icon", symbolField),
        ]
        let form = NSStackView(views: rows)
        form.orientation = .vertical
        form.alignment = .width
        form.spacing = 8
        form.translatesAutoresizingMaskIntoConstraints = false
        for row in rows {
            row.widthAnchor.constraint(equalTo: form.widthAnchor).isActive = true
        }

        let done = NSButton(title: "Done", target: self, action: #selector(doneClicked))
        done.keyEquivalent = "\r"
        let actions = NSStackView(views: [NSView(), done])
        actions.orientation = .horizontal
        actions.spacing = 8
        actions.translatesAutoresizingMaskIntoConstraints = false

        let root = NSView(frame: NSRect(origin: .zero, size: preferredContentSize))
        root.addSubview(symbolPreview)
        root.addSubview(form)
        root.addSubview(actions)
        NSLayoutConstraint.activate([
            symbolPreview.topAnchor.constraint(equalTo: root.topAnchor, constant: 16),
            symbolPreview.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            form.topAnchor.constraint(equalTo: root.topAnchor, constant: 16),
            form.leadingAnchor.constraint(equalTo: symbolPreview.trailingAnchor, constant: 14),
            form.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            actions.topAnchor.constraint(equalTo: form.bottomAnchor, constant: 14),
            actions.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            actions.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            actions.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -12),
        ])
        view = root
        FormKeyLoop.install(in: root, order: [titleField, tooltipField, symbolField, done])
        updatePreview()
    }

    private func commit() {
        button.title = titleField.stringValue
        button.tooltip = tooltipField.stringValue
        button.symbol = symbolField.stringValue
        onChange?(button)
    }

    private func updatePreview() {
        let query = symbolField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return showPreview(nil) }
        if let exact = SFSymbolCatalog.names.first(where: { $0.caseInsensitiveCompare(query) == .orderedSame }) {
            return showPreview(exact)
        }
        // While the query is partial, preview its first suggestion.
        showPreview(filteredSymbols.first)
    }

    private func showPreview(_ name: String?) {
        symbolPreview.image = name.flatMap { Symbol.image($0, size: 46) }
        symbolPreview.toolTip = name
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSTextField, field === symbolField,
              !suppressNextTextChange else { return }
        filteredSymbols = SFSymbolCatalog.matching(symbolField.stringValue)
        symbolField.noteNumberOfItemsChanged()
        symbolField.reloadData()
        updatePreview()
    }

    func numberOfItems(in comboBox: NSComboBox) -> Int { filteredSymbols.count }

    func comboBox(_ comboBox: NSComboBox, objectValueForItemAt index: Int) -> Any? {
        guard index >= 0, index < filteredSymbols.count else { return nil }
        return filteredSymbols[index]
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        commit()
    }

    func comboBoxSelectionIsChanging(_ notification: Notification) {
        let index = symbolField.indexOfSelectedItem
        if index >= 0, index < filteredSymbols.count {
            showPreview(filteredSymbols[index])
        } else if let value = symbolField.objectValueOfSelectedItem as? String {
            showPreview(value)
        }
    }

    func comboBoxSelectionDidChange(_ notification: Notification) {
        let index = symbolField.indexOfSelectedItem
        let value = index >= 0 && index < filteredSymbols.count
            ? filteredSymbols[index]
            : symbolField.objectValueOfSelectedItem as? String
        if let value {
            suppressNextTextChange = true
            symbolField.stringValue = value
            DispatchQueue.main.async { [weak self] in self?.suppressNextTextChange = false }
            showPreview(value)
        } else {
            updatePreview()
        }
        commit()
    }

    @objc private func doneClicked() {
        commit()
        onDone?()
    }
}
