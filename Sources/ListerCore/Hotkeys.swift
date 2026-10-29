import Foundation

/// One key press as a hotkey: a key and the modifiers held with it.
///
/// Keys are named rather than numbered so a saved hotkey list is readable and
/// survives a change of keyboard layout: `a`, `5`, `f5`, `space`, `return`,
/// `delete` (the Backspace key), `left`, and so on.
public struct KeyChord: Codable, Hashable, Sendable {
    public var key: String
    public var command = false
    public var option = false
    public var control = false
    public var shift = false

    public init(_ key: String, command: Bool = false, option: Bool = false, control: Bool = false, shift: Bool = false) {
        self.key = key.lowercased()
        self.command = command
        self.option = option
        self.control = control
        self.shift = shift
    }

    /// Whether the chord can be a menu key equivalent. Bare keys and Shift+key
    /// are left to the file display so typing in text fields is not disturbed.
    public var hasMenuModifier: Bool { command || option || control }

    // MARK: Names and key codes

    private static let codes: [String: UInt16] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12,
        "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23,
        "=": 24, "9": 25, "7": 26, "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34,
        "p": 35, "return": 36, "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44,
        "n": 45, "m": 46, ".": 47, "tab": 48, "space": 49, "`": 50, "delete": 51, "escape": 53,
        "home": 115, "pageup": 116, "forwarddelete": 117, "end": 119, "pagedown": 121,
        "left": 123, "right": 124, "down": 125, "up": 126,
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100, "f9": 101,
        "f10": 109, "f11": 103, "f12": 111, "f13": 105, "f14": 107, "f15": 113, "f16": 106, "f17": 64,
        "f18": 79, "f19": 80, "f20": 90,
    ]

    private static let names: [UInt16: String] = {
        var table = Dictionary(uniqueKeysWithValues: codes.map { ($0.value, $0.key) })
        table[76] = "return"   // the keypad's Enter
        return table
    }()

    public static func keyName(forCode code: UInt16) -> String? { names[code] }
    public var keyCode: UInt16? { Self.codes[key] }
    public static var knownKeys: [String] { Array(codes.keys) }

    // MARK: Display

    private static let labels: [String: String] = [
        "return": "↩", "tab": "⇥", "space": "Space", "delete": "⌫", "forwarddelete": "⌦", "escape": "Esc",
        "left": "←", "right": "→", "up": "↑", "down": "↓", "home": "Home", "end": "End",
        "pageup": "Page Up", "pagedown": "Page Down",
    ]

    /// The chord as a Mac shows it: ⌃⌥⇧⌘ then the key.
    public var display: String {
        var text = ""
        if control { text += "⌃" }
        if option { text += "⌥" }
        if shift { text += "⇧" }
        if command { text += "⌘" }
        text += Self.labels[key] ?? (key.hasPrefix("f") && key.count > 1 ? key.uppercased() : key.uppercased())
        return text
    }

    /// A chord from text such as `cmd+shift+n` or `F5`; nil when not understood.
    public static func parse(_ text: String) -> KeyChord? {
        var chord = KeyChord("")
        var key: String?
        for part in text.lowercased().split(separator: "+", omittingEmptySubsequences: false).map(String.init) {
            switch part {
            case "cmd", "command": chord.command = true
            case "opt", "option", "alt": chord.option = true
            case "ctrl", "control": chord.control = true
            case "shift": chord.shift = true
            case "": key = "+"
            default: key = part
            }
        }
        guard let key, codes[key] != nil else { return nil }
        chord.key = key
        return chord
    }

    /// The chord as text that `parse` reads back.
    public var spelled: String {
        var parts: [String] = []
        if control { parts.append("ctrl") }
        if option { parts.append("opt") }
        if shift { parts.append("shift") }
        if command { parts.append("cmd") }
        parts.append(key)
        return parts.joined(separator: "+")
    }
}

public struct HotkeyBinding: Codable, Hashable, Sendable {
    public var chord: KeyChord
    /// Opus lets a key be switched off without deleting it.
    public var enabled: Bool
    /// Show a short toast when this key's file operation finishes.
    public var toast: Bool

    public init(_ chord: KeyChord, enabled: Bool = true, toast: Bool = false) {
        self.chord = chord
        self.enabled = enabled
        self.toast = toast
    }

