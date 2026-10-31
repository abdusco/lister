import Foundation

/// Scoped to one read: no stale descriptions after language or app-registration
/// changes. Cache the native description, not UTType.localizedDescription, which
/// differs from Finder's wording for several common types.
private final class DirectoryKindCache {
    private let lock = NSLock()
    private var descriptions: [String: String] = [:]

    func item(url: URL, values: URLResourceValues) -> FileItem {
        let reusable = values.isDirectory == false && values.isSymbolicLink == false
            && values.isPackage != true && values.isAliasFile != true
            && values.isApplication != true && !url.pathExtension.isEmpty
        let kind: String?
        if reusable, let type = values.typeIdentifier {
            lock.lock()
            defer { lock.unlock() }
            if let cached = descriptions[type] {
                kind = cached
            } else {
                kind = try? url.resourceValues(forKeys: [.localizedTypeDescriptionKey]).localizedTypeDescription
                if let kind { descriptions[type] = kind }
            }
        } else {
            kind = try? url.resourceValues(forKeys: [.localizedTypeDescriptionKey]).localizedTypeDescription
        }
        return FileItem(url: url, values: values, kind: kind)
    }
}

public struct DirectoryListing: Sendable {
    /// All enrichment has settled, including any per-item failures.
    public var metadataComplete: Bool { !allItems.contains { $0.metadataState == .pending } }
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

