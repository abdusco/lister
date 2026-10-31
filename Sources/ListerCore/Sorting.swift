import Foundation

/// Column that the listing is sorted by.
public enum SortKey: String, Codable, CaseIterable, Sendable {
    case name
    case extensionName
    case size
    case modified
    case created
    case kind
    case added

    public var displayName: String {
        switch self {
        case .name: return "Name"
        case .extensionName: return "Ext"
        case .size: return "Size"
        case .modified: return "Date Modified"
        case .created: return "Date Created"
        case .kind: return "Kind"
        case .added: return "Date Added"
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

    /// The filter bar's options, after Opus's: "Match any word", "Partial
    /// matching", "Use regular expression" and "Ignore diacritics".
    public var matchAnyWord = false
    public var partialMatching = false
    public var useRegex = false
    public var ignoreDiacritics = true

    /// Temporarily hide every file, or every folder.
    public var hideFiles = false
    public var hideFolders = false
    /// Opus's "Filter folders in Flat view", off by default.
    public var filterFoldersInFlatView = false

    /// File types to show, as `FileTypeGroup.token(for:)` / `FileTypes.token(ext:)`
    /// strings. Empty shows everything.
    public var types: Set<String> = []

    /// Opus's Show Everything: every filter is ignored, hidden files included,
    /// without clearing them.
    public var showEverything = false

    public static let none = FileFilter(pattern: "", showHidden: false)

    public init(pattern: String = "", showHidden: Bool = false) {
        self.pattern = pattern
        self.showHidden = showHidden
    }

    public var isActive: Bool { hasQuickFilter || showHidden }

    /// Whether anything beyond the hidden-files switch narrows the listing.
    public var hasQuickFilter: Bool {
        !pattern.trimmingCharacters(in: .whitespaces).isEmpty || hideFiles || hideFolders || !types.isEmpty
    }

    /// Whether the pattern is a regular expression that does not compile.
    public var hasInvalidPattern: Bool {
        guard useRegex else { return false }
        let text = pattern.trimmingCharacters(in: .whitespaces)
        return !text.isEmpty && (try? NSRegularExpression(pattern: text)) == nil
    }

    /// The items this filter lets through.
    ///
    /// In a flat listing, folders are left out of the pattern unless
    /// `filterFoldersInFlatView` is on, because a folder filtered out would take
    /// every file inside it along.
    public func apply(to items: [FileItem], flat: Bool = false) -> [FileItem] {
        if showEverything { return items }
        let matcher = matcher()
        let expression = Self.expression(in: pattern)
        let exemptFolders = flat && !filterFoldersInFlatView
        return items.filter { item in
            if !showHidden && item.isHidden { return false }
            if hideFiles && !item.isDirectory { return false }
            if hideFolders && item.isDirectory { return false }
            if item.isDirectory && exemptFolders { return true }
            if !types.isEmpty && !item.isDirectory {
                guard item.metadataState == .complete,
                      types.contains(where: { FileTypes.matches(item, token: $0) }) else { return false }
            }
            if let expression { return ItemEvaluation.matches(expression, item) }
            if let matcher, !matcher(item.name) { return false }
            return true
        }
    }

    /// A pattern starting with `=` is an evaluator expression, as in Opus.
    static func expression(in pattern: String) -> String? {
        let trimmed = pattern.trimmingCharacters(in: .whitespaces)
        return trimmed.hasPrefix("=") ? String(trimmed.dropFirst()) : nil
    }

    /// Compiles the pattern into a case-insensitive matcher.
    /// `nil` means "match everything".
    public func matcher() -> ((String) -> Bool)? {
        let trimmed = pattern.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("=") else { return nil }

        if useRegex {
            guard let re = try? NSRegularExpression(pattern: trimmed, options: [.caseInsensitive]) else { return nil }
            return { name in
                re.firstMatch(in: name, options: [], range: NSRange(name.startIndex..<name.endIndex, in: name)) != nil
            }
        }
        if matchAnyWord { return wordMatcher(trimmed) }
        return globMatcher(trimmed)
    }

    private func globMatcher(_ trimmed: String) -> ((String) -> Bool)? {
        let hasWildcards = trimmed.contains("*") || trimmed.contains("?")
        if !hasWildcards {
            let needle = fold(trimmed)
            return { fold($0).contains(needle) }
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

    /// Search-engine style: `+word` must be present, `-word` must be absent,
    /// `:word` is taken literally, and otherwise any one word is enough.
    private func wordMatcher(_ trimmed: String) -> ((String) -> Bool)? {
        var required: [String] = [], excluded: [String] = [], optional: [String] = []
        for raw in trimmed.split(whereSeparator: { $0 == " " }).map(String.init) {
            if raw.hasPrefix(":") {
                let word = String(raw.dropFirst())
                if !word.isEmpty { optional.append(word) }
            } else if raw.hasPrefix("+"), raw.count > 1 {
                required.append(String(raw.dropFirst()))
            } else if raw.hasPrefix("-"), raw.count > 1 {
                excluded.append(String(raw.dropFirst()))
            } else {
                optional.append(raw)
            }
        }
        let partial = partialMatching
        let required2 = required.map(fold), excluded2 = excluded.map(fold), optional2 = optional.map(fold)
        let fold = self.fold
        return { name in
            let text = fold(name)
            let words = text.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
            func has(_ word: String) -> Bool {
                partial ? text.contains(word) : words.contains(word)
            }
            if !required2.allSatisfy(has) { return false }
            if excluded2.contains(where: has) { return false }
            return optional2.isEmpty || optional2.contains(where: has)
        }
    }

    static func fold(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
    }

    func fold(_ value: String) -> String {
        var options: String.CompareOptions = [.caseInsensitive, .widthInsensitive]
        if ignoreDiacritics { options.insert(.diacriticInsensitive) }
        return value.folding(options: options, locale: .current)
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
        // Folding is locale-dependent and much more expensive than comparing.
        // Do it once per distinct string, not twice for every sort comparison.
        // Keep this local to a sort so locale changes need no cache invalidation.
        var folded: [String: String] = [:]
        if !order.caseSensitive, [.name, .extensionName, .kind].contains(order.key) {
            folded.reserveCapacity(items.count)
            for item in items {
                if folded[item.name] == nil { folded[item.name] = FileFilter.fold(item.name) }
                let primary: String?
                switch order.key {
                case .extensionName: primary = item.extensionKey
                case .kind: primary = item.kind
                default: primary = nil
                }
                if let primary, folded[primary] == nil { folded[primary] = FileFilter.fold(primary) }
            }
        }
        return items.sorted { increasing($0, $1, by: order, folderSizes: folderSizes, folded: folded) }
    }

    /// Where `sort` would put `lhs` against `rhs`. Sorting a folder costs a
    /// localized comparison per pair, so a refresh that changes one entry uses
    /// `insert(_:into:by:)` instead of sorting everything again.
    public static func areInIncreasingOrder(_ lhs: FileItem, _ rhs: FileItem, by order: ListingSort,
                                            folderSizes: [URL: Int64] = [:]) -> Bool {
        increasing(lhs, rhs, by: order, folderSizes: folderSizes, folded: [:])
    }

    private static func increasing(_ lhs: FileItem, _ rhs: FileItem, by order: ListingSort,
                                   folderSizes: [URL: Int64], folded: [String: String]) -> Bool {
        if order.foldersFirst, lhs.isDirectory != rhs.isDirectory {
            return lhs.isDirectory
        }

        let result = compare(lhs, rhs, key: order.key, caseSensitive: order.caseSensitive,
                             folderSizes: folderSizes, folded: folded)
        if result == .orderedSame {
            // Stable tiebreaker so listings do not jitter between reloads.
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
        return order.ascending ? result == .orderedAscending : result == .orderedDescending
    }

    /// Puts one item in its place in an already sorted listing.
    public static func insert(_ item: FileItem, into items: inout [FileItem], by order: ListingSort) {
        var low = 0
        var high = items.count
        while low < high {
            let mid = (low + high) / 2
            if areInIncreasingOrder(items[mid], item, by: order) { low = mid + 1 } else { high = mid }
        }
        items.insert(item, at: low)
    }

    public static func compare(_ lhs: FileItem, _ rhs: FileItem, key: SortKey, caseSensitive: Bool,
                               folderSizes: [URL: Int64] = [:]) -> ComparisonResult {
        compare(lhs, rhs, key: key, caseSensitive: caseSensitive, folderSizes: folderSizes, folded: [:])
    }

    private static func compare(_ lhs: FileItem, _ rhs: FileItem, key: SortKey, caseSensitive: Bool,
                                folderSizes: [URL: Int64], folded: [String: String]) -> ComparisonResult {
        func compareStrings(_ lhs: String, _ rhs: String, caseSensitive: Bool) -> ComparisonResult {
            if caseSensitive { return lhs.localizedStandardCompare(rhs) }
            let a = folded[lhs] ?? FileFilter.fold(lhs)
            let b = folded[rhs] ?? FileFilter.fold(rhs)
            return a.localizedStandardCompare(b)
        }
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
        case .added:
            return compareDates(lhs.added, rhs.added)
        case .kind:
            let a = compareStrings(lhs.kind, rhs.kind, caseSensitive: caseSensitive)
            if a != .orderedSame { return a }
            return compareStrings(lhs.name, rhs.name, caseSensitive: caseSensitive)
        }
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
