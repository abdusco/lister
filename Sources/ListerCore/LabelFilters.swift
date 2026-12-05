import Foundation

/// A colour stored as `#RRGGBB`, so label definitions stay plain JSON.
public struct LabelColor: Codable, Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    public init?(hex: String) {
        var text = hex.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, let value = UInt32(text, radix: 16) else { return nil }
        red = Double((value >> 16) & 0xFF) / 255
        green = Double((value >> 8) & 0xFF) / 255
        blue = Double(value & 0xFF) / 255
    }

    public var hex: String {
        func byte(_ v: Double) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(red), byte(green), byte(blue))
    }

    public init(from decoder: Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let color = LabelColor(hex: text) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "bad colour \(text)"))
        }
        self = color
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(hex)
    }
}

/// A label (Preferences ▸ Labels ▸ Label Definitions): how a file it applies
/// to is drawn. Anything left `nil` is not set by this label, so a later
/// label can still set it when labels stack.
public struct LabelDefinition: Codable, Hashable, Sendable {
    public var name: String
    public var textColor: LabelColor?
    public var backgroundColor: LabelColor?
    public var bold: Bool?
    public var italic: Bool?

    public init(name: String, textColor: LabelColor? = nil, backgroundColor: LabelColor? = nil,
                bold: Bool? = nil, italic: Bool? = nil) {
        self.name = name
        self.textColor = textColor
        self.backgroundColor = backgroundColor
        self.bold = bold
        self.italic = italic
    }
}

/// The filter a label assignment tests. Every clause that is set must match.
public struct LabelFilter: Codable, Hashable, Sendable {
    public enum Scope: String, Codable, CaseIterable, Sendable {
        case both, files, folders

        public var title: String {
            switch self {
            case .both: return "Files and folders"
            case .files: return "Files only"
            case .folders: return "Folders only"
            }
        }
    }

    public enum DateField: String, Codable, CaseIterable, Sendable {
        case modified, created, accessed
    }

    /// "Modified within the last …".
    public struct Within: Codable, Hashable, Sendable {
        public var field: DateField
        public var seconds: TimeInterval
        public init(field: DateField = .modified, seconds: TimeInterval) {
            self.field = field
            self.seconds = seconds
        }
    }

    public var scope: Scope
    /// Comma-separated wildcards matched against the name, e.g. `*.jpg,*.png`.
    public var namePattern: String?
    public var within: Within?
    public var minSize: Int64?
    public var maxSize: Int64?
    /// An evaluator expression, as in an `=` quick filter.
    public var expression: String?

    public init(scope: Scope = .both, namePattern: String? = nil, within: Within? = nil,
                minSize: Int64? = nil, maxSize: Int64? = nil, expression: String? = nil) {
        self.scope = scope
        self.namePattern = namePattern
        self.within = within
        self.minSize = minSize
        self.maxSize = maxSize
        self.expression = expression
    }

    public func matches(_ item: FileItem, now: Date = Date()) -> Bool {
        switch scope {
        case .both: break
        case .files: if item.isDirectory { return false }
        case .folders: if !item.isDirectory { return false }
        }
        if let pattern = namePattern?.trimmingCharacters(in: .whitespaces), !pattern.isEmpty,
           !OpusPathPattern.matches(item.name, anyOf: pattern) {
            return false
        }
        if let within {
            let stamp: Date?
            switch within.field {
            case .modified: stamp = item.modified
            case .created: stamp = item.created
            case .accessed: stamp = item.accessed
            }
            guard let stamp, now.timeIntervalSince(stamp) <= within.seconds else { return false }
        }
        if let minSize, item.isDirectory || item.size < minSize { return false }
        if let maxSize, item.isDirectory || item.size > maxSize { return false }
        if let expression = expression?.trimmingCharacters(in: .whitespaces), !expression.isEmpty,
           !ItemEvaluation.matches(expression, item) {
            return false
        }
        return true
    }

    /// A short description for the assignment list.
    public var summary: String {
        var parts: [String] = []
        if scope != .both { parts.append(scope.title.lowercased()) }
        if let pattern = namePattern, !pattern.isEmpty { parts.append("name matches \(pattern)") }
        if let within { parts.append("\(within.field.rawValue) within \(LabelFilter.describe(seconds: within.seconds))") }
        if let minSize { parts.append("size ≥ \(minSize)") }
        if let maxSize { parts.append("size ≤ \(maxSize)") }
        if let expression, !expression.isEmpty { parts.append("=\(expression)") }
        return parts.isEmpty ? "everything" : parts.joined(separator: ", ")
    }