    private enum CodingKeys: String, CodingKey { case chord, enabled, toast }

    /// Older saved maps have no `toast`; they load with it off.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        chord = try container.decode(KeyChord.self, forKey: .chord)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        toast = try container.decodeIfPresent(Bool.self, forKey: .toast) ?? false
    }
}

/// What the hotkey list needs to know about a command.
public struct HotkeyCommandInfo: Equatable, Sendable {
    public var id: String
    public var title: String
    public var category: String
    public var defaults: [KeyChord]

    public init(id: String, title: String, category: String, defaults: [KeyChord]) {
        self.id = id
        self.title = title
        self.category = category
        self.defaults = defaults
    }
}

/// The person's changes to the default hotkeys. A command that is not listed
/// keeps its defaults, so a new version can add commands without touching a
/// saved list.
public struct HotkeyMap: Codable, Equatable, Sendable {
    public private(set) var overrides: [String: [HotkeyBinding]] = [:]

    public init() {}

    public func isCustomized(_ id: String) -> Bool { overrides[id] != nil }
    public var isEmpty: Bool { overrides.isEmpty }

    public func bindings(for id: String, defaults: [KeyChord]) -> [HotkeyBinding] {
        overrides[id] ?? defaults.map { HotkeyBinding($0) }
    }

    /// Stores `bindings`; a list identical to the defaults is not an override.
    public mutating func set(_ bindings: [HotkeyBinding], for id: String, defaults: [KeyChord]) {
        if bindings == defaults.map({ HotkeyBinding($0) }) { overrides[id] = nil } else { overrides[id] = bindings }
    }

    public mutating func reset(_ id: String) { overrides[id] = nil }
    public mutating func resetAll() { overrides = [:] }

    // MARK: Lookup and conflicts

    /// Every enabled chord and the commands that use it.
    public func usage(of commands: [HotkeyCommandInfo]) -> [KeyChord: [String]] {
        var result: [KeyChord: [String]] = [:]
        for command in commands {
            for binding in bindings(for: command.id, defaults: command.defaults) where binding.enabled {
                if result[binding.chord]?.contains(command.id) != true { result[binding.chord, default: []].append(command.id) }
            }
        }
        return result
    }

    /// Chords that two or more commands share, so only one of them can win.
    public func conflicts(in commands: [HotkeyCommandInfo]) -> [KeyChord: [String]] {
        usage(of: commands).filter { $0.value.count > 1 }
    }

    // MARK: Import and export

    public func exportedJSON() -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try? encoder.encode(self)
    }

    public static func imported(from data: Data) -> HotkeyMap? {
        try? JSONDecoder().decode(HotkeyMap.self, from: data)
    }
}

/// The hotkey list as a document, for a printable key reference.
public enum HotkeyExport {
    public struct Row: Equatable, Sendable {
        public var category: String
        public var command: String
        public var key: String
        public var enabled: Bool

        public init(category: String, command: String, key: String, enabled: Bool) {
            self.category = category
            self.command = command
            self.key = key
            self.enabled = enabled
        }
    }

    public static func rows(for commands: [HotkeyCommandInfo], map: HotkeyMap) -> [Row] {
        commands.flatMap { command -> [Row] in
            let bindings = map.bindings(for: command.id, defaults: command.defaults)
            if bindings.isEmpty { return [Row(category: command.category, command: command.title, key: "", enabled: true)] }
            return bindings.map { Row(category: command.category, command: command.title, key: $0.chord.display, enabled: $0.enabled) }
        }
    }

    public static func csv(_ rows: [Row]) -> String {
        func quote(_ text: String) -> String { "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        var lines = ["Category,Command,Key,Enabled"]
        for row in rows {
            lines.append([quote(row.category), quote(row.command), quote(row.key), row.enabled ? "yes" : "no"].joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    public static func text(_ rows: [Row]) -> String {
        var out = ""
        var category = ""
        let width = (rows.map { $0.command.count }.max() ?? 0) + 2
        for row in rows {
            if row.category != category {
                if !out.isEmpty { out += "\n" }
                out += row.category + "\n"
                category = row.category
            }
            let key = row.key.isEmpty ? "(none)" : row.key + (row.enabled ? "" : "  (disabled)")
            out += "  " + row.command.padding(toLength: width, withPad: " ", startingAt: 0) + key + "\n"
        }
        return out
    }
}
