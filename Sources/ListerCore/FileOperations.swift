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
    case symlink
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

    /// Names already in a remote destination, read once rather than per item.
    private var remoteNames: Set<String>? {
        guard let destination, let endpoint = RemoteEndpoint(url: destination) else { return nil }
        let entries = try? RemoteSessions.shared.withConnection(endpoint) { try $0.list(RemotePath.path(of: destination)) }
        return Set((entries ?? []).map(\.name))
    }

    private func exists(_ url: URL, remoteNames: Set<String>?) -> Bool {
        if let remoteNames { return remoteNames.contains(url.lastPathComponent) }
        return FileManager.default.fileExists(atPath: url.path)
    }

    /// The clashing items of a copy or move, in source order.
    public var conflicts: [FileConflict] {
        guard kind == .copy || kind == .move, let destination else { return [] }
        let names = remoteNames
        return sources.compactMap { source in
            let existing = destination.appendingPathComponent(source.lastPathComponent)
            guard existing.standardizedFileURL != source.standardizedFileURL,
                  exists(existing, remoteNames: names) else { return nil }
            return FileConflict(source: source, existing: existing)
        }
    }

    /// Where each copied or moved item is expected to land, for items whose
    /// name is still free in the destination. The UI shows these as ghosts
    /// until they are written.
    public var plannedTargets: [(source: URL, target: URL)] {
        guard kind == .copy || kind == .move, let destination else { return [] }
        let names = remoteNames
        return sources.compactMap { source in
            let name = choices[source.standardizedFileURL.path]?.newName.flatMap { $0.isEmpty ? nil : $0 }
                ?? source.lastPathComponent
            let target = destination.appendingPathComponent(name)
            guard target.standardizedFileURL != source.standardizedFileURL,
                  !exists(target, remoteNames: names) else { return nil }
            return (source, target)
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

public enum FileOperationItemOutcome: Sendable {
    case completed, skipped, failed, cancelled
}

public struct FileOperationProgress: Sendable {
    public let completed: Int
    public let total: Int
    public let currentName: String
    /// Bytes copied so far and in all, for copies and moves; zero otherwise.
    public var bytesCompleted: Int64 = 0
    public var bytesTotal: Int64 = 0
    /// Bytes reported by the transfer itself, excluding credited skips and clones.
    public var bytesTransferred: Int64 = 0
    /// The top-level item being written, and how far along it is.
    public var currentTarget: URL?
    public var itemFraction: Double = 0
    /// Outcome of a top-level source, emitted once its transfer finishes.
    public var itemOutcome: FileOperationItemOutcome?

    public init(completed: Int, total: Int, currentName: String) {
        self.completed = completed
        self.total = total
        self.currentName = currentName
    }

    public var fraction: Double {
        if bytesTotal > 0 { return min(1, Double(bytesCompleted) / Double(bytesTotal)) }
        return total == 0 ? 0 : Double(completed) / Double(total)
    }
}

/// Lets a running operation be paused between (and within) files. The worker
/// blocks in `waitWhilePaused` until resumed or cancelled.
public final class PauseGate: @unchecked Sendable {
    private let condition = NSCondition()
    private var paused = false

    public init() {}

    public var isPaused: Bool {
        condition.lock(); defer { condition.unlock() }
        return paused
    }

    public func pause() {
        condition.lock(); paused = true; condition.unlock()
    }

    public func resume() {
        condition.lock(); paused = false; condition.broadcast(); condition.unlock()
    }

    public func waitWhilePaused(isCancelled: () -> Bool) {
        condition.lock()
        while paused && !isCancelled() { _ = condition.wait(until: Date(timeIntervalSinceNow: 0.2)) }
        condition.unlock()
    }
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
    /// The item in the Trash when it arrived there.
    public let identity: FileIdentity?

    public init(originalURL: URL, trashURL: URL) {
        self.originalURL = originalURL
        self.trashURL = trashURL
        self.identity = FileIdentity(of: trashURL)
    }
}

/// Which file is at a path, whatever its name. A link is not followed.
public struct FileIdentity: Sendable, Equatable {
    public let device: Int64
    public let inode: UInt64

    public init?(of url: URL) {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        device = Int64(info.st_dev)
        inode = UInt64(info.st_ino)
    }
}

/// An undo step runs only if the item it acts on is still the one the
/// operation left there.
public enum FileUndoStep: Sendable {
    case move(from: URL, to: URL, identity: FileIdentity?)
    case trash(URL, identity: FileIdentity?)
    case restore(TrashedItem)

    /// Call after the item has landed at `from`.
    public static func landedMove(from: URL, to: URL) -> FileUndoStep {
        .move(from: from, to: to, identity: FileIdentity(of: from))
    }

    /// Call after the item has landed at `url`.
    public static func landedTrash(_ url: URL) -> FileUndoStep {
        .trash(url, identity: FileIdentity(of: url))
    }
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
                    pause: PauseGate? = nil,
                    progress: @escaping (FileOperationProgress) -> Void,
                    completion: @escaping (FileOperationReport) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let report = self.perform(request, isCancelled: isCancelled, pause: pause) { update in
                DispatchQueue.main.async { progress(update) }
            }
            DispatchQueue.main.async { completion(report) }
        }
    }

    /// Synchronous execution path.
    public func perform(_ request: FileOperationRequest,
                        isCancelled: (@Sendable () -> Bool)? = nil,
                        pause: PauseGate? = nil,
                        progress: ((FileOperationProgress) -> Void)? = nil) -> FileOperationReport {
        if request.involvesRemote {
            return RemoteOperations().perform(request, isCancelled: isCancelled, pause: pause, progress: progress)
        }
        var report = FileOperationReport(kind: request.kind)
        let total = max(request.sources.count, 1)

        func reportProgress(_ index: Int, _ name: String) {
            progress?(FileOperationProgress(completed: index, total: total, currentName: name))
        }
        func stopped() -> Bool {
            pause?.waitWhilePaused { isCancelled?() == true }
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
                report.undoSteps.insert(.landedTrash(target), at: 0)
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
                    report.undoSteps.insert(.landedTrash(target), at: 0)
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

        case .alias, .symlink:
            let isLink = request.kind == .symlink
            for (index, source) in request.sources.enumerated() {
                if stopped() { break }
                reportProgress(index, source.lastPathComponent)
                // Without a destination the link goes next to its original.
                let folder = request.destination ?? source.deletingLastPathComponent()
                let sameFolder = folder.standardizedFileURL == source.deletingLastPathComponent().standardizedFileURL
                // Finder always names aliases "… alias"; a symbolic link keeps the
                // original's name unless it sits beside it.
                let name = isLink
                    ? (sameFolder ? linkName(for: source) : source.lastPathComponent)
                    : source.lastPathComponent + " alias"
                let proposed = folder.appendingPathComponent(name)
                do {
                    var target = proposed
                    if fileManager.fileExists(atPath: target.path) || isSymlink(target) {
                        switch request.policy {
                        case .keepBoth, .renameOld: target = uniqueURL(for: target)
                        case .skip, .keepNewer: report.skipped.append(source); continue
                        case .stop:
                            report.failures.append(FileOperationFailure(url: target, message: "An item with that name already exists."))
                            continue
                        case .replace: try preserveReplacement(target, report: &report)
                        }
                    }
                    if isLink {
                        try fileManager.createSymbolicLink(at: target, withDestinationURL: source)
                    } else {
                        let bookmark = try source.bookmarkData(options: .suitableForBookmarkFile, includingResourceValuesForKeys: nil, relativeTo: nil)
                        try URL.writeBookmarkData(bookmark, to: target)
                    }
                    report.succeeded.append(target)
                    report.undoSteps.insert(.landedTrash(target), at: 0)
                } catch {
                    report.failures.append(FileOperationFailure(url: source, message: error.localizedDescription))
                }
            }

        case .copy, .move:
            guard let destination = request.destination else { break }
            let refusals = request.sources.compactMap { Self.refusal(for: $0, in: request, destination: destination) }
                + Self.nameClashRefusals(in: request)
            if !refusals.isEmpty {
                report.failures = refusals
                return report
            }
            let isMove = request.kind == .move
            // Only real data copies need byte totals; a move on the same volume
            // is a rename and finishes at once.
            let destinationVolume = volumeID(destination)
            let sizes = request.sources.map { source -> Int64 in
                if isMove, let volume = volumeID(source), volume == destinationVolume { return 0 }
                return byteSize(of: source)
            }
            let meter = ByteMeter(total: sizes.reduce(0, +), count: total, emit: progress)
            let context = CopyContext(meter: meter, isCancelled: { isCancelled?() == true }, pause: pause)
            for (index, source) in request.sources.enumerated() {
                if stopped() { break }
                let choice = request.choices[source.standardizedFileURL.path]
                    ?? ConflictChoice(policy: request.policy)
                let named = choice.newName.flatMap { $0.isEmpty ? nil : $0 }
                let target = destination.appendingPathComponent(named ?? source.lastPathComponent)
                meter.begin(index: index, name: source.lastPathComponent, target: target, size: sizes[index])
                let skipped = report.skipped.count
                let failures = report.failures.count
                let successes = report.succeeded.count
                // A name typed in the conflict dialog must not clash again.
                transfer(source, to: target, policy: named == nil ? choice.policy : .stop,
                         isMove: isMove, context: context, report: &report)
                if isCancelled?() == true && report.succeeded.count == successes && report.failures.count == failures {
                    report.cancelled = true
                }
                let outcome: FileOperationItemOutcome = report.cancelled ? .cancelled
                    : report.failures.count > failures ? .failed
                    : report.skipped.count > skipped ? .skipped : .completed
                meter.finishItem(outcome: outcome)
            }
        }

        var done = FileOperationProgress(completed: total, total: total, currentName: "")
        done.itemFraction = 1
        progress?(done)
        return report
    }

    // MARK: - Primitives

    /// Executes an inverse journal and produces its inverse for Redo. Stop on a
    /// failure: later steps may depend on a path vacated by an earlier one.
    public func applyUndo(_ steps: [FileUndoStep]) -> FileOperationReport {
        var report = FileOperationReport(kind: .move)
        for step in steps {
            let affected: URL
            let expected: FileIdentity?
            let current: URL
            switch step {
            case .move(let from, _, let identity): affected = from; expected = identity; current = from
            case .trash(let url, let identity): affected = url; expected = identity; current = url
            case .restore(let item): affected = item.originalURL; expected = item.identity; current = item.trashURL
            }
            if let expected, FileIdentity(of: current) != expected {
                report.failures.append(FileOperationFailure(
                    url: affected,
                    message: "“\(current.lastPathComponent)” is no longer the item the operation left, so it was not changed."))
                break
            }
            do {
                switch step {
                case .move(let from, let to, _):
                    try fileManager.moveItem(at: from, to: to)
                    report.succeeded.append(to)
                    report.undoSteps.insert(.landedMove(from: to, to: from), at: 0)
                case .trash(let url, _):
                    var actual: NSURL?
                    try fileManager.trashItem(at: url, resultingItemURL: &actual)
                    if let actual {
                        report.undoSteps.insert(.restore(TrashedItem(originalURL: url, trashURL: actual as URL)), at: 0)
                    }
                    report.succeeded.append(url)
                case .restore(let item):
                    try fileManager.moveItem(at: item.trashURL, to: item.originalURL)
                    report.succeeded.append(item.originalURL)
                    report.undoSteps.insert(.landedTrash(item.originalURL), at: 0)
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
            report.undoSteps.insert(.landedMove(from: target, to: source), at: 0)
        } catch {
            report.failures.append(FileOperationFailure(url: source, message: error.localizedDescription))
        }
    }

    private func transfer(_ source: URL,
                          to target: URL,
                          policy: ConflictPolicy,
                          isMove: Bool,
                          context: CopyContext,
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
                    report.undoSteps.insert(.landedMove(from: renamed, to: target), at: 0)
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
                    guard try copyWithProgress(source, to: destination, context: context) else { return }
                    try fileManager.removeItem(at: source)
                }
            } else {
                guard try copyWithProgress(source, to: destination, context: context) else { return }
            }
            report.succeeded.append(destination)
            report.undoSteps.insert(isMove ? .landedMove(from: destination, to: source) : .landedTrash(destination), at: 0)
        } catch {
            report.failures.append(FileOperationFailure(url: source, message: error.localizedDescription))
        }
    }

    /// Copies with `copyfile(3)`, reporting bytes as they are written and
    /// honouring pause and cancel inside large files. Returns false when
    /// cancelled; the partial copy is removed either way it stops early.
    private func copyWithProgress(_ source: URL, to destination: URL, context: CopyContext) throws -> Bool {
        guard let state = copyfile_state_alloc() else {
            try fileManager.copyItem(at: source, to: destination)
            return true
        }
        defer { copyfile_state_free(state) }
        context.fileCopied = 0
        let opaque = Unmanaged.passUnretained(context).toOpaque()
        copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CB), unsafeBitCast(copyProgressCallback, to: UnsafeRawPointer.self))
        copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CTX), opaque)
        let flags = copyfile_flags_t(COPYFILE_ALL | COPYFILE_RECURSIVE | COPYFILE_NOFOLLOW | COPYFILE_CLONE)
        let result = copyfile(source.path, destination.path, state, flags)
        let code = errno
        if result == 0 && !context.isCancelled() { return true }
        try? fileManager.removeItem(at: destination)
        if context.isCancelled() { return false }
        throw NSError(domain: NSPOSIXErrorDomain, code: Int(code == 0 ? EIO : code))
    }

    private func volumeID(_ url: URL) -> String? {
        let values = try? url.resourceValues(forKeys: [.volumeIdentifierKey])
        return values?.volumeIdentifier.map { "\($0)" }
    }

    /// Logical size of a file, or of everything inside a folder. Links count
    /// as themselves, not what they point to.
    func byteSize(of url: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey]
        guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]) else { return 0 }
        if values.isDirectory != true || values.isSymbolicLink == true { return Int64(values.fileSize ?? 0) }
        var total: Int64 = 0
        let enumerator = fileManager.enumerator(at: url, includingPropertiesForKeys: Array(keys), options: [], errorHandler: { _, _ in true })
        while let child = enumerator?.nextObject() as? URL {
            if let values = try? child.resourceValues(forKeys: keys), values.isRegularFile == true {
                total += Int64(values.fileSize ?? 0)
            }
        }
        return total
    }

    /// Why a copy or move of `source` must not start, or nil. Nothing is
    /// changed before this answers for every source.
    public static func refusal(for source: URL, in request: FileOperationRequest, destination: URL) -> FileOperationFailure? {
        let choice = request.choices[source.standardizedFileURL.path] ?? ConflictChoice(policy: request.policy)
        let named = choice.newName.flatMap { $0.isEmpty ? nil : $0 }
        let policy: ConflictPolicy = named == nil ? choice.policy : .stop
        let sourcePath = source.deletingLastPathComponent().resolvingSymlinksInPath()
            .appendingPathComponent(source.lastPathComponent).path
        let destinationPath = destination.resolvingSymlinksInPath().path
        let name = source.lastPathComponent
        if destinationPath == sourcePath || destinationPath.hasPrefix(sourcePath + "/") {
            return FileOperationFailure(url: source, message: "“\(name)” cannot be copied or moved into itself.")
        }
        if named == nil, policy == .replace || policy == .renameOld,
           destinationPath + "/" + name == sourcePath {
            return FileOperationFailure(url: source, message: "“\(name)” cannot replace itself.")
        }
        return nil
    }

    /// Sources that would land on the name of an earlier source in the same
    /// operation. Only Keep Both and Skip may share a name.
    public static func nameClashRefusals(in request: FileOperationRequest) -> [FileOperationFailure] {
        var seen = Set<String>()
        var refusals: [FileOperationFailure] = []
        for source in request.sources {
            let choice = request.choices[source.standardizedFileURL.path] ?? ConflictChoice(policy: request.policy)
            let name = choice.newName.flatMap { $0.isEmpty ? nil : $0 } ?? source.lastPathComponent
            if !seen.insert(name.lowercased()).inserted, choice.policy != .keepBoth, choice.policy != .skip {
                refusals.append(FileOperationFailure(url: source, message: "More than one item is named “\(name)”."))
            }
        }
        return refusals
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

    /// "notes link.txt" for "notes.txt", matching the duplicate naming.
    private func linkName(for source: URL) -> String {
        let base = source.deletingPathExtension().lastPathComponent
        let ext = source.pathExtension
        return ext.isEmpty ? "\(base) link" : "\(base) link.\(ext)"
    }

    /// `fileExists` follows links, so a dangling one would look free.
    private func isSymlink(_ url: URL) -> Bool {
        (try? fileManager.destinationOfSymbolicLink(atPath: url.path)) != nil
    }
}

