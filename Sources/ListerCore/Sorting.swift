import Foundation

/// Column that the listing is sorted by.
public enum SortKey: String, Codable, CaseIterable, Sendable {
    case name
    case extensionName
    case size
    case modified
    case created
    case kind

    public var displayName: String {
        switch self {
        case .name: return "Name"
        case .extensionName: return "Ext"
        case .size: return "Size"
        case .modified: return "Date Modified"
        case .created: return "Date Created"
        case .kind: return "Kind"
        }
    }
}

/// Named `ListingSort` rather than `SortOrder` because Foundation already
/// declares a `SortOrder` enum (`.forward` / `.reverse`) and the unqualified
/// name would be ambiguous at every use site.
public struct ListingSort: Codable, Equatable, Sendable {
    public var key: SortKey
    public var ascending: Bool
    /// Match Explorer/Opus behaviour: directories above files regardless of key.
    public var foldersFirst: Bool
    /// Folders and files sorted independently, or interleaved together.
    public var caseSensitive: Bool

    public static let `default` = ListingSort(key: .name, ascending: true, foldersFirst: true, caseSensitive: false)

    public init(key: SortKey, ascending: Bool, foldersFirst: Bool = true, caseSensitive: Bool = false) {
        self.key = key
        self.ascending = ascending
        self.foldersFirst = foldersFirst
        self.caseSensitive = caseSensitive
    }
}

public struct FileFilter: Equatable, Sendable {
    /// Wildcard pattern (`*` and `?`) or plain substring. Empty matches all.
    public var pattern: String
    /// Hide entries whose names begin with a dot, regardless of pattern.
    public var showHidden: Bool

    public static let none = FileFilter(pattern: "", showHidden: false)

    public init(pattern: String = "", showHidden: Bool = false) {
        self.pattern = pattern
        self.showHidden = showHidden
    }

    public var isActive: Bool { !pattern.isEmpty || showHidden }

    /// Compiles the pattern into a case-insensitive matcher.
    /// `nil` means "match everything".
    public func matcher() -> ((String) -> Bool)? {
        let trimmed = pattern.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }

        let hasWildcards = trimmed.contains("*") || trimmed.contains("?")
        if !hasWildcards {
            let needle = Self.fold(trimmed)
            return { Self.fold($0).contains(needle) }
        }

        // Translate the glob into an anchored regular expression.
        var regex = "^"
        for character in trimmed {
            switch character {
            case "*": regex += ".*"
            case "?": regex += "."
            default: regex += NSRegularExpression.escapedPattern(for: String(character))
            }
        }
        regex += "$"

        guard let re = try? NSRegularExpression(pattern: regex, options: [.caseInsensitive]) else { return nil }
        return { name in
            let range = NSRange(name.startIndex..<name.endIndex, in: name)
            return re.firstMatch(in: name, options: [], range: range) != nil
        }
    }

    static func fold(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
    }
}

public enum FileSorter {
    /// Sorts a listing. Uses `localizedStandardCompare` so that "file2" sorts
    /// before "file10" and names respect the user's locale, matching Finder and Opus.
    ///
    /// `folderSizes` holds calculated folder totals. When sorting by size, a
    /// folder with a total is ordered by it; without one it keeps the old
    /// behaviour, where folders tie with each other.
    public static func sort(_ items: [FileItem],
                            by order: ListingSort,
                            folderSizes: [URL: Int64] = [:]) -> [FileItem] {
        items.sorted { lhs, rhs in
            if order.foldersFirst, lhs.isDirectory != rhs.isDirectory {
                return lhs.isDirectory
            }

            let result = compare(lhs, rhs, key: order.key, caseSensitive: order.caseSensitive,
                                 folderSizes: folderSizes)
            if result == .orderedSame {
                // Stable tiebreaker so listings do not jitter between reloads.
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
            return order.ascending ? result == .orderedAscending : result == .orderedDescending
        }
    }

    public static func compare(_ lhs: FileItem, _ rhs: FileItem, key: SortKey, caseSensitive: Bool,
                               folderSizes: [URL: Int64] = [:]) -> ComparisonResult {
        switch key {
        case .name:
            return compareStrings(lhs.name, rhs.name, caseSensitive: caseSensitive)
        case .extensionName:
            let a = compareStrings(lhs.extensionKey, rhs.extensionKey, caseSensitive: caseSensitive)
            if a != .orderedSame { return a }
            return compareStrings(lhs.name, rhs.name, caseSensitive: caseSensitive)
        case .size:
            func size(_ item: FileItem) -> Int64? {
                item.isDirectory ? folderSizes[item.url] : item.size
            }
            if lhs.isDirectory, rhs.isDirectory, size(lhs) == nil || size(rhs) == nil { return .orderedSame }
            let a = size(lhs) ?? lhs.size, b = size(rhs) ?? rhs.size
            if a == b { return .orderedSame }
            return a < b ? .orderedAscending : .orderedDescending
        case .modified:
            return compareDates(lhs.modified, rhs.modified)
        case .created:
            return compareDates(lhs.created, rhs.created)
        case .kind:
            let a = compareStrings(lhs.kind, rhs.kind, caseSensitive: caseSensitive)
            if a != .orderedSame { return a }
            return compareStrings(lhs.name, rhs.name, caseSensitive: caseSensitive)
        }
    }

    private static func compareStrings(_ lhs: String, _ rhs: String, caseSensitive: Bool) -> ComparisonResult {
        if caseSensitive {
            return lhs.localizedStandardCompare(rhs)
        }
        return FileFilter.fold(lhs).localizedStandardCompare(FileFilter.fold(rhs))
    }

    private static func compareDates(_ lhs: Date?, _ rhs: Date?) -> ComparisonResult {
        switch (lhs, rhs) {
        case (nil, nil): return .orderedSame
        case (nil, _): return .orderedAscending
        case (_, nil): return .orderedDescending
        case let (l?, r?):
            if l == r { return .orderedSame }
            return l < r ? .orderedAscending : .orderedDescending
        }
    }
}
