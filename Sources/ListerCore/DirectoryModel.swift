import Foundation

public struct DirectoryListing: Sendable {
    public let url: URL
    public let allItems: [FileItem]
    public let visibleItems: [FileItem]
    public let skipped: Int
    public let duration: TimeInterval
    /// Set when the directory could not be read at all.
    public let error: String?
}

/// Reads directories off the main thread and produces sorted, filtered listings.
///
/// Opus keeps huge directories responsive by never blocking the UI thread on
/// `readdir`; this mirrors that by doing all enumeration on a background queue
/// and delivering exactly one result per request.
public final class DirectoryModel {
    private let queue = DispatchQueue(label: "dev.lister.directory", qos: .userInitiated)
    private let fileManager = FileManager.default

    public init() {}

    public func load(url: URL,
                     order: SortOrder,
                     filter: FileFilter,
                     completion: @escaping @Sendable (DirectoryListing) -> Void) {
        queue.async {
            let listing = Self.read(url: url, order: order, filter: filter)
            DispatchQueue.main.async { completion(listing) }
        }
    }

    /// Synchronous read used by tests and by background prefetch.
    public static func read(url: URL, order: SortOrder, filter: FileFilter) -> DirectoryListing {
        let started = Date()
        let fileManager = FileManager()
        let matcher = filter.matcher()

        var collected: [FileItem] = []
        var skipped = 0
        var failure: String?

        let keys = FileItem.resourceKeys
        guard let enumerator = fileManager.enumerator(
            at: url,
            includingPropertiesForKeys: keys,
            options: [.skipsSubdirectoryDescendants, .skipsPackageDescendants],
            errorHandler: { _, _ in
                skipped += 1
                return true
            }
        ) else {
            return DirectoryListing(url: url, allItems: [], visibleItems: [], skipped: 0,
                                    duration: Date().timeIntervalSince(started),
                                    error: "Cannot read folder")
        }

        for case let child as URL in enumerator {
            guard let values = try? child.resourceValues(forKeys: Set(keys)) else {
                skipped += 1
                continue
            }
            let item = FileItem(url: child, values: values)
            collected.append(item)
        }

        if !collected.isEmpty {
            // A directory that enumerates to nothing but has contents that are all
            // unreadable is indistinguishable from empty here; surface the count.
            failure = nil
        } else if !fileManager.isReadableFile(atPath: url.path) {
            failure = "Permission denied"
        }

        let all = FileSorter.sort(collected, by: order)
        let visible = all.filter { item in
            if !filter.showHidden && item.isHidden { return false }
            if let matcher, !matcher(item.name) { return false }
            return true
        }

        return DirectoryListing(url: url,
                                allItems: all,
                                visibleItems: visible,
                                skipped: skipped,
                                duration: Date().timeIntervalSince(started),
                                error: failure)
    }
}
