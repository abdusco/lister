import Foundation

/// Opus's Synchronize: compare two folders, show what would change, then do it.
public enum Synchronizer {

    public enum Method: String, CaseIterable, Sendable {
        case byteComparison, dateDifferent, dateDifferentOrSize, dateNewer, dateNewerOrSize
        case sizeDifferent, sizeLarger, sizeSmaller, filenameOnly

        public var displayName: String {
            switch self {
            case .byteComparison: return "Byte comparison"
            case .dateDifferent: return "Date (different)"
            case .dateDifferentOrSize: return "Date (different) or size"
            case .dateNewer: return "Date (newer)"
            case .dateNewerOrSize: return "Date (newer) or size"
            case .sizeDifferent: return "Size (different)"
            case .sizeLarger: return "Size (larger)"
            case .sizeSmaller: return "Size (smaller)"
            case .filenameOnly: return "Filename only"
            }
        }
    }

    public struct Options: Sendable {
        public var twoWay = false
        public var method: Method = .dateNewerOrSize
        public var deleteExtras = false
        public var deleteBeforeCopy = false
        public var deleteToTrash = true
        public var filter = ""
        public var ignoreSeconds = false
        public var ignoreOneHour = false
        public var onlyExisting = false
        public var subfolders = true
        public var includeHidden = false
        public var excludes: [String] = []
        public init() {}
    }

    public enum Action: String, Sendable {
        case copyToRight, copyToLeft, deleteFromRight, deleteFromLeft, same
    }

    public struct Entry: Sendable, Equatable {
        public var path: String
        public var isDirectory: Bool
        public var action: Action
        public var reason: String
    }

    private struct Node {
        var url: URL
        var isDirectory: Bool
        var size: Int64
        var modified: Date
    }

    // MARK: Comparison

