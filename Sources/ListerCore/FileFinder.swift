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
    /// Where "within days" counts back from. Nil means now.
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

    private static let readKeys = FileItem.resourceKeys.filter { $0 != .localizedTypeDescriptionKey }
    private static let readKeySet = Set(readKeys)

    private struct CompiledExclude {
        enum Rule {
            case regex(NSRegularExpression)
            case pathWild(NSRegularExpression)
            case pathPrefix(exact: String, prefix: String)
            case nameWild(NSRegularExpression)
            case nameExact(String)
        }
        let rules: [Rule]

        init(_ rawRules: [String]) {
            var compiled: [Rule] = []
            for rule in rawRules {
                let text = rule.trimmingCharacters(in: .whitespaces)
                if text.isEmpty { continue }
                if text.hasPrefix("regex:") {
                    let pattern = String(text.dropFirst(6))
                    if let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                        compiled.append(.regex(re))
                    }
                    continue
                }
                var body = text
                var wild = text.contains("*") || text.contains("?")
                if body.hasPrefix("wild:") { body = String(body.dropFirst(5)); wild = true }
                if body.hasPrefix("/") {
                    if wild {
                        if let re = try? NSRegularExpression(pattern: OpusPathPattern.regularExpression(for: body), options: [.caseInsensitive]) {
                            compiled.append(.pathWild(re))
                        }
                    } else {
                        compiled.append(.pathPrefix(exact: body, prefix: body + "/"))
                    }
                } else if wild {
                    if let re = try? NSRegularExpression(pattern: OpusPathPattern.regularExpression(for: body), options: [.caseInsensitive]) {
                        compiled.append(.nameWild(re))
                    }
                } else {
                    compiled.append(.nameExact(body))
                }
            }
            self.rules = compiled
        }

        func matches(_ url: URL) -> Bool {
            guard !rules.isEmpty else { return false }
            let path = url.path
            let name = url.lastPathComponent
            for rule in rules {
                switch rule {
                case .regex(let re):
                    if re.firstMatch(in: path, range: NSRange(path.startIndex..., in: path)) != nil { return true }
                case .pathWild(let re):
                    if re.firstMatch(in: path, range: NSRange(path.startIndex..., in: path)) != nil { return true }
                case .pathPrefix(let exact, let prefix):
                    if path == exact || path.hasPrefix(prefix) { return true }
                case .nameWild(let re):
                    if re.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil { return true }
                case .nameExact(let exact):
                    if name == exact { return true }
                }
            }
            return false
        }
    }

    /// Searches `roots` and returns what matches. `onFound` is called as items
    /// are found so a UI can show them progressively.
    public static func search(roots: [URL],
                              criteria: FindCriteria,
                              isCancelled: () -> Bool = { false },
                              onFound: (FileItem) -> Void = { _ in }) -> [FileItem] {
        var results: [FileItem] = []
        let matcher = Matcher(criteria)
        let exclude = CompiledExclude(criteria.exclude)
        let fileManager = FileManager()
        var options: FileManager.DirectoryEnumerationOptions = []
        if !criteria.includeHidden { options.insert(.skipsHiddenFiles) }
        if !criteria.searchSubfolders { options.insert(.skipsSubdirectoryDescendants) }
        options.insert(.skipsPackageDescendants)

        // Only prefetch the lightweight keys needed to evaluate criteria before
        // paying LaunchServices/xattr costs on matching items.
        var scanKeys: [URLResourceKey] = [.nameKey]
        let needsDir = criteria.kind == .files || criteria.kind == .folders
            || criteria.sizeTest != .ignore || !criteria.text.isEmpty || matcher.needsIsDirectoryForWords
        if needsDir { scanKeys.append(.isDirectoryKey) }
        if criteria.kind == .files { scanKeys.append(.isPackageKey) }
        if criteria.kind == .links {
            scanKeys.append(.isSymbolicLinkKey)
            scanKeys.append(.isAliasFileKey)
        }
        if criteria.dateTest != .ignore { scanKeys.append(.contentModificationDateKey) }
        if criteria.sizeTest != .ignore { scanKeys.append(.fileSizeKey) }
        let scanKeySet = Set(scanKeys)
        let readKeySet = Self.readKeySet

        for root in roots {
            guard let enumerator = fileManager.enumerator(
                at: root, includingPropertiesForKeys: scanKeys,
                options: options, errorHandler: { _, _ in true }) else { continue }
            var finished = false
            while !finished {
                autoreleasepool {
                    for _ in 0..<256 {
                        guard let url = enumerator.nextObject() as? URL else {
                            finished = true
                            return
                        }
                        if isCancelled() {
                            finished = true
                            return
                        }
                        if exclude.matches(url) {
                            enumerator.skipDescendants()
                            continue
                        }
                        guard let scanValues = try? url.resourceValues(forKeys: scanKeySet) else { continue }
                        guard matcher.matchesLight(url: url, values: scanValues, isCancelled: isCancelled) else { continue }
                        guard let fullValues = try? url.resourceValues(forKeys: readKeySet) else { continue }
                        let item = FileItem(url: url, values: fullValues,
                                            kind: DirectoryKindCache.shared.description(for: url, values: fullValues))
                        results.append(item)
                        onFound(item)
                    }
                }
            }
            if isCancelled() { return results }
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
        let exclude = CompiledExclude(criteria.exclude)
        let readKeySet = Self.readKeySet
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
            if !exclude.rules.isEmpty {
                var current = URL(fileURLWithPath: rootPath)
                var excluded = false
                for component in relative {
                    current.appendPathComponent(component)
                    if exclude.matches(current) { excluded = true; break }
                }
                if excluded { continue }
            }
            let url = URL(fileURLWithPath: path)
            guard let values = try? url.resourceValues(forKeys: readKeySet) else { continue }
            let item = FileItem(url: url, values: values,
                                kind: DirectoryKindCache.shared.description(for: url, values: values))
            if matcher.matches(item, isCancelled: isCancelled) { results.append(item) }
        }
        return results
    }

    /// Opus's Exclude syntax: a full path matches itself and its contents,
    /// a plain name matches that name anywhere, and wildcards are auto-detected.
    static func isExcluded(_ url: URL, _ rules: [String]) -> Bool {
        CompiledExclude(rules).matches(url)
    }

    struct Matcher {
        private enum WordToken {
            case literal(String)
            case wildcard(NSRegularExpression)
        }

        let criteria: FindCriteria
        private let trimmedName: String
        private let nameRegex: NSRegularExpression?
        private let wildcardPattern: OpusPathPattern.CompiledPattern?
        private let caseSensitiveWildcards: [NSRegularExpression]
        private let mustWords: [WordToken]
        private let mustNotWords: [WordToken]
        private let anyWords: [WordToken]
        private let wordExtensions: [String]
        private let dateStart1: Date
        private let dateEnd1: Date
        private let dateMinStart: Date
        private let dateMaxEnd: Date
        private let withinStart: Date?
        private let textNeedle: String
        private let asciiNeedleBytes: [UInt8]?

        var needsIsDirectoryForWords: Bool { criteria.nameMode == .anyWord && !wordExtensions.isEmpty }

        init(_ criteria: FindCriteria) {
            self.criteria = criteria
            let query = criteria.name.trimmingCharacters(in: .whitespaces)
            self.trimmedName = query
            let caseOption: NSRegularExpression.Options = criteria.nameCaseSensitive ? [] : [.caseInsensitive]
            nameRegex = criteria.nameMode == .regex && !query.isEmpty
                ? try? NSRegularExpression(pattern: criteria.name, options: caseOption)
                : nil

            if criteria.nameMode == .wildcard && !query.isEmpty {
                let hasWild = query.contains("*") || query.contains("?")
                let pattern = hasWild || !criteria.partialMatch ? query : "*\(query)*"
                if criteria.nameCaseSensitive {
                    wildcardPattern = nil
                    caseSensitiveWildcards = pattern.split(separator: ",").compactMap { part in
                        let glob = part.trimmingCharacters(in: .whitespaces)
                        return try? NSRegularExpression(pattern: OpusPathPattern.regularExpression(for: glob))
                    }
                } else {
                    wildcardPattern = OpusPathPattern.compile(anyOf: pattern)
                    caseSensitiveWildcards = []
                }
            } else {
                wildcardPattern = nil
                caseSensitiveWildcards = []
            }

            func fold(_ text: String) -> String { criteria.nameCaseSensitive ? text : text.lowercased() }
            func makeToken(_ raw: String) -> WordToken {
                let needle = fold(raw)
                if needle.contains("*") || needle.contains("?"),
                   let re = try? NSRegularExpression(pattern: OpusPathPattern.regularExpression(for: "*\(needle)*"), options: [.caseInsensitive]) {
                    return .wildcard(re)
                }
                return .literal(needle)
            }
            var must: [WordToken] = [], mustNot: [WordToken] = [], any: [WordToken] = [], extensions: [String] = []
            for word in criteria.name.split(separator: " ").map(String.init) {
                if word.hasPrefix("+"), word.count > 1 { must.append(makeToken(String(word.dropFirst()))) }
                else if word.hasPrefix("-"), word.count > 1 { mustNot.append(makeToken(String(word.dropFirst()))) }
                else if word.hasPrefix("."), word.count > 1 { extensions.append(fold(String(word.dropFirst()))) }
                else { any.append(makeToken(word)) }
            }
            self.mustWords = must
            self.mustNotWords = mustNot
            self.anyWords = any
            self.wordExtensions = extensions

            let calendar = Calendar.current
            let d1 = calendar.startOfDay(for: criteria.date1)
            let d2 = calendar.startOfDay(for: criteria.date2)
            self.dateStart1 = d1
            self.dateEnd1 = calendar.date(byAdding: .day, value: 1, to: d1) ?? d1.addingTimeInterval(86400)
            let lo = min(d1, d2)
            let hi = max(d1, d2)
            self.dateMinStart = lo
            self.dateMaxEnd = calendar.date(byAdding: .day, value: 1, to: hi) ?? hi.addingTimeInterval(86400)
            self.withinStart = calendar.date(byAdding: .day, value: -criteria.withinDays, to: criteria.referenceDate ?? Date())

            let needle = criteria.textCaseSensitive ? criteria.text : criteria.text.lowercased()
            self.textNeedle = needle
            if !needle.isEmpty && needle.utf8.allSatisfy({ $0 < 0x80 }) {
                self.asciiNeedleBytes = Array(needle.utf8)
            } else {
                self.asciiNeedleBytes = nil
            }
        }

        func matches(_ item: FileItem, isCancelled: () -> Bool) -> Bool {
            matchesFields(
                url: item.url,
                name: item.name,
                extensionName: item.extensionName,
                isDirectory: item.isDirectory,
                isPackage: item.isPackage,
                isSymlink: item.isSymlink,
                isAlias: item.isAlias,
                modified: item.modified,
                size: item.size,
                isCancelled: isCancelled
            )
        }

        func matchesLight(url: URL, values: URLResourceValues, isCancelled: () -> Bool) -> Bool {
            let name = values.name ?? url.lastPathComponent
            let ext: String
            if let dot = name.utf8.lastIndex(of: UInt8(ascii: ".")), dot > name.utf8.startIndex {
                let start = name.utf8.index(after: dot)
                ext = start < name.utf8.endIndex ? String(name[start...]).lowercased() : ""
            } else {
                ext = ""
            }
            return matchesFields(
                url: url,
                name: name,
                extensionName: ext,
                isDirectory: values.isDirectory ?? false,
                isPackage: values.isPackage ?? false,
                isSymlink: values.isSymbolicLink ?? false,
                isAlias: values.isAliasFile ?? false,
                modified: values.contentModificationDate,
                size: Int64(values.fileSize ?? 0),
                isCancelled: isCancelled
            )
        }

        private func matchesFields(url: URL, name: String, extensionName: String,
                                   isDirectory: Bool, isPackage: Bool, isSymlink: Bool, isAlias: Bool,
                                   modified: Date?, size: Int64, isCancelled: () -> Bool) -> Bool {
            switch criteria.kind {
            case .all: break
            case .files: if isDirectory && !isPackage { return false }
            case .folders: if !isDirectory { return false }
            case .links: if !isSymlink && !isAlias { return false }
            }
            guard matchesName(name, extensionName: extensionName, isDirectory: isDirectory) else { return false }
            guard matchesDate(modified) else { return false }
            guard matchesSize(size, isDirectory: isDirectory) else { return false }
            if !criteria.text.isEmpty {
                if isDirectory { return false }
                return contains(in: url, isCancelled: isCancelled)
            }
            return true
        }

        private func fold(_ text: String) -> String {
            criteria.nameCaseSensitive ? text : text.lowercased()
        }

        private func matchesName(_ itemName: String, extensionName: String, isDirectory: Bool) -> Bool {
            guard !trimmedName.isEmpty else { return true }
            switch criteria.nameMode {
            case .regex:
                guard let nameRegex else { return false }
                return nameRegex.firstMatch(in: itemName, range: NSRange(itemName.startIndex..., in: itemName)) != nil
            case .wildcard:
                if let wildcardPattern {
                    return wildcardPattern.matches(itemName)
                }
                let range = NSRange(itemName.startIndex..., in: itemName)
                return caseSensitiveWildcards.contains { $0.firstMatch(in: itemName, range: range) != nil }
            case .anyWord:
                return matchesWords(itemName, extensionName: extensionName, isDirectory: isDirectory)
            }
        }

        /// Any Word mode, per the Simple Find page: `+` words must match, `-`
        /// words must not, plain words need at least one match, and given
        /// extensions exclude folders and must match (partially, `.jp` → `.jpg`).
        private func matchesWords(_ itemName: String, extensionName: String, isDirectory: Bool) -> Bool {
            if !wordExtensions.isEmpty {
                if isDirectory { return false }
                let ext = fold(extensionName)
                guard wordExtensions.contains(where: { ext.hasPrefix($0) }) else { return false }
            }
            let name = fold(itemName)
            var splitWords: [Substring]?
            func hit(_ token: WordToken) -> Bool {
                switch token {
                case .wildcard(let re):
                    return re.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil
                case .literal(let needle):
                    if criteria.partialMatch { return name.contains(needle) }
                    if name == needle { return true }
                    if splitWords == nil {
                        splitWords = name.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
                    }
                    return splitWords!.contains { $0 == needle }
                }
            }
            if !mustWords.allSatisfy(hit) { return false }
            if mustNotWords.contains(where: hit) { return false }
            if !anyWords.isEmpty && !anyWords.contains(where: hit) { return false }
            return true
        }

        private func matchesDate(_ modified: Date?) -> Bool {
            guard criteria.dateTest != .ignore else { return true }
            guard let modified else { return false }
            switch criteria.dateTest {
            case .ignore: return true
            case .on: return modified >= dateStart1 && modified < dateEnd1
            case .before: return modified < dateStart1
            case .after: return modified >= dateEnd1
            case .between: return modified >= dateMinStart && modified < dateMaxEnd
            case .notBetween: return modified < dateMinStart || modified >= dateMaxEnd
            case .withinDays:
                guard let withinStart else { return false }
                return modified >= withinStart
            }
        }

        private func matchesSize(_ size: Int64, isDirectory: Bool) -> Bool {
            guard criteria.sizeTest != .ignore else { return true }
            if isDirectory { return false }
            let kb = (size + 512) / 1024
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
        private func contains(in url: URL, isCancelled: () -> Bool) -> Bool {
            guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
            defer { try? handle.close() }
            if let needleBytes = asciiNeedleBytes {
                return containsASCII(needleBytes, caseSensitive: criteria.textCaseSensitive, handle: handle, isCancelled: isCancelled)
            }
            let needle = textNeedle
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

        private func containsASCII(_ needle: [UInt8], caseSensitive: Bool, handle: FileHandle, isCancelled: () -> Bool) -> Bool {
            let nCount = needle.count
            guard nCount > 0 else { return true }
            var tail: [UInt8] = []
            while !isCancelled() {
                guard let chunk = try? handle.read(upToCount: 1 << 20), !chunk.isEmpty else { return false }
                let found: Bool? = chunk.withUnsafeBytes { raw -> Bool? in
                    let bytes = raw.bindMemory(to: UInt8.self)
                    let count = bytes.count
                    for i in 0..<count where bytes[i] == 0 { return nil }
                    // Check boundary spanning tail + start of chunk
                    if !tail.isEmpty {
                        let boundaryCount = tail.count + min(nCount - 1, count)
                        if boundaryCount >= nCount {
                            var boundary = tail
                            boundary.append(contentsOf: bytes[0..<min(nCount - 1, count)])
                            if Self.bufferContains(boundary, needle: needle, caseSensitive: caseSensitive) { return true }
                        }
                    }
                    if Self.bufferContains(bytes, needle: needle, caseSensitive: caseSensitive) { return true }
                    return false
                }
                guard let found else { return false } // NUL byte -> binary
                if found { return true }
                let keep = min(nCount - 1, chunk.count)
                if keep > 0 {
                    tail = Array(chunk.suffix(keep))
                } else {
                    tail.removeAll(keepingCapacity: true)
                }
            }
            return false
        }

        private static func bufferContains<C: RandomAccessCollection>(_ hay: C, needle: [UInt8], caseSensitive: Bool) -> Bool where C.Element == UInt8, C.Index == Int {
            let hCount = hay.count
            let nCount = needle.count
            guard hCount >= nCount else { return false }
            let first = needle[0]
            let limit = hCount - nCount
            if caseSensitive {
                var i = 0
                while i <= limit {
                    if hay[i] == first {
                        var j = 1
                        while j < nCount && hay[i + j] == needle[j] { j += 1 }
                        if j == nCount { return true }
                    }
                    i += 1
                }
            } else {
                let firstUpper = (first >= 97 && first <= 122) ? first - 32 : first
                var i = 0
                while i <= limit {
                    let b = hay[i]
                    if b == first || b == firstUpper {
                        var j = 1
                        while j < nCount {
                            let hb = hay[i + j]
                            let lower = (hb >= 65 && hb <= 90) ? hb + 32 : hb
                            if lower != needle[j] { break }
                            j += 1
                        }
                        if j == nCount { return true }
                    }
                    i += 1
                }
            }
            return false
        }
    }
}
