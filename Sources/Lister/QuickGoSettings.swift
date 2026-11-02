import AppKit
import ListerCore

/// The Quick Locations section embedded in Favourites settings.
final class QuickGoSettingsViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate {
    private let table = NSTableView()
    private let showFavourites = NSButton(checkboxWithTitle: "Show favourites in Quick Go", target: nil, action: nil)
    private var keyViews: [NSView] = []

    override func loadView() {
        for (id, title, width) in [("name", "Name", 150.0), ("alias", "Alias", 100.0), ("path", "Folder", 300.0)] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.title = title
            column.width = width
            table.addTableColumn(column)
        }
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.rowHeight = 22
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(editClicked)
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.heightAnchor.constraint(equalToConstant: 160).isActive = true
        let add = SettingsLayout.footerButton("+", "Add Quick Location", target: self, action: #selector(addLocation))
        let remove = SettingsLayout.footerButton("-", "Remove Location", target: self, action: #selector(removeLocation))
        let up = SettingsLayout.footerButton("chevron.up", "Move Up", target: self, action: #selector(moveLocationUp))
        let down = SettingsLayout.footerButton("chevron.down", "Move Down", target: self, action: #selector(moveLocationDown))
        let list = SettingsLayout.listWithFooter(scroll, buttons: [add, remove, up, down])
        list.heightAnchor.constraint(equalToConstant: 184).isActive = true
        showFavourites.target = self
        showFavourites.action = #selector(changeFavourites)
        let stack = NSStackView(views: [SettingsLayout.header("Quick Locations"),
                                       SettingsLayout.note("Double-click a name, alias or folder to edit it. Type @ followed by an alias in the location bar to jump there. Aliases must be unique and use letters, numbers, hyphens or underscores."),
                                       list, showFavourites])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        list.trailingAnchor.constraint(equalTo: stack.trailingAnchor).isActive = true
        view = stack
        preferredContentSize = NSSize(width: 560, height: 290)
        keyViews = [table, add, remove, up, down, showFavourites]
        FormKeyLoop.install(in: view, order: keyViews)
        reload()
    }

    var controlsForKeyLoop: [NSView] { _ = view; return keyViews }

    func reload() {
        _ = view
        showFavourites.state = Preferences.shared.quickGoShowsFavourites ? .on : .off
        table.reloadData()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { Preferences.shared.quickGoLocations.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let locations = Preferences.shared.quickGoLocations
        guard locations.indices.contains(row), let id = tableColumn?.identifier else { return nil }
        let item = locations[row]
        let text: String
        switch id.rawValue {
        case "name": text = item.name
        case "alias": text = item.alias.map { "@" + $0 } ?? ""
        default: text = item.path
        }
        let cell = NSTableCellView()
        let field = NSTextField(labelWithString: text)
        field.isEditable = true
        field.delegate = self
        field.identifier = id
        field.tag = row
        field.lineBreakMode = .byTruncatingMiddle
        field.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(field)
        cell.textField = field
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
            field.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
            field.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard let field = notification.object as? NSTextField, let column = field.identifier?.rawValue else { return }
        if let movement = notification.userInfo?["NSTextMovement"] as? Int, movement == NSCancelTextMovement { table.reloadData(); return }
        if !update(row: field.tag, column: column, value: field.stringValue) { NSSound.beep() }
        table.reloadData()
    }

    /// Returns false and leaves the stored location untouched for invalid edits.
    @discardableResult func update(row: Int, column: String, value: String) -> Bool {
        var items = Preferences.shared.quickGoLocations
        guard items.indices.contains(row) else { return false }
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        switch column {
        case "name":
            guard !value.isEmpty else { return false }
            items[row].name = value
        case "alias":
            let alias = value.hasPrefix("@") ? String(value.dropFirst()) : value
            guard alias.isEmpty || (QuickGo.validAlias(alias) && !items.enumerated().contains(where: {
                $0.offset != row && $0.element.alias?.caseInsensitiveCompare(alias) == .orderedSame
            })) else { return false }
            items[row].alias = alias.isEmpty ? nil : alias
        case "path":
            let path = (value as NSString).expandingTildeInPath
            guard path.hasPrefix("/"), !path.contains("://") else { return false }
            items[row].path = path
        default: return false
        }
        Preferences.shared.quickGoLocations = items
        return true
    }

    @objc private func editClicked() {
        let row = table.clickedRow
        let column = table.clickedColumn
        guard row >= 0, column >= 0 else { return }
        table.editColumn(column, row: row, with: nil, select: true)
    }

    @objc private func changeFavourites() { Preferences.shared.quickGoShowsFavourites = showFavourites.state == .on }
    @objc private func addLocation() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        guard let window = view.window else { return }
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url, let self else { return }
            let row = self.add(url: url)
            self.editAlias(row: row)
        }
    }

    @discardableResult func add(url: URL) -> Int {
        var items = Preferences.shared.quickGoLocations
        items.append(QuickGoLocation(name: url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent, path: url.path))
        Preferences.shared.quickGoLocations = items
        reload()
        return items.count - 1
    }

    func editAlias(row: Int) {
        _ = view
        guard Preferences.shared.quickGoLocations.indices.contains(row) else { return }
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        table.scrollRowToVisible(row)
        table.editColumn(1, row: row, with: nil, select: true)
    }

    func editCellForTesting(row: Int, column: Int) -> NSTextField? {
        _ = view
        guard Preferences.shared.quickGoLocations.indices.contains(row), table.tableColumns.indices.contains(column) else { return nil }
        table.editColumn(column, row: row, with: nil, select: true)
        return (table.view(atColumn: column, row: row, makeIfNecessary: true) as? NSTableCellView)?.textField
    }

    @objc private func removeLocation() {
        var items = Preferences.shared.quickGoLocations
        guard items.indices.contains(table.selectedRow) else { return }
        items.remove(at: table.selectedRow)
        Preferences.shared.quickGoLocations = items
        table.reloadData()
    }
    @objc private func moveLocationUp() { move(-1) }
    @objc private func moveLocationDown() { move(1) }
    private func move(_ delta: Int) {
        var items = Preferences.shared.quickGoLocations
        let row = table.selectedRow
        guard items.indices.contains(row), items.indices.contains(row + delta) else { return }
        items.swapAt(row, row + delta)
        Preferences.shared.quickGoLocations = items
        table.reloadData()
        table.selectRowIndexes(IndexSet(integer: row + delta), byExtendingSelection: false)
    }
}