/// Totals bytes across a copy and turns them into throttled progress updates.
final class ByteMeter {
    let total: Int64
    let count: Int
    private let emit: ((FileOperationProgress) -> Void)?
    private var done: Int64 = 0
    private var transferred: Int64 = 0
    private var index = 0
    private var name = ""
    private var target: URL?
    private var itemSize: Int64 = 0
    private var itemDone: Int64 = 0
    private var lastSent = Date.distantPast

    init(total: Int64, count: Int, emit: ((FileOperationProgress) -> Void)?) {
        self.total = total
        self.count = count
        self.emit = emit
    }

    func begin(index: Int, name: String, target: URL, size: Int64) {
        self.index = index
        self.name = name
        self.target = target
        itemSize = size
        itemDone = 0
        send(force: true)
    }

    func add(_ bytes: Int64) {
        guard bytes > 0 else { return }
        transferred += bytes
        done += bytes
        itemDone += bytes
        send(force: false)
    }

    func credit(_ bytes: Int64) {
        guard bytes > 0 else { return }
        done += bytes
        itemDone += bytes
        send(force: false)
    }

    /// Counts whatever the item did not report (clones, skips, failures), so
    /// the overall bar still reaches the end.
    func finishItem(outcome: FileOperationItemOutcome = .completed) {
        let rest = itemSize - itemDone
        if rest > 0 { done += rest; itemDone = itemSize }
        send(force: true, outcome: outcome)
    }

