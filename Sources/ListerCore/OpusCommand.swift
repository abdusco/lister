import Foundation

/// The Directory Opus command language.
///
/// Opus toolbars, buttons and hotkeys are not code — they are *functions*, a
/// small text language where each line is either a command or a `@` modifier
/// that changes how the commands around it behave:
///
/// ```text
/// @disablenosel:files
/// @confirm:Really copy these files?
/// Copy TO="D:\Archive" HERE
/// ```
///
/// A button in `Buttons/Drives.dop` shows the same shape:
///
/// ```text
/// Go DRIVEBUTTONS=fixed
/// ```
///
/// This file parses that language. It deliberately does not know what any
/// particular command *means*: the command set is not present as plaintext in
/// the reference binaries (see `docs/opus-reference.md`), so execution lives in
/// the app layer and the parser only guarantees that the syntax is understood
/// the way Opus understands it.
///
/// ## What counts as an argument
///
/// Opus separates a command from its *arguments*, and the distinction is
/// typographic: an argument is an upper-case word, optionally with a value
/// after `=`. Everything else is a positional value.
///
/// ```text
/// Copy HERE                  "HERE" is an argument with no value
/// Copy TO="My Folder"        "TO" is an argument, its value is "My Folder"
/// Go /mydocuments            "/mydocuments" is a positional value
/// Go PATH=C:\Windows         "PATH" is an argument, value "C:\Windows"
/// ```
///
/// The ambiguity is Opus's own: an all-upper-case path such as `Go USERS` reads
/// as an argument, exactly as it would in Opus. Quote it (`Go "USERS"`) to force
/// it to be positional.
public enum OpusCommandLanguage {

    // MARK: - Modifiers

    /// A `@` line.
    ///
    /// The spelling of the modifier is normalised to lower case because Opus
    /// treats them case-insensitively.
    public struct Modifier: Equatable {
        /// Lower-cased modifier name without the leading `@`, e.g. `"confirm"`.
        public var name: String
        /// Text after the first `:`, or `nil` when the modifier has no argument.
        public var argument: String?

        /// Whether this is a modifier the reference installation documents.
        ///
        /// Unknown modifiers are still parsed so that a function written
        /// against a newer Opus does not fail to load, but they can be reported.
        public var isKnown: Bool { OpusCommandLanguage.modifierReference.keys.contains(name) }

        public init(name: String, argument: String? = nil) {
            self.name = name.lowercased()
            self.argument = argument
        }
    }

    /// Every modifier the reference string table documents, with the id of the
    /// string that describes it in `analysis/english/strings.tsv`.
    ///
    /// Kept as data rather than as an enum so that the list can be diffed
    /// against the reference after an Opus upgrade.
    public static let modifierReference: [String: Int] = [
        "nodeselect": 23816,
        "codepage": 23817,
        "filesfromdroponly": 23818,
        "filesonly": 23819,
        "dirsonly": 23820,
        "useactivelister": 23821,
        "nolocalizefiles": 23822,
        "nofilenamequoting": 23823,
        "norunbatch": 23824,
        "firstfileonly": 23825,
        "confirm": 23826,
        "externalonly": 23827,
        "noexpandenv": 23828,
        "admin": 23829,
        "set": 23830,
        "runonce": 23831,
        "keydown": 23832,
        "sync": 23833,
        "runmode": 23834,
        "nocall": 23835,
        "runbatch": 23837,
        "async": 23838,
        "leavedoswindowopen": 23839,
        "toggle": 23840,
        "resolvelinks": 23841,
        "if": 23842,
        "disablenosel": 23843,
        "ifpath": 23844,
        "script": 23845,
        "icon": 23846,
        "functype": 23847,
        "ifexists": 23848,
        "useimagedata": 23849,
        "hidenosel": 23850,
        "disableif": 23851,
        "hideif": 23852,
        "hideifpath": 23853,
        "disableifpath": 23854,
        "noprogress": 23855,
        "ifrunning": 23856,
        "label": 23857,
        "eval": 23858,
        "hideiftab": 23859,
        "disableiftab": 23860,
        "enableif": 23861,
        "showif": 23862,
        "showifpath": 23863,
        "enableifpath": 23864,
        "showiftab": 23865,
        "enableiftab": 23866,
        "ifsel": 23867,
        "logusage": 23868,
        "hideblock": 23869,
        "evalalways": 23870,
        "ctx": 29555,
        "perfile": 30034,
        "output": 30159,
        "sendkey": 30237,
        "color": 30293,
        "clearoutput": 30463,
        "requires": 30464,
        "nodrop": 30536,
        "skipallerrors": 30759,
    ]

    // MARK: - Arguments

    /// One argument of a command.
    public struct Argument: Equatable {
        /// Upper-cased keyword for `KEY` or `KEY=value`, `nil` when positional.
        public var keyword: String?
        /// Text after `=` for `KEY=value`; empty for a bare `KEY`; the token
        /// itself when positional.
        public var value: String

        public init(keyword: String?, value: String) {
            self.keyword = keyword
            self.value = value
        }

        /// True when the token was a bare keyword rather than `KEY=value`.
        public var isFlag: Bool { keyword != nil && value.isEmpty }
    }

    // MARK: - Commands

    /// One command line, e.g. `Copy TO=D:\Archive HERE`.
    public struct Command: Equatable {
        /// The command name exactly as written, e.g. `Copy`.
        public var name: String
        /// The argument text with quoting preserved, for round-tripping.
        public var rawArguments: String
        /// The parsed arguments, in order.
        public var arguments: [Argument]

        /// Positional values only, in order.
        public var positional: [String] {
            arguments.compactMap { $0.keyword == nil ? $0.value : nil }
        }

