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

    // Do not prefetch descriptions: that would pay for every lookup before
    // consulting the process-wide cache. All other metadata remains per-file.
    private static let readKeys = FileItem.resourceKeys.filter { $0 != .localizedTypeDescriptionKey }
    private static let readKeySet = Set(readKeys)
    private static let fastKeySet = Set(FileItem.fastKeys)

    private static func item(url: URL, values: URLResourceValues) -> FileItem {
        FileItem(url: url, values: values, kind: DirectoryKindCache.shared.description(for: url, values: values))
    }

    /// - Parameter sorted: the listing already on screen for the same folder,
    ///   sorted by `order`. Given one, a refresh keeps every entry whose file
    ///   system record still matches, reads what is new or changed, and puts it
    ///   in its sorted place, so following a folder that changes often costs a
    ///   few milliseconds instead of a full read and sort. Leave it empty for a
    ///   read from scratch.
    public func load(url: URL,
                     order: ListingSort,
                     filter: FileFilter,
                     flat: FlatView = .off,
                     reusing sorted: [FileItem] = [],
                     invalidating paths: Set<String> = [],
                     completion: @escaping @MainActor @Sendable (DirectoryListing) -> Void) {
        queue.async {
            let listing = sorted.isEmpty || flat != .off
                ? Self.read(url: url, order: order, filter: filter, flat: flat)
                : Self.refresh(url: url, order: order, filter: filter, previous: sorted, invalidating: paths)
            DispatchQueue.main.async { completion(listing) }
        }
    }

    /// Reads only what changed since `previous`, which is the folder's listing
    /// as it was sorted by `order`.
    ///
    /// Every entry is still stat'ed — that is what tells it apart — but with
    /// `FileItem.fastKeys`, and an entry that has not changed keeps the item
    /// already built for it, so its type description, UTI and tags are not
    /// asked for again. Only new or changed entries get the full read, and
    /// they are inserted in place rather than sorting the folder again.
    static func refresh(url: URL, order: ListingSort, filter: FileFilter,
                        previous: [FileItem], invalidating paths: Set<String> = []) -> DirectoryListing {
        // Stat'ing entries one by one is a local file system idea. A server
        // folder is one request either way, so list it again.
        if RemoteEndpoint(url: url) != nil { return read(url: url, order: order, filter: filter) }
        let started = Date()
        let fileManager = FileManager()
        let keys = FileItem.fastKeys
        guard let children = try? fileManager.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: keys,
            options: []
        ) else {
            return DirectoryListing(url: url, allItems: [], visibleItems: [], skipped: 0,
                                    duration: Date().timeIntervalSince(started),
                                    error: "Cannot read folder")
        }

        var known: [String: FileItem] = [:]
        known.reserveCapacity(previous.count)
        for item in previous { known[item.name] = item }

        var present = Set<String>()
        present.reserveCapacity(children.count)
        /// Entries whose item no longer describes them: new files and rewrites.
        var changed: [FileItem] = []
        var changedNames = Set<String>()
        var skipped = 0
        let fastKeySet = Self.fastKeySet
        let readKeySet = Self.readKeySet
        let hasInvalidations = !paths.isEmpty
        // Past a quarter of the folder (an unzip, a build, a mass retag) the
        // entries are better read in one enumerated pass than one at a time.
        let changedLimit = max(64, previous.count / 4)
        for child in children {
            let name = child.lastPathComponent
            guard let values = try? child.resourceValues(forKeys: fastKeySet) else {
                skipped += 1
                continue
            }
            present.insert(name)
            let invalidated = hasInvalidations && paths.contains(child.standardizedFileURL.path)
            if !invalidated, let old = known[name], old.matchesFastRead(values) { continue }
            if changed.count >= changedLimit { return Self.read(url: url, order: order, filter: filter) }
            // New or rewritten: read everything the listing shows.
            if let full = try? child.resourceValues(forKeys: readKeySet) {
                changed.append(Self.item(url: child, values: full))
                changedNames.insert(name)
            } else if known[name] == nil {
                skipped += 1
            }
        }

        // The entries that stayed as they were are taken from the listing on
        // screen, so they keep both their item and their order. The changed
        // ones go in where they belong; sorting by size cannot do that, because
        // folders are ordered by totals calculated after the read.
        var all = previous.filter { present.contains($0.name) && !changedNames.contains($0.name) }
        if order.key == .size || changed.count > 16 {
            all.append(contentsOf: changed)
            all = FileSorter.sort(all, by: order)
        } else {
            for item in changed { FileSorter.insert(item, into: &all, by: order) }
        }

        return DirectoryListing(url: url,
                                allItems: all,
                                visibleItems: filter.apply(to: all, flat: false),
                                skipped: skipped,
                                duration: Date().timeIntervalSince(started),
                                error: nil)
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

        let readKeySet = Self.readKeySet
        let fastKeys = FileItem.fastKeys
        let fastKeySet = Self.fastKeySet
        // Bulk-prefetch basic records, not tags/UTIs: Foundation resolves those
        // serially during enumeration. The bounded workers below read the
        // remaining metadata before publishing the one complete listing.
        guard let children = try? fileManager.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: fastKeys,
            options: []
        ) else {
            return DirectoryListing(url: url, allItems: [], visibleItems: [], skipped: 0,
                                     duration: Date().timeIntervalSince(started),
                                     error: "Cannot read folder")
        }

        let targetURLs: [URL]
        if flat == .off {
            targetURLs = children
        } else {
            var urls: [URL] = []
            urls.reserveCapacity(children.count)
            var pending: [[URL]] = [children]
            while let batch = pending.popLast() {
                if urls.count >= flatLimit { break }
                for child in batch {
                    if urls.count >= flatLimit { break }
                    guard let fast = try? child.resourceValues(forKeys: fastKeySet) else {
                        skipped += 1
                        continue
                    }
                    let isDir = fast.isDirectory ?? false
                    let isPkg = fast.isPackage ?? false
                    if flat == .mixed || !isDir || isPkg {
                        urls.append(child)
                    }
                    let isBrowsable = isDir && !isPkg
                    let isSymlink = fast.isSymbolicLink ?? false
                    let isHidden = fast.isHidden ?? false
                    guard isBrowsable, !isSymlink,
                          filter.showHidden || !isHidden,
                          urls.count < flatLimit,
                          let inner = try? fileManager.contentsOfDirectory(at: child, includingPropertiesForKeys: fastKeys, options: [])
                    else { continue }
                    pending.append(inner)
                }
            }
            targetURLs = urls
        }

        // LaunchServices and extended-attribute lookups dominate a large
        // folder's first read. Each child is independent, so distribute those
        // lookups across a bounded number of workers without publishing a
        // partial listing. The collected items are sorted below.
        if targetURLs.count >= 64 {
            // More workers contend in native tag/type lookup on large folders.
            let workers = min(4, ProcessInfo.processInfo.activeProcessorCount, targetURLs.count)
            let lock = NSLock()
            var batches = Array(repeating: [FileItem](), count: workers)
            var failures = Array(repeating: 0, count: workers)
            DispatchQueue.concurrentPerform(iterations: workers) { worker in
                var items: [FileItem] = []
                items.reserveCapacity((targetURLs.count + workers - 1) / workers)
                var missing = 0
                for index in stride(from: worker, to: targetURLs.count, by: workers) {
                    let child = targetURLs[index]
                    if let values = try? child.resourceValues(forKeys: readKeySet) {
                        items.append(Self.item(url: child, values: values))
                    } else {
                        missing += 1
                    }
                }
                lock.lock()
                batches[worker] = items
                failures[worker] = missing
                lock.unlock()
            }
            collected = batches.flatMap { $0 }
            skipped += failures.reduce(0, +)
        } else {
            collected.reserveCapacity(targetURLs.count)
            for child in targetURLs {
                if let values = try? child.resourceValues(forKeys: readKeySet) {
                    collected.append(Self.item(url: child, values: values))
                } else {
                    skipped += 1
                }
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
