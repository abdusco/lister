import AppKit
import ListerCore

/// The dialogs behind `lister.ui.choose` and `lister.ui.form`. Both are modal
/// and, in self-test runs, answer as cancelled without showing anything.
enum ScriptDialogs {

    /// NSAlert's message and detail labels aren't selectable; make them so the
    /// text a script shows can be copied.
    static func makeTextSelectable(_ alert: NSAlert) {
        alert.layout()
        func visit(_ view: NSView) {
            if let field = view as? NSTextField, !field.isEditable, !field.stringValue.isEmpty {
                field.isSelectable = true
            }
            view.subviews.forEach(visit)
        }
        if let content = alert.window.contentView { visit(content) }
    }

    // MARK: - Choose

    struct Choice {
        let title: String
        let detail: String
    }

    /// A searchable list like the command palette. Returns the index of the
    /// chosen entry, or nil when cancelled.
    static func choose(_ choices: [Choice], title: String, placeholder: String) -> Int? {
        guard Interaction.automaticAnswer == nil, !choices.isEmpty else { return nil }
        let chooser = ScriptChooser(choices: choices, placeholder: placeholder)
        let panel = NSPanel(contentViewController: chooser)
        panel.title = title
        panel.styleMask = [.titled, .resizable]
        panel.autorecalculatesKeyViewLoop = false
        panel.center()
        NSApp.runModal(for: panel)
        panel.orderOut(nil)
        return chooser.chosen
    }

    // MARK: - Form

    struct Field {
        enum Kind: String { case text, password, number, checkbox, select }
        let id: String
        let label: String
        let kind: Kind
        let value: Any?
        let options: [String]
        let placeholder: String
    }

    /// Several inputs in one alert. Returns the values by field id, or nil
    /// when cancelled.
    static func form(_ fields: [Field], title: String, message: String) -> [String: Any]? {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")

        // Labels sit above their inputs, so long labels wrap instead of
        // pushing the inputs sideways.
        let width: CGFloat = 260
        var views: [NSView] = []
        var gaps: [CGFloat] = []
        var readers: [(String, () -> Any)] = []
        for field in fields {
            let control: NSView
            switch field.kind {
            case .checkbox:
                let box = NSButton(checkboxWithTitle: field.label, target: nil, action: nil)
                box.state = (field.value as? Bool ?? false) ? .on : .off
                views.append(box)
                gaps.append(12)
                readers.append((field.id, { box.state == .on }))
                continue
            case .select:
                let popup = NSPopUpButton()
                popup.addItems(withTitles: field.options)
                if let value = field.value.map({ "\($0)" }), field.options.contains(value) { popup.selectItem(withTitle: value) }
                readers.append((field.id, { popup.titleOfSelectedItem ?? "" }))
                control = popup
            case .text, .password, .number:
                let text = field.value.map { value -> String in
                    if let number = value as? Double, field.kind == .number {
                        return number.rounded() == number ? String(Int(number)) : String(number)
                    }
                    return "\(value)"
                } ?? ""
                let input = field.kind == .password ? NSSecureTextField(string: text) : NSTextField(string: text)
                input.placeholderString = field.placeholder
                if field.kind == .number {
                    readers.append((field.id, { Double(input.stringValue.trimmingCharacters(in: .whitespaces)).map { $0 as Any } ?? NSNull() }))
                } else {
                    readers.append((field.id, { input.stringValue }))
                }
                control = input
            }
            control.widthAnchor.constraint(equalToConstant: width).isActive = true
            if !field.label.isEmpty {
                let label = NSTextField(wrappingLabelWithString: field.label)
                label.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium)
                label.preferredMaxLayoutWidth = width
                label.widthAnchor.constraint(equalToConstant: width).isActive = true
                views.append(label)
                gaps.append(4)
            }
            views.append(control)
            gaps.append(12)
        }
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        for (view, gap) in zip(views, gaps) { stack.setCustomSpacing(gap, after: view) }
        stack.frame.size = stack.fittingSize
        alert.accessoryView = stack
        makeTextSelectable(alert)
        guard Interaction.confirm(alert) else { return nil }
        return Dictionary(readers.map { ($0.0, $0.1()) }, uniquingKeysWith: { _, last in last })
    }
}

