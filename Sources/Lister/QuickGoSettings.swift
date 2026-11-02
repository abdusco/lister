import AppKit
import ListerCore

final class QuickGoSettingsViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    private let table = NSTableView()
    private let showFavourites = NSButton(checkboxWithTitle: "Show favourites in Quick Go", target: nil, action: nil)

    override func loadView() {
        for (id, title, width) in [("name", "Name", 150.0), ("alias", "Alias", 100.0), ("path", "Folder", 300.0)] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.title = title
            column.width = width
            table.addTableColumn(column)
        }
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(editSelected)
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.heightAnchor.constraint(equalToConstant: 230).isActive = true
        let add = SettingsLayout.footerButton("+", "Add Location", target: self, action: #selector(addLocation))
        let remove = SettingsLayout.footerButton("-", "Remove Location", target: self, action: #selector(removeLocation))
        let up = SettingsLayout.footerButton("chevron.up", "Move Up", target: self, action: #selector(moveLocationUp))
        let down = SettingsLayout.footerButton("chevron.down", "Move Down", target: self, action: #selector(moveLocationDown))
        let list = SettingsLayout.listWithFooter(scroll, buttons: [add, remove, up, down])
        list.heightAnchor.constraint(equalToConstant: 254).isActive = true
        showFavourites.target = self
        showFavourites.action = #selector(changeFavourites)
        let size = NSSize(width: 560, height: 400)
        view = SettingsLayout.page([SettingsLayout.header("Saved Locations"),
                                    SettingsLayout.note("Double-click a location to edit it. Type @ followed by an alias in the location bar to jump there."),
                                    list, showFavourites], size: size)
        if let parent = list.superview { list.trailingAnchor.constraint(equalTo: parent.trailingAnchor).isActive = true }
        preferredContentSize = size
        FormKeyLoop.install(in: view, order: [table, add, remove, up, down, showFavourites])
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        showFavourites.state = Preferences.shared.quickGoShowsFavourites ? .on : .off
        table.reloadData()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { Preferences.shared.quickGoLocations.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let locations = Preferences.shared.quickGoLocations
        guard locations.indices.contains(row) else { return nil }
        let item = locations[row]
        let text: String
        switch tableColumn?.identifier.rawValue {
        case "name": text = item.name
        case "alias": text = item.alias.map { "@" + $0 } ?? ""
        default: text = item.path
        }
        let label = NSTextField(labelWithString: text)
        label.lineBreakMode = .byTruncatingMiddle
        return label
    }

    @objc private func changeFavourites() { Preferences.shared.quickGoShowsFavourites = showFavourites.state == .on }
    @objc private func addLocation() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Self.editLocation(QuickGoLocation(name: url.lastPathComponent, path: url.path), index: nil)
        table.reloadData()
    }
    @objc private func editSelected() {
        let row = table.selectedRow
        let items = Preferences.shared.quickGoLocations
        guard items.indices.contains(row) else { return }
        Self.editLocation(items[row], index: row)
        table.reloadData()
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

    static func editLocation(_ initial: QuickGoLocation, index: Int?) {
        let name = NSTextField(string: initial.name)
        let alias = NSTextField(string: initial.alias ?? "")
        let path = NSTextField(string: initial.path)
        let favourite = NSButton(checkboxWithTitle: "Add to Favourites", target: nil, action: nil)
        let stack = NSStackView(views: [NSTextField(labelWithString: "Name"), name,
                                        NSTextField(labelWithString: "Alias (optional)"), alias,
                                        NSTextField(labelWithString: "Local folder"), path, favourite])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 5
        stack.frame = NSRect(x: 0, y: 0, width: 380, height: 180)
        for field in [name, alias, path] { field.widthAnchor.constraint(equalToConstant: 380).isActive = true }
        let alert = NSAlert()
        alert.messageText = index == nil ? "Save Location" : "Edit Location"
        alert.informativeText = "Aliases use letters, numbers, hyphens and underscores."
        alert.accessoryView = stack
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        FormKeyLoop.prepare(alert)
        while alert.runModal() == .alertFirstButtonReturn {
            let n = name.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let a = alias.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let p = (path.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).expandingTildeInPath
            var items = Preferences.shared.quickGoLocations
            let duplicate = items.enumerated().contains { offset, item in offset != index && !a.isEmpty && item.alias?.caseInsensitiveCompare(a) == .orderedSame }
            guard !n.isEmpty, p.hasPrefix("/"), !p.contains("://"), (a.isEmpty || QuickGo.validAlias(a)), !duplicate else {
                alert.informativeText = "Enter a name and absolute local path. Aliases must be valid and unique."
                continue
            }
            let item = QuickGoLocation(name: n, path: p, alias: a.isEmpty ? nil : a)
            if let index, items.indices.contains(index) { items[index] = item } else { items.append(item) }
            Preferences.shared.quickGoLocations = items
            if favourite.state == .on {
                var favourites = Preferences.shared.favourites
                if !favourites.contains(p) { favourites.append(p); Preferences.shared.favourites = favourites }
                for window in NSApp.windows { (window.windowController as? MainWindowController)?.reloadSidebar() }
            }
            return
        }
    }
}