    public static let units: [(name: String, seconds: TimeInterval)] = [
        ("minutes", 60), ("hours", 3600), ("days", 86400), ("weeks", 604_800), ("months", 2_592_000),
    ]

    /// The largest unit the interval is a whole number of, e.g. `1 day`.
    public static func split(seconds: TimeInterval) -> (amount: Double, unit: Int) {
        for index in units.indices.reversed() where seconds >= units[index].seconds {
            let amount = seconds / units[index].seconds
            if amount == amount.rounded() { return (amount, index) }
        }
        return (seconds / 60, 0)
    }

    static func describe(seconds: TimeInterval) -> String {
        let (amount, unit) = split(seconds: seconds)
        var name = units[unit].name
        if amount == 1 { name.removeLast() }
        let number = amount == amount.rounded() ? String(Int(amount)) : String(amount)
        return "\(number) \(name)"
    }
}

/// A filter label (Preferences ▸ Labels ▸ Label Assignments ▸ Filter label).
public struct LabelAssignment: Codable, Hashable, Sendable {
    public var name: String
    public var label: String
    public var filter: LabelFilter
    public var enabled: Bool
    /// Don't try later assignments once this one matches.
    public var stopOnMatch: Bool
    /// "In Specific Folders": only items in these folders are tested. Empty
    /// means every folder.
    public var folders: [String]
    public var includeSubfolders: Bool

    public init(name: String, label: String, filter: LabelFilter, enabled: Bool = true,
                stopOnMatch: Bool = false, folders: [String] = [], includeSubfolders: Bool = true) {
        self.name = name
        self.label = label
        self.filter = filter
        self.enabled = enabled
        self.stopOnMatch = stopOnMatch
        self.folders = folders
        self.includeSubfolders = includeSubfolders
    }

    func applies(inFolderOf item: FileItem) -> Bool {
        guard !folders.isEmpty else { return true }
        let parent = item.url.deletingLastPathComponent().standardizedFileURL.path
        return folders.contains { folder in
            let root = URL(fileURLWithPath: (folder as NSString).expandingTildeInPath).standardizedFileURL.path
            if parent == root { return true }
            return includeSubfolders && parent.hasPrefix(root == "/" ? "/" : root + "/")
        }
    }
}

/// The resolved look of one item once every matching label has been applied.
public struct LabelStyle: Equatable, Sendable {
    public var labels: [String] = []
    public var textColor: LabelColor?
    public var backgroundColor: LabelColor?
    public var bold = false
    public var italic = false

    public init() {}
}

/// Label definitions and filter assignments, as stored in preferences.
public struct LabelBook: Codable, Hashable, Sendable {
    public var definitions: [LabelDefinition]
    public var assignments: [LabelAssignment]

    public init(definitions: [LabelDefinition] = [], assignments: [LabelAssignment] = []) {
        self.definitions = definitions
        self.assignments = assignments
    }

    /// What a fresh install has: a few labels to choose from, and a
    /// "Recent" assignment that is ready to switch on.
    public static let standard = LabelBook(
        definitions: [
            LabelDefinition(name: "Recent", textColor: LabelColor(hex: "#2F7FEF"), bold: true),
            LabelDefinition(name: "Red", textColor: LabelColor(hex: "#E5484D")),
            LabelDefinition(name: "Green", textColor: LabelColor(hex: "#30A46C")),
            LabelDefinition(name: "Orange", textColor: LabelColor(hex: "#F76B15")),
            LabelDefinition(name: "Highlight", backgroundColor: LabelColor(hex: "#FFE066")),
        ],
        assignments: [
            LabelAssignment(name: "Modified today", label: "Recent",
                            filter: LabelFilter(scope: .files, within: .init(field: .modified, seconds: 86400)),
                            enabled: false),
        ])

    public var hasActiveAssignments: Bool { assignments.contains { $0.enabled } }

    public func definition(named name: String) -> LabelDefinition? {
        definitions.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    /// Pre-compiled label assignments for fast repeated per-item evaluation.
    public func compiled() -> CompiledLabelBook {
        CompiledLabelBook(book: self)
    }

    /// The labels an item gets, applied in assignment order. Earlier labels
    /// take priority: a later one only fills in what they left unset.
    public func style(for item: FileItem, now: Date = Date()) -> LabelStyle? {
        compiled().style(for: item, now: now)
    }
}

/// Pre-compiled `LabelBook` that resolves definitions, standardized folder roots,
/// glob regexes, and evaluator programs once instead of per item.
public final class CompiledLabelBook: @unchecked Sendable {
    private struct CompiledRule {
        let definition: LabelDefinition
        let stopOnMatch: Bool
        let folders: [(root: String, prefix: String)]
        let includeSubfolders: Bool
        let scope: LabelFilter.Scope
        let namePattern: OpusPathPattern.CompiledPattern?
        let within: LabelFilter.Within?
        let minSize: Int64?
        let maxSize: Int64?
        let hasExpression: Bool
        let expression: (@Sendable (FileItem, Date) -> Bool)?

