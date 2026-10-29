import AppKit
import JavaScriptCore
import ListerCore

/// A toolbar button handler while its script is loaded.
struct ToolbarBinding {
    let run: JSValue
    let engine: ScriptEngine
}

/// The custom toolbar buttons defined in Settings and the script handlers that
/// make them clickable.
///
/// A definition is persistent; a binding lasts as long as the script that made
/// it. An item with no binding stays in the toolbar but is disabled.
final class ToolbarRegistry {
    static let shared = ToolbarRegistry()

    /// Posted when definitions, visibility or bindings change.
    static let didChange = Notification.Name("lister.toolbarButtonsChanged")

    /// Custom identifiers are namespaced so they cannot collide with built-ins.
    private static let identifierPrefix = "custom."

    private var definitions: [ToolbarButton]
    private var bindings: [String: ToolbarBinding] = [:]

    init() {
        definitions = Preferences.shared.toolbarButtons
    }

    // MARK: - Definitions

    func definition(for id: String) -> ToolbarButton? {
        definitions.first { $0.id == id }
    }

    var allDefinitions: [ToolbarButton] { definitions }

    var allowedIdentifiers: [NSToolbarItem.Identifier] {
        definitions.map { itemIdentifier(for: $0.id) }
    }

    func setDefinitions(_ buttons: [ToolbarButton]) {
        definitions = buttons
        Preferences.shared.toolbarButtons = buttons
        let live = Set(buttons.map(\.id))
        bindings = bindings.filter { live.contains($0.key) }
        notifyChange()
    }

    func itemIdentifier(for id: String) -> NSToolbarItem.Identifier {
        NSToolbarItem.Identifier(Self.identifierPrefix + id)
    }

    /// The button id inside a custom toolbar identifier, or nil for built-ins.
    func buttonID(for identifier: NSToolbarItem.Identifier) -> String? {
        let raw = identifier.rawValue
        guard raw.hasPrefix(Self.identifierPrefix) else { return nil }
        return String(raw.dropFirst(Self.identifierPrefix.count))
    }

    // MARK: - Script bindings

    func binding(for id: String) -> ToolbarBinding? { bindings[id] }

    func hasHandler(_ id: String) -> Bool { bindings[id] != nil }

    /// Registers a handler. Returns a problem for the script loader when the
    /// button is unknown or another script already handles it.
    func bind(id: String, run: JSValue, engine: ScriptEngine) -> String? {
        guard definition(for: id) != nil else {
            return "toolbar button id \(id) is not defined in Settings"
        }
        guard bindings[id] == nil else {
            return "toolbar button id \(id) is already handled by another script"
        }
        bindings[id] = ToolbarBinding(run: run, engine: engine)
        notifyChange()
        return nil
    }

    @discardableResult
    func unbind(_ id: String, engine: ScriptEngine) -> Bool {
        guard let binding = bindings[id], binding.engine === engine else { return false }
        bindings.removeValue(forKey: id)
        notifyChange()
        return true
    }

    func clearScriptBindings() {
        guard !bindings.isEmpty else { return }
        bindings = [:]
        notifyChange()
    }

    // MARK: - Visibility

    func isVisible(_ id: String) -> Bool { definition(for: id)?.visible ?? false }

    @discardableResult
    func show(_ id: String) -> Bool {
        guard let index = definitions.firstIndex(where: { $0.id == id }) else { return false }
        if !definitions[index].visible {
            definitions[index].visible = true
            Preferences.shared.toolbarButtons = definitions
        }
        notifyChange()
        return true
    }

    @discardableResult
    func hide(_ id: String) -> Bool {
        guard let index = definitions.firstIndex(where: { $0.id == id }) else { return false }
        if definitions[index].visible {
            definitions[index].visible = false
            Preferences.shared.toolbarButtons = definitions
        }
        notifyChange()
        return true
    }

    /// The native toolbar customizer added a custom item, so remember it as
    /// visible. No notification here: we are inside AppKit's insertion.
    func noteAdded(_ id: String) {
        guard let index = definitions.firstIndex(where: { $0.id == id }),
              !definitions[index].visible else { return }
        definitions[index].visible = true
        Preferences.shared.toolbarButtons = definitions
        DispatchQueue.main.async { [weak self] in self?.notifyChange() }
    }

    /// The native customizer removed a custom item, so remember that too.
    func noteRemoved(_ id: String) {
        guard let index = definitions.firstIndex(where: { $0.id == id }),
              definitions[index].visible else { return }
        definitions[index].visible = false
        Preferences.shared.toolbarButtons = definitions
        DispatchQueue.main.async { [weak self] in self?.notifyChange() }
    }

    // MARK: - Toolbar items

    /// Applies the stored definitions to one window's toolbar: adds visible
    /// buttons, removes hidden or deleted ones, and refreshes their state.
    func sync(_ toolbar: NSToolbar) {
        for item in Array(toolbar.items.reversed()) {
            guard let id = buttonID(for: item.itemIdentifier) else { continue }
            if definition(for: id)?.visible != true,
               let index = toolbar.items.firstIndex(where: { $0 === item }) {
                toolbar.removeItem(at: index)
            }
        }
        for definition in definitions where definition.visible {
            let identifier = itemIdentifier(for: definition.id)
            guard !toolbar.items.contains(where: { $0.itemIdentifier == identifier }) else { continue }
            toolbar.insertItem(withItemIdentifier: identifier, at: toolbar.items.count)
        }
        for item in toolbar.items {
            guard let id = buttonID(for: item.itemIdentifier),
                  let definition = definition(for: id) else { continue }
            configure(item, with: definition)
        }
    }

    func configure(_ item: NSToolbarItem, with definition: ToolbarButton) {
        let title = definition.displayTitle
        item.label = title
        item.paletteLabel = title
        item.toolTip = definition.tooltip.isEmpty ? title : definition.tooltip
        item.image = Symbol.image(definition.symbol, size: 15) ?? Symbol.image("command", size: 15)
        item.isEnabled = hasHandler(definition.id)
    }

    func run(_ id: String, in controller: MainWindowController) {
        guard hasHandler(id) else { return }
        ScriptLibrary.shared.runToolbar(id, in: controller)
    }

    // MARK: - Change notification

    private func notifyChange() {
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }
}
