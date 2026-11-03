import Foundation

/// One visible Details column, in display order.
public struct FormatColumn: Codable, Equatable, Sendable {
    public var id: String
    public var width: Double

    public init(id: String, width: Double) {
        self.id = id
        self.width = width
    }
}

/// The part of a folder's look that Opus calls its format: view mode, sort,
/// grouping and the Details columns.
public struct FolderFormat: Codable, Equatable, Sendable {
    public var viewMode: ViewMode
    public var sort: ListingSort
    public var grouping: Grouping?
    /// Visible Details columns in order. `nil` leaves the columns as they are,
    /// which is what formats remembered before columns were kept decode to.
    public var columns: [FormatColumn]?
    /// Thumbnails in the Details and List rows. `nil` follows the Settings
    /// default, which is also what formats remembered before this existed
    /// decode to.
    public var thumbnails: Bool?

    public init(viewMode: ViewMode, sort: ListingSort, grouping: Grouping? = nil, columns: [FormatColumn]? = nil,
                thumbnails: Bool? = nil) {
        self.viewMode = viewMode
        self.sort = sort
        self.grouping = grouping
        self.columns = columns
        self.thumbnails = thumbnails
    }
}

/// Opus's auto-remembered formats: the format of the most recently used folders
/// is kept for this session and applied again when they are visited. Folders
/// without an entry leave the display as it is.
public struct AutoFolderFormats: Codable, Equatable, Sendable {
    public var limit: Int
    /// Most recently used last.
    private var order: [String] = []
    private var formats: [String: FolderFormat] = [:]

    public init(limit: Int = 200) { self.limit = limit }

    public var count: Int { order.count }

    public func format(for url: URL) -> FolderFormat? { formats[FolderFormatKey.of(url)] }

    public mutating func remember(_ format: FolderFormat, for url: URL) {
        let key = FolderFormatKey.of(url)
        order.removeAll { $0 == key }
        order.append(key)
        formats[key] = format
        while order.count > limit { formats[order.removeFirst()] = nil }
    }

    public mutating func forget(_ url: URL) {
        let key = FolderFormatKey.of(url)
        order.removeAll { $0 == key }
        formats[key] = nil
    }
}

/// A format saved on purpose for one folder, optionally covering its sub-folders.
public struct SavedFolderFormat: Codable, Equatable, Sendable {
    public var format: FolderFormat
    public var includeSubfolders: Bool

    public init(format: FolderFormat, includeSubfolders: Bool = false) {
        self.format = format
        self.includeSubfolders = includeSubfolders
    }
}

/// Opus's path formats: kept until removed, with no limit.
public struct SavedFolderFormats: Codable, Equatable, Sendable {
    private var entries: [String: SavedFolderFormat] = [:]

    public init() {}

    public var count: Int { entries.count }
    public var paths: [String] { entries.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending } }

    public func entry(forPath path: String) -> SavedFolderFormat? { entries[path] }

    public mutating func save(_ format: FolderFormat, for url: URL, includeSubfolders: Bool = false) {
        entries[FolderFormatKey.of(url)] = SavedFolderFormat(format: format, includeSubfolders: includeSubfolders)
    }

    public mutating func forget(_ url: URL) { entries[FolderFormatKey.of(url)] = nil }
    public mutating func forget(path: String) { entries[path] = nil }

    /// The folder's own saved format, or else the nearest enclosing folder's
    /// when that one was saved for its sub-folders too.
    public func match(for url: URL) -> (path: String, entry: SavedFolderFormat)? {
        var path = FolderFormatKey.of(url)
        if let own = entries[path] { return (path, own) }
        while path != "/" && !path.isEmpty {
            path = (path as NSString).deletingLastPathComponent
            if let entry = entries[path], entry.includeSubfolders { return (path, entry) }
        }
        return nil
    }
}

/// Where a folder's format came from, as Opus explains it on the status bar.
public enum FolderFormatSource: Equatable, Sendable {
    /// Changes made in this folder, remembered automatically.
    case remembered
    /// Saved for this folder, or inherited from `path` saved for its sub-folders.
    case saved(path: String, inherited: Bool)
    /// The format saved for all folders.
    case userDefault

    public var summary: String {
        switch self {
        case .remembered: return "Remembered from the last time you changed this folder"
        case .saved(let path, false): return "Saved for this folder (\(path))"
        case .saved(let path, true): return "Saved for \(path) and its sub-folders"
        case .userDefault: return "The default format for all folders"
        }
    }
}

public enum FolderFormatResolver {
    /// Picks the format for `url`: a remembered change wins, then a saved
    /// format for the folder or an enclosing one, then the default. `nil`
    /// leaves the display as it is.
    public static func resolve(for url: URL, remembered: AutoFolderFormats, saved: SavedFolderFormats,
                               userDefault: FolderFormat?) -> (format: FolderFormat, source: FolderFormatSource)? {
        if let format = remembered.format(for: url) { return (format, .remembered) }
        if let match = saved.match(for: url) {
            return (match.entry.format, .saved(path: match.path, inherited: match.path != FolderFormatKey.of(url)))
        }
        if let userDefault { return (userDefault, .userDefault) }
        return nil
    }
}

enum FolderFormatKey {
    static func of(_ url: URL) -> String {
        let path = url.standardizedFileURL.path
        return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }
}
