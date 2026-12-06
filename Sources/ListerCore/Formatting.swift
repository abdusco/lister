import Foundation

/// How dates are shown in listings. `Set FRIENDLYDATES`.
public enum FriendlyDates: String, Sendable, CaseIterable {
    case off, today, normal
}

public enum Format {
    private static func byteFormatter() -> ByteCountFormatter {
        let key = "dev.lister.format.bytes"
        if let existing = Thread.current.threadDictionary[key] as? ByteCountFormatter { return existing }
        let f = ByteCountFormatter()
        f.countStyle = .file
        Thread.current.threadDictionary[key] = f
        return f
    }

    public static func bytes(_ count: Int64) -> String {
        guard count > 0 else { return count == 0 ? "0 bytes" : "" }
        return byteFormatter().string(fromByteCount: count)
    }

    public static func bytesShort(_ count: Int64) -> String {
        guard count > 0 else { return "—" }
        return byteFormatter().string(fromByteCount: count)
    }

    private static func dateFormatter() -> DateFormatter {
        let key = "dev.lister.format.date"
        if let existing = Thread.current.threadDictionary[key] as? DateFormatter { return existing }
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        Thread.current.threadDictionary[key] = formatter
        return formatter
    }

    private static func relativeFormatter() -> RelativeDateTimeFormatter {
        let key = "dev.lister.format.relative"
        if let existing = Thread.current.threadDictionary[key] as? RelativeDateTimeFormatter { return existing }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        Thread.current.threadDictionary[key] = formatter
        return formatter
    }

    public static func date(_ date: Date?) -> String {
        guard let date else { return "—" }
        return dateFormatter().string(from: date)
    }

    private static func timeFormatter() -> DateFormatter {
        let key = "dev.lister.format.time"
        if let existing = Thread.current.threadDictionary[key] as? DateFormatter { return existing }
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        Thread.current.threadDictionary[key] = formatter
        return formatter
    }

    private final class DayWindow {
        let calendarID: Calendar.Identifier
        let timeZoneID: String
        let startOfYesterday: Date
        let startOfToday: Date
        let startOfTomorrow: Date

        init(now: Date, calendar: Calendar) {
            calendarID = calendar.identifier
            timeZoneID = calendar.timeZone.identifier
            let today = calendar.startOfDay(for: now)
            startOfToday = today
            startOfYesterday = calendar.date(byAdding: .day, value: -1, to: today) ?? today.addingTimeInterval(-86400)
            startOfTomorrow = calendar.date(byAdding: .day, value: 1, to: today) ?? today.addingTimeInterval(86400)
        }
    }

    private static func dayWindow(for now: Date, calendar: Calendar) -> DayWindow {
        let key = "dev.lister.format.dayWindow"
        if let cached = Thread.current.threadDictionary[key] as? DayWindow,
           cached.calendarID == calendar.identifier,
           cached.timeZoneID == calendar.timeZone.identifier,
           now >= cached.startOfToday && now < cached.startOfTomorrow {
            return cached
        }
        let fresh = DayWindow(now: now, calendar: calendar)
        Thread.current.threadDictionary[key] = fresh
        return fresh
    }

    /// A date with recent days named, for `Set FRIENDLYDATES`.
    ///
    /// The grammar (`normal`, `today`, `off`) is from the binary, but what each
    /// style prints is not: here `today` names only today and `normal` also
    /// names yesterday. Anything older keeps the ordinary date.
    public static func date(_ date: Date?,
                            friendly: FriendlyDates,
                            now: Date = Date(),
                            calendar: Calendar = .current) -> String {
        guard let date else { return "—" }
        let name: String?
        if friendly == .off {
            name = nil
        } else {
            let window = dayWindow(for: now, calendar: calendar)
            if date >= window.startOfToday && date < window.startOfTomorrow {
                name = "Today"
            } else if friendly == .normal, date >= window.startOfYesterday && date < window.startOfToday {
                name = "Yesterday"
            } else {
                name = nil
            }
        }
        guard let name else { return dateFormatter().string(from: date) }
        return "\(name), \(timeFormatter().string(from: date))"
    }

