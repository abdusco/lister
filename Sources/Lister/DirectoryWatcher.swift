import CoreServices
import Foundation

/// Watches one directory for changes made by any process, including file
/// additions, removals, renames and content updates. Events are coalesced by
/// FSEvents and delivered on the main queue. The stream is rooted at the
/// folder, so changes above it are ignored; it is recursive, so Flat View also
/// sees changes in sub-folders.
final class DirectoryWatcher {
    var onChange: (() -> Void)?
    private var stream: FSEventStreamRef?
    private(set) var watchedPath: String?

    var isWatching: Bool { stream != nil }

    func watch(_ url: URL) {
        let path = url.standardizedFileURL.path
        guard path != watchedPath || stream == nil else { return }
        stop()
        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil)
        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagFileEvents |
            kFSEventStreamCreateFlagNoDefer |
            kFSEventStreamCreateFlagWatchRoot)
        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            { _, info, _, _, _, _ in
                guard let info else { return }
                Unmanaged<DirectoryWatcher>.fromOpaque(info)
                    .takeUnretainedValue().onChange?()
            },
            &context,
            [path] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.2,
            flags) else { return }
        FSEventStreamSetDispatchQueue(stream, .main)
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            return
        }
        self.stream = stream
        watchedPath = path
    }

    func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
        watchedPath = nil
    }

    deinit { stop() }
}
