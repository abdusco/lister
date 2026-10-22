import Foundation

/// Directory Opus-style multi-file rename: works out new names for a batch and
/// says what would clash, without touching the disk.
///
/// What is from the reference program: the three modes (Standard Wildcard
/// Rename, Find And Replace, Regular Expressions), the capitalization choices,
/// "Ignore extension", "Case sensitive", "Apply actions even if pattern doesn't
/// match", "Automatically number files when names clash", "Numbering from N by
/// M", and the `old/new` spelling of a wildcard rename (`*.bak/*.doc`). The
/// language pack's own prompt gives that last one. The manual (Standard
/// Wildcard Rename, Numbering Files) confirms that each `*` in the new pattern
/// takes the matching `*` of the old pattern in order, that `[#]` marks where
/// the number goes (at the end, before the extension, when it is absent), and
/// that the start value's leading zeros set the padding.
///
/// What is a choice made here, because the manual does not say: `?` in the new
/// pattern takes the matching `?` capture, and a clash is resolved by appending
/// " 2", " 3" and so on.
public struct BatchRename: Equatable, Sendable, Codable {

    public enum Mode: String, CaseIterable, Sendable, Codable {
        case wildcard, findReplace, regex
    }

    public enum Capitalization: String, CaseIterable, Sendable, Codable {
        case none
        case upper            // All Upper-case
        case lower            // All Lower-case
        case firstWord        // Capitalize First Word
        case allWords         // Capitalize All Words
        case upperExtension   // Upper-case Extension
        case lowerExtension   // Lower-case Extension
    }

    public var mode: Mode = .wildcard
    /// What to look for. Empty means "match everything", like `*`.
    public var oldPattern = ""
    public var newPattern = ""
    public var caseSensitive = false
    public var ignoreExtension = false
    public var capitalization: Capitalization = .none
    /// `Numbering from N by M`. `nil` means no numbering.
    public var numberingStart: Int?
    public var numberingStep = 1
    /// Digits to pad to; Opus takes it from the leading zeros of the start
    /// value, so "0100" gives four.
    public var numberingWidth = 0
    public var applyEvenIfNoMatch = false
    public var numberOnClash = false

    public init() {}

    /// Splits `old/new` into its two patterns. Without a `/` the whole text is
    /// the new pattern and the old one matches everything.
    public static func parse(spec: String) -> (old: String, new: String) {
        guard let slash = spec.firstIndex(of: "/") else { return ("", spec) }
        return (String(spec[..<slash]), String(spec[spec.index(after: slash)...]))
    }

    // MARK: - Plan

    public struct Entry: Equatable, Sendable {
        public enum Problem: Equatable, Sendable {
            /// The new name is empty or contains a path separator.
            case invalid
            /// Another item in the batch ends up with the same name.
            case duplicate
            /// An item outside the batch already has this name.
            case exists
        }

        public let oldName: String
        public let newName: String
        public let problem: Problem?
        public var isChange: Bool { oldName != newName }
    }

    /// Computes the result for every name, in order. `others` are names that stay
    /// in the folder and are not being renamed; a new name equal to one of them
    /// is a clash. Comparison ignores case, as the default macOS volume does.
    public func plan(for names: [String], others: Set<String> = []) -> [Entry] {
        let compiled = compile()
        var proposed: [String] = []
        for (index, name) in names.enumerated() {
            proposed.append(newName(for: name, index: index, compiled: compiled))
        }

        let outside = Set(others.map { $0.lowercased() })
        var counts: [String: Int] = [:]
        for name in proposed { counts[name.lowercased(), default: 0] += 1 }

        // Names already handed out, so the first holder of a name keeps it.
        var taken = outside
        var result: [Entry] = []
        for (index, name) in names.enumerated() {
            var candidate = proposed[index]
            let key = candidate.lowercased()
            let invalid = candidate.isEmpty || candidate.contains("/")

            if numberOnClash, !invalid, candidate != name, taken.contains(key) {
                // Later items still to come count as used, so numbering never
                // steals a name another item is about to take.
                let upcoming = Set(proposed[(index + 1)...].map { $0.lowercased() })
                candidate = Self.numbered(candidate, avoiding: taken.union(upcoming))
                taken.insert(candidate.lowercased())
                result.append(Entry(oldName: name, newName: candidate, problem: nil))
                continue
            }

            taken.insert(key)
            let problem: Entry.Problem?
            if invalid {
                problem = .invalid
            } else if outside.contains(key), candidate != name {
                problem = .exists
            } else if (counts[key] ?? 0) > 1, !numberOnClash {
                problem = .duplicate
            } else {
                problem = nil
            }
            result.append(Entry(oldName: name, newName: candidate, problem: problem))
        }
        return result
    }

