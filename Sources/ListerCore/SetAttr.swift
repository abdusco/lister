import Foundation
import ImageIO
import Darwin

/// A decoded Opus `SetAttr` command, mapped onto what a Mac can do.
///
/// Opus's attribute letters are Windows file attributes. Here **R** (read-only)
/// is the Finder's *Locked* flag, **H** is the hidden flag and **N** clears both.
/// The others (archive, system, compressed, encrypted, non-indexed) have no
/// Mac counterpart and are reported as unsupported. `DESCRIPTION` is the Finder
/// comment.
public struct SetAttrRequest: Equatable, Sendable {

    public enum TimeSource: Equatable, Sendable {
        case now
        case modified, created, parent
        case taken, digitized
        /// A date, a time, or both; what is left out keeps the file's own.
        case absolute(date: DateComponents?, time: DateComponents?)
    }

    public var setExactly: String?
    public var turnOn = ""
    public var turnOff = ""
    public var toggle = ""
    public var created: TimeSource?
    public var modified: TimeSource?
    public var description: String?
    public var recurse = false
    public var files: [String] = []
    /// Arguments that are understood but have nothing to act on here.
    public var unsupported: [String] = []

    public init() {}

    /// Whether the command names anything to change; if not, Opus opens its dialog.
    public var changesAnything: Bool {
        setExactly != nil || !turnOn.isEmpty || !turnOff.isEmpty || !toggle.isEmpty
            || created != nil || modified != nil || description != nil
    }

    // MARK: Decoding

    private static let valueKeywords: Set<String> = [
        "ATTR", "CLEARATTR", "SETATTR", "TOGGLEATTR", "CREATED", "MODIFIED", "DESCRIPTION", "SETDESCRIPTION", "FILE",
        "FILTER", "FILTERDEF", "META", "CHMOD", "COLLDATEADDED",
    ]

    public static func decode(_ command: OpusCommandLanguage.Command) -> SetAttrRequest {
        var request = SetAttrRequest()
        var values: [String: String] = [:]
        var consumed = Set<Int>()
        let arguments = command.arguments
        for (index, argument) in arguments.enumerated() {
            guard let keyword = argument.keyword else { continue }
            if keyword == "RECURSE" {
                request.recurse = argument.value.lowercased() != "no"
                continue
            }
            guard valueKeywords.contains(keyword) else {
                if keyword != "RESETOPTIONS" { request.unsupported.append(keyword) }
                continue
            }
            if !argument.value.isEmpty {
                values[keyword] = argument.value
            } else if index + 1 < arguments.count, arguments[index + 1].keyword == nil {
                values[keyword] = arguments[index + 1].value
                consumed.insert(index + 1)
            } else {
                values[keyword] = ""
            }
        }
        request.files = arguments.enumerated().compactMap { index, argument in
            argument.keyword == nil && !consumed.contains(index) ? argument.value : nil
        }
        if let file = values["FILE"], !file.isEmpty { request.files.append(file) }

        request.setExactly = values["ATTR"]
        request.turnOn = values["SETATTR"] ?? ""
        request.turnOff = values["CLEARATTR"] ?? ""
        request.toggle = values["TOGGLEATTR"] ?? ""
        if let text = values["CREATED"], !text.isEmpty { request.created = parseTime(text) }
        if let text = values["MODIFIED"], !text.isEmpty { request.modified = parseTime(text) }
        if let text = values["SETDESCRIPTION"] { request.description = text }
        else if let text = values["DESCRIPTION"], !text.isEmpty { request.description = text }
        for key in ["CHMOD", "COLLDATEADDED", "META", "FILTER", "FILTERDEF"] where values[key] != nil {
            request.unsupported.append(key)
        }
        return request
    }

    /// `now`, a source keyword, or `YYYYMMDD`, `YYYY-MM-DD`, `H:MM[:SS]` or both.
    public static func parseTime(_ text: String) -> TimeSource? {
        switch text.lowercased() {
        case "now": return .now
        case "modified": return .modified
        case "created": return .created
        case "parent": return .parent
        case "taken": return .taken
        case "digitized": return .digitized
        default: break
        }
        var date: DateComponents?
        var time: DateComponents?
        for part in text.split(separator: " ") {
            if part.contains(":") {
                let pieces = part.split(separator: ":").compactMap { Int($0) }
                guard pieces.count >= 2, pieces[0] < 24, pieces[1] < 60 else { return nil }
                time = DateComponents(hour: pieces[0], minute: pieces[1], second: pieces.count > 2 ? pieces[2] : 0)
            } else {
                let digits = part.replacingOccurrences(of: "-", with: "")
                guard digits.count == 8, let number = Int(digits) else { return nil }
                date = DateComponents(year: number / 10000, month: number / 100 % 100, day: number % 100)
            }
        }
        return date == nil && time == nil ? nil : .absolute(date: date, time: time)
    }
}

public enum AttributeEngine {

    public struct Report: Sendable {
        public var changed: [URL] = []
        public var failures: [String] = []
        public var unsupported: [String] = []
    }

    // MARK: Flags

    public static func isLocked(_ url: URL) -> Bool { flags(url) & UInt32(UF_IMMUTABLE) != 0 }
    public static func isHidden(_ url: URL) -> Bool { flags(url) & UInt32(UF_HIDDEN) != 0 }

    private static func flags(_ url: URL) -> UInt32 {
        var info = stat()
        return lstat(url.path, &info) == 0 ? info.st_flags : 0
    }

