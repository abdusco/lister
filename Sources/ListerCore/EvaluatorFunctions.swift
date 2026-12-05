import Foundation

/// The evaluator's built-in functions (a subset of the reference pages).
enum EvalFunctions {

    private static let dateFormats = ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy-MM-dd", "yyyyMMdd", "yyyy/MM/dd"]

    private static func dateFormatters() -> [DateFormatter] {
        let key = "dev.lister.eval.parseDateFormatters"
        if let existing = Thread.current.threadDictionary[key] as? [DateFormatter] { return existing }
        let posix = Locale(identifier: "en_US_POSIX")
        let built = dateFormats.map { format -> DateFormatter in
            let f = DateFormatter()
            f.dateFormat = format
            f.locale = posix
            return f
        }
        Thread.current.threadDictionary[key] = built
        return built
    }

    private static let regexLock = NSLock()
    private static var regexCache: [String: NSRegularExpression] = [:]

    private static func cachedRegex(_ pattern: String) -> NSRegularExpression? {
        regexLock.lock()
        if let cached = regexCache[pattern] {
            regexLock.unlock()
            return cached
        }
        regexLock.unlock()

        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        regexLock.lock()
        if regexCache.count >= 128 { regexCache.removeAll(keepingCapacity: true) }
        regexCache[pattern] = re
        regexLock.unlock()
        return re
    }

