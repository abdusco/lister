import Foundation

/// A decoded Opus `Select` command: the arguments the manual documents under
/// Select that can be worked out from a listing alone.
///
/// Per the manual, items that match are selected and items that do not are
/// left alone, unless `DESELECT` flips that or `DESELECTNOMATCH` deselects the
/// rest.
public struct SelectRequest: Equatable, Sendable {

    public enum Scope: Equatable, Sendable { case any, files, dirs }
    public enum Extreme: Equatable, Sendable { case oldest, newest }
    public enum SizeExtreme: Equatable, Sendable { case smallest, largest }

    public struct DateSpec: Equatable, Sendable {
        public var from: Date?
        public var to: Date?
        /// `HH:MM` alone: matches that time of day on any date.
        public var minuteOfDay: Int?
        public var extreme: Extreme?
        public var useCreated = false
        public var useBoth = false
        public var next = false
    }

    public struct SizeSpec: Equatable, Sendable {
        public var from: Int64?
        public var to: Int64?
        public var extreme: SizeExtreme?
    }

    public enum Relation: Equatable, Sendable { case selected, matching, notMatching }

    public var pattern: String?
    public var exact = false
    public var regexp = false
    public var caseSensitive = false
    public var scope: Scope = .any
    public var deselect = false
    public var deselectNoMatch = false
    public var deselectOtherType = false
    public var date: DateSpec?
    public var size: SizeSpec?
    public var range: String?
    public var similar = false
    public var trueExtension = false
    public var similarBase = false
    /// `SOURCETODEST` / `DESTTOSOURCE`: which items of the target match names in
    /// the other pane, optionally ignoring extensions.
    public var relation: Relation?
    public var relationIgnoresExtension = false

    public init() {}

    /// True when something other than the listing's own items is needed.
    public var needsOtherPane: Bool { relation != nil }

    // MARK: Decoding

    static let valueKeywords: Set<String> = ["DATE", "SIZE", "RANGE", "TYPE", "PATH"]

    /// Reads the arguments of a `Select` command. A value keyword written
    /// without `=` (the manual's `DATE ">5 days"`) takes the next token.
    public static func decode(_ command: OpusCommandLanguage.Command, now: Date = Date()) -> SelectRequest {
        var request = SelectRequest()
        var positional: [String] = []
        var index = 0
        let arguments = command.arguments
        func rest(_ text: String) -> [String] { text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } }

