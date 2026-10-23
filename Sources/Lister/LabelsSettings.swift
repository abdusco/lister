import AppKit
import ListerCore

/// Settings ▸ Labels: Opus's Label Definitions and filter Label Assignments on
/// one page. A definition says how a label looks; an assignment gives that
/// label to every file its filter matches, in whatever folder is shown.
final class LabelsSettingsViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate {
    private var book = LabelBook()

    // Definitions
    private let definitionTable = NSTableView()
    private let definitionName = NSTextField()
    private let textColorOn = NSButton(checkboxWithTitle: "Text colour", target: nil, action: nil)
    private let textColor = NSColorWell()
    private let backgroundOn = NSButton(checkboxWithTitle: "Background", target: nil, action: nil)
    private let backgroundColor = NSColorWell()
    private let bold = NSButton(checkboxWithTitle: "Bold", target: nil, action: nil)
    private let italic = NSButton(checkboxWithTitle: "Italic", target: nil, action: nil)
    private let removeDefinition = NSButton(title: "−", target: nil, action: nil)

    // Assignments
    private let assignmentTable = NSTableView()
    private let assignmentName = NSTextField()
    private let labelPopup = NSPopUpButton()
    private let scopePopup = NSPopUpButton()
    private let namePattern = NSTextField()
    private let withinOn = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let withinField = NSPopUpButton()
    private let withinAmount = NSTextField()
    private let withinUnit = NSPopUpButton()
    private let expression = NSTextField()
    private let folders = NSTextField()
    private let subfolders = NSButton(checkboxWithTitle: "Include sub-folders", target: nil, action: nil)
    private let stopOnMatch = NSButton(checkboxWithTitle: "Stop on match", target: nil, action: nil)
    private let removeAssignment = NSButton(title: "−", target: nil, action: nil)
    private let moveUp = NSButton(title: "▲", target: nil, action: nil)
    private let moveDown = NSButton(title: "▼", target: nil, action: nil)
    private let expressionHelp = NSButton()
    private let expressionProblem = NSTextField(labelWithString: "")
    private var assignmentEditor = NSView()
    private var definitionEditor = NSView()