    /// Cancellation is shared by the serial reader and its caller; obsolete
    /// enrichment stops at the next item instead of delaying a new navigation.
    public final class ReadTask: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false
        public init() {}
        public func cancel() { lock.lock(); cancelled = true; lock.unlock() }
        public var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
    }

    /// Two deliveries, not one task per entry: a usable sorted listing followed
    /// by one coalesced metadata update. Complete readers remain unchanged.
    @discardableResult
    public func loadStaged(url: URL, order: ListingSort, filter: FileFilter,
                           completion: @escaping @MainActor @Sendable (DirectoryListing) -> Void) -> ReadTask {
        let task = ReadTask()
        queue.async {
            let started = Date()
            guard !task.isCancelled else { return }
            let first = Self.readEssential(url: url, order: order, filter: filter)
            DispatchQueue.main.async {
                guard !task.isCancelled else { return }
                completion(first)
                guard !first.metadataComplete, !task.isCancelled else { return }
                // Give the first paint (and navigation from it) priority over
                // more I/O. Cancellation from the first delivery stops here.
                self.queue.async {
                    guard let final = Self.enrich(first, order: order, filter: filter, task: task, started: started) else { return }
                    DispatchQueue.main.async { if !task.isCancelled { completion(final) } }
                }
            }
        }
        return task
    }

    private static func enrich(_ first: DirectoryListing, order: ListingSort, filter: FileFilter,
                               task: ReadTask, started: Date) -> DirectoryListing? {
        guard !task.isCancelled else { return nil }
        let kinds = DirectoryKindCache()
        let keys = Set(FileItem.resourceKeys.filter { $0 != .localizedTypeDescriptionKey })
        let workers = max(1, min(8, ProcessInfo.processInfo.activeProcessorCount, first.allItems.count))
        let lock = NSLock()
        var batches = Array(repeating: [FileItem](), count: workers)
        DispatchQueue.concurrentPerform(iterations: workers) { worker in
            var batch: [FileItem] = []
            for index in stride(from: worker, to: first.allItems.count, by: workers) {
                guard !task.isCancelled else { return }
                let old = first.allItems[index]
                // Refresh the filesystem record too: an entry may have been
                // replaced while the first listing was being displayed.
                let child = URL(fileURLWithPath: old.url.path)
                if let values = try? child.resourceValues(forKeys: keys) {
                    batch.append(kinds.item(url: child, values: values))
                } else {
                    var failed = old
                    failed.metadataState = .failed
                    batch.append(failed)
                }
            }
            lock.lock()
            batches[worker] = batch
            lock.unlock()
        }
        guard !task.isCancelled else { return nil }
        let items = FileSorter.sort(batches.flatMap { $0 }, by: order)
        return DirectoryListing(url: first.url, allItems: items, visibleItems: filter.apply(to: items),
                                skipped: first.skipped, duration: Date().timeIntervalSince(started), error: first.error)
    }

    /// Diagnostic and staged first pass. Never use for Kind sorting or evaluator
    /// filters: those consumers require a complete listing.
    public static func readEssential(url: URL, order: ListingSort, filter: FileFilter) -> DirectoryListing {
        guard url.isFileURL, order.key != .kind, filter.types.isEmpty,
              FileFilter.expression(in: filter.pattern) == nil else {
            return read(url: url, order: order, filter: filter)
        }
        let started = Date()
        let keys = FileItem.essentialKeys
        do {
            let children = try FileManager().contentsOfDirectory(at: url, includingPropertiesForKeys: keys)
            // Small folders finish in one pass: no useful latency to hide, and
            // dialogs and automation immediately see their complete metadata.
            if children.count < 64 { return read(url: url, order: order, filter: filter) }
            let workers = max(1, min(8, ProcessInfo.processInfo.activeProcessorCount, children.count))
            let keySet = Set(keys)
            let lock = NSLock()
            var batches = Array(repeating: [FileItem](), count: workers)
            DispatchQueue.concurrentPerform(iterations: workers) { worker in
                var batch: [FileItem] = []
                for index in stride(from: worker, to: children.count, by: workers) {
                    let child = children[index]
                    if let values = try? child.resourceValues(forKeys: keySet) {
                        batch.append(FileItem(url: child, values: values, metadataState: .pending))
                    }
                }
                lock.lock()
                batches[worker] = batch
                lock.unlock()
            }
            let items = batches.flatMap { $0 }
            let skipped = children.count - items.count
            let sorted = FileSorter.sort(items, by: order)
            return DirectoryListing(url: url, allItems: sorted, visibleItems: filter.apply(to: sorted),
                                    skipped: skipped, duration: Date().timeIntervalSince(started), error: nil)
        } catch {
            return DirectoryListing(url: url, allItems: [], visibleItems: [], skipped: 0,
                                    duration: Date().timeIntervalSince(started), error: "Cannot read folder")
        }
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
        // Past a quarter of the folder (an unzip, a build, a mass retag) the
        // entries are better read in one enumerated pass than one at a time.
        let changedLimit = max(64, previous.count / 4)
        for child in children {
            let name = child.lastPathComponent
            guard let values = try? child.resourceValues(forKeys: Set(keys)) else {
                skipped += 1
                continue
            }
            present.insert(name)
            if !paths.contains(child.standardizedFileURL.path), let old = known[name],
               old.metadataState == .complete, old.matchesFastRead(values) { continue }
            if changed.count >= changedLimit { return Self.read(url: url, order: order, filter: filter) }
            // New or rewritten: read everything the listing shows.
            if let full = try? child.resourceValues(forKeys: Set(FileItem.resourceKeys)) {
                changed.append(FileItem(url: child, values: full))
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
        if order.key == .size {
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

        // Prefetch the actual UTI for every entry, but ask LaunchServices for
        // its localized description only once per ordinary file type.
        let keys = FileItem.resourceKeys.filter { $0 != .localizedTypeDescriptionKey }
        let kinds = DirectoryKindCache()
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

        // LaunchServices and extended-attribute lookups dominate a large
        // folder's first read. Each child is independent, so distribute those
        // lookups across a bounded number of workers without publishing a
        // partial listing. The collected items are sorted below.
        if flat == .off, children.count >= 64 {
            let keySet = Set(keys)
            let workers = min(8, ProcessInfo.processInfo.activeProcessorCount, children.count)
            let lock = NSLock()
            var batches = Array(repeating: [FileItem](), count: workers)
            var failures = Array(repeating: 0, count: workers)
            DispatchQueue.concurrentPerform(iterations: workers) { worker in
                var items: [FileItem] = []
                var missing = 0
                for index in stride(from: worker, to: children.count, by: workers) {
                    let child = children[index]
                    if let values = try? child.resourceValues(forKeys: keySet) {
                        items.append(kinds.item(url: child, values: values))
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
            skipped = failures.reduce(0, +)
        } else {
            var pending: [[URL]] = [children]
            while let batch = pending.popLast() {
                for child in batch {
                    guard let values = try? child.resourceValues(forKeys: Set(keys)) else {
                        skipped += 1
                        continue
                    }
                    let item = kinds.item(url: child, values: values)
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
