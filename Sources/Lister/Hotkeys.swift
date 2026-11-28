import AppKit
import ListerCore

/// Every command that can have a hotkey, and the keys that run them.
///
/// The list is built from the menu bar, so a command added to a menu can be
/// given a key without anything else changing; the commands that only exist as
/// keys in the file display (next tab, find next, the arrow-key expansion) are
/// added after. Opus's Keys page works the same way: a key belongs to a command,
/// and a command can have several.
///
/// Keys with ⌘, ⌥ or ⌃ become the menu item's key equivalent, which keeps the
/// menu showing them. Everything else (function keys, Return, Backspace, Space,
/// the arrows) is dispatched from `PaneKeys` while a file display has focus, so
/// typing into a text field is never disturbed.
final class HotkeyRegistry {
    nonisolated(unsafe) static let shared = HotkeyRegistry()

    struct Entry {
        var info: HotkeyCommandInfo
        var menuItem: NSMenuItem?
        var run: (MainWindowController) -> Bool
    }

    private(set) var entries: [Entry] = []
    /// Keys the system menus hold (Quit, Hide, Copy…), and what holds them.
    private(set) var reserved: [KeyChord: String] = [:]
    private var lookup: [KeyChord: Int] = [:]
    private var stored = HotkeyMap()

    var map: HotkeyMap { stored }
    var commands: [HotkeyCommandInfo] { entries.map(\.info) }

    // MARK: Defaults

    /// Menu commands that belong to the system, not to the person's keyboard.
    private static let fixed: Set<String> = [
        "orderFrontStandardAboutPanel:", "hide:", "hideOtherApplications:", "unhideAllApplications:", "terminate:",
        "cut:", "copy:", "paste:", "undo:", "redo:", "performMiniaturize:", "performZoom:", "arrangeInFront:",
    ]

    /// Static parameterized menu commands (by selector) that may be bound to
    /// hotkeys, excluding dynamic submenus like Recent Folders or Workspaces.
    private static let parameterized: Set<String> = [
        "addToArchive:", "tagSelection:", "groupBy:", "setFlatView:",
    ]

    /// Keys a menu item cannot hold (or cannot hold safely), by selector.
    private static let extraDefaults: [String: [KeyChord]] = [
        "toggleQuickLook:": [KeyChord("space")],
        "openSelection:": [KeyChord("return"), KeyChord("down", command: true)],
        "goUp:": [KeyChord("delete"), KeyChord("up", command: true)],
        "goBack:": [KeyChord("left", command: true)],
        "goForward:": [KeyChord("right", command: true)],
        "goToOtherPane:": [KeyChord("tab"), KeyChord("tab", shift: true)],
        "renameSelection:": [KeyChord("f2")],
        "copyToOtherPane:": [KeyChord("f5")],
        "moveToOtherPane:": [KeyChord("f6")],
        "newFolder:": [KeyChord("f7")],
        "trashSelection:": [KeyChord("f8")],
    ]

    // MARK: Building

    func build(from mainMenu: NSMenu) {
        entries = []
        reserved = [:]
        var seen = Set<String>()
        for top in mainMenu.items {
            guard let submenu = top.submenu else { continue }
            collect(submenu, category: submenu.title, prefix: "", seen: &seen)
        }
        let paneCategory = "File Display"
        func add(_ id: String, _ title: String, _ keys: [KeyChord], _ run: @escaping (MainWindowController) -> Bool) {
            entries.append(Entry(info: HotkeyCommandInfo(id: id, title: title, category: paneCategory, defaults: keys), menuItem: nil, run: run))
        }
        add("pane.nextTab", "Next Tab", [KeyChord("tab", control: true), KeyChord("right", control: true)]) { $0.cycleTab(); return true }
        add("pane.previousTab", "Previous Tab", [KeyChord("left", control: true)]) { $0.cycleTab(by: -1); return true }
        add("pane.findNext", "Find Next", [KeyChord("f3")]) { $0.activePaneRef.findNext(forward: true); return true }
        add("pane.findPrevious", "Find Previous", [KeyChord("f3", shift: true)]) { $0.activePaneRef.findNext(forward: false); return true }
        add("pane.expand", "Expand Folder", [KeyChord("down", option: true)]) { $0.activePaneRef.expandSelection(true); return true }
        add("pane.collapse", "Collapse Folder", [KeyChord("up", option: true)]) { $0.activePaneRef.expandSelection(false); return true }
        add("pane.stepIn", "Expand Folder (Arrow Key)", [KeyChord("right")]) { $0.activePaneRef.expandWithArrow(right: true) }
        add("pane.stepOut", "Collapse Folder or Select Parent (Arrow Key)", [KeyChord("left")]) { $0.activePaneRef.expandWithArrow(right: false) }
        stored = Preferences.shared.hotkeys
        apply()
    }