    public static func compare(left: URL, right: URL, options: Options) -> [Entry] {
        let a = scan(left, options)
        let b = scan(right, options)
        var entries: [Entry] = []
        for path in Set(a.keys).union(b.keys).sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending }) {
            switch (a[path], b[path]) {
            case let (source?, destination?):
                if source.isDirectory || destination.isDirectory {
                    entries.append(Entry(path: path, isDirectory: true, action: .same, reason: ""))
                    continue
                }
                let (action, reason) = decide(source, destination, options)
                entries.append(Entry(path: path, isDirectory: false, action: action, reason: reason))
            case let (source?, nil):
                if options.onlyExisting {
                    entries.append(Entry(path: path, isDirectory: source.isDirectory, action: .same, reason: "not in destination"))
                } else {
                    entries.append(Entry(path: path, isDirectory: source.isDirectory, action: .copyToRight, reason: "new"))
                }
            case let (nil, destination?):
                if options.twoWay {
                    if options.onlyExisting {
                        entries.append(Entry(path: path, isDirectory: destination.isDirectory, action: .same, reason: "not in source"))
                    } else {
                        entries.append(Entry(path: path, isDirectory: destination.isDirectory, action: .copyToLeft, reason: "new"))
                    }
                } else if options.deleteExtras {
                    entries.append(Entry(path: path, isDirectory: destination.isDirectory, action: .deleteFromRight, reason: "not in source"))
                } else {
                    entries.append(Entry(path: path, isDirectory: destination.isDirectory, action: .same, reason: "only in destination"))
                }
            case (nil, nil):
                break
            }
        }
        return entries
    }

    private static func decide(_ source: Node, _ destination: Node, _ options: Options) -> (Action, String) {
        let delta = timeDelta(source.modified, destination.modified, options)
        if options.twoWay {
            if delta > 0 { return (.copyToRight, "newer") }
            if delta < 0 { return (.copyToLeft, "newer") }
            return (.same, "")
        }
        let newer = delta > 0
        let different = delta != 0
        switch options.method {
        case .filenameOnly: return (.same, "")
        case .dateDifferent: return different ? (.copyToRight, "date differs") : (.same, "")
        case .dateDifferentOrSize:
            return different || source.size != destination.size ? (.copyToRight, "date or size differs") : (.same, "")
        case .dateNewer: return newer ? (.copyToRight, "newer") : (.same, "")
        case .dateNewerOrSize:
            return newer || source.size != destination.size ? (.copyToRight, newer ? "newer" : "size differs") : (.same, "")
        case .sizeDifferent: return source.size != destination.size ? (.copyToRight, "size differs") : (.same, "")
        case .sizeLarger: return source.size > destination.size ? (.copyToRight, "larger") : (.same, "")
        case .sizeSmaller: return source.size < destination.size ? (.copyToRight, "smaller") : (.same, "")
        case .byteComparison:
            if source.size != destination.size { return (.copyToRight, "size differs") }
            return FileManager.default.contentsEqual(atPath: source.url.path, andPath: destination.url.path)
                ? (.same, "") : (.copyToRight, "contents differ")
        }
    }

    /// Positive when `a` is newer than `b`, by Opus's tolerances.
    static func timeDelta(_ a: Date, _ b: Date, _ options: Options) -> Int {
        if options.ignoreSeconds {
            let x = (a.timeIntervalSince1970 / 60).rounded(.down), y = (b.timeIntervalSince1970 / 60).rounded(.down)
            return x > y ? 1 : (x < y ? -1 : 0)
        }
        var difference = a.timeIntervalSince(b)
        if options.ignoreOneHour, abs(abs(difference) - 3600) < 2 { difference = 0 }
        if abs(difference) <= 2 { return 0 }
        return difference > 0 ? 1 : -1
    }

    private static func scan(_ root: URL, _ options: Options) -> [String: Node] {
        var result: [String: Node] = [:]
        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey, .isHiddenKey]
        let manager = FileManager.default
        let base = root.standardizedFileURL.path
        guard let enumerator = manager.enumerator(at: root, includingPropertiesForKeys: keys,
                                                  options: options.includeHidden ? [] : [.skipsHiddenFiles]) else { return result }
        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: Set(keys))
            let isDirectory = values?.isDirectory ?? false
            let path = String(url.standardizedFileURL.path.dropFirst(base.count + 1))
            if isDirectory {
                if isExcluded(path, url.lastPathComponent, options) { enumerator.skipDescendants(); continue }
                if !options.subfolders { enumerator.skipDescendants() }
                result[path] = Node(url: url, isDirectory: true, size: 0, modified: values?.contentModificationDate ?? .distantPast)
                continue
            }
            if isExcluded(path, url.lastPathComponent, options) { continue }
            if !options.filter.isEmpty, !OpusPathPattern.matches(url.lastPathComponent, anyOf: options.filter) { continue }
            result[path] = Node(url: url, isDirectory: false, size: Int64(values?.fileSize ?? 0),
                                modified: values?.contentModificationDate ?? .distantPast)
        }
        return result
    }

    private static func isExcluded(_ path: String, _ name: String, _ options: Options) -> Bool {
        options.excludes.contains { pattern in
            OpusPathPattern.matches(name, glob: pattern) || OpusPathPattern.matches(path, glob: pattern)
        }
    }

    // MARK: Synchronizing

    public struct Report: Sendable {
        public var copied = 0
        public var deleted = 0
        public var failures: [String] = []
        public var cancelled = false
    }

    /// Carries out the plan. Deletions run first when asked to.
    public static func run(_ plan: [Entry], left: URL, right: URL, options: Options,
                           isCancelled: (@Sendable () -> Bool)? = nil) -> Report {
        var report = Report()
        let manager = FileManager.default

        func delete(_ entry: Entry) {
            let url = (entry.action == .deleteFromRight ? right : left).appendingPathComponent(entry.path)
            guard manager.fileExists(atPath: url.path) else { return }
            do {
                if options.deleteToTrash { try manager.trashItem(at: url, resultingItemURL: nil) }
                else { try manager.removeItem(at: url) }
                report.deleted += 1
            } catch {
                report.failures.append("\(entry.path): \(error.localizedDescription)")
            }
        }
        func copy(_ entry: Entry) {
            let from = (entry.action == .copyToRight ? left : right).appendingPathComponent(entry.path)
            let to = (entry.action == .copyToRight ? right : left).appendingPathComponent(entry.path)
            do {
                if entry.isDirectory {
                    try manager.createDirectory(at: to, withIntermediateDirectories: true)
                } else {
                    try manager.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
                    if manager.fileExists(atPath: to.path) { try manager.removeItem(at: to) }
                    try manager.copyItem(at: from, to: to)
                }
                report.copied += 1
            } catch {
                report.failures.append("\(entry.path): \(error.localizedDescription)")
            }
        }

        let deletions = plan.filter { $0.action == .deleteFromRight || $0.action == .deleteFromLeft }
            .sorted { $0.path.count > $1.path.count }
        let copies = plan.filter { $0.action == .copyToRight || $0.action == .copyToLeft }
        if options.deleteBeforeCopy {
            for entry in deletions { if isCancelled?() == true { report.cancelled = true; return report }; delete(entry) }
        }
        for entry in copies { if isCancelled?() == true { report.cancelled = true; return report }; copy(entry) }
        if !options.deleteBeforeCopy {
            for entry in deletions { if isCancelled?() == true { report.cancelled = true; return report }; delete(entry) }
        }
        return report
    }
}