    private static func setFlags(_ url: URL, _ value: UInt32) -> Bool {
        chflags(url.path, value) == 0
    }

    // MARK: Applying

    /// Applies the request to each URL (and to what is inside folders, with `recurse`).
    public static func apply(_ request: SetAttrRequest, to urls: [URL], now: Date = Date()) -> Report {
        var report = Report()
        for letter in (request.setExactly ?? "") + request.turnOn + request.turnOff + request.toggle
        where !"RHNrhn".contains(letter) {
            let name = String(letter).uppercased()
            if !report.unsupported.contains("attribute \(name)") { report.unsupported.append("attribute \(name)") }
        }
        var targets: [URL] = []
        for url in urls {
            targets.append(url)
            if request.recurse, (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true,
               let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil) {
                targets += walker.compactMap { $0 as? URL }
            }
        }
        for url in targets { applyOne(request, to: url, now: now, report: &report) }
        return report
    }

    private static func applyOne(_ request: SetAttrRequest, to url: URL, now: Date, report: inout Report) {
        var touched = false
        func fail(_ what: String) { report.failures.append("\(url.lastPathComponent): \(what)") }

        // Timestamps go first: a locked file cannot be changed.
        let originalFlags = flags(url)
        let wasLocked = originalFlags & UInt32(UF_IMMUTABLE) != 0
        let needsUnlock = request.created != nil || request.modified != nil || request.description != nil
        if needsUnlock && wasLocked { _ = setFlags(url, originalFlags & ~UInt32(UF_IMMUTABLE)) }
        var attributes: [FileAttributeKey: Any] = [:]
        let existing = (try? FileManager.default.attributesOfItem(atPath: url.path)) ?? [:]
        if let spec = request.created, let date = resolve(spec, for: url, existing: existing[.creationDate] as? Date,
                                                           other: existing[.modificationDate] as? Date, now: now) {
            attributes[.creationDate] = date
        }
        if let spec = request.modified, let date = resolve(spec, for: url, existing: existing[.modificationDate] as? Date,
                                                            other: existing[.creationDate] as? Date, now: now) {
            attributes[.modificationDate] = date
        }
        if !attributes.isEmpty {
            do { try FileManager.default.setAttributes(attributes, ofItemAtPath: url.path); touched = true }
            catch { fail(error.localizedDescription) }
        }

        // The comment goes before the flags: a locked file cannot take one.
        if let text = request.description {
            if setFinderComment(text, on: url) { touched = true } else { fail("the comment could not be set") }
        }

        // Attributes, worked out from the flags as they were before any
        // temporary unlocking for the timestamps.
        var current = originalFlags
        func bit(_ letter: Character) -> UInt32? {
            switch Character(letter.uppercased()) {
            case "R": return UInt32(UF_IMMUTABLE)
            case "H": return UInt32(UF_HIDDEN)
            default: return nil
            }
        }
        let mask = UInt32(UF_IMMUTABLE) | UInt32(UF_HIDDEN)
        if let exact = request.setExactly {
            current &= ~mask
            for letter in exact { if let b = bit(letter) { current |= b } }
        }
        for letter in request.turnOn { if let b = bit(letter) { current |= b } }
        for letter in request.turnOff { if let b = bit(letter) { current &= ~b } }
        for letter in request.toggle { if let b = bit(letter) { current ^= b } }
        if current != flags(url) {
            if setFlags(url, current) { touched = true } else { fail("the flags could not be changed") }
        }

        if touched { report.changed.append(url) }
    }

    // MARK: Time

    static func resolve(_ spec: SetAttrRequest.TimeSource, for url: URL, existing: Date?, other: Date?, now: Date) -> Date? {
        switch spec {
        case .now: return now
        case .modified, .created: return other
        case .parent:
            return (try? FileManager.default.attributesOfItem(atPath: url.deletingLastPathComponent().path))?[.modificationDate] as? Date
        case .taken: return exifDate(url, key: kCGImagePropertyExifDateTimeOriginal)
        case .digitized: return exifDate(url, key: kCGImagePropertyExifDateTimeDigitized)
        case .absolute(let date, let time):
            var calendar = Calendar.current
            calendar.timeZone = .current
            var parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: existing ?? now)
            if let date { parts.year = date.year; parts.month = date.month; parts.day = date.day }
            if let time { parts.hour = time.hour; parts.minute = time.minute; parts.second = time.second }
            return calendar.date(from: parts)
        }
    }

    private static func exifDate(_ url: URL, key: CFString) -> Date? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any],
              let text = exif[key] as? String else { return nil }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return formatter.date(from: text)
    }

    // MARK: Finder comment

    private static let commentKey = "com.apple.metadata:kMDItemFinderComment"

    public static func finderComment(of url: URL) -> String? {
        let size = getxattr(url.path, commentKey, nil, 0, 0, 0)
        guard size > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard getxattr(url.path, commentKey, &buffer, size, 0, 0) == size,
              let value = try? PropertyListSerialization.propertyList(from: Data(buffer), options: [], format: nil) as? String
        else { return nil }
        return value
    }

    @discardableResult
    public static func setFinderComment(_ text: String, on url: URL) -> Bool {
        if text.isEmpty { return removexattr(url.path, commentKey, 0) == 0 || errno == ENOATTR }
        guard let data = try? PropertyListSerialization.data(fromPropertyList: text, format: .binary, options: 0) else { return false }
        return data.withUnsafeBytes { setxattr(url.path, commentKey, $0.baseAddress, data.count, 0, 0) } == 0
    }
}
