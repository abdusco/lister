import Foundation

/// Cancellation flag shared between the main thread and a background folder-size
/// walk. A lock makes the flag safe to read from the walk without a data race.
final class FolderSizingJob: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }
}