    public static func relativeDate(_ date: Date?, now: Date = Date()) -> String? {
        guard let date else { return nil }
        guard abs(date.timeIntervalSince(now)) >= 5 else { return "just now" }
        return relativeFormatter().localizedString(for: date, relativeTo: now)
    }

    /// An image's aspect ratio as whole terms ("16:9") when they reduce to
    /// something readable, otherwise as a decimal against one ("1.85:1").
    public static func aspectRatio(width: Int, height: Int) -> String {
        guard width > 0, height > 0 else { return "" }
        var a = width, b = height
        while b != 0 { (a, b) = (b, a % b) }
        let w = width / a, h = height / a
        if max(w, h) <= 32 { return "\(w):\(h)" }
        let ratio = Double(width) / Double(height)
        return ratio >= 1 ? String(format: "%.2f:1", ratio) : String(format: "1:%.2f", 1 / ratio)
    }

    public static func abbreviatedPath(_ url: URL, homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) -> String {
        let path = url.path
        let home = homeDirectory.path
        guard !home.isEmpty, path.hasPrefix(home) else { return path }
        return "~" + path.dropFirst(home.count)
    }
}

public enum PathUtil {
    /// Expands `~`, resolves symlinks, and standardises the URL so that
    /// comparing two locations does not produce false negatives.
    public static func normalize(_ url: URL) -> URL {
        if RemotePath.isRemote(url) { return RemotePath.normalize(url) }
        let expanded = (url.path as NSString).expandingTildeInPath
        return URL(fileURLWithPath: expanded).standardizedFileURL
    }

    /// A typed location: a path, or a server URL such as `sftp://host/path`.
    public static func normalize(path: String) -> URL {
        if path.contains("://"), let url = URL(string: path), url.scheme != "file" {
            return url.scheme.flatMap({ RemoteProtocol(rawValue: $0.lowercased()) }) != nil ? RemotePath.normalize(url) : url
        }
        return normalize(URL(fileURLWithPath: path))
    }

    /// A string naming a location: the path for local folders, the whole URL
    /// for remote ones. `normalize(path:)` turns it back into a URL.
    public static func identity(_ url: URL) -> String {
        url.isFileURL ? url.standardizedFileURL.path : RemotePath.normalize(url).absoluteString
    }

    /// Compares paths already in use by the UI without asking the filesystem
    /// whether they exist. File operations still use `identity`.
    public static func pathKey(_ url: URL) -> String {
        guard url.isFileURL else { return RemotePath.normalize(url).absoluteString }
        let path = url.standardized.path
        // Foundation can shorten these macOS paths only after checking that
        // they exist. Keep the same key even for a copy that hasn't landed.
        for alias in ["/private/etc", "/private/tmp", "/private/var"]
        where path == alias || path.hasPrefix(alias + "/") {
            return String(path.dropFirst("/private".count))
        }
        return path
    }

    public static func parent(of url: URL) -> URL? {
        if let endpoint = RemoteEndpoint(url: url) {
            let path = RemotePath.normalize(url.path)
            guard !path.isEmpty, path != "/" else { return nil }
            return endpoint.url(path: RemotePath.parent(path))
        }
        let standardized = url.standardizedFileURL
        guard standardized.path != "/" else { return nil }
        return standardized.deletingLastPathComponent()
    }

    /// Split a path into clickable breadcrumb segments, root first.
    public static func breadcrumbs(for url: URL) -> [(title: String, url: URL)] {
        if let endpoint = RemoteEndpoint(url: url) {
            var result: [(String, URL)] = [(endpoint.displayName, endpoint.url(path: "/"))]
            var path = ""
            for part in RemotePath.normalize(url.path).split(separator: "/") {
                path += "/" + part
                result.append((String(part), endpoint.url(path: path)))
            }
            return result
        }
        var result: [(String, URL)] = []
        var current = url.standardizedFileURL
        while true {
            let name = current.path == "/" ? "/" : current.lastPathComponent
            result.append((name, current))
            guard current.path != "/" else { break }
            current = current.deletingLastPathComponent()
        }
        return result.reversed()
    }
}
