import Foundation

/// The criteria of Opus's Simple Find mode (`Find Files`).
///
/// Every criterion that is set must match, as on the manual's Simple Find page.
/// The Time criterion and file type groups are not implemented yet.
public struct FindCriteria: Equatable, Sendable {
    public enum NameMode: Sendable { case wildcard, regex, anyWord }
    public enum Kind: Sendable { case all, files, folders, links }
    public enum Comparison: Sendable {
        case ignore, equals, lessThan, greaterThan, between, notBetween, plusMinus25, plusMinus50
    }
    public enum DateTest: Sendable {
        case ignore, on, before, after, between, notBetween, withinDays
    }

    public var name = ""
    public var nameMode: NameMode = .wildcard
    public var nameCaseSensitive = false
    public var partialMatch = false
    public var text = ""
    public var textCaseSensitive = false
    public var kind: Kind = .all

    public var dateTest: DateTest = .ignore
    public var date1 = Date()
    public var date2 = Date()
    public var withinDays = 7
    /// The moment "within days" counts back from. Nil means the current time;
    /// checks set it so the boundary does not depend on the clock.
    public var referenceDate: Date?

    /// Sizes are in KB, rounded to the nearest KB when compared, per the manual.
    public var sizeTest: Comparison = .ignore
    public var size1: Int64 = 0
    public var size2: Int64 = 0

    public var searchSubfolders = true
    public var includeHidden = false
    /// Names, paths or wildcards to leave out, in Opus's Exclude syntax.
    public var exclude: [String] = []

    public init() {}

    public var isEmpty: Bool {
        name.isEmpty && text.isEmpty && kind == .all && dateTest == .ignore && sizeTest == .ignore
    }
}

public enum FileFinder {

    /// Searches `roots` and returns what matches. `onFound` is called as items
    /// are found so a UI can show them progressively.
    public static func search(roots: [URL],
                              criteria: FindCriteria,
                              isCancelled: () -> Bool = { false },
                              onFound: (FileItem) -> Void = { _ in }) -> [FileItem] {
        var results: [FileItem] = []
        let matcher = Matcher(criteria)
        let fileManager = FileManager()
        var options: FileManager.DirectoryEnumerationOptions = []
        if !criteria.includeHidden { options.insert(.skipsHiddenFiles) }
        if !criteria.searchSubfolders { options.insert(.skipsSubdirectoryDescendants) }
        options.insert(.skipsPackageDescendants)

        for root in roots {
            guard let enumerator = fileManager.enumerator(
                at: root, includingPropertiesForKeys: FileItem.resourceKeys,
                options: options, errorHandler: { _, _ in true }) else { continue }
            for case let url as URL in enumerator {
                if isCancelled() { return results }
                if isExcluded(url, criteria.exclude) {
                    enumerator.skipDescendants()
                    continue
                }
                guard let values = try? url.resourceValues(forKeys: Set(FileItem.resourceKeys)) else { continue }
                let item = FileItem(url: url, values: values)
                if matcher.matches(item, isCancelled: isCancelled) {
                    results.append(item)
                    onFound(item)
                }
            }
        }
        return results
    }

    /// Refine: the same test applied to a previous result set.
    public static func refine(_ items: [FileItem], criteria: FindCriteria,
                              isCancelled: () -> Bool = { false }) -> [FileItem] {
        let matcher = Matcher(criteria)
        return items.filter { !isCancelled() && matcher.matches($0, isCancelled: isCancelled) }
    }

    // MARK: Spotlight

    /// The Spotlight query that narrows a search to likely candidates. Spotlight
    /// only does the coarse part (name pattern, file contents); the results are
    /// then checked with `spotlightFilter` so every other criterion still applies.
    public static func spotlightPredicate(for criteria: FindCriteria) -> NSPredicate {
        var parts: [NSPredicate] = []
        let name = criteria.name.trimmingCharacters(in: .whitespaces)
        let flags = criteria.nameCaseSensitive ? "" : "[c]"
        // NSMetadataQuery throws on an AND/OR with a single subpredicate.
        func all(_ list: [NSPredicate]) -> NSPredicate {
            list.count == 1 ? list[0] : NSCompoundPredicate(andPredicateWithSubpredicates: list)
        }
        func any(_ list: [NSPredicate]) -> NSPredicate {
            list.count == 1 ? list[0] : NSCompoundPredicate(orPredicateWithSubpredicates: list)
        }
        func like(_ pattern: String) -> NSPredicate {
            NSPredicate(format: "kMDItemFSName LIKE\(flags) %@", pattern)
        }
        if !name.isEmpty {
            switch criteria.nameMode {
            case .wildcard:
                let globs = name.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                let patterns = globs.map { glob -> String in
                    let wild = glob.contains("*") || glob.contains("?")
                    return wild || !criteria.partialMatch ? glob : "*\(glob)*"
                }
                if !patterns.isEmpty { parts.append(any(patterns.map(like))) }
            case .anyWord:
                let words = name.split(separator: " ").map(String.init)
                let must = words.filter { $0.hasPrefix("+") && $0.count > 1 }.map { String($0.dropFirst()) }
                let plain = words.filter { !"+-.".contains($0.first ?? " ") }
                if !must.isEmpty {
                    parts.append(all(must.map { like("*\($0)*") }))
                } else if !plain.isEmpty {
                    parts.append(any(plain.map { like("*\($0)*") }))
                }
            case .regex:
                break
            }
        }
        if !criteria.text.isEmpty {
            let op = criteria.textCaseSensitive ? "CONTAINS" : "CONTAINS[c]"
            parts.append(NSPredicate(format: "kMDItemTextContent \(op) %@", criteria.text))
        }
        if parts.isEmpty { return NSPredicate(format: "kMDItemFSName LIKE %@", "*") }
        return all(parts)
    }

