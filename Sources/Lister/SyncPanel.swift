import AppKit
import ListerCore

/// Opus's Synchronize tool (Tools ▸ Synchronize), in the utility panel at the
/// bottom of the Lister. Compare first, look at the plan, then Synchronize.
final class SyncPanelController: NSView, NSTableViewDataSource, NSTableViewDelegate {
    private let directionPopup = NSPopUpButton()
    private let methodPopup = NSPopUpButton()
    private let deleteExtrasCheck = NSButton(checkboxWithTitle: "Delete files from destination that aren't in the source", target: nil, action: nil)
    private let deleteFirstCheck = NSButton(checkboxWithTitle: "Delete before copy", target: nil, action: nil)
    private let trashCheck = NSButton(checkboxWithTitle: "Delete to Trash", target: nil, action: nil)
    private let hideSameCheck = NSButton(checkboxWithTitle: "Hide unaffected files", target: nil, action: nil)
    private let hourCheck = NSButton(checkboxWithTitle: "Ignore one hour time differences", target: nil, action: nil)
    private let secondsCheck = NSButton(checkboxWithTitle: "Ignore seconds", target: nil, action: nil)
    private let existingCheck = NSButton(checkboxWithTitle: "Only compare existing files", target: nil, action: nil)
    private let subfoldersCheck = NSButton(checkboxWithTitle: "Synchronize subfolder contents", target: nil, action: nil)
    private let hiddenCheck = NSButton(checkboxWithTitle: "Synchronize everything (including hidden files)", target: nil, action: nil)
    private let filterField = NSTextField()
    private let excludeField = NSTextField()
    let leftField = NSTextField()
    let rightField = NSTextField()
    private let compareButton = NSButton(title: "Compare", target: nil, action: nil)
    private let syncButton = NSButton(title: "Synchronize", target: nil, action: nil)
    private let status = NSTextField(labelWithString: "")
    private let table = NSTableView()

    private let targetPane: () -> PaneView
    private let otherPane: () -> PaneView?

    private(set) var entries: [Synchronizer.Entry] = []
    private var shown: [Synchronizer.Entry] = []
    private var compared: (left: URL, right: URL, options: Synchronizer.Options)?
    private var busy = false

    private let bodyView = NSView()
    private let shrinkButton = NSButton()
    private(set) var isShrunk = false
    private var expandedBottom: NSLayoutConstraint?
    private var shrunkBottom: NSLayoutConstraint?

    init(targetPane: @escaping () -> PaneView, otherPane: @escaping () -> PaneView?) {
        self.targetPane = targetPane
        self.otherPane = otherPane
        super.init(frame: .zero)
        build()
        reset()
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: Presenting

    /// Opens the panel with the source and destination file displays' folders.
    func present() {
        let source = targetPane().currentURL
        let destination = otherPane()?.currentURL ?? source
        leftField.stringValue = source.path
        rightField.stringValue = destination.path
        isHidden = false
        setShrunk(false)
        FormKeyLoop.install(in: self)
        window?.makeFirstResponder(leftField)
        clearPlan()
    }

    func close() { isHidden = true }

    @objc private func toggleShrunk() { setShrunk(!isShrunk) }

    func setShrunk(_ value: Bool) {
        isShrunk = value
        bodyView.isHidden = value
        expandedBottom?.isActive = !value
        shrunkBottom?.isActive = value
        shrinkButton.image = NSImage(systemSymbolName: value ? "chevron.up" : "chevron.down", accessibilityDescription: value ? "Expand" : "Shrink")
    }

    // MARK: Layout

    private func label(_ text: String) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.alignment = .right
        return field
    }

