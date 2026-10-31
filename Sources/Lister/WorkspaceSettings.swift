import AppKit
import ListerCore

/// Named workspace management is separate from opening one in the File menu.
final class WorkspaceSettingsViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    private let table = NSTableView()
    private let renameButton = SettingsLayout.footerButton("pencil", "Rename Workspace", target: nil, action: nil)
    private let addButton = SettingsLayout.footerButton("+", "Save Workspace", target: nil, action: nil)
    private let deleteButton = SettingsLayout.footerButton("-", "Delete Workspace", target: nil, action: nil)
    private let upButton = SettingsLayout.footerButton("chevron.up", "Move Up", target: nil, action: nil)
    private let downButton = SettingsLayout.footerButton("chevron.down", "Move Down", target: nil, action: nil)
    private let updateButton = SettingsLayout.footerButton("arrow.clockwise", "Update from Window", target: nil, action: nil)
    private let startup = NSPopUpButton()
    private let summary = NSTextView()
    private var workspaces: [Workspace] = []

    override func loadView() {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        column.title = "Workspace"
        table.addTableColumn(column)
        table.rowHeight = 24
        table.allowsMultipleSelection = false
        table.dataSource = self
        table.delegate = self
        table.setAccessibilityLabel("Saved workspaces")
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.heightAnchor.constraint(equalToConstant: 190).isActive = true

        for (button, action) in [(addButton, #selector(addClicked)), (deleteButton, #selector(deleteClicked)),
                                 (upButton, #selector(moveUpClicked)), (downButton, #selector(moveDownClicked)),
                                 (renameButton, #selector(renameClicked)),
                                 (updateButton, #selector(updateClicked))] {
            button.target = self
            button.action = action
        }
        let list = SettingsLayout.listWithFooter(scroll, buttons: [addButton, deleteButton, upButton, downButton,
                                                                  renameButton, updateButton])
        summary.isEditable = false
        summary.isSelectable = true
        summary.isRichText = false
        summary.drawsBackground = false
        summary.font = .systemFont(ofSize: 12)
        summary.textColor = .labelColor
        summary.textContainerInset = NSSize(width: 6, height: 6)
        summary.isHorizontallyResizable = false
        summary.isVerticallyResizable = true
        summary.autoresizingMask = [.width]
        summary.textContainer?.widthTracksTextView = true
        summary.setAccessibilityLabel("Workspace summary")
        let summaryScroll = NSScrollView()
        summaryScroll.documentView = summary
        summaryScroll.hasVerticalScroller = true
        summaryScroll.autohidesScrollers = true
        summaryScroll.drawsBackground = false
        summaryScroll.borderType = .bezelBorder
        summaryScroll.translatesAutoresizingMaskIntoConstraints = false
        summaryScroll.heightAnchor.constraint(equalToConstant: 160).isActive = true
        startup.target = self
        startup.action = #selector(startupChanged)
        let startupRow = NSStackView(views: [NSTextField(labelWithString: "At startup:"), startup])
        startupRow.orientation = .horizontal
        startupRow.spacing = 8
        let size = NSSize(width: 560, height: 660)
        view = SettingsLayout.page([
            SettingsLayout.header("Workspaces"),
            SettingsLayout.note("Save a window's tabs with +. Opening a workspace creates a new window."),
            list,
            SettingsLayout.header("Workspace Summary"),
            summaryScroll,
            SettingsLayout.header("Startup"),
            startupRow,
            SettingsLayout.note("Opening a folder from another app still opens that folder. Updating replaces a saved snapshot, not files."),
        ], size: size)
        list.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20).isActive = true
        preferredContentSize = size
        FormKeyLoop.install(in: view, order: [table, addButton, deleteButton, upButton, downButton, renameButton, updateButton, summary, startup])
        reload()
    }

    override func viewWillAppear() { reload() }

    func refreshIfLoaded() { if isViewLoaded { reload() } }

    var footerButtonsForTesting: [NSButton] {
        _ = view
        return [addButton, deleteButton, upButton, downButton, renameButton, updateButton]
    }

    func reload(selecting name: String? = nil) {
        guard isViewLoaded else { return }
        let selected = name ?? selectedName
        workspaces = Preferences.shared.workspaces
        table.reloadData()
        if let selected, let index = workspaces.firstIndex(where: { $0.name == selected }) {
            table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        } else {
            table.deselectAll(nil)
        }
        startup.removeAllItems()
        startup.addItem(withTitle: "Last folders")
        for workspace in workspaces { startup.addItem(withTitle: workspace.name) }
        let defaultIndex = workspaces.firstIndex(where: { $0.name == Preferences.shared.defaultWorkspace })
        startup.selectItem(at: defaultIndex.map { $0 + 1 } ?? 0)
        updateButtons()
    }

    private var selectedName: String? {
        guard workspaces.indices.contains(table.selectedRow) else { return nil }
        return workspaces[table.selectedRow].name
    }

    private func updateButtons() {
        let enabled = selectedName != nil
        renameButton.isEnabled = enabled
        updateButton.isEnabled = enabled
        SettingsLayout.updateFooter(remove: deleteButton, up: upButton, down: downButton,
                                    selection: table.selectedRowIndexes, count: workspaces.count)
        updateSummary()
    }

    var summaryForTesting: String { summary.string }

    private func updateSummary() {
        guard workspaces.indices.contains(table.selectedRow) else {
            summary.string = "Select a workspace to see its saved layout."
            return
        }
        let workspace = workspaces[table.selectedRow]
        var lines = ["\(workspace.dualPane ? "Dual pane" : "Single pane") · Source: \(workspace.sourceRight ? "Right" : "Left")"]
        func path(_ url: URL) -> String { url.isFileURL ? url.path : url.absoluteString }
        func appendPane(_ title: String, tabs: [WorkspaceTab], active: Int, hidden: Bool) {
            lines.append("")
            lines.append("\(title) pane\(hidden ? " — Hidden" : "") · \(tabs.count) \(tabs.count == 1 ? "tab" : "tabs")")
            if tabs.isEmpty { lines.append("No saved tabs") }
            for (index, tab) in tabs.enumerated() {
                let mode = PaneView.TabLock(rawValue: tab.lock)?.title ?? "Unknown lock mode"
                lines.append("\(index + 1). \(path(tab.url))\(index == active ? " — Active" : "")")
                lines.append("    \(mode)")
                if let home = tab.home { lines.append("    Home: \(path(home))") }
            }
        }
        appendPane("Left", tabs: workspace.left, active: workspace.leftIndex,
                   hidden: !workspace.dualPane && workspace.sourceRight)
        appendPane("Right", tabs: workspace.right, active: workspace.rightIndex,
                   hidden: !workspace.dualPane && !workspace.sourceRight)
        summary.string = lines.joined(separator: "\n")
        summary.scrollToBeginningOfDocument(nil)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { workspaces.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard workspaces.indices.contains(row) else { return nil }
        let cell = NSTableCellView()
        let name = workspaces[row].name
        let label = NSTextField(labelWithString: name == Preferences.shared.defaultWorkspace ? "\(name)  —  Default" : name)
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 6),
            label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -6),
            label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) { updateButtons() }

    @objc private func startupChanged() {
        let index = startup.indexOfSelectedItem - 1
        setDefault(workspaces.indices.contains(index) ? workspaces[index].name : nil)
    }

    func setDefault(_ name: String?) {
        guard name == nil || workspaces.contains(where: { $0.name == name }) else { return }
        Preferences.shared.defaultWorkspace = name
        reload()
    }

    @objc private func addClicked() {
        guard let controller = chooseWindow(title: "Save Workspace", message: "Choose a window to save.", button: "Continue"),
              let name = WorkspaceMenuDelegate.askName("Save Workspace") else { return }
        if !add(name, from: controller) {
            let alert = NSAlert()
            alert.messageText = "A workspace named “\(name)” already exists."
            alert.runModal()
        }
    }

    @discardableResult
    func add(_ name: String, from controller: MainWindowController) -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var items = Preferences.shared.workspaces
        guard !name.isEmpty, !items.contains(where: { $0.name == name }) else { return false }
        items.append(controller.captureWorkspace(named: name))
        Preferences.shared.workspaces = items
        reload(selecting: name)
        return true
    }

    @objc private func moveUpClicked() { moveSelected(by: -1) }
    @objc private func moveDownClicked() { moveSelected(by: 1) }

    func moveSelected(by offset: Int) {
        guard let name = selectedName else { return }
        var items = Preferences.shared.workspaces
        guard let index = items.firstIndex(where: { $0.name == name }), items.indices.contains(index + offset) else { return }
        items.swapAt(index, index + offset)
        Preferences.shared.workspaces = items
        reload(selecting: name)
    }

    @objc private func renameClicked() {
        guard let old = selectedName, let name = WorkspaceMenuDelegate.askName("Rename Workspace", value: old) else { return }
        if !rename(old, to: name) {
            let alert = NSAlert()
            alert.messageText = "A workspace named “\(name)” already exists."
            alert.runModal()
        }
    }

    @discardableResult
    func rename(_ old: String, to name: String) -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var items = Preferences.shared.workspaces
        guard !name.isEmpty, let index = items.firstIndex(where: { $0.name == old }),
              !items.contains(where: { $0.name == name && $0.name != old }) else { return false }
        items[index].name = name
        Preferences.shared.workspaces = items
        if Preferences.shared.defaultWorkspace == old { Preferences.shared.defaultWorkspace = name }
        reload(selecting: name)
        return true
    }

    @objc private func deleteClicked() {
        guard let name = selectedName else { return }
        let alert = NSAlert()
        alert.messageText = "Delete workspace “\(name)”?"
        alert.informativeText = "This does not delete any files or folders."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        if Interaction.confirm(alert) { delete(name) }
    }

    func delete(_ name: String) {
        Preferences.shared.workspaces.removeAll { $0.name == name }
        if Preferences.shared.defaultWorkspace == name { Preferences.shared.defaultWorkspace = nil }
        reload()
    }

    @objc private func updateClicked() {
        guard let name = selectedName,
              let controller = chooseWindow(title: "Update workspace “\(name)”?",
                                            message: "Choose the window whose tabs will replace this saved workspace.",
                                            button: "Update") else { return }
        update(name, from: controller)
    }

    private func chooseWindow(title: String, message: String, button: String) -> MainWindowController? {
        guard Interaction.automaticAnswer == nil else { return nil }
        let windows = NSApp.orderedWindows.filter { $0.isVisible && $0.windowController is MainWindowController }
        guard !windows.isEmpty else {
            let alert = NSAlert()
            alert.messageText = "Open a Lister window first."
            alert.runModal()
            return nil
        }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Cancel")
        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 360, height: 26))
        for (index, window) in windows.enumerated() {
            let detail = window.subtitle.isEmpty ? window.title : "\(window.title) — \(window.subtitle)"
            popup.addItem(withTitle: "\(index + 1). \(detail)")
        }
        alert.accessoryView = popup
        FormKeyLoop.prepare(alert)
        guard alert.runModal() == .alertFirstButtonReturn,
              windows.indices.contains(popup.indexOfSelectedItem),
              let controller = windows[popup.indexOfSelectedItem].windowController as? MainWindowController else { return nil }
        return controller
    }

    func update(_ name: String, from controller: MainWindowController) {
        var items = Preferences.shared.workspaces
        guard let index = items.firstIndex(where: { $0.name == name }) else { return }
        items[index] = controller.captureWorkspace(named: name)
        Preferences.shared.workspaces = items
        reload(selecting: name)
    }
}
