import Foundation

/// How dates are shown in listings. `Set FRIENDLYDATES`.
public enum FriendlyDates: String, Sendable, CaseIterable {
    case off, today, normal
}

public enum Format {
    public static func bytes(_ count: Int64) -> String {
        guard count > 0 else { return count == 0 ? "0 bytes" : "" }
        return ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
    }

    public static func bytesShort(_ count: Int64) -> String {
        guard count > 0 else { return "—" }
        return ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter
    }()

    public static func date(_ date: Date?) -> String {
        guard let date else { return "—" }
        return dateFormatter.string(from: date)
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter
    }()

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
        } else if calendar.isDate(date, inSameDayAs: now) {
            name = "Today"
        } else if friendly == .normal,
                  let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
                  calendar.isDate(date, inSameDayAs: yesterday) {
            name = "Yesterday"
        } else {
            name = nil
        }
        guard let name else { return dateFormatter.string(from: date) }
        return "\(name), \(timeFormatter.string(from: date))"
    }

    public static func relativeDate(_ date: Date?, now: Date = Date()) -> String? {
        guard let date else { return nil }
        guard abs(date.timeIntervalSince(now)) >= 5 else { return "just now" }
        return relativeFormatter.localizedString(for: date, relativeTo: now)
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

    /// Compact, human-oriented abstraction of a byte count for the status bar.
    public static func itemCount(_ count: Int, noun: String = "item") -> String {
        "\(count) \(noun)\(count == 1 ? "" : "s")"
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
