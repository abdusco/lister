import AppKit
import ListerCore

/// Named workspace management is separate from opening one in the File menu.
final class WorkspaceSettingsViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    private let table = NSTableView()
    private let renameButton = NSButton(title: "Rename…", target: nil, action: nil)
    private let deleteButton = NSButton(title: "Delete…", target: nil, action: nil)
    private let updateButton = NSButton(title: "Update from Window…", target: nil, action: nil)
    private let startup = NSPopUpButton()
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

        for (button, action) in [(renameButton, #selector(renameClicked)), (deleteButton, #selector(deleteClicked)),
                                 (updateButton, #selector(updateClicked))] {
            button.target = self
            button.action = action
        }
        let actions = NSStackView(views: [renameButton, deleteButton, updateButton])
        actions.orientation = .horizontal
        actions.spacing = 8
        startup.target = self
        startup.action = #selector(startupChanged)
        let startupRow = NSStackView(views: [NSTextField(labelWithString: "At startup:"), startup])
        startupRow.orientation = .horizontal
        startupRow.spacing = 8
        let size = NSSize(width: 560, height: 410)
        view = SettingsLayout.page([
            SettingsLayout.header("Workspaces"),
            SettingsLayout.note("Save the current tabs with File → Workspaces → Save Workspace. Opening a workspace creates a new window."),
            scroll, actions,
            SettingsLayout.header("Startup"),
            startupRow,
            SettingsLayout.note("Opening a folder from another app still opens that folder. Updating replaces a saved snapshot, not files."),
        ], size: size)
        scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20).isActive = true
        preferredContentSize = size
        FormKeyLoop.install(in: view, order: [table, renameButton, deleteButton, updateButton, startup])
        reload()
    }

    override func viewWillAppear() { reload() }

    func refreshIfLoaded() { if isViewLoaded { reload() } }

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
        deleteButton.isEnabled = enabled
        updateButton.isEnabled = enabled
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
        guard let name = selectedName else { return }
        let windows = NSApp.orderedWindows.filter { $0.isVisible && $0.windowController is MainWindowController }
        guard !windows.isEmpty else {
            let alert = NSAlert()
            alert.messageText = "Open a Lister window first."
            alert.runModal()
            return
        }
        guard Interaction.automaticAnswer == nil else { return }
        let alert = NSAlert()
        alert.messageText = "Update workspace “\(name)”?"
        alert.informativeText = "Choose the window whose tabs will replace this saved workspace."
        alert.addButton(withTitle: "Update")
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
              let controller = windows[popup.indexOfSelectedItem].windowController as? MainWindowController else { return }
        update(name, from: controller)
    }

    func update(_ name: String, from controller: MainWindowController) {
        var items = Preferences.shared.workspaces
        guard let index = items.firstIndex(where: { $0.name == name }) else { return }
        items[index] = controller.captureWorkspace(named: name)
        Preferences.shared.workspaces = items
        reload(selecting: name)
    }
}
