import Foundation

/// The part of a folder's look that Opus calls its format: view mode and sort.
public struct FolderFormat: Codable, Equatable, Sendable {
    public var viewMode: ViewMode
    public var sort: ListingSort
    public var grouping: Grouping?

    public init(viewMode: ViewMode, sort: ListingSort, grouping: Grouping? = nil) {
        self.viewMode = viewMode
        self.sort = sort
        self.grouping = grouping
    }
}

/// Opus's auto-remembered formats: the format of the most recently used folders
/// is kept and applied again when they are visited. Folders without an entry
/// leave the display as it is.
public struct AutoFolderFormats: Codable, Equatable, Sendable {
    public var limit: Int
    /// Most recently used last.
    private var order: [String] = []
    private var formats: [String: FolderFormat] = [:]

    public init(limit: Int = 200) { self.limit = limit }

    public var count: Int { order.count }

    public func format(for url: URL) -> FolderFormat? { formats[Self.key(url)] }

    public mutating func remember(_ format: FolderFormat, for url: URL) {
        let key = Self.key(url)
        order.removeAll { $0 == key }
        order.append(key)
        formats[key] = format
        while order.count > limit { formats[order.removeFirst()] = nil }
    }

    public mutating func forget(_ url: URL) {
        let key = Self.key(url)
        order.removeAll { $0 == key }
        formats[key] = nil
    }

    private static func key(_ url: URL) -> String { url.standardizedFileURL.path }
}