    // MARK: - Execution order

    /// One rename on disk, by name within a folder.
    public struct Step: Equatable, Sendable {
        public let from: String
        public let to: String
    }

    /// Turns a plan into renames that can run one after another without ever
    /// overwriting a file. Entries with a problem or no change are left out.
    ///
    /// A new name that is another item's old name (a swap, or a shuffle like
    /// a→b, b→c) cannot be written directly, and neither can a case-only change
    /// on a case-insensitive volume, because the target "exists" while the
    /// source is still in place. Those go through a temporary name: everything
    /// that needs one is moved aside first, the safe renames run, and then the
    /// moved-aside items are put at their final names.
    public static func steps(for entries: [Entry], temporaryName: (String) -> String = { _ in ".rename-" + UUID().uuidString }) -> [Step] {
        let changes = entries.filter { $0.isChange && $0.problem == nil }
        let vacated = Set(changes.map { $0.oldName.lowercased() })

        var aside: [Step] = [], direct: [Step] = [], final: [Step] = []
        for entry in changes {
            if vacated.contains(entry.newName.lowercased()) {
                let temporary = temporaryName(entry.oldName)
                aside.append(Step(from: entry.oldName, to: temporary))
                final.append(Step(from: temporary, to: entry.newName))
            } else {
                direct.append(Step(from: entry.oldName, to: entry.newName))
            }
        }
        return aside + direct + final
    }

    /// "photo.jpg" → "photo 2.jpg", the first free name from 2 up.
    static func numbered(_ name: String, avoiding used: Set<String>) -> String {
        // The number goes before the extension, so the extension must be split off.
        let (base, ext) = split(name, ignoringExtension: true)
        var n = 2
        while true {
            let candidate = base + " \(n)" + ext
            if !used.contains(candidate.lowercased()) { return candidate }
            n += 1
        }
    }

    // MARK: - One name

    private enum Compiled {
        case wildcard(NSRegularExpression, kinds: [Character])
        case literal(String)
        case regex(NSRegularExpression)
        case matchAll
        case invalidPattern
    }

    private func compile() -> Compiled {
        let options: NSRegularExpression.Options = caseSensitive ? [] : [.caseInsensitive]
        if oldPattern.isEmpty { return .matchAll }
        switch mode {
        case .findReplace:
            return .literal(oldPattern)
        case .regex:
            guard let expression = try? NSRegularExpression(pattern: oldPattern, options: options) else {
                return .invalidPattern
            }
            return .regex(expression)
        case .wildcard:
            var pattern = "^"
            var kinds: [Character] = []
            for character in oldPattern {
                switch character {
                case "*": pattern += "(.*?)"; kinds.append("*")
                case "?": pattern += "(.)"; kinds.append("?")
                default: pattern += NSRegularExpression.escapedPattern(for: String(character))
                }
            }
            pattern += "$"
            guard let expression = try? NSRegularExpression(pattern: pattern, options: options) else {
                return .invalidPattern
            }
            return .wildcard(expression, kinds: kinds)
        }
    }

