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

    public static func relativeDate(_ date: Date?) -> String? {
        guard let date else { return nil }
        return relativeFormatter.localizedString(for: date, relativeTo: Date())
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
        let expanded = (url.path as NSString).expandingTildeInPath
        return URL(fileURLWithPath: expanded).standardizedFileURL
    }

    public static func normalize(path: String) -> URL {
        normalize(URL(fileURLWithPath: path))
    }

    public static func parent(of url: URL) -> URL? {
        let standardized = url.standardizedFileURL
        guard standardized.path != "/" else { return nil }
        return standardized.deletingLastPathComponent()
    }

    /// Split a path into clickable breadcrumb segments, root first.
    public static func breadcrumbs(for url: URL) -> [(title: String, url: URL)] {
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