    private func collect(_ menu: NSMenu, category: String, prefix: String, seen: inout Set<String>) {
        for item in menu.items where !item.isSeparatorItem {
            // AppKit appends one item per open window to the Window menu, with
            // the window itself as target. They jump to a window; they are not
            // commands with keys of their own.
            if item.target is NSWindow || item.action == #selector(NSWindow.makeKeyAndOrderFront(_:)) { continue }
            if let submenu = item.submenu {
                collect(submenu, category: category, prefix: prefix + item.title + " ▸ ", seen: &seen)
                continue
            }
            guard let action = item.action else { continue }
            if action == #selector(FileCommandActions.runScriptCommand(_:)), let script = item.representedObject as? String {
                let id = "script." + script
                guard seen.insert(id).inserted else { continue }
                entries.append(Entry(info: HotkeyCommandInfo(id: id, title: prefix + item.title, category: category, defaults: []),
                                     menuItem: item,
                                     run: { controller in
                                         NSApp.sendAction(action, to: nil, from: item) || NSApp.sendAction(action, to: controller, from: item)
                                     }))
                continue
            }
            if let represented = item.representedObject as? String {
                let selector = NSStringFromSelector(action)
                guard Self.parameterized.contains(selector) else { continue }
                let id = "\(selector)|\(represented)"
                guard seen.insert(id).inserted else { continue }
                let defaults = Self.chord(of: item).map { [$0] } ?? []
                let title = prefix + item.title.replacingOccurrences(of: "…", with: "")
                entries.append(Entry(info: HotkeyCommandInfo(id: id, title: title, category: category, defaults: defaults),
                                     menuItem: item,
                                     run: { controller in
                                         NSApp.sendAction(action, to: nil, from: item) || NSApp.sendAction(action, to: controller, from: item)
                                     }))
                continue
            }
            guard item.representedObject == nil else { continue }
            let id = NSStringFromSelector(action)
            if Self.fixed.contains(id) {
                if let chord = Self.chord(of: item) { reserved[chord] = item.title.replacingOccurrences(of: "…", with: "") }
                continue
            }
            guard seen.insert(id).inserted else { continue }
            var defaults = Self.chord(of: item).map { [$0] } ?? []
            for extra in Self.extraDefaults[id] ?? [] where !defaults.contains(extra) { defaults.append(extra) }
            let title = prefix + item.title.replacingOccurrences(of: "…", with: "")
            entries.append(Entry(info: HotkeyCommandInfo(id: id, title: title, category: category, defaults: defaults),
                                 menuItem: item,
                                 run: { controller in
                                     NSApp.sendAction(action, to: nil, from: nil) || NSApp.sendAction(action, to: controller, from: nil)
                                 }))
        }
    }

    // MARK: Applying

    /// Puts the current keys on the menu items and rebuilds the key lookup.
    func apply() {
        lookup = [:]
        for (index, entry) in entries.enumerated() {
            let bindings = stored.bindings(for: entry.info.id, defaults: entry.info.defaults).filter(\.enabled)
            if let item = entry.menuItem {
                if let menuKey = bindings.first(where: { $0.chord.hasMenuModifier }) {
                    item.keyEquivalent = Self.equivalent(of: menuKey.chord)
                    item.keyEquivalentModifierMask = Self.modifiers(of: menuKey.chord)
                } else {
                    item.keyEquivalent = ""
                }
            }
            for binding in bindings where lookup[binding.chord] == nil { lookup[binding.chord] = index }
        }
    }

    // MARK: Editing

    func bindings(for id: String) -> [HotkeyBinding] {
        guard let entry = entries.first(where: { $0.info.id == id }) else { return [] }
        return stored.bindings(for: id, defaults: entry.info.defaults)
    }

    func setBindings(_ bindings: [HotkeyBinding], for id: String) {
        guard let entry = entries.first(where: { $0.info.id == id }) else { return }
        stored.set(bindings, for: id, defaults: entry.info.defaults)
        save()
    }

    func reset(_ id: String) { stored.reset(id); save() }
    func resetAll() { stored.resetAll(); save() }
    func replace(with map: HotkeyMap) { stored = map; save() }

    func conflicts() -> [KeyChord: [String]] { stored.conflicts(in: commands) }

    private func save() {
        Preferences.shared.hotkeys = stored
        apply()
    }

    // MARK: Dispatch

    func entry(for chord: KeyChord) -> Entry? { lookup[chord].map { entries[$0] } }

    /// The enabled binding a chord runs, with its per-key options.
    func binding(for chord: KeyChord) -> HotkeyBinding? {
        guard let index = lookup[chord] else { return nil }
        return bindings(for: entries[index].info.id).first { $0.enabled && $0.chord == chord }
    }

    /// Whether the key event just pressed belongs to a key that asks for an
    /// operation toast. The caller has to read this before an alert or an
    /// inline editor takes over the event loop.
    func announcesOperation(for event: NSEvent?) -> Bool {
        guard let event, event.type == .keyDown, let chord = Self.chord(for: event) else { return false }
        return binding(for: chord)?.toast ?? false
    }

    static func chord(for event: NSEvent) -> KeyChord? {
        guard let name = KeyChord.keyName(forCode: event.keyCode) else { return nil }
        let flags = event.modifierFlags
        return KeyChord(name, command: flags.contains(.command), option: flags.contains(.option),
                        control: flags.contains(.control), shift: flags.contains(.shift))
    }

    // MARK: Menu key equivalents

    static func chord(of item: NSMenuItem) -> KeyChord? {
        guard let first = item.keyEquivalent.unicodeScalars.first else { return nil }
        let mask = item.keyEquivalentModifierMask
        var name: String
        switch first {
        case "\u{8}": name = "delete"
        case "\u{1b}": name = "escape"
        case "\r": name = "return"
        case "\t": name = "tab"
        case " ": name = "space"
        default: name = String(first).lowercased()
        }
        guard KeyChord.knownKeys.contains(name) else { return nil }
        let uppercase = String(first) != String(first).lowercased()
        return KeyChord(name, command: mask.contains(.command), option: mask.contains(.option),
                        control: mask.contains(.control), shift: mask.contains(.shift) || uppercase)
    }

    static func modifiers(of chord: KeyChord) -> NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if chord.command { flags.insert(.command) }
        if chord.option { flags.insert(.option) }
        if chord.control { flags.insert(.control) }
        if chord.shift { flags.insert(.shift) }
        return flags
    }

    static func equivalent(of chord: KeyChord) -> String {
        func function(_ code: Int) -> String { String(UnicodeScalar(UInt32(code)).map(Character.init) ?? " ") }
        switch chord.key {
        case "return": return "\r"
        case "tab": return "\t"
        case "space": return " "
        case "delete": return "\u{8}"
        case "escape": return "\u{1b}"
        case "forwarddelete": return function(0xF728)
        case "up": return function(0xF700)
        case "down": return function(0xF701)
        case "left": return function(0xF702)
        case "right": return function(0xF703)
        case "home": return function(0xF729)
        case "end": return function(0xF72B)
        case "pageup": return function(0xF72C)
        case "pagedown": return function(0xF72D)
        default:
            if chord.key.hasPrefix("f"), let number = Int(chord.key.dropFirst()), (1...20).contains(number) {
                return function(0xF703 + number)
            }
            return chord.key
        }
    }
}
