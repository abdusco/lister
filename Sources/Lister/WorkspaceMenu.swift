import AppKit
import ListerCore

/// Workspace commands target the delegate so opening one never replaces a window.
final class WorkspaceMenuDelegate: NSObject, NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        add("Save Workspace…", action: #selector(save(_:)), to: menu)
        let workspaces = Preferences.shared.workspaces
        if !workspaces.isEmpty {
            menu.addItem(.separator())
            for workspace in workspaces {
                add("Open \(workspace.name)", action: #selector(open(_:)), name: workspace.name, to: menu)
            }
        }
        menu.addItem(.separator())
        add("Manage Workspaces…", action: #selector(manage(_:)), to: menu)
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

    static func askName(_ title: String, value: String = "") -> String? {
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
        guard let controller, let name = Self.askName("Save Workspace") else { return }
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
        (PreferencesWindow.current?.viewController(for: "workspaces") as? WorkspaceSettingsViewController)?.refreshIfLoaded()
    }

    @objc private func open(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String,
              let workspace = Preferences.shared.workspaces.first(where: { $0.name == name }) else { return }
        (NSApp.delegate as? AppDelegate)?.openWorkspace(workspace)
    }

    @objc private func manage(_ sender: Any?) {
        PreferencesWindow.present(page: "workspaces")
    }
}
