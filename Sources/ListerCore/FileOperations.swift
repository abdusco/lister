import Foundation

public enum FileOperationKind: String, Sendable {
    case copy
    case move
    case duplicate
    case trash
    case delete
    case rename
    case newFolder
}

/// What to do when the destination already contains an entry.
public enum ConflictPolicy: String, Sendable, CaseIterable {
    case replace
    case skip
    case keepBoth
    case stop

    public var displayName: String {
        switch self {
        case .replace: return "Replace"
        case .skip: return "Skip"
        case .keepBoth: return "Keep Both"
        case .stop: return "Stop"
        }
    }
}

public struct FileOperationRequest: Sendable {
    public var kind: FileOperationKind
    public var sources: [URL]
    public var destination: URL?
    public var newName: String?
    public var policy: ConflictPolicy

    public init(kind: FileOperationKind,
                sources: [URL],
                destination: URL? = nil,
                newName: String? = nil,
                policy: ConflictPolicy = .stop) {
        self.kind = kind
        self.sources = sources
        self.destination = destination
        self.newName = newName
        self.policy = policy
    }
}

public struct FileOperationProgress: Sendable {
    public let completed: Int
    public let total: Int
    public let currentName: String
    public var fraction: Double { total == 0 ? 0 : Double(completed) / Double(total) }
}

public struct FileOperationFailure: Sendable {
    public let url: URL
    public let message: String
}

public struct FileOperationReport: Sendable {
    public var kind: FileOperationKind
    public var succeeded: [URL] = []
    public var skipped: [URL] = []
    public var failures: [FileOperationFailure] = []
    public var cancelled = false

    public init(kind: FileOperationKind) { self.kind = kind }
    public var summary: String {
        var parts: [String] = []
        if !succeeded.isEmpty { parts.append("\(succeeded.count) succeeded") }
        if !skipped.isEmpty { parts.append("\(skipped.count) skipped") }
        if !failures.isEmpty { parts.append("\(failures.count) failed") }
        if cancelled { parts.append("cancelled") }
        return parts.isEmpty ? "Nothing to do" : parts.joined(separator: ", ")
    }
}

/// Executes file operations.
///
/// Deliberately filesystem-only: no AppKit, no windows, no alerts. The UI layer
/// supplies the conflict policy and renders progress, which keeps the engine
/// testable and usable from a future command-line front end.
public final class FileOperations {
    private let fileManager = FileManager.default

    public init() {}