    static func parseDate(_ text: String) -> Date? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        for f in dateFormatters() {
            if let d = f.date(from: trimmed) { return d }
        }
        return nil
    }

    static func call(_ name: String, _ a: [EvalValue]) throws -> EvalValue {
        func s(_ i: Int) -> String { i < a.count ? a[i].asString : "" }
        func n(_ i: Int) -> Double { i < a.count ? a[i].asNumber : 0 }
        func need(_ count: Int) throws {
            guard a.count >= count else { throw EvalError(message: "\(name)() needs \(count) argument(s)") }
        }
        switch name {
        case "len": try need(1); return .number(Double(s(0).count))
        case "left": try need(2); return .string(String(s(0).prefix(max(Int(n(1)), 0))))
        case "right": try need(2); return .string(String(s(0).suffix(max(Int(n(1)), 0))))
        case "mid":
            try need(2)
            let chars = Array(s(0))
            let start = min(max(Int(n(1)), 0), chars.count)
            let length = a.count > 2 ? max(Int(n(2)), 0) : chars.count
            return .string(String(chars[start..<min(start + length, chars.count)]))
        case "ucase", "upper": try need(1); return .string(s(0).uppercased())
        case "lcase", "lower": try need(1); return .string(s(0).lowercased())
        case "capitalize": try need(1); return .string(s(0).capitalized)
        case "trim": try need(1); return .string(s(0).trimmingCharacters(in: .whitespaces))
        case "reverse": try need(1); return .string(String(s(0).reversed()))
        case "replace":
            try need(3)
            return .string(s(0).replacingOccurrences(of: s(1), with: s(2), options: a.count > 3 && a[3].asBool ? [] : .caseInsensitive))
        case "instr":
            try need(2)
            guard let r = s(0).range(of: s(1), options: .caseInsensitive) else { return .number(-1) }
            return .number(Double(s(0).distance(from: s(0).startIndex, to: r.lowerBound)))
        case "contains": try need(2); return .bool(s(0).range(of: s(1), options: .caseInsensitive) != nil)
        case "strcmp":
            try need(2)
            let r = s(0).compare(s(1), options: a.count > 2 && a[2].asBool ? .caseInsensitive : [])
            return .number(r == .orderedAscending ? -1 : (r == .orderedDescending ? 1 : 0))
        case "match": try need(2); return .bool(OpusPathPattern.matches(s(0), glob: s(1)))
        case "regex", "regexs":
            try need(2)
            guard let expression = cachedRegex(s(1)) else {
                throw EvalError(message: "Bad regular expression")
            }
            let text = s(0)
            let range = NSRange(text.startIndex..., in: text)
            guard let found = expression.firstMatch(in: text, range: range) else { return a.count > 2 ? .string("") : .bool(false) }
            guard a.count > 2 else { return .bool(true) }
            var out = s(2)
            for group in stride(from: found.numberOfRanges - 1, through: 0, by: -1) {
                let part = Range(found.range(at: group), in: text).map { String(text[$0]) } ?? ""
                out = out.replacingOccurrences(of: "\\\(group)", with: part)
            }
            return .string(out)
        case "isdigit": try need(1); return .bool(!s(0).isEmpty && s(0).allSatisfy(\.isNumber))
        case "isalpha": try need(1); return .bool(!s(0).isEmpty && s(0).allSatisfy(\.isLetter))
        case "isupper": try need(1); return .bool(!s(0).isEmpty && s(0) == s(0).uppercased() && s(0) != s(0).lowercased())
        case "islower": try need(1); return .bool(!s(0).isEmpty && s(0) == s(0).lowercased() && s(0) != s(0).uppercased())
        case "chr": try need(1); return .string(UnicodeScalar(UInt32(max(n(0), 0))).map { String(Character($0)) } ?? "")
        case "asc": try need(1); return .number(Double(s(0).unicodeScalars.first?.value ?? 0))
        case "fileext":
            try need(1)
            let ext = (s(0) as NSString).pathExtension
            return .string(ext.isEmpty ? "" : "." + ext)
        case "stem": try need(1); return .string(((s(0) as NSString).lastPathComponent as NSString).deletingPathExtension)
        case "parent": try need(1); return .string((s(0) as NSString).deletingLastPathComponent)
        case "filepart": try need(1); return .string((s(0) as NSString).lastPathComponent)
        case "exists": try need(1); return .bool(FileManager.default.fileExists(atPath: s(0)))
        case "isdir":
            try need(1)
            var d: ObjCBool = false
            return .bool(FileManager.default.fileExists(atPath: s(0), isDirectory: &d) && d.boolValue)
        case "isfile":
            try need(1)
            var d: ObjCBool = false
            return .bool(FileManager.default.fileExists(atPath: s(0), isDirectory: &d) && !d.boolValue)
        case "abs": try need(1); return .number(abs(n(0)))
        case "floor": try need(1); return .number(floor(n(0)))
        case "ceil": try need(1); return .number(ceil(n(0)))
        case "round": try need(1); return .number(a.count > 1 ? (n(0) * pow(10, n(1))).rounded() / pow(10, n(1)) : n(0).rounded())
        case "sqrt": try need(1); return .number(sqrt(n(0)))
        case "pow": try need(2); return .number(pow(n(0), n(1)))
        case "min": try need(1); return .number(a.map(\.asNumber).min() ?? 0)
        case "max": try need(1); return .number(a.map(\.asNumber).max() ?? 0)
        case "val": try need(1); return .number(Double(s(0)) ?? 0)
        case "string": try need(1); return .string(s(0))
        case "now": return .date(Date())
        case "age":
            try need(1)
            if case .date(let d) = a[0] { return .number(Date().timeIntervalSince(d) / 86400) }
            return .number(0)
        case "datepart":
            try need(2)
            guard case .date(let d) = a[0] else { return .number(0) }
            let cal = Calendar.current
            switch s(1).lowercased() {
            case "year", "y": return .number(Double(cal.component(.year, from: d)))
            case "month", "m": return .number(Double(cal.component(.month, from: d)))
            case "day", "d": return .number(Double(cal.component(.day, from: d)))
            case "hour": return .number(Double(cal.component(.hour, from: d)))
            case "minute": return .number(Double(cal.component(.minute, from: d)))
            case "second": return .number(Double(cal.component(.second, from: d)))
            case "weekday": return .number(Double(cal.component(.weekday, from: d) - 1))
            default: throw EvalError(message: "Unknown date part")
            }
        case "datediff":
            try need(3)
            guard case .date(let x) = a[0], case .date(let y) = a[1] else { return .number(0) }
            let seconds = x.timeIntervalSince(y)
            switch s(2).lowercased() {
            case "second": return .number(seconds)
            case "minute": return .number(seconds / 60)
            case "hour": return .number(seconds / 3600)
            default: return .number(seconds / 86400)
            }
        case "parsedate": try need(1); return parseDate(s(0)).map(EvalValue.date) ?? .string("")
        case "typeof":
            try need(1)
            switch a[0] {
            case .bool: return .string("bool")
            case .number: return .string("double")
            case .string: return .string("str")
            case .date: return .string("date")
            }
        case "output": return .bool(true)
        default: throw EvalError(message: "Unknown function \(name)()")
        }
    }
}