        /// The value of an argument, or `nil` when it is absent.
        public func value(of keyword: String) -> String? {
            let wanted = keyword.uppercased()
            return arguments.first { $0.keyword == wanted }?.value
        }

        /// Whether an argument is present, with or without a value.
        public func has(_ keyword: String) -> Bool {
            let wanted = keyword.uppercased()
            return arguments.contains { $0.keyword == wanted }
        }

        /// Case-insensitive name comparison, since Opus command names are not
        /// case-sensitive.
        public func isNamed(_ name: String) -> Bool {
            self.name.compare(name, options: .caseInsensitive) == .orderedSame
        }
    }

    // MARK: - Functions

    /// One line of a function.
    public enum Line: Equatable {
        case blank
        case comment(String)
        case modifier(Modifier)
        case command(Command)
    }

    /// A parsed function: the contents of a button, hotkey or toolbar entry.
    public struct Function: Equatable {
        public var lines: [Line]

        public init(lines: [Line]) {
            self.lines = lines
        }

        /// Every `@` modifier in the function, in order.
        public var modifiers: [Modifier] {
            lines.compactMap { if case .modifier(let modifier) = $0 { return modifier } else { return nil } }
        }

        /// Every command in the function, in order.
        public var commands: [Command] {
            lines.compactMap { if case .command(let command) = $0 { return command } else { return nil } }
        }

        /// Whether a modifier is present, with or without an argument.
        public func hasModifier(_ name: String) -> Bool {
            let wanted = name.lowercased()
            return modifiers.contains { $0.name == wanted }
        }

        /// The argument of the first occurrence of a modifier.
        public func modifierArgument(_ name: String) -> String? {
            let wanted = name.lowercased()
            return modifiers.first { $0.name == wanted }?.argument
        }
    }

    // MARK: - Parsing

    /// Parses function text into lines.
    ///
    /// Blank lines and `//` comments are preserved so that a function can be
    /// edited and written back without losing its shape.
    public static func parse(_ text: String) -> Function {
        var lines: [Line] = []
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                lines.append(.blank)
            } else if line.hasPrefix("//") {
                lines.append(.comment(line))
            } else if line.hasPrefix("@") {
                lines.append(.modifier(parseModifier(line)))
            } else {
                lines.append(.command(parseCommand(line)))
            }
        }
        return Function(lines: lines)
    }

    static func parseModifier(_ line: String) -> Modifier {
        let body = String(line.dropFirst())
        guard let colon = body.firstIndex(of: ":") else {
            return Modifier(name: body)
        }
        let name = String(body[body.startIndex..<colon])
        let argument = String(body[body.index(after: colon)...])
        return Modifier(name: name, argument: argument.isEmpty ? nil : argument)
    }

    static func parseCommand(_ line: String) -> Command {
        guard let separator = line.firstIndex(where: { $0 == " " || $0 == "\t" }) else {
            return Command(name: line, rawArguments: "", arguments: [])
        }
        let name = String(line[line.startIndex..<separator])
        let rawArguments = String(line[line.index(after: separator)...])
            .trimmingCharacters(in: .whitespaces)
        let arguments = tokenizeWithQuoting(rawArguments).map {
            parseArgument($0.text, quoted: $0.quoted)
        }
        return Command(name: name, rawArguments: rawArguments, arguments: arguments)
    }

    /// Splits argument text on whitespace, honouring double quotes.
    public static func tokenize(_ text: String) -> [String] {
        tokenizeWithQuoting(text).map(\.text)
    }

    /// As `tokenize`, but also reports whether a token was quoted.
    ///
    /// Quoting matters because it is what makes an upper-case token positional:
    /// `Go USERS` reads `USERS` as an argument, `Go "USERS"` as a path. The test
    /// is whether the token *begins* with a quote, so that `TO="My Folder"`
    /// keeps `TO` as an argument while `"TO=x"` does not.
    ///
    /// Quotes only group; they are not escapes, because the values are usually
    /// Windows paths and a backslash must stay a backslash. `"a b"c` is the
    /// single token `a bc`.
    static func tokenizeWithQuoting(_ text: String) -> [(text: String, quoted: Bool)] {
        var tokens: [(text: String, quoted: Bool)] = []
        var current = ""
        var inQuotes = false
        var started = false
        var quoted = false

        func flush() {
            tokens.append((current, quoted))
            current = ""
            started = false
            quoted = false
        }

        for character in text {
            if character == "\"" {
                // Only a quote that opens the token makes it positional, so
                // that `TO="My Folder"` keeps `TO` as an argument keyword.
                if !started { quoted = true }
                inQuotes.toggle()
                started = true
            } else if (character == " " || character == "\t") && !inQuotes {
                if started {
                    flush()
                }
            } else {
                started = true
                current.append(character)
            }
        }
        if started {
            flush()
        }
        return tokens
    }

    static func parseArgument(_ token: String, quoted: Bool) -> Argument {
        // A quoted token is always a value, never an argument keyword.
        guard !quoted else {
            return Argument(keyword: nil, value: token)
        }
        if let equals = token.firstIndex(of: "=") {
            let key = String(token[token.startIndex..<equals])
            if isKeyword(key) {
                return Argument(keyword: key.uppercased(),
                                value: String(token[token.index(after: equals)...]))
            }
        }
        if isKeyword(token) {
            return Argument(keyword: token.uppercased(), value: "")
        }
        return Argument(keyword: nil, value: token)
    }

    /// Whether a token is an Opus argument keyword: an upper-case word.
    static func isKeyword(_ token: String) -> Bool {
        guard !token.isEmpty, token.contains(where: { $0.isLetter }) else { return false }
        guard token.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }) else {
            return false
        }
        return token == token.uppercased()
    }
}