        func applies(parentPath: String?) -> Bool {
            guard !folders.isEmpty else { return true }
            guard let parentPath else { return false }
            for folder in folders {
                if parentPath == folder.root { return true }
                if includeSubfolders && parentPath.hasPrefix(folder.prefix) { return true }
            }
            return false
        }

        func matches(_ item: FileItem, now: Date) -> Bool {
            switch scope {
            case .both: break
            case .files: if item.isDirectory { return false }
            case .folders: if !item.isDirectory { return false }
            }
            if let namePattern, !namePattern.matches(item.name) { return false }
            if let within {
                let stamp: Date?
                switch within.field {
                case .modified: stamp = item.modified
                case .created: stamp = item.created
                case .accessed: stamp = item.accessed
                }
                guard let stamp, now.timeIntervalSince(stamp) <= within.seconds else { return false }
            }
            if let minSize, item.isDirectory || item.size < minSize { return false }
            if let maxSize, item.isDirectory || item.size > maxSize { return false }
            if hasExpression {
                guard let expression, expression(item, now) else { return false }
            }
            return true
        }
    }

    private let rules: [CompiledRule]
    private let needsFolderPath: Bool

    public var hasActiveAssignments: Bool { !rules.isEmpty }

    public init(book: LabelBook) {
        var defByLower: [String: LabelDefinition] = [:]
        defByLower.reserveCapacity(book.definitions.count)
        for def in book.definitions {
            let key = def.name.lowercased()
            if defByLower[key] == nil { defByLower[key] = def }
        }
        var compiled: [CompiledRule] = []
        var usesFolders = false
        for assignment in book.assignments where assignment.enabled {
            guard let def = defByLower[assignment.label.lowercased()] else { continue }
            let folders: [(String, String)] = assignment.folders.map { folder in
                let root = URL(fileURLWithPath: (folder as NSString).expandingTildeInPath).standardizedFileURL.path
                let prefix = root == "/" ? "/" : root + "/"
                return (root, prefix)
            }
            if !folders.isEmpty { usesFolders = true }
            let trimmedPattern = assignment.filter.namePattern?.trimmingCharacters(in: .whitespaces)
            let namePattern = (trimmedPattern?.isEmpty == false) ? OpusPathPattern.compile(anyOf: trimmedPattern!) : nil
            let trimmedExpr = assignment.filter.expression?.trimmingCharacters(in: .whitespaces)
            let hasExpression = trimmedExpr?.isEmpty == false
            let expression = hasExpression ? ItemEvaluation.compile(trimmedExpr!) : nil
            compiled.append(CompiledRule(
                definition: def,
                stopOnMatch: assignment.stopOnMatch,
                folders: folders,
                includeSubfolders: assignment.includeSubfolders,
                scope: assignment.filter.scope,
                namePattern: namePattern,
                within: assignment.filter.within,
                minSize: assignment.filter.minSize,
                maxSize: assignment.filter.maxSize,
                hasExpression: hasExpression,
                expression: expression
            ))
        }
        self.rules = compiled
        self.needsFolderPath = usesFolders
    }

    public func style(for item: FileItem, now: Date = Date()) -> LabelStyle? {
        guard !rules.isEmpty else { return nil }
        let parentPath = needsFolderPath ? item.url.deletingLastPathComponent().standardizedFileURL.path : nil
        var style = LabelStyle()
        var bold: Bool?
        var italic: Bool?
        for rule in rules {
            guard rule.applies(parentPath: parentPath),
                  rule.matches(item, now: now) else { continue }
            style.labels.append(rule.definition.name)
            style.textColor = style.textColor ?? rule.definition.textColor
            style.backgroundColor = style.backgroundColor ?? rule.definition.backgroundColor
            bold = bold ?? rule.definition.bold
            italic = italic ?? rule.definition.italic
            if rule.stopOnMatch { break }
        }
        guard !style.labels.isEmpty else { return nil }
        style.bold = bold ?? false
        style.italic = italic ?? false
        return style
    }
}