    private func send(force: Bool, outcome: FileOperationItemOutcome? = nil) {
        guard let emit else { return }
        let now = Date()
        if !force && now.timeIntervalSince(lastSent) < 0.1 { return }
        lastSent = now
        var update = FileOperationProgress(completed: index, total: max(count, 1), currentName: name)
        update.bytesCompleted = done
        update.bytesTotal = total
        update.bytesTransferred = transferred
        update.currentTarget = target
        update.itemFraction = itemSize > 0 ? min(1, Double(itemDone) / Double(itemSize)) : (itemDone > 0 ? 1 : 0)
        update.itemOutcome = outcome
        emit(update)
    }
}

/// What the `copyfile` callback needs; passed to it as an unretained pointer.
final class CopyContext {
    let meter: ByteMeter
    let isCancelled: () -> Bool
    let pause: PauseGate?
    var fileCopied: Int64 = 0

    init(meter: ByteMeter, isCancelled: @escaping () -> Bool, pause: PauseGate?) {
        self.meter = meter
        self.isCancelled = isCancelled
        self.pause = pause
    }

    func handle(what: Int32, stage: Int32, state: copyfile_state_t?, source: UnsafePointer<CChar>?) -> Int32 {
        if what == COPYFILE_RECURSE_FILE && stage == COPYFILE_START {
            fileCopied = 0
        } else if what == COPYFILE_COPY_DATA && stage == COPYFILE_PROGRESS, let state {
            var copied: off_t = 0
            copyfile_state_get(state, UInt32(COPYFILE_STATE_COPIED), &copied)
            meter.add(Int64(copied) - fileCopied)
            fileCopied = Int64(copied)
        } else if what == COPYFILE_RECURSE_FILE && stage == COPYFILE_FINISH, let source {
            var info = stat()
            if lstat(source, &info) == 0 { meter.credit(Int64(info.st_size) - fileCopied) }
            fileCopied = 0
        } else if stage == COPYFILE_ERR {
            return COPYFILE_QUIT
        }
        pause?.waitWhilePaused(isCancelled: isCancelled)
        return isCancelled() ? COPYFILE_QUIT : COPYFILE_CONTINUE
    }
}

private let copyProgressCallback: copyfile_callback_t = { what, stage, state, source, _, context in
    guard let context else { return COPYFILE_CONTINUE }
    return Unmanaged<CopyContext>.fromOpaque(context).takeUnretainedValue()
        .handle(what: what, stage: stage, state: state, source: source)
}

private extension FileOperationReport {
    mutating func remove(at url: URL) {
        succeeded.removeAll { $0 == url }
    }
}