        while index < arguments.count {
            let argument = arguments[index]
            index += 1
            guard let keyword = argument.keyword else {
                positional.append(argument.value)
                continue
            }
            var value = argument.value
            if value.isEmpty, valueKeywords.contains(keyword),
               index < arguments.count, arguments[index].keyword == nil {
                value = arguments[index].value
                index += 1
            }
            switch keyword {
            case "PATTERN": request.pattern = value
            case "EXACT": request.exact = true
            case "REGEXP": request.regexp = true
            case "CASE": request.caseSensitive = true
            case "ALLDIRS": request.scope = .dirs
            case "ALLFILES": request.scope = .files
            case "DESELECT": request.deselect = true
            case "DESELECTNOMATCH": request.deselectNoMatch = true
            case "DESELECTOTHERTYPE": request.deselectOtherType = true
            case "TYPE":
                if value.lowercased() == "files" { request.scope = .files }
                else if value.lowercased() == "dirs" { request.scope = .dirs }
            case "RANGE": request.range = value
            case "SIMILAR":
                request.similar = true
                request.trueExtension = rest(value).contains { $0.lowercased() == "trueext" }
            case "SIMILARBASE": request.similarBase = true
            case "SOURCETODEST", "DESTTOSOURCE":
                let options = rest(value).map { $0.lowercased() }
                request.relation = options.contains("notin") ? .notMatching : options.contains("in") ? .matching : .selected
                request.relationIgnoresExtension = options.contains("noext")
            case "SIZE": request.size = parseSize(value)
            case "DATE": request.date = parseDate(value, now: now)
            default: break
            }
        }
        if request.pattern == nil, let first = positional.first { request.pattern = first }
        return request
    }

    // MARK: Sizes

    static func parseSize(_ text: String) -> SizeSpec? {
        let value = text.trimmingCharacters(in: .whitespaces).lowercased()
        var spec = SizeSpec()
        if value == "largest" { spec.extreme = .largest; return spec }
        if value == "smallest" { spec.extreme = .smallest; return spec }
        if let range = value.range(of: "..") {
            guard let low = bytes(String(value[..<range.lowerBound])),
                  let high = bytes(String(value[range.upperBound...])) else { return nil }
            spec.from = low; spec.to = high
            return spec
        }
        if value.hasPrefix(">") {
            guard let n = bytes(String(value.dropFirst())) else { return nil }
            spec.from = n + 1
            return spec
        }
        if value.hasPrefix("<") {
            guard let n = bytes(String(value.dropFirst())) else { return nil }
            spec.to = n - 1
            return spec
        }
        guard let n = bytes(value) else { return nil }
        spec.from = n; spec.to = n
        return spec
    }

    static func bytes(_ text: String) -> Int64? {
        let value = text.trimmingCharacters(in: .whitespaces)
        for (suffix, factor) in [("gb", 1 << 30), ("mb", 1 << 20), ("kb", 1 << 10)] as [(String, Int64)] where value.hasSuffix(suffix) {
            guard let n = Double(value.dropLast(2).trimmingCharacters(in: .whitespaces)) else { return nil }
            return Int64(n * Double(factor))
        }
        return Int64(value)
    }

    // MARK: Dates

    static func parseDate(_ text: String, now: Date) -> DateSpec? {
        var spec = DateSpec()
        var dateText: String?
        for part in text.split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            switch part.lowercased() {
            case "created": spec.useCreated = true
            case "both": spec.useBoth = true
            case "next": spec.next = true
            case "newest": spec.extreme = .newest
            case "oldest": spec.extreme = .oldest
            default: dateText = part
            }
        }
        guard let dateText else { return spec.extreme == nil ? nil : spec }

        if let range = dateText.range(of: "..") {
            guard let first = moment(String(dateText[..<range.lowerBound])),
                  let second = moment(String(dateText[range.upperBound...])) else { return nil }
            spec.from = first.start
            spec.to = second.end
            return spec
        }
        if dateText.hasPrefix(">") || dateText.hasPrefix("<") {
            let newer = dateText.hasPrefix(">")
            let body = String(dateText.dropFirst()).trimmingCharacters(in: .whitespaces)
            if let age = ageSeconds(body) {
                // The manual's example: `DATE ">5 days"` selects files older
                // than five days, so for ages `>` means "longer ago".
                let cutoff = now.addingTimeInterval(-age)
                if newer { spec.to = cutoff } else { spec.from = cutoff }
                return spec
            }
            guard let point = moment(body) else { return nil }
            if newer { spec.from = point.end } else { spec.to = point.start.addingTimeInterval(-0.001) }
            return spec
        }
        if let point = moment(dateText) {
            if point.timeOnly {
                spec.minuteOfDay = point.minuteOfDay
            } else {
                spec.from = point.start
                spec.to = point.end.addingTimeInterval(-0.001)
            }
            return spec
        }
        return nil
    }

    struct Moment { var start: Date; var end: Date; var timeOnly = false; var minuteOfDay = 0 }

    static func moment(_ text: String) -> Moment? {
        let value = text.trimmingCharacters(in: .whitespaces)
        let calendar = Calendar.current
        let parts = value.split(separator: " ").map(String.init)

        func day(_ s: String) -> Date? {
            let f = DateFormatter()
            f.calendar = calendar
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy-MM-dd"
            return f.date(from: s)
        }
        func time(_ s: String) -> Int? {
            let bits = s.split(separator: ":")
            guard bits.count >= 2, let h = Int(bits[0]), let m = Int(bits[1]), (0..<24).contains(h), (0..<60).contains(m) else { return nil }
            return h * 60 + m
        }

        if parts.count == 2, let d = day(parts[0]), let t = time(parts[1]),
           let start = calendar.date(byAdding: .minute, value: t, to: d) {
            return Moment(start: start, end: start.addingTimeInterval(60))
        }
        if parts.count == 1, let d = day(parts[0]), let next = calendar.date(byAdding: .day, value: 1, to: d) {
            return Moment(start: d, end: next)
        }
        if parts.count == 1, let t = time(parts[0]) {
            return Moment(start: Date.distantPast, end: Date.distantFuture, timeOnly: true, minuteOfDay: t)
        }
        return nil
    }

    static func ageSeconds(_ text: String) -> TimeInterval? {
        let bits = text.split(separator: " ").map(String.init)
        guard bits.count == 2, let n = Double(bits[0]) else { return nil }
        let unit = bits[1].lowercased().hasSuffix("s") ? String(bits[1].lowercased().dropLast()) : bits[1].lowercased()
        let seconds: [String: Double] = ["second": 1, "minute": 60, "hour": 3600, "day": 86400,
                                         "week": 604_800, "month": 2_592_000, "year": 31_536_000]
        return seconds[unit].map { $0 * n }
    }
}