    private func build() {
        directionPopup.addItems(withTitles: ["Copy files from left to right", "Copy files in both directions"])
        for method in Synchronizer.Method.allCases { methodPopup.addItem(withTitle: method.displayName) }
        directionPopup.target = self; directionPopup.action = #selector(directionChanged)
        filterField.placeholderString = "All files (wildcards)"
        excludeField.placeholderString = ".git, .svn, names or wildcards, comma separated"
        compareButton.target = self; compareButton.action = #selector(comparePressed)
        compareButton.keyEquivalent = "\r"
        syncButton.target = self; syncButton.action = #selector(syncPressed)
        syncButton.isEnabled = false
        hideSameCheck.target = self; hideSameCheck.action = #selector(refilter)
        status.textColor = .secondaryLabelColor
        status.lineBreakMode = .byTruncatingMiddle
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        status.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let swap = NSButton(image: NSImage(systemSymbolName: "arrow.up.arrow.down", accessibilityDescription: "Swap")!,
                            target: self, action: #selector(swapPressed))
        swap.toolTip = "Swap the two locations"
        let browseLeft = NSButton(title: "Browse…", target: self, action: #selector(browseLeft))
        let browseRight = NSButton(title: "Browse…", target: self, action: #selector(browseRight))

        func row(_ views: [NSView]) -> NSStackView {
            let stack = NSStackView(views: views)
            stack.orientation = .horizontal
            stack.spacing = 8
            stack.distribution = .fill
            return stack
        }
        func grid(_ rows: [[NSView]]) -> NSGridView {
            let grid = NSGridView(views: rows)
            grid.rowSpacing = 6
            grid.columnSpacing = 10
            grid.column(at: 0).xPlacement = .trailing
            grid.column(at: 1).xPlacement = .fill
            for index in 0..<grid.numberOfRows { grid.row(at: index).yPlacement = .center }
            grid.translatesAutoresizingMaskIntoConstraints = false
            return grid
        }
        for popup in [directionPopup, methodPopup] { popup.setContentHuggingPriority(.required, for: .horizontal) }
        for field in [leftField, rightField, filterField, excludeField] {
            field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        }
        for button in [browseLeft, browseRight, swap] { button.setContentHuggingPriority(.required, for: .horizontal) }

        func padded(_ views: [NSView]) -> NSStackView { row(views + [NSView()]) }
        let options = NSStackView(views: [
            padded([directionPopup]),
            padded([methodPopup]),
            padded([deleteExtrasCheck]),
            padded([deleteFirstCheck, trashCheck]),
            padded([hourCheck, secondsCheck]),
            padded([existingCheck, hideSameCheck]),
        ])
        options.orientation = .vertical
        options.alignment = .leading
        options.spacing = 6

        let places = grid([
            [label("Left"), row([leftField, browseLeft])],
            [label("Right"), row([rightField, browseRight, swap])],
            [label("Filter"), filterField],
            [label("Exclude"), excludeField],
            [NSView(), padded([subfoldersCheck])],
            [NSView(), padded([hiddenCheck])],
        ])

        let left = NSStackView(views: [options])
        left.orientation = .vertical
        left.alignment = .leading

        // The plan: what would happen to each file.
        let actionColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("action"))
        actionColumn.title = ""
        actionColumn.width = 34
        actionColumn.minWidth = 34
        actionColumn.maxWidth = 34
        let pathColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("path"))
        pathColumn.title = "Path"
        pathColumn.width = 300
        let reasonColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("reason"))
        reasonColumn.title = "Why"
        reasonColumn.width = 140
        for column in [actionColumn, pathColumn, reasonColumn] { table.addTableColumn(column) }
        table.dataSource = self
        table.delegate = self
        table.rowHeight = 18
        table.style = .plain
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        pathColumn.resizingMask = .autoresizingMask
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.heightAnchor.constraint(equalToConstant: 110).isActive = true

        let buttons = row([status, compareButton, syncButton])
        let right = NSStackView(views: [places, scroll, buttons])
        right.orientation = .vertical
        right.alignment = .leading
        right.spacing = 8
        right.translatesAutoresizingMaskIntoConstraints = false
        for view in [places, scroll, buttons] { view.trailingAnchor.constraint(equalTo: right.trailingAnchor).isActive = true }

        let title = NSTextField(labelWithString: "Synchronize")
        title.font = .systemFont(ofSize: 12, weight: .semibold)
        shrinkButton.isBordered = false
        shrinkButton.target = self
        shrinkButton.action = #selector(toggleShrunk)
        shrinkButton.toolTip = "Shrink"
        let closeButton = NSButton(image: NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close")!,
                                   target: self, action: #selector(closePressed))
        closeButton.isBordered = false
        closeButton.toolTip = "Close"
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let titleBar = row([title, spacer, shrinkButton, closeButton])
        titleBar.translatesAutoresizingMaskIntoConstraints = false
        let rule = NSBox()
        rule.boxType = .separator
        rule.translatesAutoresizingMaskIntoConstraints = false

        let columns = NSStackView(views: [left, right])
        columns.orientation = .horizontal
        columns.alignment = .top
        columns.distribution = .fillEqually
        columns.spacing = 24
        columns.translatesAutoresizingMaskIntoConstraints = false

        bodyView.translatesAutoresizingMaskIntoConstraints = false
        bodyView.addSubview(columns)
        translatesAutoresizingMaskIntoConstraints = false
        addSubview(rule)
        addSubview(titleBar)
        addSubview(bodyView)
        let margin: CGFloat = 16
        NSLayoutConstraint.activate([
            rule.topAnchor.constraint(equalTo: topAnchor),
            rule.leadingAnchor.constraint(equalTo: leadingAnchor),
            rule.trailingAnchor.constraint(equalTo: trailingAnchor),
            titleBar.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            titleBar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: margin - 6),
            titleBar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -margin),
            bodyView.topAnchor.constraint(equalTo: titleBar.bottomAnchor, constant: 6),
            bodyView.leadingAnchor.constraint(equalTo: leadingAnchor),
            bodyView.trailingAnchor.constraint(equalTo: trailingAnchor),
            columns.topAnchor.constraint(equalTo: bodyView.topAnchor),
            columns.leadingAnchor.constraint(equalTo: bodyView.leadingAnchor, constant: margin),
            columns.trailingAnchor.constraint(equalTo: bodyView.trailingAnchor, constant: -margin),
            columns.bottomAnchor.constraint(equalTo: bodyView.bottomAnchor, constant: -margin),
        ])
        expandedBottom = bodyView.bottomAnchor.constraint(equalTo: bottomAnchor)
        shrunkBottom = titleBar.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6)
        setShrunk(false)
    }

    @objc private func closePressed() { close() }

    // MARK: Options

    func reset() {
        directionPopup.selectItem(at: 0)
        methodPopup.selectItem(at: Synchronizer.Method.allCases.firstIndex(of: .dateNewerOrSize) ?? 0)
        deleteExtrasCheck.state = .off
        deleteFirstCheck.state = .off
        trashCheck.state = .on
        hideSameCheck.state = .on
        hourCheck.state = .off
        secondsCheck.state = .off
        existingCheck.state = .off
        subfoldersCheck.state = .on
        hiddenCheck.state = .off
        filterField.stringValue = ""
        excludeField.stringValue = ""
        directionChanged()
    }

    @objc private func directionChanged() {
        let twoWay = directionPopup.indexOfSelectedItem == 1
        methodPopup.isEnabled = !twoWay
        deleteExtrasCheck.isEnabled = !twoWay
        deleteFirstCheck.isEnabled = !twoWay
        trashCheck.isEnabled = !twoWay
        clearPlan()
    }

    /// Test hooks that set the options the way the controls would.
    func configure(twoWay: Bool? = nil, method: Synchronizer.Method? = nil, deleteExtras: Bool? = nil) {
        if let twoWay { directionPopup.selectItem(at: twoWay ? 1 : 0); directionChanged() }
        if let method, let index = Synchronizer.Method.allCases.firstIndex(of: method) { methodPopup.selectItem(at: index) }
        if let deleteExtras { deleteExtrasCheck.state = deleteExtras ? .on : .off }
    }

    private var currentOptions: Synchronizer.Options {
        var options = Synchronizer.Options()
        options.twoWay = directionPopup.indexOfSelectedItem == 1
        options.method = Synchronizer.Method.allCases[max(methodPopup.indexOfSelectedItem, 0)]
        options.deleteExtras = deleteExtrasCheck.state == .on
        options.deleteBeforeCopy = deleteFirstCheck.state == .on
        options.deleteToTrash = trashCheck.state == .on
        options.filter = filterField.stringValue.trimmingCharacters(in: .whitespaces)
        options.ignoreOneHour = hourCheck.state == .on
        options.ignoreSeconds = secondsCheck.state == .on
        options.onlyExisting = existingCheck.state == .on
        options.subfolders = subfoldersCheck.state == .on
        options.includeHidden = hiddenCheck.state == .on
        options.excludes = excludeField.stringValue.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return options
    }

    // MARK: Actions

    @objc private func swapPressed() {
        let left = leftField.stringValue
        leftField.stringValue = rightField.stringValue
        rightField.stringValue = left
        clearPlan()
    }

    @objc private func browseLeft() { browse(leftField) }
    @objc private func browseRight() { browse(rightField) }

    private func browse(_ field: NSTextField) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = URL(fileURLWithPath: field.stringValue)
        let apply: (NSApplication.ModalResponse) -> Void = { [weak self, weak field] response in
            guard response == .OK, let url = panel.url else { return }
            field?.stringValue = url.path
            self?.clearPlan()
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: apply) }
        else { apply(panel.runModal()) }
    }

    @objc private func comparePressed() { compareNow() }

    /// Compares the two folders and shows the plan. `completion` runs when done.
    func compareNow(completion: (() -> Void)? = nil) {
        guard !busy else { return }
        let left = URL(fileURLWithPath: (leftField.stringValue as NSString).expandingTildeInPath)
        let right = URL(fileURLWithPath: (rightField.stringValue as NSString).expandingTildeInPath)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: left.path, isDirectory: &isDirectory), isDirectory.boolValue,
              FileManager.default.fileExists(atPath: right.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            status.stringValue = "Both locations must be existing folders."
            return
        }
        let options = currentOptions
        busy = true
        compareButton.isEnabled = false
        status.stringValue = "Comparing…"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let plan = Synchronizer.compare(left: left, right: right, options: options)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.busy = false
                    self.compareButton.isEnabled = true
                    self.entries = plan
                    self.compared = (left, right, options)
                    self.refilter()
                    let todo = plan.filter { $0.action != .same }
                    self.syncButton.isEnabled = !todo.isEmpty
                    self.status.stringValue = Self.summary(of: plan)
                    completion?()
                }
            }
        }
    }

    static func summary(of plan: [Synchronizer.Entry]) -> String {
        func count(_ actions: Synchronizer.Action...) -> Int {
            plan.filter { actions.contains($0.action) && !$0.isDirectory }.count
        }
        let right = count(.copyToRight), left = count(.copyToLeft), deletes = count(.deleteFromRight, .deleteFromLeft)
        if right + left + deletes == 0 && !plan.contains(where: { $0.action != .same }) { return "The folders are in sync." }
        var parts: [String] = []
        if right > 0 { parts.append("\(right) to copy to the right") }
        if left > 0 { parts.append("\(left) to copy to the left") }
        if deletes > 0 { parts.append("\(deletes) to delete") }
        return parts.isEmpty ? "Folders to create." : parts.joined(separator: ", ")
    }

    private func clearPlan() {
        entries = []
        compared = nil
        shown = []
        table.reloadData()
        syncButton.isEnabled = false
        status.stringValue = ""
    }

    @objc private func refilter() {
        shown = hideSameCheck.state == .on ? entries.filter { $0.action != .same } : entries
        table.reloadData()
    }

    @objc private func syncPressed() { synchronizeNow(confirm: true) }

    /// Carries out the compared plan. Asks first when it would delete anything.
    func synchronizeNow(confirm: Bool, completion: (() -> Void)? = nil) {
        guard let compared, !busy else { return }
        let plan = entries.filter { $0.action != .same }
        guard !plan.isEmpty else { return }
        let deletions = plan.filter { $0.action == .deleteFromRight || $0.action == .deleteFromLeft }.count
        if confirm, deletions > 0 {
            let alert = NSAlert()
            alert.messageText = "Synchronize and delete \(deletions) item\(deletions == 1 ? "" : "s")?"
            alert.informativeText = compared.options.deleteToTrash
                ? "The deleted items go to the Trash." : "The deleted items are removed permanently."
            alert.addButton(withTitle: "Synchronize")
            alert.addButton(withTitle: "Cancel")
            guard Interaction.confirm(alert) else { return }
        }
        busy = true
        syncButton.isEnabled = false
        compareButton.isEnabled = false
        status.stringValue = "Synchronizing…"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let report = Synchronizer.run(plan, left: compared.left, right: compared.right, options: compared.options)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.busy = false
                    self.compareButton.isEnabled = true
                    self.targetPane().reload()
                    self.otherPane()?.reload()
                    if report.failures.isEmpty {
                        self.compareNow {
                            self.status.stringValue = "Copied \(report.copied), deleted \(report.deleted). " + self.status.stringValue
                            completion?()
                        }
                    } else {
                        self.status.stringValue = "\(report.failures.count) item(s) failed: \(report.failures[0])"
                        self.lastFailures = report.failures
                        completion?()
                    }
                }
            }
        }
    }

    private(set) var lastFailures: [String] = []
    var statusText: String { status.stringValue }
    var planCount: Int { entries.filter { $0.action != .same }.count }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int { shown.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let column = tableColumn, row < shown.count else { return nil }
        let entry = shown[row]
        let identifier = NSUserInterfaceItemIdentifier("sync.\(column.identifier.rawValue)")
        let cell: NSTableCellView
        if let reused = tableView.makeView(withIdentifier: identifier, owner: self) as? NSTableCellView {
            cell = reused
        } else {
            cell = NSTableCellView()
            cell.identifier = identifier
            let label = NSTextField(labelWithString: "")
            label.translatesAutoresizingMaskIntoConstraints = false
            label.lineBreakMode = .byTruncatingMiddle
            label.font = .systemFont(ofSize: 11)
            cell.addSubview(label)
            cell.textField = label
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
                label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
                label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
        }
        switch column.identifier.rawValue {
        case "action":
            switch entry.action {
            case .copyToRight: cell.textField?.stringValue = "→"
            case .copyToLeft: cell.textField?.stringValue = "←"
            case .deleteFromRight, .deleteFromLeft: cell.textField?.stringValue = "✕"
            case .same: cell.textField?.stringValue = "="
            }
        case "path": cell.textField?.stringValue = entry.path + (entry.isDirectory ? "/" : "")
        default: cell.textField?.stringValue = entry.reason
        }
        cell.textField?.textColor = entry.action == .same ? .tertiaryLabelColor
            : (entry.action == .deleteFromRight || entry.action == .deleteFromLeft ? .systemRed : .labelColor)
        return cell
    }
}