    /// Turns Spotlight's paths into results: keeps those under `root` that the
    /// subfolder, hidden and exclude options allow, then applies the rest of
    /// the criteria. File contents are left to Spotlight, which also reads
    /// formats such as PDF that a plain-text scan cannot.
    public static func spotlightFilter(paths: [String], root: URL, criteria: FindCriteria,
                                       isCancelled: () -> Bool = { false }) -> [FileItem] {
        var local = criteria
        local.text = ""
        let matcher = Matcher(local)
        let rootPath = root.standardizedFileURL.path
        let prefix = rootPath == "/" ? "/" : rootPath + "/"
        var results: [FileItem] = []
        for path in paths {
            if isCancelled() { break }
            guard path.hasPrefix(prefix) else { continue }
            let relative = path.dropFirst(prefix.count).split(separator: "/").map(String.init)
            if relative.isEmpty { continue }
            if !criteria.searchSubfolders && relative.count > 1 { continue }
            if !criteria.includeHidden && relative.contains(where: { $0.hasPrefix(".") }) { continue }
            if !criteria.exclude.isEmpty {
                var current = URL(fileURLWithPath: rootPath)
                var excluded = false
                for component in relative {
                    current.appendPathComponent(component)
                    if isExcluded(current, criteria.exclude) { excluded = true; break }
                }
                if excluded { continue }
            }
            let url = URL(fileURLWithPath: path)
            guard let values = try? url.resourceValues(forKeys: Set(FileItem.resourceKeys)) else { continue }
            let item = FileItem(url: url, values: values)
            if matcher.matches(item, isCancelled: isCancelled) { results.append(item) }
        }
        return results
    }

    /// Opus's Exclude syntax: a full path matches itself and its contents,
    /// a plain name matches that name anywhere, and wildcards are auto-detected.
    static func isExcluded(_ url: URL, _ rules: [String]) -> Bool {
        guard !rules.isEmpty else { return false }
        let path = url.path
        let name = url.lastPathComponent
        for rule in rules {
            let text = rule.trimmingCharacters(in: .whitespaces)
            if text.isEmpty { continue }
            if text.hasPrefix("regex:") {
                let pattern = String(text.dropFirst(6))
                if let expression = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
                   expression.firstMatch(in: path, range: NSRange(path.startIndex..., in: path)) != nil { return true }
                continue
            }
            var body = text
            var wild = text.contains("*") || text.contains("?")
            if body.hasPrefix("wild:") { body = String(body.dropFirst(5)); wild = true }
            if body.hasPrefix("/") {
                if wild {
                    if OpusPathPattern.matches(path, glob: body) { return true }
                } else if path == body || path.hasPrefix(body + "/") {
                    return true
                }
            } else if wild {
                if OpusPathPattern.matches(name, glob: body) { return true }
            } else if name == body {
                return true
            }
        }
        return false
    }

    struct Matcher {
        let criteria: FindCriteria
        private let nameRegex: NSRegularExpression?
        private let words: (must: [String], mustNot: [String], any: [String], extensions: [String])

        init(_ criteria: FindCriteria) {
            self.criteria = criteria
            let caseOption: NSRegularExpression.Options = criteria.nameCaseSensitive ? [] : [.caseInsensitive]
            nameRegex = criteria.nameMode == .regex && !criteria.name.isEmpty
                ? try? NSRegularExpression(pattern: criteria.name, options: caseOption)
                : nil
            var must: [String] = [], mustNot: [String] = [], any: [String] = [], extensions: [String] = []
            for word in criteria.name.split(separator: " ").map(String.init) {
                if word.hasPrefix("+"), word.count > 1 { must.append(String(word.dropFirst())) }
                else if word.hasPrefix("-"), word.count > 1 { mustNot.append(String(word.dropFirst())) }
                else if word.hasPrefix("."), word.count > 1 { extensions.append(String(word.dropFirst())) }
                else { any.append(word) }
            }
            words = (must, mustNot, any, extensions)
        }

        func matches(_ item: FileItem, isCancelled: () -> Bool) -> Bool {
            switch criteria.kind {
            case .all: break
            case .files: if item.isDirectory && !item.isPackage { return false }
            case .folders: if !item.isDirectory { return false }
            case .links: if !item.isSymlink && !item.isAlias { return false }
            }
            guard matchesName(item) else { return false }
            guard matchesDate(item) else { return false }
            guard matchesSize(item) else { return false }
            if !criteria.text.isEmpty {
                if item.isDirectory { return false }
                return contains(text: criteria.text, in: item.url, isCancelled: isCancelled)
            }
            return true
        }