public struct SelectContext {
    public var items: [FileItem]
    public var selection: IndexSet
    /// For `SOURCETODEST` / `DESTTOSOURCE`: names in the other pane, and the
    /// ones of them that are selected.
    public var referenceNames: [String] = []
    public var referenceSelectedNames: [String] = []
    public var now = Date()

    public init(items: [FileItem], selection: IndexSet) {
        self.items = items
        self.selection = selection
    }
}

public enum SelectEngine {

    /// The selection after applying `request`.
    public static func apply(_ request: SelectRequest, to context: SelectContext) -> IndexSet {
        let items = context.items
        let all = IndexSet(integersIn: 0..<items.count)
        var candidates = all

        // Everything that narrows the candidates: all of it must hold.
        if let pattern = request.pattern, !pattern.isEmpty {
            candidates = candidates.intersection(matchingPattern(request, pattern, items))
        }
        switch request.scope {
        case .any: break
        case .files: candidates = candidates.filter { !items[$0].isDirectory }.asIndexSet
        case .dirs: candidates = candidates.filter { items[$0].isDirectory }.asIndexSet
        }
        if let range = request.range {
            candidates = candidates.intersection(FindAsYouType.range(range, count: items.count, focus: 0))
        }
        if let size = request.size { candidates = candidates.filter { matches(size, items[$0], in: items, within: candidates) }.asIndexSet }
        if let date = request.date { candidates = applyDate(date, items, candidates, context) }
        if request.similar { candidates = candidates.intersection(similar(request, context)) }
        if request.similarBase { candidates = candidates.intersection(similarBase(context)) }
        if let relation = request.relation { candidates = candidates.intersection(related(request, relation, context)) }

        var result = request.deselect ? context.selection.subtracting(candidates) : context.selection.union(candidates)
        if request.deselectNoMatch { result = result.subtracting(all.subtracting(candidates)) }
        if request.deselectOtherType, request.scope != .any {
            let other = all.filter { (items[$0].isDirectory) != (request.scope == .dirs) }
            result.subtract(IndexSet(other))
        }
        return result
    }

    // MARK: Criteria

    private static func matchingPattern(_ request: SelectRequest, _ pattern: String, _ items: [FileItem]) -> IndexSet {
        if request.regexp {
            let options: NSRegularExpression.Options = request.caseSensitive ? [] : [.caseInsensitive]
            guard let expression = try? NSRegularExpression(pattern: pattern, options: options) else { return IndexSet() }
            return IndexSet(items.indices.filter { index in
                let name = items[index].name
                return expression.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil
            })
        }
        if request.exact {
            return IndexSet(items.indices.filter {
                request.caseSensitive ? items[$0].name == pattern : items[$0].name.caseInsensitiveCompare(pattern) == .orderedSame
            })
        }
        if request.caseSensitive {
            return IndexSet(items.indices.filter { index in
                pattern.split(separator: ",").contains { glob in
                    guard let expression = try? NSRegularExpression(
                        pattern: OpusPathPattern.regularExpression(for: glob.trimmingCharacters(in: .whitespaces))) else { return false }
                    let name = items[index].name
                    return expression.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil
                }
            })
        }
        return SelectionPattern.matches(items.map(\.name), pattern: pattern)
    }

