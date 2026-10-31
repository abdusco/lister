import Foundation

/// The find-as-you-type field's query language, after Opus's FAYT.
///
/// What you type chooses the mode by its first character, as on Opus's Quick
/// Keys page: `:` selects by name, `#` selects by index, and anything else
/// finds. Select mode is always a partial match, and a leading `~` inverts it;
/// range mode takes `#5-10`, `#12,14,16-18`, `#+10`, `#-5` and `#-5+5`.
/// `:=` selects by evaluator expression, as `=` does in the quick filter
/// (`:~=` inverts it); `:\=` selects names starting with a literal `=`.
public enum FindAsYouType {

    public enum Mode: Equatable, Sendable {
        case find, select, expression, range
    }

    public static let selectKey: Character = ":"
    public static let rangeKey: Character = "#"

    /// The mode a typed string is in, and the text after the mode key. An
    /// expression's body keeps its `~` and `=` for `selectExpression`.
    public static func parse(_ text: String) -> (mode: Mode, body: String) {
        switch text.first {
        case selectKey:
            let body = String(text.dropFirst())
            return (expressionParts(body) != nil ? .expression : .select, body)
        case rangeKey: return (.range, String(text.dropFirst()))
        default: return (.find, text)
        }
    }

    /// `=expr` or `~=expr` split into the expression and whether it is inverted.
    private static func expressionParts(_ body: String) -> (expression: String, invert: Bool)? {
        var text = Substring(body)
        let invert = text.hasPrefix("~")
        if invert { text = text.dropFirst() }
        guard text.hasPrefix("=") else { return nil }
        return (String(text.dropFirst()), invert)
    }

    // MARK: Select

    /// Rows matching an expression body (`=expr` or `~=expr`), or nil while the
    /// expression has an error, so the caller can keep the last good result.
    /// An empty expression selects nothing.
    public static func selectExpression(_ items: [FileItem], body: String) -> IndexSet? {
        guard let (expression, invert) = expressionParts(body) else { return nil }
        let trimmed = expression.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return IndexSet() }
        if ItemEvaluation.problem(in: trimmed) != nil { return nil }
        return IndexSet(items.indices.filter { items[$0].metadataState == .complete && ItemEvaluation.matches(trimmed, items[$0]) != invert })
    }

    /// Rows whose names match `body`; a leading `~` selects the ones that do not.
    public static func select(_ names: [String], body: String) -> IndexSet {
        var text = body
        var invert = false
        if text.hasPrefix("~") {
            invert = true
            text.removeFirst()
        }
        if text.hasPrefix("\\=") { text.removeFirst() }
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return IndexSet() }
        let matched = SelectionPattern.matches(names, pattern: text)
        guard invert else { return matched }
        return IndexSet(names.indices.filter { !matched.contains($0) })
    }

    // MARK: Range

    /// Rows named by a range expression. Indexes in the text start at 1;
    /// `focus` is the 0-based row the relative forms count from.
    public static func range(_ body: String, count: Int, focus: Int) -> IndexSet {
        var rows = IndexSet()
        for part in body.split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces) }) where !part.isEmpty {
            if part.hasPrefix("+") || part.hasPrefix("-") {
                rows.formUnion(relative(part, count: count, focus: focus))
            } else if let dash = part.firstIndex(of: "-"),
                      let low = Int(part[..<dash]), let high = Int(part[part.index(after: dash)...]) {
                rows.formUnion(span(min(low, high), max(low, high), count: count))
            } else if let one = Int(part) {
                rows.formUnion(span(one, one, count: count))
            }
        }
        return rows
    }

    /// `+10` is the ten rows after the focus, `-5` the five before it, and
    /// `-5+5` both, so the focused row is included only when both are given.
    private static func relative(_ text: String, count: Int, focus: Int) -> IndexSet {
        var rows = IndexSet()
        var sign = 1
        var digits = ""
        var amounts: [(Int, Int)] = []
        func flush() {
            if let n = Int(digits) { amounts.append((sign, n)) }
            digits = ""
        }
        for character in text {
            if character == "+" || character == "-" {
                flush()
                sign = character == "+" ? 1 : -1
            } else if character.isNumber {
                digits.append(character)
            }
        }
        flush()
        for (direction, amount) in amounts where amount > 0 {
            if direction > 0 {
                rows.insert(integersIn: max(0, focus + 1)..<max(0, min(count, focus + 1 + amount)))
            } else {
                rows.insert(integersIn: max(0, focus - amount)..<max(0, min(count, focus)))
            }
        }
        if amounts.count > 1, focus >= 0, focus < count { rows.insert(focus) }
        return rows
    }

    private static func span(_ low: Int, _ high: Int, count: Int) -> IndexSet {
        let first = max(1, low), last = min(count, high)
        guard first <= last else { return IndexSet() }
        return IndexSet(integersIn: (first - 1)..<last)
    }

    // MARK: Find

    /// Rows matching `text`, case and accent insensitive, anywhere in the name.
    public static func find(_ names: [String], text: String, atStartOnly: Bool = false) -> [Int] {
        let needle = FileFilter.fold(text)
        guard !needle.isEmpty else { return [] }
        return names.indices.filter { index in
            let name = FileFilter.fold(names[index])
            return atStartOnly ? name.hasPrefix(needle) : name.contains(needle)
        }
    }

    /// The match Find mode jumps to as you type: the first name that starts
    /// with `text`, otherwise the first that contains it.
    public static func firstMatch(_ names: [String], matches: [Int], text: String) -> Int? {
        let needle = FileFilter.fold(text)
        return matches.first { FileFilter.fold(names[$0]).hasPrefix(needle) } ?? matches.first
    }

    /// The match to move to: `forward` from `current` for F3, backwards for
    /// Shift-F3, wrapping round the ends. With no `current`, the first match.
    public static func step(_ matches: [Int], from current: Int?, forward: Bool) -> Int? {
        guard !matches.isEmpty else { return nil }
        guard let current else { return forward ? matches.first : matches.last }
        if forward { return matches.first { $0 > current } ?? matches.first }
        return matches.last { $0 < current } ?? matches.last
    }
}