        private func fold(_ text: String) -> String {
            criteria.nameCaseSensitive ? text : text.lowercased()
        }

        private func matchesName(_ item: FileItem) -> Bool {
            let query = criteria.name.trimmingCharacters(in: .whitespaces)
            guard !query.isEmpty else { return true }
            switch criteria.nameMode {
            case .regex:
                guard let nameRegex else { return false }
                return nameRegex.firstMatch(in: item.name, range: NSRange(item.name.startIndex..., in: item.name)) != nil
            case .wildcard:
                let hasWild = query.contains("*") || query.contains("?")
                let pattern = hasWild || !criteria.partialMatch ? query : "*\(query)*"
                guard criteria.nameCaseSensitive else { return OpusPathPattern.matches(item.name, anyOf: pattern) }
                return caseSensitiveGlob(item.name, pattern)
            case .anyWord:
                return matchesWords(item)
            }
        }

        private func caseSensitiveGlob(_ name: String, _ list: String) -> Bool {
            list.split(separator: ",").contains { part in
                let glob = part.trimmingCharacters(in: .whitespaces)
                guard let expression = try? NSRegularExpression(pattern: OpusPathPattern.regularExpression(for: glob)) else { return false }
                return expression.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil
            }
        }

        /// Any Word mode, per the Simple Find page: `+` words must match, `-`
        /// words must not, plain words need at least one match, and given
        /// extensions exclude folders and must match (partially, `.jp` → `.jpg`).
        private func matchesWords(_ item: FileItem) -> Bool {
            let name = fold(item.name)
            func hit(_ word: String) -> Bool {
                let needle = fold(word)
                if needle.contains("*") || needle.contains("?") {
                    return OpusPathPattern.matches(name, glob: "*\(needle)*")
                }
                if criteria.partialMatch { return name.contains(needle) }
                return name.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).contains { $0 == Substring(needle) }
                    || name == needle
            }
            if !words.extensions.isEmpty {
                if item.isDirectory { return false }
                let ext = fold(item.extensionName)
                guard words.extensions.contains(where: { ext.hasPrefix(fold($0)) }) else { return false }
            }
            if !words.must.allSatisfy(hit) { return false }
            if words.mustNot.contains(where: hit) { return false }
            if !words.any.isEmpty && !words.any.contains(where: hit) { return false }
            return true
        }

        private func matchesDate(_ item: FileItem) -> Bool {
            guard criteria.dateTest != .ignore else { return true }
            guard let modified = item.modified else { return false }
            let calendar = Calendar.current
            let day = calendar.startOfDay(for: modified)
            let d1 = calendar.startOfDay(for: criteria.date1)
            let d2 = calendar.startOfDay(for: criteria.date2)
            switch criteria.dateTest {
            case .ignore: return true
            case .on: return day == d1
            case .before: return day < d1
            case .after: return day > d1
            case .between: return day >= min(d1, d2) && day <= max(d1, d2)
            case .notBetween: return day < min(d1, d2) || day > max(d1, d2)
            case .withinDays:
                guard let start = calendar.date(byAdding: .day, value: -criteria.withinDays, to: criteria.referenceDate ?? Date()) else { return false }
                return modified >= start
            }
        }

        private func matchesSize(_ item: FileItem) -> Bool {
            guard criteria.sizeTest != .ignore else { return true }
            if item.isDirectory { return false }
            let kb = (item.size + 512) / 1024
            let a = criteria.size1, b = criteria.size2
            switch criteria.sizeTest {
            case .ignore: return true
            case .equals: return kb == a
            case .lessThan: return kb < a
            case .greaterThan: return kb > a
            case .between: return kb >= min(a, b) && kb <= max(a, b)
            case .notBetween: return kb < min(a, b) || kb > max(a, b)
            case .plusMinus25: return Double(kb) >= Double(a) * 0.75 && Double(kb) <= Double(a) * 1.25
            case .plusMinus50: return Double(kb) >= Double(a) * 0.5 && Double(kb) <= Double(a) * 1.5
            }
        }

        /// Plain-text search, read in chunks so large files do not load whole.
        private func contains(text: String, in url: URL, isCancelled: () -> Bool) -> Bool {
            guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
            defer { try? handle.close() }
            let needle = criteria.textCaseSensitive ? text : text.lowercased()
            let needleBytes = needle.utf8.count
            var carry = ""
            while !isCancelled() {
                guard let chunk = try? handle.read(upToCount: 1 << 20), !chunk.isEmpty else { return false }
                if chunk.contains(0) { return false }
                let decoded = String(decoding: chunk, as: UTF8.self)
                let haystack = carry + (criteria.textCaseSensitive ? decoded : decoded.lowercased())
                if haystack.contains(needle) { return true }
                carry = String(haystack.suffix(max(needleBytes, 1)))
            }
            return false
        }
    }
}