    private static func matches(_ size: SelectRequest.SizeSpec, _ item: FileItem, in items: [FileItem], within: IndexSet) -> Bool {
        if item.isDirectory { return false }
        if let extreme = size.extreme {
            let files = within.map { items[$0] }.filter { !$0.isDirectory }
            guard let target = extreme == .largest ? files.map(\.size).max() : files.map(\.size).min() else { return false }
            return item.size == target
        }
        if let from = size.from, item.size < from { return false }
        if let to = size.to, item.size > to { return false }
        return true
    }

    private static func applyDate(_ spec: SelectRequest.DateSpec, _ items: [FileItem], _ candidates: IndexSet,
                                  _ context: SelectContext) -> IndexSet {
        func stamps(_ item: FileItem) -> [Date] {
            if spec.useBoth { return [item.modified, item.created].compactMap { $0 } }
            return [spec.useCreated ? item.created : item.modified].compactMap { $0 }
        }
        if let extreme = spec.extreme {
            let ranked = candidates.compactMap { index -> (Int, Date)? in
                guard let date = stamps(items[index]).first else { return nil }
                return (index, date)
            }.sorted { extreme == .newest ? $0.1 > $1.1 : $0.1 < $1.1 }
            // With `next`, each run takes the one after what is selected.
            var pick = 0
            if spec.next {
                while pick < ranked.count, context.selection.contains(ranked[pick].0) { pick += 1 }
            }
            guard pick < ranked.count else { return IndexSet() }
            return IndexSet(integer: ranked[pick].0)
        }
        return IndexSet(candidates.filter { index in
            stamps(items[index]).contains { date in
                if let minute = spec.minuteOfDay {
                    let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                    return (parts.hour ?? 0) * 60 + (parts.minute ?? 0) == minute
                }
                if let from = spec.from, date < from { return false }
                if let to = spec.to, date > to { return false }
                return true
            }
        })
    }

    /// The extension compared by `SIMILAR`. Extensions here are always the last
    /// dot-separated part, which is what `trueext` asks for, so the option
    /// changes nothing.
    private static func key(_ item: FileItem, trueExtension: Bool) -> String {
        item.extensionKey
    }

    private static func similar(_ request: SelectRequest, _ context: SelectContext) -> IndexSet {
        let items = context.items
        let wanted = Set(context.selection.map { key(items[$0], trueExtension: request.trueExtension).lowercased() })
        return IndexSet(items.indices.filter { !items[$0].isDirectory && wanted.contains(key(items[$0], trueExtension: request.trueExtension).lowercased()) })
    }

    private static func baseName(_ item: FileItem) -> String {
        item.isDirectory ? item.name : (item.name as NSString).deletingPathExtension
    }

    private static func similarBase(_ context: SelectContext) -> IndexSet {
        let items = context.items
        let wanted = Set(context.selection.map { baseName(items[$0]).lowercased() })
        return IndexSet(items.indices.filter { wanted.contains(baseName(items[$0]).lowercased()) })
    }

    private static func related(_ request: SelectRequest, _ relation: SelectRequest.Relation, _ context: SelectContext) -> IndexSet {
        func fold(_ name: String) -> String {
            (request.relationIgnoresExtension ? (name as NSString).deletingPathExtension : name).lowercased()
        }
        let reference = Set((relation == .selected ? context.referenceSelectedNames : context.referenceNames).map(fold))
        return IndexSet(context.items.indices.filter {
            let hit = reference.contains(fold(context.items[$0].name))
            return relation == .notMatching ? !hit : hit
        })
    }

    // MARK: Positional commands

    public enum Move { case first, last, next, previous }

    /// `FIRST`, `LAST`, `NEXT`, `PREV`: the selection moves to a neighbour, or
    /// grows by it with `nodeselect`.
    public static func move(_ move: Move, in count: Int, selection: IndexSet, keepSelection: Bool = false) -> IndexSet {
        guard count > 0 else { return IndexSet() }
        let target: Int
        switch move {
        case .first: target = 0
        case .last: target = count - 1
        case .next: target = selection.first.map { min($0 + 1, count - 1) } ?? 0
        case .previous: target = selection.last.map { max($0 - 1, 0) } ?? count - 1
        }
        return keepSelection ? selection.union(IndexSet(integer: target)) : IndexSet(integer: target)
    }
}

private extension Sequence where Element == Int {
    var asIndexSet: IndexSet { IndexSet(self) }
}
