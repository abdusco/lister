import Foundation

public enum FileOperationKind: String, Sendable {
    case copy
    case move
    case duplicate
    case trash
    case delete
    case rename
    case newFolder
    case alias
}

/// What to do when the destination already contains an entry.
public enum ConflictPolicy: String, Sendable, CaseIterable {
    case replace
    case skip
    /// Gives the incoming item a free name ("name 2").
    case keepBoth
    /// Gives the existing item a free name, so the incoming one keeps its own.
    case renameOld
    /// Replaces only when the incoming item was modified more recently.
    case keepNewer
    case stop

    public var displayName: String {
        switch self {
        case .replace: return "Replace"
        case .skip: return "Skip"
        case .keepBoth: return "Keep Both"
        case .renameOld: return "Rename Old"
        case .keepNewer: return "Keep Newer"
        case .stop: return "Stop"
        }
    }
}

/// A decision for one clashing item of a copy or move.
public struct ConflictChoice: Sendable, Equatable {
    public var policy: ConflictPolicy
    /// Copy the incoming item under this name instead; the existing item is
    /// left alone.
    public var newName: String?

    public init(policy: ConflictPolicy, newName: String? = nil) {
        self.policy = policy
        self.newName = newName
    }
}

/// An incoming item whose name is already taken in the destination.
public struct FileConflict: Sendable {
    public let source: URL
    public let existing: URL

    public init(source: URL, existing: URL) {
        self.source = source
        self.existing = existing
    }
}

public struct FileOperationRequest: Sendable {
    public var kind: FileOperationKind
    public var sources: [URL]
    public var destination: URL?
    public var newName: String?
    public var policy: ConflictPolicy
    /// Per-item decisions for copy and move, keyed by the source's
    /// standardized path. Items without one use `policy`.
    public var choices: [String: ConflictChoice] = [:]

    /// The clashing items of a copy or move, in source order.
    public var conflicts: [FileConflict] {
        guard kind == .copy || kind == .move, let destination else { return [] }
        return sources.compactMap { source in
            let existing = destination.appendingPathComponent(source.lastPathComponent)
            guard existing.standardizedFileURL != source.standardizedFileURL,
                  FileManager.default.fileExists(atPath: existing.path) else { return nil }
            return FileConflict(source: source, existing: existing)
        }
    }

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

/// The actual system Trash URL is needed to restore the right item even when
/// another item with the same name was already in the Trash.
public struct TrashedItem: Sendable {
    public let originalURL: URL
    public let trashURL: URL

