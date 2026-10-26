import Foundation
import os

/// How serious a debug log entry is.
public enum LogLevel: Int, CaseIterable, Comparable, Sendable {
    case debug, info, warning, error

    public var title: String {
        switch self {
        case .debug: return "Debug"
        case .info: return "Info"
        case .warning: return "Warning"
        case .error: return "Error"
        }
    }

    public static func < (lhs: LogLevel, rhs: LogLevel) -> Bool { lhs.rawValue < rhs.rawValue }
}

public struct LogEntry: Equatable, Sendable {
    public let id: Int
    public let date: Date
    public let level: LogLevel
    /// What the entry is about, such as `Remote` or `Function`.
    public let category: String
    public let message: String
    /// Longer output behind the message, such as a tool's error text.
    public let detail: String?

    /// One line for copying, with any detail indented below it.
    public var text: String {
        let line = "\(DebugLog.timestamp(date)) [\(level.title)] \(category): \(message)"
        guard let detail, !detail.isEmpty else { return line }
        return line + "\n" + detail.split(separator: "\n", omittingEmptySubsequences: false).map { "    " + $0 }.joined(separator: "\n")
    }

    /// Whether the entry is at least `minimum` and mentions `search`.
    public func matches(minimum: LogLevel, category: String? = nil, search: String = "") -> Bool {
        guard level >= minimum else { return false }
        if let category, category != self.category { return false }
        let search = search.trimmingCharacters(in: .whitespaces)
        guard !search.isEmpty else { return true }
        return [self.category, message, detail ?? ""].contains { $0.localizedCaseInsensitiveContains(search) }
    }
}

/// Recent problems and events, kept in memory for the Debug Log window.
/// Safe to call from any thread; entries are also sent to the system log.
public final class DebugLog: @unchecked Sendable {
    public static let shared = DebugLog()

    public let capacity: Int
    private let lock = NSLock()
    private var buffer: [LogEntry] = []
    private var nextID = 1
    private let system = Logger(subsystem: "dev.abdus.app.lister", category: "debug")

    public init(capacity: Int = 2_000) {
        self.capacity = max(1, capacity)
    }

    /// Oldest first.
    public var entries: [LogEntry] {
        lock.lock(); defer { lock.unlock() }
        return buffer
    }

    @discardableResult
    public func log(_ level: LogLevel, _ category: String, _ message: String, detail: String? = nil, date: Date = Date()) -> LogEntry {
        let detail = detail?.trimmingCharacters(in: .whitespacesAndNewlines)
        lock.lock()
        let entry = LogEntry(id: nextID, date: date, level: level, category: category, message: message,
                             detail: detail?.isEmpty == false ? detail : nil)
        nextID += 1
        buffer.append(entry)
        if buffer.count > capacity { buffer.removeFirst(buffer.count - capacity) }
        lock.unlock()
        if self === DebugLog.shared {
            let text = "\(category): \(message)"
            switch level {
            case .debug: system.debug("\(text, privacy: .public)")
            case .info: system.info("\(text, privacy: .public)")
            case .warning: system.warning("\(text, privacy: .public)")
            case .error: system.error("\(text, privacy: .public)")
            }
        }
        NotificationCenter.default.post(name: .debugLogChanged, object: self)
        return entry
    }

    public func debug(_ category: String, _ message: String, detail: String? = nil) { log(.debug, category, message, detail: detail) }
    public func info(_ category: String, _ message: String, detail: String? = nil) { log(.info, category, message, detail: detail) }
    public func warning(_ category: String, _ message: String, detail: String? = nil) { log(.warning, category, message, detail: detail) }
    public func error(_ category: String, _ message: String, detail: String? = nil) { log(.error, category, message, detail: detail) }

    public func clear() {
        lock.lock()
        buffer.removeAll()
        lock.unlock()
        NotificationCenter.default.post(name: .debugLogChanged, object: self)
    }

    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()

    public static func timestamp(_ date: Date) -> String {
        formatter.string(from: date)
    }
}

public extension Notification.Name {
    /// An entry was added or the log was cleared. May be posted off the main thread.
    static let debugLogChanged = Notification.Name("lister.debugLogChanged")
}
