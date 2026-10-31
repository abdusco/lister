import AppKit
import ListerCore

/// Workspace commands target the delegate so opening one never replaces a window.
final class WorkspaceMenuDelegate: NSObject, NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        add("Save Workspace…", action: #selector(save(_:)), to: menu)
        let workspaces = Preferences.shared.workspaces
        guard !workspaces.isEmpty else { return }
        menu.addItem(.separator())
        for workspace in workspaces {
            add("Open \(workspace.name)", action: #selector(open(_:)), name: workspace.name, to: menu)
        }
        for (title, action) in [("Update", #selector(update(_:))),
                                ("Rename", #selector(rename(_:))),
                                ("Delete", #selector(deleteWorkspace(_:))),
                                ("Set Default", #selector(setDefault(_:)))] {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let submenu = NSMenu(title: title)
            for workspace in workspaces {
                let child = add(workspace.name, action: action, name: workspace.name, to: submenu)
                if title == "Set Default", workspace.name == Preferences.shared.defaultWorkspace { child.state = .on }
            }
            item.submenu = submenu
            menu.addItem(item)
        }
        if Preferences.shared.defaultWorkspace != nil {
            add("Clear Default Workspace", action: #selector(clearDefault(_:)), to: menu)
        }
    }

    @discardableResult
    private func add(_ title: String, action: Selector, name: String? = nil, to menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.representedObject = name
        menu.addItem(item)
        return item
    }

    private var controller: MainWindowController? {
        (NSApp.keyWindow?.windowController as? MainWindowController)
            ?? (NSApp.mainWindow?.windowController as? MainWindowController)
    }

    private func askName(_ title: String, value: String = "") -> String? {
        guard Interaction.automaticAnswer == nil else { return nil }
        let alert = NSAlert()
        alert.messageText = title
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.stringValue = value
        alert.accessoryView = field
        FormKeyLoop.prepare(alert)
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        return name
    }

    @objc private func save(_ sender: Any?) {
        guard let controller, let name = askName("Save Workspace") else { return }
        var workspaces = Preferences.shared.workspaces
        if let index = workspaces.firstIndex(where: { $0.name == name }) {
            let alert = NSAlert()
            alert.messageText = "Replace workspace “\(name)”?"
            alert.addButton(withTitle: "Replace")
            alert.addButton(withTitle: "Cancel")
            guard Interaction.confirm(alert) else { return }
            workspaces[index] = controller.captureWorkspace(named: name)
        } else {
            workspaces.append(controller.captureWorkspace(named: name))
        }
        Preferences.shared.workspaces = workspaces
    }

    @objc private func open(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String,
              let workspace = Preferences.shared.workspaces.first(where: { $0.name == name }) else { return }
        (NSApp.delegate as? AppDelegate)?.openWorkspace(workspace)
    }

    @objc private func update(_ sender: NSMenuItem) {
        guard let controller, let name = sender.representedObject as? String else { return }
        var workspaces = Preferences.shared.workspaces
        guard let index = workspaces.firstIndex(where: { $0.name == name }) else { return }
        workspaces[index] = controller.captureWorkspace(named: name)
        Preferences.shared.workspaces = workspaces
    }

    @objc private func rename(_ sender: NSMenuItem) {
        guard let old = sender.representedObject as? String, let name = askName("Rename Workspace", value: old) else { return }
        var workspaces = Preferences.shared.workspaces
        guard let index = workspaces.firstIndex(where: { $0.name == old }),
              !workspaces.contains(where: { $0.name == name && $0.name != old }) else { return }
        workspaces[index].name = name
        Preferences.shared.workspaces = workspaces
        if Preferences.shared.defaultWorkspace == old { Preferences.shared.defaultWorkspace = name }
    }

    @objc private func deleteWorkspace(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        let alert = NSAlert()
        alert.messageText = "Delete workspace “\(name)”?"
        alert.informativeText = "This does not delete any files or folders."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        guard Interaction.confirm(alert) else { return }
        Preferences.shared.workspaces.removeAll { $0.name == name }
        if Preferences.shared.defaultWorkspace == name { Preferences.shared.defaultWorkspace = nil }
    }

    @objc private func setDefault(_ sender: NSMenuItem) {
        Preferences.shared.defaultWorkspace = sender.representedObject as? String
    }

    @objc private func clearDefault(_ sender: Any?) {
        Preferences.shared.defaultWorkspace = nil
    }
}
