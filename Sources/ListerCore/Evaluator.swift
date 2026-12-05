import Foundation

/// Opus's Evaluator: a small expression language used by filters, columns and
/// conditions. This covers the grammar page (operators, assignments, `if` /
/// `elseif` / `else`, `?:`, `return`) and the common string, number and date
/// functions. Loops, maps, arrays and external variables are not supported.
public enum EvalValue: Equatable {
    case bool(Bool)
    case number(Double)
    case string(String)
    case date(Date)

    public var asBool: Bool {
        switch self {
        case .bool(let b): return b
        case .number(let n): return n != 0
        case .string(let s): return !s.isEmpty && s.lowercased() != "false" && s != "0"
        case .date: return true
        }
    }

    public var asNumber: Double {
        switch self {
        case .bool(let b): return b ? 1 : 0
        case .number(let n): return n
        case .string(let s): return Double(s.trimmingCharacters(in: .whitespaces)) ?? 0
        case .date(let d): return d.timeIntervalSince1970
        }
    }

    public var asString: String {
        switch self {
        case .bool(let b): return b ? "true" : "false"
        case .number(let n): return n == n.rounded() && abs(n) < 1e15 ? String(Int64(n)) : String(n)
        case .string(let s): return s
        case .date(let d):
            return Self.dateStringFormatter().string(from: d)
        }
    }

    private static func dateStringFormatter() -> DateFormatter {
        let key = "dev.lister.eval.dateStringFormatter"
        if let existing = Thread.current.threadDictionary[key] as? DateFormatter { return existing }
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        Thread.current.threadDictionary[key] = f
        return f
    }

    var isNumeric: Bool { if case .number = self { return true }; return false }
}

public struct EvalError: Error, LocalizedError {
    public let message: String
    public var errorDescription: String? { message }
}

public final class Evaluator {
    fileprivate enum Token: Equatable, Sendable {
        case number(Double), string(String), ident(String), op(String), end
    }

    /// Pre-tokenized program that can be evaluated repeatedly against different
    /// items without re-tokenizing the source string.
    public struct CompiledProgram: Sendable {
        fileprivate let tokens: [Token]
    }

    private var tokens: [Token] = []
    private var position = 0
    public var variables: [String: EvalValue]
    private var lookup: ((String) -> EvalValue?)?
    private var steps = 0

    public init(variables: [String: EvalValue] = [:]) {
        if variables.isEmpty {
            self.variables = [:]
        } else {
            self.variables = Dictionary(uniqueKeysWithValues: variables.map { ($0.key.lowercased(), $0.value) })
        }
        self.lookup = nil
    }

    /// Creates an evaluator that resolves variables lazily via `lookup` (key is
    /// already lowercased), avoiding eager dictionary construction per item.
    public init(lookup: @escaping (String) -> EvalValue?) {
        self.variables = [:]
        self.lookup = lookup
    }

    /// Tokenizes a program once for repeated evaluation.
    public static func compile(_ source: String) throws -> CompiledProgram {
        CompiledProgram(tokens: try tokenize(source))
    }

    /// Evaluates a program; the result is the `return` value, or the value of the
    /// last expression.
    public func evaluate(_ source: String) throws -> EvalValue {
        try evaluate(Self.compile(source))
    }

    /// Evaluates a pre-compiled program.
    public func evaluate(_ program: CompiledProgram) throws -> EvalValue {
        tokens = program.tokens
        position = 0
        steps = 0
        var last = EvalValue.bool(false)
        while peek != .end {
            if case .op(";") = peek { position += 1; continue }
            let (value, returned) = try statement(execute: true)
            last = value
            if returned { return value }
        }
        return last
    }

    // MARK: Tokenizer

    private static let operators: [(text: String, chars: [Character])] = [
        "??=", "&&", "||", "==", "!=", "<>", ">=", "<=", "+=", "-=", "*=", "/=", "~<", "~>", "~~", "~!",
        "$=", "$<", "$~", "??", "+", "-", "*", "/", "(", ")", "?", ":", ",", ";", "{", "}", "=", ">", "<", "!", "&", "|", "^", "~",
    ].map { ($0, Array($0)) }

