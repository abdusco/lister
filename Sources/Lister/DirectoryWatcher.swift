import CoreServices
import Foundation

/// Watches one directory for changes made by any process, including file
/// additions, removals, renames and content updates. Events are coalesced by
/// FSEvents on a background queue and delivered on the main queue. The stream
/// is rooted at the folder, so changes above it are ignored; it is recursive,
/// so Flat View also sees changes in sub-folders.
final class DirectoryWatcher {
    private static let queue = DispatchQueue(label: "dev.lister.fsevents", qos: .utility)

    var onChange: ((_ changedPaths: Set<String>, _ metadataPaths: Set<String>, _ rescan: Bool) -> Void)?
    private var stream: FSEventStreamRef?
    private(set) var watchedPath: String?
    private(set) var resolvedWatchedPath: String?
    private var generation = 0

    var isWatching: Bool { stream != nil }

    func watch(_ url: URL) {
        let path = url.standardizedFileURL.path
        guard path != watchedPath || stream == nil else { return }
        stop()
        generation += 1
        let expectedGeneration = generation
        let resolved = Self.canonicalPath(for: path)
        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil)
        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagFileEvents |
            kFSEventStreamCreateFlagWatchRoot)
        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            { _, info, count, paths, eventFlags, _ in
                guard let info else { return }
                let paths = paths.assumingMemoryBound(to: UnsafePointer<CChar>.self)
                var changedPaths = Set<String>()
                var metadataPaths = Set<String>()
                var rescan = false
                for index in 0..<count {
                    let flags = eventFlags[index]
                    if flags & UInt32(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped | kFSEventStreamEventFlagKernelDropped | kFSEventStreamEventFlagRootChanged) != 0 {
                        rescan = true
                    }
                    var eventPath = String(cString: paths[index])
                    if eventPath.count > 1, eventPath.hasSuffix("/") {
                        eventPath.removeLast()
                    }
                    changedPaths.insert(eventPath)
                    if flags & UInt32(kFSEventStreamEventFlagItemXattrMod | kFSEventStreamEventFlagItemFinderInfoMod) != 0 {
                        metadataPaths.insert(eventPath)
                    }
                }
                let watcher = Unmanaged<DirectoryWatcher>.fromOpaque(info).takeUnretainedValue()
                DispatchQueue.main.async { [weak watcher] in
                    guard let watcher, watcher.stream != nil else { return }
                    watcher.deliver(changedPaths: changedPaths, metadataPaths: metadataPaths, rescan: rescan)
                }
            },
            &context,
            [path] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.2,
            flags) else { return }
        FSEventStreamSetDispatchQueue(stream, Self.queue)
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            return
        }
        self.stream = stream
        watchedPath = path
        resolvedWatchedPath = resolved
        _ = expectedGeneration
    }

    static func canonicalPath(for path: String) -> String {
        guard let cstr = realpath(path, nil) else { return path }
        defer { free(cstr) }
        return String(cString: cstr)
    }

    private func deliver(changedPaths: Set<String>, metadataPaths: Set<String>, rescan: Bool) {
        onChange?(changedPaths, metadataPaths, rescan)
    }

    func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
        watchedPath = nil
        resolvedWatchedPath = nil
    }

    deinit { stop() }
}