    private func newName(for name: String, index: Int, compiled: Compiled) -> String {
        let (base, ext) = Self.split(name, ignoringExtension: ignoreExtension)
        var subject = base
        var matched = true

        switch compiled {
        case .invalidPattern:
            return name
        case .matchAll:
            subject = Self.expandWildcards(newPattern, stars: [base], questions: [])
        case .literal(let find):
            let range = subject.range(of: find, options: caseSensitive ? [] : [.caseInsensitive])
            if range == nil {
                matched = false
            } else {
                subject = subject.replacingOccurrences(of: find, with: newPattern,
                                                       options: caseSensitive ? [] : [.caseInsensitive])
            }
        case .regex(let expression):
            let whole = NSRange(subject.startIndex..., in: subject)
            if expression.firstMatch(in: subject, range: whole) == nil {
                matched = false
            } else {
                subject = expression.stringByReplacingMatches(in: subject, range: whole, withTemplate: newPattern)
            }
        case .wildcard(let expression, let kinds):
            let whole = NSRange(subject.startIndex..., in: subject)
            if let match = expression.firstMatch(in: subject, range: whole) {
                var stars: [String] = [], questions: [String] = []
                for (group, kind) in kinds.enumerated() {
                    let range = match.range(at: group + 1)
                    let text = Range(range, in: subject).map { String(subject[$0]) } ?? ""
                    if kind == "*" { stars.append(text) } else { questions.append(text) }
                }
                subject = Self.expandWildcards(newPattern, stars: stars, questions: questions)
            } else {
                matched = false
            }
        }

        var fullExtension = ext
        if matched || applyEvenIfNoMatch {
            subject = apply(capitalization, to: subject)
            if let start = numberingStart {
                subject = Self.insertNumber(start + numberingStep * index, width: numberingWidth, into: subject)
            }
            switch capitalization {
            case .upperExtension: fullExtension = ext.uppercased()
            case .lowerExtension: fullExtension = ext.lowercased()
            default: break
            }
        } else {
            subject = base
        }
        return subject + fullExtension
    }

    /// Fills `*` and `?` in a new pattern from the old pattern's captures, in
    /// order. Running out of captures gives an empty string, not a crash.
    static func expandWildcards(_ pattern: String, stars: [String], questions: [String]) -> String {
        var star = 0, question = 0, output = ""
        for character in pattern {
            switch character {
            case "*":
                output += star < stars.count ? stars[star] : ""
                star += 1
            case "?":
                output += question < questions.count ? questions[question] : ""
                question += 1
            default:
                output.append(character)
            }
        }
        return output
    }

    /// Puts `value` where `[#]` is, or when there is no `[#]` at the end of the
    /// name, before the extension, which is what Opus does. Zero-padded to `width`.
    static func insertNumber(_ value: Int, width: Int = 0, into text: String) -> String {
        let digits = String(max(value, 0))
        let number = String(repeating: "0", count: max(0, width - digits.count)) + digits
        if text.contains("[#]") {
            return text.replacingOccurrences(of: "[#]", with: number)
        }
        let (stem, ext) = split(text, ignoringExtension: true)
        return stem + number + ext
    }

    /// Splits a name into base and extension (with its dot). A leading dot is
    /// part of the base, so ".bashrc" has no extension. With
    /// `ignoringExtension` false the whole name is the base.
    static func split(_ name: String, ignoringExtension: Bool) -> (base: String, ext: String) {
        guard ignoringExtension,
              let dot = name.lastIndex(of: "."), dot != name.startIndex else { return (name, "") }
        return (String(name[..<dot]), String(name[dot...]))
    }

    private func apply(_ capitalization: Capitalization, to text: String) -> String {
        switch capitalization {
        case .none, .upperExtension, .lowerExtension:
            return text
        case .upper:
            return text.uppercased()
        case .lower:
            return text.lowercased()
        case .firstWord:
            guard let first = text.firstIndex(where: { $0.isLetter }) else { return text }
            return text.lowercased().replacingCharacters(
                in: first...first, with: String(text.lowercased()[first]).uppercased())
        case .allWords:
            var output = "", startOfWord = true
            for character in text.lowercased() {
                output += startOfWord && character.isLetter ? String(character).uppercased() : String(character)
                startOfWord = !(character.isLetter || character.isNumber || character == "'")
            }
            return output
        }
    }
}
