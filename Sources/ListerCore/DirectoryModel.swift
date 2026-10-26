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
/// Opus's Flat View: the folder's sub-folders shown as if they were one.
public enum FlatView: String, CaseIterable, Sendable {
    case off
    /// Files and sub-folders from every level, together.
    case mixed
    /// Only the files; the sub-folders themselves are left out.
    case mixedNoFolders

    public var title: String {
        switch self {
        case .off: return "Off"
        case .mixed: return "Mixed"
        case .mixedNoFolders: return "Mixed (No Folders)"
        }
    }

    /// The mode the Flat View button moves to next.
    public var next: FlatView {
        switch self {
        case .off: return .mixed
        case .mixed: return .mixedNoFolders
        case .mixedNoFolders: return .off
        }
    }
}

public final class DirectoryModel {
    private let queue = DispatchQueue(label: "dev.lister.directory", qos: .userInitiated)
    private let fileManager = FileManager.default

    public init() {}

    public func load(url: URL,
                     order: ListingSort,
                     filter: FileFilter,
                     flat: FlatView = .off,
                     completion: @escaping @MainActor @Sendable (DirectoryListing) -> Void) {
        queue.async {
            let listing = Self.read(url: url, order: order, filter: filter, flat: flat)
            DispatchQueue.main.async { completion(listing) }
        }
    }

    /// Synchronous read used by tests and by background prefetch.
    /// The most items a flat view will gather, so that flattening a home folder
    /// cannot run away.
    public static let flatLimit = 200_000

    public static func read(url: URL, order: ListingSort, filter: FileFilter, flat: FlatView = .off) -> DirectoryListing {
        let started = Date()
        if let endpoint = RemoteEndpoint(url: url) {
            return readRemote(url: url, endpoint: endpoint, order: order, filter: filter, started: started)
        }
        let fileManager = FileManager()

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

        var pending: [[URL]] = [children]
        while let batch = pending.popLast() {
            for child in batch {
                guard let values = try? child.resourceValues(forKeys: Set(keys)) else {
                    skipped += 1
                    continue
                }
                let item = FileItem(url: child, values: values)
                if flat == .off || flat == .mixed || !item.isDirectory || item.isPackage {
                    collected.append(item)
                }
                guard flat != .off, item.isBrowsable, !item.isSymlink,
                      filter.showHidden || !item.isHidden,
                      collected.count < flatLimit,
                      let inner = try? fileManager.contentsOfDirectory(at: child, includingPropertiesForKeys: keys, options: [])
                else { continue }
                pending.append(inner)
            }
        }

        if collected.isEmpty, !fileManager.isReadableFile(atPath: url.path) {
            failure = "Permission denied"
        }

        let all = FileSorter.sort(collected, by: order)
        let visible = filter.apply(to: all, flat: flat != .off)

        return DirectoryListing(url: url,
                                allItems: all,
                                visibleItems: visible,
                                skipped: skipped,
                                duration: Date().timeIntervalSince(started),
                                error: failure)
    }

    /// Lists a folder on an SFTP or FTP server. Flat View doesn't apply.
    private static func readRemote(url: URL, endpoint: RemoteEndpoint, order: ListingSort,
                                   filter: FileFilter, started: Date) -> DirectoryListing {
        let path = RemotePath.path(of: url)
        do {
            let entries = try RemoteSessions.shared.withConnection(endpoint) { try $0.list(path.isEmpty ? "/" : path) }
            DebugLog.shared.debug("Remote", "Listed \(endpoint.url(path: path).absoluteString): \(entries.count) items in "
                                  + String(format: "%.0f ms", Date().timeIntervalSince(started) * 1000))
            let items = entries.map { FileItem(remote: $0, url: endpoint.url(path: RemotePath.join(path.isEmpty ? "/" : path, $0.name))) }
            let all = FileSorter.sort(items, by: order)
            return DirectoryListing(url: url, allItems: all, visibleItems: filter.apply(to: all, flat: false), skipped: 0,
                                    duration: Date().timeIntervalSince(started), error: nil)
        } catch {
            return DirectoryListing(url: url, allItems: [], visibleItems: [], skipped: 0,
                                    duration: Date().timeIntervalSince(started), error: error.localizedDescription)
        }
    }
}