/// The list in `ScriptDialogs.choose`.
private final class ScriptChooser: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    private let choices: [ScriptDialogs.Choice]
    private let placeholder: String
    private let searchField = NSSearchField()
    private let table = NSTableView()
    private var shown: [Int] = []
    private(set) var chosen: Int?

    init(choices: [ScriptDialogs.Choice], placeholder: String) {
        self.choices = choices
        self.placeholder = placeholder
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used; this UI is built in code") }

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 520, height: 380))
        searchField.placeholderString = placeholder
        searchField.font = .systemFont(ofSize: 15)
        searchField.delegate = self
        searchField.sendsSearchStringImmediately = true

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("choice"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .inset
        table.rowHeight = choices.contains { !$0.detail.isEmpty } ? 40 : 28
        table.intercellSpacing = NSSize(width: 0, height: 2)
        table.backgroundColor = .clear
        table.delegate = self
        table.dataSource = self
        table.target = self
        table.doubleAction = #selector(choose)
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = false

        let hint = NSTextField(labelWithString: "Up and Down Arrow choose    Return picks    Escape cancels")
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .tertiaryLabelColor

        for view in [searchField, scroll, hint] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        NSLayoutConstraint.activate([
            searchField.topAnchor.constraint(equalTo: root.topAnchor, constant: 12),
            searchField.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            searchField.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            // The inset table style pads rows by about 10 points, which lines
            // the row highlights up with the search field's edges.
            scroll.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 6),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 2),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -2),
            scroll.bottomAnchor.constraint(equalTo: hint.topAnchor, constant: -6),
            hint.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            hint.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -8),
        ])
        view = root
        preferredContentSize = root.frame.size
        filter()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(searchField)
    }

    func controlTextDidChange(_ notification: Notification) { filter() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveDown(_:)): move(1)
        case #selector(NSResponder.moveUp(_:)): move(-1)
        case #selector(NSResponder.insertNewline(_:)): choose()
        case #selector(NSResponder.cancelOperation(_:)): finish(nil)
        default: return false
        }
        return true
    }

    override func cancelOperation(_ sender: Any?) { finish(nil) }

    private func filter() {
        let query = searchField.stringValue.trimmingCharacters(in: .whitespaces)
        if query.isEmpty {
            shown = Array(choices.indices)
        } else {
            let items = choices.enumerated().map { CommandSearchItem(id: String($0.offset), title: $0.element.title, detail: $0.element.detail) }
            shown = CommandSearch.rank(items, query: query).compactMap { Int($0.item.id) }
        }
        table.reloadData()
        if !shown.isEmpty { table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false) }
    }

    private func move(_ step: Int) {
        guard !shown.isEmpty else { return }
        let next = min(max(table.selectedRow + step, 0), shown.count - 1)
        table.selectRowIndexes(IndexSet(integer: next), byExtendingSelection: false)
        table.scrollRowToVisible(next)
    }

    @objc private func choose() {
        let row = table.clickedRow >= 0 ? table.clickedRow : table.selectedRow
        guard shown.indices.contains(row) else { return }
        finish(shown[row])
    }

    private func finish(_ index: Int?) {
        chosen = index
        NSApp.stopModal()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { shown.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let choice = choices[shown[row]]
        let title = NSTextField(labelWithString: choice.title)
        title.font = .systemFont(ofSize: 13)
        title.lineBreakMode = .byTruncatingTail
        var views: [NSView] = [title]
        if !choice.detail.isEmpty {
            let detail = NSTextField(labelWithString: choice.detail)
            detail.font = .systemFont(ofSize: 11)
            detail.textColor = .secondaryLabelColor
            detail.lineBreakMode = .byTruncatingMiddle
            views.append(detail)
        }
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 1
        stack.translatesAutoresizingMaskIntoConstraints = false
        // Centred vertically with the same inset as the search field's text.
        let cell = NSTableCellView()
        cell.textField = title
        cell.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -8),
            stack.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }
}
