import Foundation

/// Opus path patterns, as used by `@ifpath`, `@hideifpath`, `@showifpath` and
/// their relatives.
///
/// A pattern is a glob: `*` matches any run of characters and `?` matches one.
/// A leading `!` negates, and a comma separates alternatives:
///
/// ```text
/// @ifpath:C:\Program Files\*      below C:\Program Files
/// @ifpath:!/desktop               anywhere except the Desktop
/// @ifpath:*.jpg,*.png             JPEG or PNG
/// ```
///
/// Matching is case-insensitive, as it is in Opus on Windows, and is anchored:
/// the pattern has to describe the whole path. A `*` therefore has to be written
/// where it is wanted, which is why `@ifpath:!/desktop` means "the Desktop
/// folder itself" rather than "anything under the Desktop".
public enum OpusPathPattern {

    /// Whether `path` matches a comma-separated pattern list.
    ///
    /// The whole list is negated by a single leading `!`.
    public static func matches(_ path: String, anyOf list: String) -> Bool {
        var text = list.trimmingCharacters(in: .whitespaces)
        var negate = false
        if text.hasPrefix("!") {
            negate = true
            text = String(text.dropFirst())
        }

        let result = text.split(separator: ",").contains { alternative in
            let pattern = alternative.trimmingCharacters(in: .whitespaces)
            return !pattern.isEmpty && matches(path, glob: pattern)
        }
        return negate ? !result : result
    }

    /// Whether `path` matches a single glob.
    public static func matches(_ path: String, glob: String) -> Bool {
        guard let expression = try? NSRegularExpression(
            pattern: regularExpression(for: glob),
            options: [.caseInsensitive]) else {
            // An unparseable pattern matches nothing rather than everything, so
            // that a broken condition skips the function instead of running it.
            return false
        }
        let range = NSRange(path.startIndex..<path.endIndex, in: path)
        return expression.firstMatch(in: path, range: range) != nil
    }

    /// Converts a glob into an anchored regular expression.
    static func regularExpression(for glob: String) -> String {
        var pattern = "\\A"
        for character in glob {
            switch character {
            case "*": pattern += ".*"
            case "?": pattern += "."
            default: pattern += NSRegularExpression.escapedPattern(for: String(character))
            }
        }
        return pattern + "\\z"
    }
}

/// The `@ifsel` condition.
///
/// `@ifsel` decides whether a function runs at all, based on what is selected:
///
/// ```text
/// @ifsel:files                    only when files are selected
/// @ifsel:dirs                     only when folders are selected
/// @ifsel:none                     only when nothing is selected
/// @ifsel:!dirs                    only when no folder is selected
/// ```
///
/// Comma-separated terms are all required, and a leading `!` negates the whole
/// condition. An unrecognised term is treated as false, so a condition this
/// clone does not understand skips the function rather than running it.
public enum OpusSelectionCondition {

    /// Whether the condition holds for a selection.
    public static func matches(_ argument: String, items: [FileItem]) -> Bool {
        var text = argument.trimmingCharacters(in: .whitespaces)
        var negate = false
        if text.hasPrefix("!") {
            negate = true
            text = String(text.dropFirst())
        }

        let result = text.split(separator: ",").allSatisfy { term in
            switch term.trimmingCharacters(in: .whitespaces).lowercased() {
            case "files": return items.contains { !$0.isBrowsable }
            case "dirs": return items.contains { $0.isBrowsable }
            case "none": return items.isEmpty
            default: return false
            }
        }
        return negate ? !result : result
    }
}