    /// Runs an operation on a background queue. `progress` and `completion`
    /// are delivered on the main queue. `isCancelled` is polled between items.
    public func run(_ request: FileOperationRequest,
                    isCancelled: (@Sendable () -> Bool)? = nil,
                    progress: @escaping (FileOperationProgress) -> Void,
                    completion: @escaping (FileOperationReport) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let report = self.perform(request, isCancelled: isCancelled) { update in
                DispatchQueue.main.async { progress(update) }
            }
            DispatchQueue.main.async { completion(report) }
        }
    }

    /// Synchronous execution path.
    public func perform(_ request: FileOperationRequest,
                        isCancelled: (@Sendable () -> Bool)? = nil,
                        progress: ((FileOperationProgress) -> Void)? = nil) -> FileOperationReport {
        var report = FileOperationReport(kind: request.kind)
        let total = max(request.sources.count, 1)

        func reportProgress(_ index: Int, _ name: String) {
            progress?(FileOperationProgress(completed: index, total: total, currentName: name))
        }
        func stopped() -> Bool {
            if isCancelled?() == true { report.cancelled = true; return true }
            return false
        }

        switch request.kind {
        case .newFolder:
            guard let destination = request.destination else { break }
            let target = uniqueURL(for: destination.appendingPathComponent(request.newName ?? "untitled folder"))
            do {
                try fileManager.createDirectory(at: target, withIntermediateDirectories: false)
                report.succeeded.append(target)
            } catch {
                report.failures.append(FileOperationFailure(url: target, message: error.localizedDescription))
            }

        case .rename:
            guard let source = request.sources.first,
                  let newName = request.newName,
                  !newName.isEmpty else { break }
            let target = source.deletingLastPathComponent().appendingPathComponent(newName)
            if fileManager.fileExists(atPath: target.path) {
                switch request.policy {
                case .replace:
                    report.remove(at: target)
                    rename(source, to: target, report: &report)
                case .keepBoth:
                    rename(source, to: uniqueURL(for: target), report: &report)
                case .skip, .stop:
                    report.skipped.append(source)
                }
            } else {
                rename(source, to: target, report: &report)
            }

        case .duplicate:
            for (index, source) in request.sources.enumerated() {
                if stopped() { break }
                reportProgress(index, source.lastPathComponent)
                do {
                    let target = duplicateName(for: source)
                    try fileManager.copyItem(at: source, to: target)
                    report.succeeded.append(target)
                } catch {
                    report.failures.append(FileOperationFailure(url: source, message: error.localizedDescription))
                }
            }

        case .trash, .delete:
            for (index, source) in request.sources.enumerated() {
                if stopped() { break }
                reportProgress(index, source.lastPathComponent)
                do {
                    if request.kind == .trash {
                        try fileManager.trashItem(at: source, resultingItemURL: nil)
                    } else {
                        try fileManager.removeItem(at: source)
                    }
                    report.succeeded.append(source)
                } catch {
                    report.failures.append(FileOperationFailure(url: source, message: error.localizedDescription))
                }
            }

        case .copy, .move:
            guard let destination = request.destination else { break }
            let isMove = request.kind == .move
            for (index, source) in request.sources.enumerated() {
                if stopped() { break }
                reportProgress(index, source.lastPathComponent)
                let target = destination.appendingPathComponent(source.lastPathComponent)
                transfer(source, to: target, policy: request.policy, isMove: isMove, report: &report)
            }
        }

        progress?(FileOperationProgress(completed: total, total: total, currentName: ""))
        return report
    }

    // MARK: - Primitives

    private func rename(_ source: URL, to target: URL, report: inout FileOperationReport) {
        do {
            try fileManager.moveItem(at: source, to: target)
            report.succeeded.append(target)
        } catch {
            report.failures.append(FileOperationFailure(url: source, message: error.localizedDescription))
        }
    }

    private func transfer(_ source: URL,
                          to target: URL,
                          policy: ConflictPolicy,
                          isMove: Bool,
                          report: inout FileOperationReport) {
        var destination = target

        if fileManager.fileExists(atPath: target.path) {
            switch policy {
            case .replace:
                do {
                    try fileManager.removeItem(at: target)
                } catch {
                    report.failures.append(FileOperationFailure(url: target, message: error.localizedDescription))
                    return
                }
            case .keepBoth:
                destination = uniqueURL(for: target)
            case .skip:
                report.skipped.append(source)
                return
            case .stop:
                report.failures.append(FileOperationFailure(
                    url: source,
                    message: "“\(target.lastPathComponent)” already exists in the destination."))
                return
            }
        }

        do {
            if isMove {
                do {
                    try fileManager.moveItem(at: source, to: destination)
                } catch {
                    // Cross-volume move: copy, then remove the original.
                    try fileManager.copyItem(at: source, to: destination)
                    try? fileManager.removeItem(at: source)
                }
            } else {
                try fileManager.copyItem(at: source, to: destination)
            }
            report.succeeded.append(destination)
        } catch {
            report.failures.append(FileOperationFailure(url: source, message: error.localizedDescription))
        }
    }

    /// Returns a non-colliding variant of `url`: "name 2", "name 3", … matching
    /// the Finder/Opus convention so users are never silently overwritten.
    public func uniqueURL(for url: URL) -> URL {
        guard fileManager.fileExists(atPath: url.path) else { return url }
        let directory = url.deletingLastPathComponent()
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension

        var index = 2
        while index < 10_000 {
            let name = ext.isEmpty ? "\(base) \(index)" : "\(base) \(index).\(ext)"
            let candidate = directory.appendingPathComponent(name)
            if !fileManager.fileExists(atPath: candidate.path) { return candidate }
            index += 1
        }
        return directory.appendingPathComponent("\(base) \(UUID().uuidString)")
    }

    private func duplicateName(for source: URL) -> URL {
        let directory = source.deletingLastPathComponent()
        let base = source.deletingPathExtension().lastPathComponent
        let ext = source.pathExtension
        let name = ext.isEmpty ? "\(base) copy" : "\(base) copy.\(ext)"
        return uniqueURL(for: directory.appendingPathComponent(name))
    }
}

private extension FileOperationReport {
    mutating func remove(at url: URL) {
        succeeded.removeAll { $0 == url }
    }
}