    override func loadView() {
        book = Preferences.shared.labels

        let definitionsList = table(definitionTable, columns: [("name", "Label", 0)], height: 96)
        let addDefinition = NSButton(title: "+", target: self, action: #selector(addDefinitionClicked))
        removeDefinition.target = self
        removeDefinition.action = #selector(removeDefinitionClicked)
        for control in [textColorOn, backgroundOn, bold, italic] as [NSControl] {
            control.target = self
            control.action = #selector(definitionChanged)
        }
        for well in [textColor, backgroundColor] {
            well.target = self
            well.action = #selector(definitionChanged)
            well.widthAnchor.constraint(equalToConstant: 44).isActive = true
        }
        definitionName.delegate = self
        definitionName.placeholderString = "Name"
        definitionName.widthAnchor.constraint(equalToConstant: 140).isActive = true
        definitionEditor = row([definitionName, textColorOn, textColor, backgroundOn, backgroundColor, bold, italic])
        let definitionButtons = row([addDefinition, removeDefinition])

        let assignmentsList = table(assignmentTable, columns: [("on", "", 24), ("name", "Name", 130),
                                                              ("label", "Label", 90), ("filter", "Filter", 0)], height: 110)
        let addAssignment = NSButton(title: "+", target: self, action: #selector(addAssignmentClicked))
        removeAssignment.target = self
        removeAssignment.action = #selector(removeAssignmentClicked)
        moveUp.target = self
        moveUp.action = #selector(moveUpClicked)
        moveDown.target = self
        moveDown.action = #selector(moveDownClicked)
        let assignmentButtons = row([addAssignment, removeAssignment, moveUp, moveDown])

        scopePopup.addItems(withTitles: LabelFilter.Scope.allCases.map(\.title))
        withinField.addItems(withTitles: LabelFilter.DateField.allCases.map { $0.rawValue.capitalized })
        withinUnit.addItems(withTitles: LabelFilter.units.map(\.name))
        for control in [labelPopup, scopePopup, withinOn, withinField, withinUnit, subfolders, stopOnMatch] as [NSControl] {
            control.target = self
            control.action = #selector(assignmentChanged)
        }
        for field in [assignmentName, namePattern, withinAmount, expression, folders] {
            field.delegate = self
        }
        assignmentName.placeholderString = "Name"
        namePattern.placeholderString = "Any name (e.g. *.jpg,*.png)"
        withinAmount.widthAnchor.constraint(equalToConstant: 50).isActive = true
        expression.placeholderString = "Optional evaluator expression, e.g. size > 1000000"
        folders.placeholderString = "All folders (or paths separated by ;)"
        expressionProblem.textColor = .systemRed
        expressionProblem.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        expressionProblem.lineBreakMode = .byTruncatingTail
        expressionProblem.isHidden = true
        expressionHelp.bezelStyle = .helpButton
        expressionHelp.title = ""
        expressionHelp.target = self
        expressionHelp.action = #selector(expressionHelpClicked(_:))
        expressionHelp.toolTip = "Show the expression reference"
        expressionHelp.setAccessibilityLabel("Expression help")
        expression.setContentHuggingPriority(.defaultLow, for: .horizontal)
        applyToolTips()

        let rows: [[NSView]] = [
            [label("Name:"), assignmentName],
            [label("Label:"), row([labelPopup, scopePopup])],
            [label("Name matches:"), namePattern],
            [label("Date:"), row([withinOn, withinField, label("within the last"), withinAmount, withinUnit])],
            [label("Expression:"), row([expression, expressionHelp])],
            [NSGridCell.emptyContentView, expressionProblem],
            [label("In folders:"), row([folders, subfolders])],
            [NSGridCell.emptyContentView, stopOnMatch],
        ]
        let grid = NSGridView(views: rows)
        grid.rowSpacing = 6
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        assignmentEditor = grid

        let size = NSSize(width: 640, height: 600)
        view = SettingsLayout.page([
            SettingsLayout.header("Label Definitions"), definitionsList, definitionButtons, definitionEditor,
            SettingsLayout.header("Label Assignments"), assignmentsList, assignmentButtons, assignmentEditor,
            SettingsLayout.note("Every file in every folder you open is checked against the switched-on filters, top to bottom. Matching labels stack: the first label to set a colour or style wins, unless Stop on match ends the search."),
        ], size: size)
        for wide in [definitionsList, assignmentsList, grid] {
            wide.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20).isActive = true
        }
        preferredContentSize = size
        reloadAll()
    }

    override func viewWillAppear() {
        book = Preferences.shared.labels
        reloadAll()
    }

    // MARK: Building

    private func label(_ text: String) -> NSTextField { NSTextField(labelWithString: text) }

    static var expressionReference: String {
        let rows = ItemEvaluation.reference.map { entry -> String in
            let names = entry.names.joined(separator: ", ")
            return "  " + names.padding(toLength: max(names.count, 26), withPad: " ", startingAt: 0) + " " + entry.meaning
        }
        return """
        An evaluator expression is checked against every file; the filter matches \
        when it is true. A typo or error matches nothing.

        Values
        \(rows.joined(separator: "\n"))

        Operators
          ==  !=  <  >  <=  >=     compare
          and  or  not             combine (also && || !)
          +  -  *  /  mod          arithmetic, + also joins text

        Functions
          contains(name, "draft")  text contains (ignores case)
          match(name, "*.jp*g")    wildcard pattern
          len  left  right  lower  upper  instr  replace

        Examples
          size > 100000000
          ext == "pdf" and age < 7
          not is_dir and contains(tags, "Red")
          match(stem, "IMG_*")
        """
    }

    private func applyToolTips() {
        assignmentName.toolTip = "A name for this filter, shown in the list above."
        labelPopup.toolTip = "The label given to every item the filter matches. Define labels under Label Definitions."
        scopePopup.toolTip = "Whether the filter applies to files, folders or both."
        namePattern.toolTip = "Wildcard patterns separated by commas, e.g. *.jpg,*.png. Leave empty to match any name."
        withinOn.toolTip = "Only match items whose date falls within the given period."
        withinField.toolTip = "Which date to test."
        withinAmount.toolTip = "How far back to look."
        withinUnit.toolTip = withinAmount.toolTip
        expression.toolTip = "An evaluator expression that must be true, e.g. size > 1000000 or ext == \"pdf\". Click ⓘ for the full reference."
        folders.toolTip = "Only apply in these folders, separated by ;. Leave empty to apply everywhere."
        subfolders.toolTip = "Also apply inside sub-folders of the folders listed."
        stopOnMatch.toolTip = "When this filter matches, don't check the filters below it."
    }

    @objc private func expressionHelpClicked(_ sender: NSButton) {
        let text = NSTextField(wrappingLabelWithString: Self.expressionReference)
        text.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        text.isSelectable = true
        text.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(text)
        NSLayoutConstraint.activate([
            text.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
            text.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
            text.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
            text.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),
            text.widthAnchor.constraint(equalToConstant: 420),
        ])
        let controller = NSViewController()
        controller.view = content
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = controller
        popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .maxY)
    }

    private func validateExpression() {
        let value = expression.stringValue.trimmingCharacters(in: .whitespaces)
        let problem = value.isEmpty ? nil : ItemEvaluation.problem(in: value)
        expressionProblem.stringValue = problem.map { "⚠︎ \($0)" } ?? ""
        expressionProblem.isHidden = problem == nil
    }

    private func row(_ views: [NSView]) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 8
        return stack
    }

    private func table(_ table: NSTableView, columns: [(String, String, CGFloat)], height: CGFloat) -> NSScrollView {
        for (id, title, width) in columns {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.title = title
            if width > 0 { column.width = width; column.maxWidth = width * 2 }
            table.addTableColumn(column)
        }
        if columns.count == 1 { table.headerView = nil }
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.rowHeight = 20
        table.usesAlternatingRowBackgroundColors = true
        table.dataSource = self
        table.delegate = self
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.heightAnchor.constraint(equalToConstant: height).isActive = true
        return scroll
    }

    // MARK: Saving

    private func save() {
        Preferences.shared.labels = book
        LabelRendering.invalidate()
        PreferencesWindow.pushToWindows()
    }

    private func reloadAll() {
        let definition = definitionTable.selectedRow
        let assignment = assignmentTable.selectedRow
        definitionTable.reloadData()
        assignmentTable.reloadData()
        if definition >= 0, definition < book.definitions.count {
            definitionTable.selectRowIndexes([definition], byExtendingSelection: false)
        } else if !book.definitions.isEmpty {
            definitionTable.selectRowIndexes([0], byExtendingSelection: false)
        }
        if assignment >= 0, assignment < book.assignments.count {
            assignmentTable.selectRowIndexes([assignment], byExtendingSelection: false)
        } else if !book.assignments.isEmpty {
            assignmentTable.selectRowIndexes([0], byExtendingSelection: false)
        }
        showDefinition()
        showAssignment()
    }

    private func reloadRow(_ table: NSTableView) {
        let row = table.selectedRow
        guard row >= 0 else { return }
        table.reloadData(forRowIndexes: [row], columnIndexes: IndexSet(integersIn: 0..<table.numberOfColumns))
    }

    // MARK: Definitions

    private var selectedDefinition: Int? {
        let row = definitionTable.selectedRow
        return row >= 0 && row < book.definitions.count ? row : nil
    }

    private func showDefinition() {
        let definition = selectedDefinition.map { book.definitions[$0] }
        for control in [definitionName, textColorOn, textColor, backgroundOn, backgroundColor, bold, italic, removeDefinition] as [NSControl] {
            control.isEnabled = definition != nil
        }
        guard let definition else { definitionName.stringValue = ""; return }
        definitionName.stringValue = definition.name
        textColorOn.state = definition.textColor != nil ? .on : .off
        textColor.color = definition.textColor.map(LabelRendering.color) ?? .systemBlue
        backgroundOn.state = definition.backgroundColor != nil ? .on : .off
        backgroundColor.color = definition.backgroundColor.map(LabelRendering.color) ?? .systemYellow
        bold.state = definition.bold == true ? .on : .off
        italic.state = definition.italic == true ? .on : .off
    }

    private func labelColor(_ color: NSColor) -> LabelColor {
        let rgb = color.usingColorSpace(.sRGB) ?? color
        return LabelColor(red: Double(rgb.redComponent), green: Double(rgb.greenComponent), blue: Double(rgb.blueComponent))
    }

    @objc private func definitionChanged() {
        guard let index = selectedDefinition else { return }
        var definition = book.definitions[index]
        let oldName = definition.name
        let name = definitionName.stringValue.trimmingCharacters(in: .whitespaces)
        if !name.isEmpty { definition.name = name }
        definition.textColor = textColorOn.state == .on ? labelColor(textColor.color) : nil
        definition.backgroundColor = backgroundOn.state == .on ? labelColor(backgroundColor.color) : nil
        definition.bold = bold.state == .on ? true : nil
        definition.italic = italic.state == .on ? true : nil
        book.definitions[index] = definition
        if oldName != definition.name {
            for i in book.assignments.indices where book.assignments[i].label == oldName {
                book.assignments[i].label = definition.name
            }
            assignmentTable.reloadData()
            showAssignment()
        }
        reloadRow(definitionTable)
        save()
    }

    @objc private func addDefinitionClicked() {
        var name = "New Label"
        var n = 2
        while book.definition(named: name) != nil { name = "New Label \(n)"; n += 1 }
        book.definitions.append(LabelDefinition(name: name, textColor: LabelColor(hex: "#2F7FEF")))
        definitionTable.reloadData()
        definitionTable.selectRowIndexes([book.definitions.count - 1], byExtendingSelection: false)
        save()
        view.window?.makeFirstResponder(definitionName)
    }

    @objc private func removeDefinitionClicked() {
        guard let index = selectedDefinition else { return }
        book.definitions.remove(at: index)
        reloadAll()
        save()
    }

    // MARK: Assignments

    private var selectedAssignment: Int? {
        let row = assignmentTable.selectedRow
        return row >= 0 && row < book.assignments.count ? row : nil
    }

    private func showAssignment() {
        labelPopup.removeAllItems()
        labelPopup.addItems(withTitles: book.definitions.map(\.name))
        let assignment = selectedAssignment.map { book.assignments[$0] }
        let controls: [NSControl] = [assignmentName, labelPopup, scopePopup, namePattern, withinOn, withinField,
                                     withinAmount, withinUnit, expression, folders, subfolders, stopOnMatch, removeAssignment]
        for control in controls { control.isEnabled = assignment != nil }
        moveUp.isEnabled = (selectedAssignment ?? 0) > 0
        moveDown.isEnabled = selectedAssignment.map { $0 < book.assignments.count - 1 } ?? false
        guard let assignment else {
            for field in [assignmentName, namePattern, withinAmount, expression, folders] { field.stringValue = "" }
            validateExpression()
            return
        }
        assignmentName.stringValue = assignment.name
        if let index = book.definitions.firstIndex(where: { $0.name == assignment.label }) {
            labelPopup.selectItem(at: index)
        } else {
            labelPopup.addItem(withTitle: assignment.label)
            labelPopup.selectItem(withTitle: assignment.label)
        }
        let filter = assignment.filter
        scopePopup.selectItem(at: LabelFilter.Scope.allCases.firstIndex(of: filter.scope) ?? 0)
        namePattern.stringValue = filter.namePattern ?? ""
        withinOn.state = filter.within != nil ? .on : .off
        let within = filter.within ?? .init(field: .modified, seconds: 86400)
        withinField.selectItem(at: LabelFilter.DateField.allCases.firstIndex(of: within.field) ?? 0)
        let (amount, unit) = LabelFilter.split(seconds: within.seconds)
        withinAmount.stringValue = amount == amount.rounded() ? String(Int(amount)) : String(amount)
        withinUnit.selectItem(at: unit)
        expression.stringValue = filter.expression ?? ""
        validateExpression()
        folders.stringValue = assignment.folders.joined(separator: "; ")
        subfolders.state = assignment.includeSubfolders ? .on : .off
        stopOnMatch.state = assignment.stopOnMatch ? .on : .off
    }

    @objc private func assignmentChanged() {
        guard let index = selectedAssignment else { return }
        var assignment = book.assignments[index]
        let name = assignmentName.stringValue.trimmingCharacters(in: .whitespaces)
        if !name.isEmpty { assignment.name = name }
        if let title = labelPopup.titleOfSelectedItem { assignment.label = title }
        func text(_ field: NSTextField) -> String? {
            let value = field.stringValue.trimmingCharacters(in: .whitespaces)
            return value.isEmpty ? nil : value
        }
        var filter = assignment.filter
        filter.scope = LabelFilter.Scope.allCases[max(0, scopePopup.indexOfSelectedItem)]
        filter.namePattern = text(namePattern)
        if withinOn.state == .on {
            let amount = Double(withinAmount.stringValue.trimmingCharacters(in: .whitespaces)) ?? 1
            filter.within = .init(field: LabelFilter.DateField.allCases[max(0, withinField.indexOfSelectedItem)],
                                  seconds: max(amount, 0) * LabelFilter.units[max(0, withinUnit.indexOfSelectedItem)].seconds)
        } else {
            filter.within = nil
        }
        filter.expression = text(expression)
        validateExpression()
        assignment.filter = filter
        assignment.folders = folders.stringValue.split(separator: ";")
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        assignment.includeSubfolders = subfolders.state == .on
        assignment.stopOnMatch = stopOnMatch.state == .on
        book.assignments[index] = assignment
        reloadRow(assignmentTable)
        save()
    }

    @objc private func addAssignmentClicked() {
        let label = book.definitions.first?.name ?? "Recent"
        if book.definitions.isEmpty { book.definitions.append(LabelBook.standard.definitions[0]) }
        book.assignments.append(LabelAssignment(name: "New filter", label: label,
                                                filter: LabelFilter(within: .init(field: .modified, seconds: 86400))))
        assignmentTable.reloadData()
        definitionTable.reloadData()
        assignmentTable.selectRowIndexes([book.assignments.count - 1], byExtendingSelection: false)
        save()
        view.window?.makeFirstResponder(assignmentName)
    }

    @objc private func removeAssignmentClicked() {
        guard let index = selectedAssignment else { return }
        book.assignments.remove(at: index)
        reloadAll()
        save()
    }

    private func move(by offset: Int) {
        guard let index = selectedAssignment, book.assignments.indices.contains(index + offset) else { return }
        book.assignments.swapAt(index, index + offset)
        assignmentTable.reloadData()
        assignmentTable.selectRowIndexes([index + offset], byExtendingSelection: false)
        save()
    }

    @objc private func moveUpClicked() { move(by: -1) }
    @objc private func moveDownClicked() { move(by: 1) }

    @objc private func toggleEnabled(_ sender: NSButton) {
        let row = assignmentTable.row(for: sender)
        guard row >= 0, row < book.assignments.count else { return }
        book.assignments[row].enabled = sender.state == .on
        save()
    }

    // MARK: Text fields

    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSTextField else { return }
        if field === definitionName { definitionChanged() } else { assignmentChanged() }
    }

    // MARK: Tables

    func numberOfRows(in tableView: NSTableView) -> Int {
        tableView === definitionTable ? book.definitions.count : book.assignments.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = tableColumn?.identifier.rawValue ?? ""
        if tableView === assignmentTable, id == "on" {
            let box = NSButton(checkboxWithTitle: "", target: self, action: #selector(toggleEnabled(_:)))
            box.state = book.assignments[row].enabled ? .on : .off
            box.setAccessibilityLabel("Enable \(book.assignments[row].name)")
            return box
        }
        let text = NSTextField(labelWithString: "")
        text.lineBreakMode = .byTruncatingTail
        if tableView === definitionTable {
            let definition = book.definitions[row]
            var style = LabelStyle()
            style.bold = definition.bold ?? false
            style.italic = definition.italic ?? false
            style.textColor = definition.textColor
            text.stringValue = definition.name
            text.textColor = LabelRendering.textColor(for: style, default: .labelColor)
            text.font = LabelRendering.font(.systemFont(ofSize: 12), style: style)
            if let background = definition.backgroundColor {
                text.drawsBackground = true
                text.backgroundColor = LabelRendering.color(background).withAlphaComponent(0.35)
            }
            return text
        }
        let assignment = book.assignments[row]
        switch id {
        case "name": text.stringValue = assignment.name
        case "label": text.stringValue = assignment.label
        default:
            var summary = assignment.filter.summary
            if !assignment.folders.isEmpty { summary += " in \(assignment.folders.joined(separator: ", "))" }
            if assignment.stopOnMatch { summary += " (stop)" }
            text.stringValue = summary
            text.textColor = .secondaryLabelColor
        }
        return text
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        if (notification.object as? NSTableView) === definitionTable { showDefinition() } else { showAssignment() }
    }

    // MARK: Test hooks

    var bookForTesting: LabelBook { _ = view; return book }

    /// Switches an assignment on or off as its checkbox would.
    func setAssignmentEnabled(_ index: Int, _ enabled: Bool) {
        _ = view
        guard book.assignments.indices.contains(index) else { return }
        book.assignments[index].enabled = enabled
        assignmentTable.reloadData()
        save()
    }

    /// Selects an assignment and sets its "within the last" amount and unit.
    func setWithin(_ index: Int, amount: String, unit: Int) {
        _ = view
        assignmentTable.selectRowIndexes([index], byExtendingSelection: false)
        withinOn.state = .on
        withinAmount.stringValue = amount
        withinUnit.selectItem(at: unit)
        assignmentChanged()
    }
}
