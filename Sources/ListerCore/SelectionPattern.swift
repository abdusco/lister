import Foundation

/// Which items a "Select by Pattern" request picks out of a listing.
///
/// A pattern is Opus's comma-separated glob list, matched against the whole
/// name without regard to case. A pattern with no `*` or `?` in it is taken to
/// mean "names containing this text", which is a choice made here: it is what
/// a Mac user typing a few letters into a selection sheet expects.
public enum SelectionPattern {

    public enum Action: Sendable {
        case select, add, remove
    }

    /// Row indexes of `names` that match `pattern`.
    public static func matches(_ names: [String], pattern: String) -> IndexSet {
        let text = pattern.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return IndexSet() }
        let expanded = text.hasPrefix("!") || text.contains("*") || text.contains("?")
            ? text
            : "*\(text)*"
        return IndexSet(names.enumerated().compactMap { index, name in
            OpusPathPattern.matches(name, anyOf: expanded) ? index : nil
        })
    }

    /// The selection after `action` is applied with `matched` rows.
    public static func apply(_ action: Action, matched: IndexSet, to current: IndexSet) -> IndexSet {
        switch action {
        case .select: return matched
        case .add: return current.union(matched)
        case .remove: return current.subtracting(matched)
        }
    }
}