    public init(originalURL: URL, trashURL: URL) {
        self.originalURL = originalURL
        self.trashURL = trashURL
    }
}

public enum FileUndoStep: Sendable {
    case move(from: URL, to: URL)
    case trash(URL)
    case restore(TrashedItem)
}

public struct FileOperationReport: Sendable {
    public var kind: FileOperationKind
    public var succeeded: [URL] = []
    public var skipped: [URL] = []
    public var failures: [FileOperationFailure] = []
    public var cancelled = false
    public var trashedItems: [TrashedItem] = []
    /// In execution order, already reversed from the original operation.
    public var undoSteps: [FileUndoStep] = []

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
                report.undoSteps.insert(.trash(target), at: 0)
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
                    do {
                        try preserveReplacement(target, report: &report)
                        rename(source, to: target, report: &report)
                    } catch {
                        report.failures.append(FileOperationFailure(url: target, message: error.localizedDescription))
                    }
                case .keepBoth, .renameOld:
                    rename(source, to: uniqueURL(for: target), report: &report)
                case .skip, .stop, .keepNewer:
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
                    report.undoSteps.insert(.trash(target), at: 0)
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
                        var trashedURL: NSURL?
                        try fileManager.trashItem(at: source, resultingItemURL: &trashedURL)
                        if let trashedURL {
                            report.trashedItems.append(TrashedItem(originalURL: source, trashURL: trashedURL as URL))
                            report.undoSteps.insert(.restore(TrashedItem(originalURL: source, trashURL: trashedURL as URL)), at: 0)
                        }
                    } else {
                        try fileManager.removeItem(at: source)
                    }
                    report.succeeded.append(source)
                } catch {
                    report.failures.append(FileOperationFailure(url: source, message: error.localizedDescription))
                }
            }

        case .alias:
            guard let destination = request.destination else { break }
            for (index, source) in request.sources.enumerated() {
                if stopped() { break }
                reportProgress(index, source.lastPathComponent)
                let proposed = destination.appendingPathComponent(source.lastPathComponent + " alias")
                do {
                    var target = proposed
                    if fileManager.fileExists(atPath: target.path) {
                        switch request.policy {
                        case .keepBoth, .renameOld: target = uniqueURL(for: target)
                        case .skip, .keepNewer: report.skipped.append(source); continue
                        case .stop:
                            report.failures.append(FileOperationFailure(url: target, message: "An item with that name already exists."))
                            continue
                        case .replace: try preserveReplacement(target, report: &report)
                        }
                    }
                    let bookmark = try source.bookmarkData(options: .suitableForBookmarkFile, includingResourceValuesForKeys: nil, relativeTo: nil)
                    try URL.writeBookmarkData(bookmark, to: target)
                    report.succeeded.append(target)
                    report.undoSteps.insert(.trash(target), at: 0)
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
                let choice = request.choices[source.standardizedFileURL.path]
                    ?? ConflictChoice(policy: request.policy)
                if let newName = choice.newName, !newName.isEmpty {
                    // A name typed in the conflict dialog must not clash again.
                    transfer(source, to: destination.appendingPathComponent(newName), policy: .stop,
                             isMove: isMove, report: &report)
                } else {
                    let target = destination.appendingPathComponent(source.lastPathComponent)
                    transfer(source, to: target, policy: choice.policy, isMove: isMove, report: &report)
                }
            }
        }

        progress?(FileOperationProgress(completed: total, total: total, currentName: ""))
        return report
    }

    // MARK: - Primitives

    /// Executes an inverse journal and produces its inverse for Redo. Stop on a
    /// failure: later steps may depend on a path vacated by an earlier one.
    public func applyUndo(_ steps: [FileUndoStep]) -> FileOperationReport {
        var report = FileOperationReport(kind: .move)
        for step in steps {
            let affected: URL
            switch step {
            case .move(let from, _): affected = from
            case .trash(let url): affected = url
            case .restore(let item): affected = item.originalURL
            }
            do {
                switch step {
                case .move(let from, let to):
                    try fileManager.moveItem(at: from, to: to)
                    report.succeeded.append(to)
                    report.undoSteps.insert(.move(from: to, to: from), at: 0)
                case .trash(let url):
                    var actual: NSURL?
                    try fileManager.trashItem(at: url, resultingItemURL: &actual)
                    if let actual {
                        report.undoSteps.insert(.restore(TrashedItem(originalURL: url, trashURL: actual as URL)), at: 0)
                    }
                    report.succeeded.append(url)
                case .restore(let item):
                    try fileManager.moveItem(at: item.trashURL, to: item.originalURL)
                    report.succeeded.append(item.originalURL)
                    report.undoSteps.insert(.trash(item.originalURL), at: 0)
                }
            } catch {
                report.failures.append(FileOperationFailure(url: affected, message: error.localizedDescription))
                break
            }
        }
        return report
    }

    private func preserveReplacement(_ url: URL, report: inout FileOperationReport) throws {
        var actual: NSURL?
        try fileManager.trashItem(at: url, resultingItemURL: &actual)
        if let actual {
            report.undoSteps.insert(.restore(TrashedItem(originalURL: url, trashURL: actual as URL)), at: 0)
        }
    }

    /// Restore only to the exact original path. Never replace an existing file,
    /// invent a renamed destination, or recreate a missing parent folder.
    public func restoreFromTrash(_ items: [TrashedItem]) -> FileOperationReport {
        var report = FileOperationReport(kind: .move)
        for item in items {
            do {
                // moveItem also refuses occupied destinations, including symlinks.
                try fileManager.moveItem(at: item.trashURL, to: item.originalURL)
                report.succeeded.append(item.originalURL)
            } catch {
                report.failures.append(FileOperationFailure(url: item.originalURL, message: error.localizedDescription))
            }
        }
        return report
    }

    private func rename(_ source: URL, to target: URL, report: inout FileOperationReport) {
        do {
            try fileManager.moveItem(at: source, to: target)
            report.succeeded.append(target)
            report.undoSteps.insert(.move(from: target, to: source), at: 0)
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
        var policy = policy
        if policy == .keepNewer, fileManager.fileExists(atPath: target.path) {
            policy = isNewer(source, than: target) ? .replace : .skip
        }

        if fileManager.fileExists(atPath: target.path) {
            switch policy {
            case .renameOld:
                let renamed = uniqueURL(for: target)
                do {
                    try fileManager.moveItem(at: target, to: renamed)
                    report.undoSteps.insert(.move(from: renamed, to: target), at: 0)
                } catch {
                    report.failures.append(FileOperationFailure(url: target, message: error.localizedDescription))
                    return
                }
            case .replace, .keepNewer:
                do {
                    try preserveReplacement(target, report: &report)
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
                    try fileManager.removeItem(at: source)
                }
            } else {
                try fileManager.copyItem(at: source, to: destination)
            }
            report.succeeded.append(destination)
            report.undoSteps.insert(isMove ? .move(from: destination, to: source) : .trash(destination), at: 0)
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

    /// A tie is not newer, so equal timestamps skip.
    private func isNewer(_ source: URL, than existing: URL) -> Bool {
        func modified(_ url: URL) -> Date {
            (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
        }
        return modified(source) > modified(existing)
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
