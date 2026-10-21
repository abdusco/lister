import Foundation

public struct DirectoryListing: Sendable {
    public let url: URL
    public let allItems: [FileItem]
    public let visibleItems: [FileItem]
    public let skipped: Int
    public let duration: TimeInterval
    /// Set when the directory could not be read at all.
    public let error: String?

    public init(url: URL,
                allItems: [FileItem],
                visibleItems: [FileItem],
                skipped: Int,
                duration: TimeInterval,
                error: String?) {
        self.url = url
        self.allItems = allItems
        self.visibleItems = visibleItems
        self.skipped = skipped
        self.duration = duration
        self.error = error
    }

    /// Re-derives a listing after sorting or filtering changed, without
    /// touching the filesystem again.
    public func replacing(allItems: [FileItem], visibleItems: [FileItem]) -> DirectoryListing {
        DirectoryListing(url: url,
                         allItems: allItems,
                         visibleItems: visibleItems,
                         skipped: skipped,
                         duration: duration,
                         error: error)
    }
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
                     order: ListingSort,
                     filter: FileFilter,
                     completion: @escaping @MainActor @Sendable (DirectoryListing) -> Void) {
        queue.async {
            let listing = Self.read(url: url, order: order, filter: filter)
            DispatchQueue.main.async { completion(listing) }
        }
    }

    /// Synchronous read used by tests and by background prefetch.
    public static func read(url: URL, order: ListingSort, filter: FileFilter) -> DirectoryListing {
        let started = Date()
        let fileManager = FileManager()
        let matcher = filter.matcher()

        var collected: [FileItem] = []
        var skipped = 0
        var failure: String?

        let keys = FileItem.resourceKeys
        // `contentsOfDirectory` is the right primitive for a single-folder
        // listing: it returns direct children only, keeps symlinks intact and
        // never descends into packages. `FileManager.enumerator` with
        // `.skipsPackageDescendants` silently drops every application bundle,
        // which is exactly what a file manager must not do.
        guard let children = try? fileManager.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: keys,
            options: []
        ) else {
            return DirectoryListing(url: url, allItems: [], visibleItems: [], skipped: 0,
                                    duration: Date().timeIntervalSince(started),
                                    error: "Cannot read folder")
        }

        for child in children {
            guard let values = try? child.resourceValues(forKeys: Set(keys)) else {
                skipped += 1
                continue
            }
            collected.append(FileItem(url: child, values: values))
        }

        if collected.isEmpty, !fileManager.isReadableFile(atPath: url.path) {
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