    private static func tokenize(_ text: String) throws -> [Token] {
        var result: [Token] = []
        let chars = Array(text)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c.isWhitespace { i += 1; continue }
            if c == "/", i + 1 < chars.count, chars[i + 1] == "/" {
                while i < chars.count, chars[i] != "\n" { i += 1 }
                continue
            }
            if c == "\"" {
                var s = ""
                i += 1
                while i < chars.count {
                    if chars[i] == "\"" {
                        if i + 1 < chars.count, chars[i + 1] == "\"" { s.append("\""); i += 2; continue }
                        break
                    }
                    s.append(chars[i]); i += 1
                }
                guard i < chars.count else { throw EvalError(message: "Unterminated string") }
                i += 1
                result.append(.string(s))
                continue
            }
            if c.isNumber || (c == "." && i + 1 < chars.count && chars[i + 1].isNumber) {
                var s = ""
                while i < chars.count, chars[i].isNumber || chars[i] == "." { s.append(chars[i]); i += 1 }
                while i < chars.count, chars[i].isLetter { i += 1 }
                result.append(.number(Double(s) ?? 0))
                continue
            }
            if c.isLetter || c == "_" || c == "$" && i + 1 < chars.count && chars[i + 1].isLetter {
                var s = ""
                while i < chars.count, chars[i].isLetter || chars[i].isNumber || chars[i] == "_" || chars[i] == "$" { s.append(chars[i]); i += 1 }
                result.append(.ident(s))
                continue
            }
            var matchedOp: (text: String, count: Int)?
            for op in operators {
                let count = op.chars.count
                guard i + count <= chars.count, chars[i] == op.chars[0] else { continue }
                var match = true
                for offset in 1..<count where chars[i + offset] != op.chars[offset] {
                    match = false
                    break
                }
                if match {
                    matchedOp = (op.text, count)
                    break
                }
            }
            if let matchedOp {
                result.append(.op(matchedOp.text))
                i += matchedOp.count
                continue
            }
            throw EvalError(message: "Unexpected character “\(c)”")
        }
        result.append(.end)
        return result
    }

    private var peek: Token { position < tokens.count ? tokens[position] : .end }

    private func accept(_ op: String) -> Bool {
        if case .op(op) = peek { position += 1; return true }
        return false
    }

    private func expect(_ op: String) throws {
        guard accept(op) else { throw EvalError(message: "Expected “\(op)”") }
    }

    private func isWord(_ word: String) -> Bool {
        if case .ident(let name) = peek, name.lowercased() == word { return true }
        return false
    }

    // MARK: Statements

    private func block(execute: Bool) throws -> (EvalValue, Bool) {
        if accept("{") {
            var last = EvalValue.bool(false)
            while !accept("}") {
                if peek == .end { throw EvalError(message: "Missing “}”") }
                if accept(";") { continue }
                let (value, returned) = try statement(execute: execute)
                last = value
                if returned && execute { skipBlock(); return (value, true) }
            }
            return (last, false)
        }
        return try statement(execute: execute)
    }

    private func skipBlock() {
        var depth = 1
        while depth > 0, peek != .end {
            if case .op("{") = peek { depth += 1 }
            if case .op("}") = peek { depth -= 1 }
            position += 1
        }
    }

    private func statement(execute: Bool) throws -> (EvalValue, Bool) {
        steps += 1
        if steps > 100_000 { throw EvalError(message: "Expression is too long to evaluate") }
        if isWord("if") {
            position += 1
            var taken = false
            var result = (EvalValue.bool(false), false)
            try expect("(")
            var condition = try expression(execute: execute).asBool
            try expect(")")
            while true {
                let run = execute && condition && !taken
                let outcome = try block(execute: run)
                if run { result = outcome; taken = true }
                _ = accept(";")
                if isWord("elseif") {
                    position += 1
                    try expect("(")
                    condition = try expression(execute: execute && !taken).asBool
                    try expect(")")
                    continue
                }
                if isWord("else") {
                    position += 1
                    let run = execute && !taken
                    let outcome = try block(execute: run)
                    if run { result = outcome }
                }
                break
            }
            return result
        }
        if isWord("return") {
            position += 1
            let value = try expression(execute: execute)
            _ = accept(";")
            return (value, execute)
        }
        let value = try expression(execute: execute)
        if peek != .end, !accept(";") {
            if case .op("}") = peek { return (value, false) }
            throw EvalError(message: "Unexpected input")
        }
        return (value, false)
    }

    // MARK: Expressions

    private func expression(execute: Bool) throws -> EvalValue { try assignment(execute) }

    private func assignment(_ run: Bool) throws -> EvalValue {
        if case .ident(let name) = peek, position + 1 < tokens.count, case .op(let op) = tokens[position + 1],
           ["=", "+=", "-=", "*=", "/=", "??="].contains(op) {
            position += 2
            let value = try assignment(run)
            guard run else { return value }
            let key = name.lowercased()
            let old = variables[key] ?? lookup?(key)
            switch op {
            case "=": variables[key] = value
            case "+=": variables[key] = try Self.binary("+", old ?? .number(0), value)
            case "-=": variables[key] = try Self.binary("-", old ?? .number(0), value)
            case "*=": variables[key] = try Self.binary("*", old ?? .number(0), value)
            case "/=": variables[key] = try Self.binary("/", old ?? .number(0), value)
            default: if let old, old.asBool {} else { variables[key] = value }
            }
            return variables[key] ?? value
        }
        return try ternary(run)
    }

    private func ternary(_ run: Bool) throws -> EvalValue {
        let condition = try coalesce(run)
        if accept("?") {
            let yes = try assignment(run && condition.asBool)
            try expect(":")
            let no = try assignment(run && !condition.asBool)
            return condition.asBool ? yes : no
        }
        return condition
    }

    private func coalesce(_ run: Bool) throws -> EvalValue {
        var left = try logicalOr(run)
        while accept("??") {
            let right = try logicalOr(run && !left.asBool)
            if !left.asBool { left = right }
        }
        return left
    }

    private func logicalOr(_ run: Bool) throws -> EvalValue {
        var left = try logicalAnd(run)
        while accept("||") || (isWord("or") && { position += 1; return true }()) {
            let right = try logicalAnd(run && !left.asBool)
            left = .bool(left.asBool || right.asBool)
        }
        return left
    }

    private func logicalAnd(_ run: Bool) throws -> EvalValue {
        var left = try comparison(run)
        while accept("&&") || (isWord("and") && { position += 1; return true }()) {
            let right = try comparison(run && left.asBool)
            left = .bool(left.asBool && right.asBool)
        }
        return left
    }

    private func comparison(_ run: Bool) throws -> EvalValue {
        var left = try additive(run)
        while case .op(let op) = peek, ["==", "!=", "<>", ">", "<", ">=", "<=", "~<", "~>", "~~", "~!", "$=", "$<", "$~"].contains(op) {
            position += 1
            left = try Self.binary(op, left, try additive(run))
        }
        return left
    }

    private func additive(_ run: Bool) throws -> EvalValue {
        var left = try multiplicative(run)
        while case .op(let op) = peek, op == "+" || op == "-" {
            position += 1
            left = try Self.binary(op, left, try multiplicative(run))
        }
        return left
    }

    private func multiplicative(_ run: Bool) throws -> EvalValue {
        var left = try unary(run)
        while true {
            if case .op(let op) = peek, op == "*" || op == "/" {
                position += 1
                left = try Self.binary(op, left, try unary(run))
            } else if isWord("mod") {
                position += 1
                left = try Self.binary("mod", left, try unary(run))
            } else if isWord("as") {
                position += 1
                guard case .ident(let type) = peek else { throw EvalError(message: "Expected a type after “as”") }
                position += 1
                left = Self.convert(left, to: type.lowercased())
            } else { return left }
        }
    }

    private func unary(_ run: Bool) throws -> EvalValue {
        if accept("!") { return .bool(!(try unary(run)).asBool) }
        if isWord("not") { position += 1; return .bool(!(try unary(run)).asBool) }
        if accept("-") { return .number(-(try unary(run)).asNumber) }
        if accept("+") { return try unary(run) }
        return try primary(run)
    }

    private func primary(_ run: Bool) throws -> EvalValue {
        switch peek {
        case .number(let n): position += 1; return .number(n)
        case .string(let s): position += 1; return .string(s)
        case .op("("):
            position += 1
            let value = try expression(execute: run)
            try expect(")")
            return value
        case .ident(let name):
            position += 1
            let lower = name.lowercased()
            if lower == "true" { return .bool(true) }
            if lower == "false" { return .bool(false) }
            if accept("(") {
                var args: [EvalValue] = []
                if !accept(")") {
                    repeat { args.append(try expression(execute: run)) } while accept(",")
                    try expect(")")
                }
                return run ? try EvalFunctions.call(lower, args) : .bool(false)
            }
            if let value = variables[lower] ?? lookup?(lower) { return value }
            return run ? .string("") : .bool(false)
        default:
            throw EvalError(message: "Unexpected input")
        }
    }

    // MARK: Operators

    static func convert(_ value: EvalValue, to type: String) -> EvalValue {
        switch type {
        case "bool": return .bool(value.asBool)
        case "int", "uint", "int64", "uint64": return .number(value.asNumber.rounded(.towardZero))
        case "double": return .number(value.asNumber)
        case "str", "string", "path": return .string(value.asString)
        case "date": return EvalFunctions.parseDate(value.asString).map(EvalValue.date) ?? value
        default: return value
        }
    }

    static func binary(_ op: String, _ a: EvalValue, _ b: EvalValue) throws -> EvalValue {
        switch op {
        case "+":
            if a.isNumeric && b.isNumeric { return .number(a.asNumber + b.asNumber) }
            if case .string = a { return .string(a.asString + b.asString) }
            if case .string = b { return .string(a.asString + b.asString) }
            return .number(a.asNumber + b.asNumber)
        case "-": return .number(a.asNumber - b.asNumber)
        case "*": return .number(a.asNumber * b.asNumber)
        case "/":
            guard b.asNumber != 0 else { throw EvalError(message: "Division by zero") }
            return .number(a.asNumber / b.asNumber)
        case "mod":
            guard b.asNumber != 0 else { throw EvalError(message: "Division by zero") }
            return .number(a.asNumber.truncatingRemainder(dividingBy: b.asNumber))
        case "==": return .bool(equal(a, b))
        case "!=", "<>": return .bool(!equal(a, b))
        case ">": return .bool(compare(a, b) == .orderedDescending)
        case "<": return .bool(compare(a, b) == .orderedAscending)
        case ">=": return .bool(compare(a, b) != .orderedAscending)
        case "<=": return .bool(compare(a, b) != .orderedDescending)
        case "~<": return .bool(a.asString.lowercased().hasPrefix(b.asString.lowercased()))
        case "~>": return .bool(a.asString.lowercased().hasSuffix(b.asString.lowercased()))
        case "~~": return .bool(a.asString.range(of: b.asString, options: .caseInsensitive) != nil)
        case "~!": return .bool(a.asString.range(of: b.asString, options: .caseInsensitive) == nil)
        case "$=":
            let x = Set(a.asString.lowercased().split(separator: " ")), y = Set(b.asString.lowercased().split(separator: " "))
            return .bool(!y.isEmpty && y.isSubset(of: x))
        case "$<":
            let words = a.asString.lowercased().split(separator: " ")
            return .bool(b.asString.lowercased().split(separator: " ").allSatisfy { p in words.contains { $0.hasPrefix(p) } })
        case "$~": return .bool(OpusPathPattern.matches(a.asString, glob: b.asString))
        default: throw EvalError(message: "Unknown operator \(op)")
        }
    }

    private static func equal(_ a: EvalValue, _ b: EvalValue) -> Bool {
        if case .string = a, case .string = b { return a.asString.caseInsensitiveCompare(b.asString) == .orderedSame }
        if case .date(let x) = a, case .date(let y) = b { return x == y }
        if a.isNumeric || b.isNumeric { return a.asNumber == b.asNumber }
        return a.asString.caseInsensitiveCompare(b.asString) == .orderedSame
    }

    private static func compare(_ a: EvalValue, _ b: EvalValue) -> ComparisonResult {
        if case .string = a, case .string = b { return a.asString.localizedStandardCompare(b.asString) }
        let x = a.asNumber, y = b.asNumber
        return x < y ? .orderedAscending : (x > y ? .orderedDescending : .orderedSame)
    }
}
