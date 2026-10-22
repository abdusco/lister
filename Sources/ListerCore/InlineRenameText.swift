import Foundation

/// Which part of a name inline rename selects, or where it puts the cursor.
/// The raw values are the `Rename INLINE=` words.
public enum InlineRenameSelection: String, CaseIterable, Sendable {
    case name
    case ext
    case all
    case endstem
    case home
    case end

    public var title: String {
        switch self {
        case .name: return "Filename stem"
        case .ext: return "Extension"
        case .all: return "Whole name"
        case .endstem: return "Cursor at end of stem"
        case .home: return "Cursor at start"
        case .end: return "Cursor at end"
        }
    }
}

public enum InlineRenameCase: Sendable {
    case lower, upper, capitalizeWords, capitalizeFirst
}

/// The text rules behind inline rename's control keys. Pure string work, so it
/// is checked without a window.
public enum InlineRenameText {
    /// UTF-16 offset where the extension's dot sits, or nil when the name has
    /// none. A leading dot (".profile") and a trailing dot are not extensions.
    public static func dotIndex(in name: String) -> Int? {
        let ns = name as NSString
        let dot = ns.range(of: ".", options: .backwards)
        guard dot.location != NSNotFound, dot.location > 0, dot.location < ns.length - 1 else { return nil }
        return dot.location
    }

    /// The range `selection` covers in `name`. A folder (or a name with no
    /// extension, for `ext`) selects the whole name, as in Opus.
    public static func range(_ selection: InlineRenameSelection, in name: String, isDirectory: Bool = false) -> NSRange {
        let length = (name as NSString).length
        let dot = isDirectory ? nil : dotIndex(in: name)
        switch selection {
        case .all: return NSRange(location: 0, length: length)
        case .name: return NSRange(location: 0, length: dot ?? length)
        case .ext:
            guard let dot else { return NSRange(location: 0, length: length) }
            return NSRange(location: dot + 1, length: length - dot - 1)
        case .endstem: return NSRange(location: dot ?? length, length: 0)
        case .home: return NSRange(location: 0, length: 0)
        case .end: return NSRange(location: length, length: 0)
        }
    }

    /// F2: stem, then extension, then the whole name, then back to the stem.
    /// Anything else selected starts the cycle again at the stem.
    public static func cycled(from current: NSRange, in name: String, isDirectory: Bool = false) -> NSRange {
        let stem = range(.name, in: name, isDirectory: isDirectory)
        let ext = range(.ext, in: name, isDirectory: isDirectory)
        let all = range(.all, in: name)
        if NSEqualRanges(current, stem), !NSEqualRanges(stem, all) { return ext }
        if NSEqualRanges(current, ext), !NSEqualRanges(ext, all) { return all }
        return stem
    }

    public static func changeCase(_ name: String, _ mode: InlineRenameCase) -> String {
        switch mode {
        case .lower: return name.lowercased()
        case .upper: return name.uppercased()
        case .capitalizeWords:
            var result = ""
            var startOfWord = true
            for character in name {
                result += startOfWord ? String(character).uppercased() : String(character).lowercased()
                startOfWord = !(character.isLetter || character.isNumber || character == "'")
            }
            return result
        case .capitalizeFirst:
            guard let first = name.firstIndex(where: { $0.isLetter }) else { return name }
            let head = name[..<first], rest = name[name.index(after: first)...]
            return head + String(name[first]).uppercased() + rest.lowercased()
        }
    }

    /// Ctrl+. : dots and underscores become spaces, except a dot with digits
    /// on both sides ("2.1.0"). Applied to `text`, which is the selection.
    public static func spacesForSeparators(_ text: String) -> String {
        let characters = Array(text)
        var result = ""
        for (index, character) in characters.enumerated() {
            if character == "_" {
                result.append(" ")
            } else if character == ".",
                      !(index > 0 && characters[index - 1].isNumber && index + 1 < characters.count && characters[index + 1].isNumber) {
                result.append(" ")
            } else {
                result.append(character)
            }
        }
        return result
    }

    /// Copies a neighbouring file's name over `current`. Without
    /// `includeExtension` only the stem is taken and `current`'s extension is
    /// kept.
    public static func borrowing(_ neighbour: String, into current: String, includeExtension: Bool,
                                 neighbourIsDirectory: Bool = false, currentIsDirectory: Bool = false) -> String {
        if includeExtension || currentIsDirectory { return neighbour }
        let ns = current as NSString, other = neighbour as NSString
        let stem = neighbourIsDirectory ? neighbour : other.substring(to: dotIndex(in: neighbour) ?? other.length)
        let ext = dotIndex(in: current).map { ns.substring(from: $0) } ?? ""
        return stem + ext
    }
}
