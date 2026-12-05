import Foundation

/// How often a command has been run from the command palette, and when it was
/// last used. The command palette keeps this so frequently used features float
/// to the top without hiding anything.
public struct CommandUsage: Codable, Equatable, Sendable {
    public var count: Int
    public var lastUsed: Date?

    public init(count: Int = 0, lastUsed: Date? = nil) {
        self.count = count
        self.lastUsed = lastUsed
    }
}

/// The persisted usage table. It is deliberately a small value type rather
/// than a database: the palette has at most a few hundred stable command ids,
/// and this rides along with the rest of the app's preferences.
public struct CommandUsageBook: Codable, Equatable, Sendable {
    public private(set) var entries: [String: CommandUsage]

    public init(entries: [String: CommandUsage] = [:]) {
        self.entries = entries
    }

    public func usage(for id: String) -> CommandUsage {
        entries[id] ?? CommandUsage()
    }

    public mutating func record(_ id: String, at date: Date = Date()) {
        var usage = entries[id] ?? CommandUsage()
        usage.count += 1
        usage.lastUsed = date
        entries[id] = usage
    }

    public mutating func reset() {
        entries = [:]
    }
}

/// One searchable command. The title is what the person sees; detail and
/// keywords make the menu path and alternate names searchable too.
public struct CommandSearchItem: Equatable, Sendable {
    public var id: String
    public var title: String
    public var detail: String
    public var keywords: String

    public init(id: String, title: String, detail: String = "", keywords: String = "") {
        self.id = id
        self.title = title
        self.detail = detail
        self.keywords = keywords
    }
}

public struct CommandSearchResult: Equatable, Sendable {
    public var item: CommandSearchItem
    public var score: Int

    public init(item: CommandSearchItem, score: Int) {
        self.item = item
        self.score = score
    }
}

/// Fuzzy matching and frecency ranking for the command palette.
///
/// Matching is deliberately forgiving: every word in the query must match
/// somewhere, characters may be skipped ("nf" finds "New Folder"), and initials
/// count as a match ("ss" finds "Select All"). Frequency is a tie-breaker
/// rather than a way for an old command to beat a clearly better match.
public enum CommandSearch {
    /// Pre-folded command catalog for fast per-keystroke ranking without
    /// repeating Unicode folding or initials extraction on every keystroke.
    public struct CompiledIndex: Sendable {
        fileprivate struct Entry: Sendable {
            let item: CommandSearchItem
            let title: String
            let titleInitials: String
            let detail: String
            let detailInitials: String
            let keywords: String
            let keywordsInitials: String
        }

        private let entries: [Entry]

        public init(items: [CommandSearchItem]) {
            self.entries = items.map { item in
                let title = CommandSearch.folded(item.title)
                let detail = CommandSearch.folded(item.detail)
                let keywords = CommandSearch.folded(item.keywords)
                return Entry(
                    item: item,
                    title: title,
                    titleInitials: CommandSearch.initials(title),
                    detail: detail,
                    detailInitials: CommandSearch.initials(detail),
                    keywords: keywords,
                    keywordsInitials: CommandSearch.initials(keywords)
                )
            }
        }

        public func rank(query: String, usage: CommandUsageBook = CommandUsageBook()) -> [CommandSearchResult] {
            let tokens = CommandSearch.folded(query).split(whereSeparator: \.isWhitespace).map(String.init)
            var results: [CommandSearchResult] = []
            results.reserveCapacity(entries.count)

            for entry in entries {
                guard let score = CommandSearch.score(tokens: tokens, entry: entry) else {
                    continue
                }
                results.append(CommandSearchResult(item: entry.item, score: score))
            }

            return results.sorted { left, right in
                if left.score != right.score { return left.score > right.score }
                let a = usage.usage(for: left.item.id)
                let b = usage.usage(for: right.item.id)
                if a.count != b.count { return a.count > b.count }
                let aDate = a.lastUsed ?? .distantPast
                let bDate = b.lastUsed ?? .distantPast
                if aDate != bDate { return aDate > bDate }
                return left.item.title.localizedStandardCompare(right.item.title) == .orderedAscending
            }
        }
    }

    public static func rank(_ items: [CommandSearchItem],
                            query: String,
                            usage: CommandUsageBook = CommandUsageBook()) -> [CommandSearchResult] {
        CompiledIndex(items: items).rank(query: query, usage: usage)
    }

    fileprivate static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                     locale: .current)
            .lowercased()
    }

    private static func score(tokens: [String], entry: CompiledIndex.Entry) -> Int? {
        guard !tokens.isEmpty else { return 0 }
        var total = 0
        for token in tokens {
            guard let tokenScore = score(token: token, entry: entry) else {
                return nil
            }
            total += tokenScore
        }
        return total
    }

    private static func score(token: String, entry: CompiledIndex.Entry) -> Int? {
        if let exact = directScore(token, in: entry.title, initials: entry.titleInitials) { return exact }
        if let partial = directScore(token, in: entry.detail, initials: entry.detailInitials) { return partial * 3 / 5 }
        if let partial = directScore(token, in: entry.keywords, initials: entry.keywordsInitials) { return partial * 2 / 5 }
        return nil
    }

    /// Score one query token against one string. A direct match beats a
    /// subsequence match, and a match at the start of a word beats one buried
    /// in the middle.
    private static func directScore(_ token: String, in text: String, initials: String) -> Int? {
        guard !token.isEmpty, !text.isEmpty else { return nil }
        if text == token { return 1200 }
        if text.hasPrefix(token) { return 1000 - min(token.count, 50) }
        if initials.hasPrefix(token) { return 900 }

        if let range = text.range(of: token) {
            return (isWordStart(range.lowerBound, in: text) ? 760 : 620) - min(token.count, 50)
        }

        return subsequenceScore(token, in: text)
    }

    private static func isWordStart(_ index: String.Index, in text: String) -> Bool {
        guard index != text.startIndex else { return true }
        let before = text[text.index(before: index)]
        return !before.isLetter && !before.isNumber
    }

    private static func initials(_ text: String) -> String {
        var result = ""
        var atWordStart = true
        for character in text {
            if character.isLetter || character.isNumber {
                if atWordStart { result.append(character) }
                atWordStart = false
            } else {
                atWordStart = true
            }
        }
        return result
    }

    private static func subsequenceScore(_ token: String, in text: String) -> Int? {
        var score = 300
        var searchStart = text.startIndex
        var previous: String.Index?

        for character in token {
            guard let index = text[searchStart...].firstIndex(of: character) else { return nil }
            score += 8
            if let previous, text.index(after: previous) == index { score += 12 }
            if isWordStart(index, in: text) { score += 18 }
            previous = index
            searchStart = text.index(after: index)
        }
        return score
    }
}
