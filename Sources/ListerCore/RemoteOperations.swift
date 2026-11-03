import Foundation

extension FileOperationRequest {
    /// True when any source or the destination is on a remote server.
    public var involvesRemote: Bool {
        sources.contains(where: RemotePath.isRemote) || destination.map(RemotePath.isRemote) == true
    }
}

/// File operations where one side is an SFTP or FTP server. Remote items are
/// deleted outright (servers have no Trash) and these operations can't be
/// undone.
final class RemoteOperations {
    private var connections: [String: RemoteFileSystem] = [:]
    private let fileManager = FileManager.default

    deinit { connections.values.forEach { $0.close() } }

    private func connection(_ endpoint: RemoteEndpoint) throws -> RemoteFileSystem {
        if let existing = connections[endpoint.key] { return existing }
        let made = try RemoteSessions.shared.makeConnection(endpoint)
        connections[endpoint.key] = made
        return made
    }

    private func entry(at url: URL) throws -> RemoteEntry? {
        guard let endpoint = RemoteEndpoint(url: url) else { return nil }
        return try connection(endpoint).stat(RemotePath.path(of: url))
    }

    private func exists(_ url: URL) throws -> Bool {
        RemotePath.isRemote(url) ? try entry(at: url) != nil : fileManager.fileExists(atPath: url.path)
    }

    private func modified(_ url: URL) -> Date {
        if RemotePath.isRemote(url) { return ((try? entry(at: url)) ?? nil)?.modified ?? .distantPast }
        return (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
    }

    private func size(of url: URL) -> Int64 {
        if RemotePath.isRemote(url) {
            guard let entry = (try? entry(at: url)) ?? nil, !entry.isDirectory else { return 0 }
            return entry.size
        }
        return FileOperations().byteSize(of: url)
    }

    private func uniqueURL(for url: URL) throws -> URL {
        guard try exists(url) else { return url }
        let directory = url.deletingLastPathComponent()
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        for index in 2..<10_000 {
            let candidate = directory.appendingPathComponent(ext.isEmpty ? "\(base) \(index)" : "\(base) \(index).\(ext)")
            if try !exists(candidate) { return candidate }
        }
        return directory.appendingPathComponent("\(base) \(UUID().uuidString)")
    }

    private func remove(_ url: URL) throws {
        if let endpoint = RemoteEndpoint(url: url) {
            try connection(endpoint).removeItem(RemotePath.path(of: url))
        } else {
            try fileManager.removeItem(at: url)
        }
    }

    private func rename(_ source: URL, to target: URL) throws {
        guard let endpoint = RemoteEndpoint(url: source) else { return try fileManager.moveItem(at: source, to: target) }
        try connection(endpoint).rename(RemotePath.path(of: source), to: RemotePath.path(of: target))
    }

    /// Copies a file or folder between any two places, local or remote.
    private func copy(_ source: URL, to target: URL, progress: (Int64) -> Bool) throws {
        let from = RemoteEndpoint(url: source), to = RemoteEndpoint(url: target)
        switch (from, to) {
        case (nil, nil):
            try fileManager.copyItem(at: source, to: target)
        case (let from?, nil):
            let remote = try connection(from)
            let path = RemotePath.path(of: source)
            guard let entry = try remote.stat(path) else { throw RemoteError.noSuchFile(path) }
            try remote.downloadItem(path, isDirectory: entry.isDirectory, to: target, progress: progress)
        case (nil, let to?):
            try connection(to).uploadItem(source, to: RemotePath.path(of: target), progress: progress)
        case (.some(let from), .some(let to)):
            if from == to, try connection(from).copyOnServer(RemotePath.path(of: source), to: RemotePath.path(of: target)) {
                return
            }
            // Between servers, by way of a local staging copy.
            let staging = fileManager.temporaryDirectory.appendingPathComponent("lister-transfer-\(UUID().uuidString)")
            try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)
            defer { try? fileManager.removeItem(at: staging) }
            let local = staging.appendingPathComponent(source.lastPathComponent)
            try copy(source, to: local) { _ in progress(0) }
            try copy(local, to: target, progress: progress)
        }
    }

    func perform(_ request: FileOperationRequest,
                 isCancelled: (@Sendable () -> Bool)?,
                 pause: PauseGate?,
                 progress: ((FileOperationProgress) -> Void)?) -> FileOperationReport {
        var report = FileOperationReport(kind: request.kind)
        let total = max(request.sources.count, 1)
        func stopped() -> Bool {
            pause?.waitWhilePaused { isCancelled?() == true }
            if isCancelled?() == true { report.cancelled = true; return true }
            return false
        }
        func fail(_ url: URL, _ error: Error) {
            if case RemoteError.cancelled = error { report.cancelled = true; return }
            report.failures.append(FileOperationFailure(url: url, message: error.localizedDescription))
        }

        switch request.kind {
        case .newFolder:
            guard let destination = request.destination else { break }
            do {
                let target = try uniqueURL(for: destination.appendingPathComponent(request.newName ?? "untitled folder"))
                if let endpoint = RemoteEndpoint(url: target) {
                    try connection(endpoint).makeDirectory(RemotePath.path(of: target))
                } else {
                    try fileManager.createDirectory(at: target, withIntermediateDirectories: false)
                }
                report.succeeded.append(target)
            } catch { fail(destination, error) }

        case .rename:
            guard let source = request.sources.first, let newName = request.newName, !newName.isEmpty else { break }
            var target = source.deletingLastPathComponent().appendingPathComponent(newName)
            do {
                if newName.lowercased() != source.lastPathComponent.lowercased(), try exists(target) {
                    switch request.policy {
                    case .replace: try remove(target)
                    case .keepBoth, .renameOld: target = try uniqueURL(for: target)
                    case .skip, .stop, .keepNewer: report.skipped.append(source); return report
                    }
                }
                try rename(source, to: target)
                report.succeeded.append(target)
            } catch { fail(source, error) }

        case .trash, .delete:
            for (index, source) in request.sources.enumerated() {
                if stopped() { break }
                progress?(FileOperationProgress(completed: index, total: total, currentName: source.lastPathComponent))
                do {
                    if !RemotePath.isRemote(source), request.kind == .trash {
                        try fileManager.trashItem(at: source, resultingItemURL: nil)
                    } else {
                        try remove(source)
                    }
                    report.succeeded.append(source)
                } catch { fail(source, error) }
            }

        case .duplicate:
            for (index, source) in request.sources.enumerated() {
                if stopped() { break }
                progress?(FileOperationProgress(completed: index, total: total, currentName: source.lastPathComponent))
                do {
                    let base = source.deletingPathExtension().lastPathComponent
                    let ext = source.pathExtension
                    let named = source.deletingLastPathComponent()
                        .appendingPathComponent(ext.isEmpty ? "\(base) copy" : "\(base) copy.\(ext)")
                    let target = try uniqueURL(for: named)
                    try copy(source, to: target) { _ in isCancelled?() != true }
                    report.succeeded.append(target)
                } catch { fail(source, error) }
            }

        case .alias, .symlink:
            for source in request.sources { fail(source, RemoteError.unsupported("Making links")) }

        case .copy, .move:
            guard let destination = request.destination else { break }
            let isMove = request.kind == .move
            let sizes = request.sources.map { source -> Int64 in
                if isMove, let from = RemoteEndpoint(url: source), from == RemoteEndpoint(url: destination) { return 0 }
                return size(of: source)
            }
            let meter = ByteMeter(total: sizes.reduce(0, +), count: total, emit: progress)
            for (index, source) in request.sources.enumerated() {
                if stopped() { break }
                let choice = request.choices[source.standardizedFileURL.path] ?? ConflictChoice(policy: request.policy)
                let named = choice.newName.flatMap { $0.isEmpty ? nil : $0 }
                var target = destination.appendingPathComponent(named ?? source.lastPathComponent)
                meter.begin(index: index, name: source.lastPathComponent, target: target, size: sizes[index])
                let skipped = report.skipped.count
                let failures = report.failures.count
                defer {
                    let outcome: FileOperationItemOutcome = report.cancelled ? .cancelled
                        : report.failures.count > failures ? .failed
                        : report.skipped.count > skipped ? .skipped : .completed
                    meter.finishItem(outcome: outcome)
                }
                do {
                    if RemotePath.normalize(target) == RemotePath.normalize(source) && RemotePath.isRemote(source) {
                        target = try uniqueURL(for: target)
                    } else if try exists(target) {
                        switch named == nil ? choice.policy : .stop {
                        case .replace: try remove(target)
                        case .keepBoth: target = try uniqueURL(for: target)
                        case .renameOld: try rename(target, to: try uniqueURL(for: target))
                        case .skip: report.skipped.append(source); continue
                        case .keepNewer:
                            guard modified(source) > modified(target) else { report.skipped.append(source); continue }
                            try remove(target)
                        case .stop:
                            report.failures.append(FileOperationFailure(url: source, message: "An item with that name already exists."))
                            continue
                        }
                    }
                    if isMove, let from = RemoteEndpoint(url: source), from == RemoteEndpoint(url: target) {
                        try rename(source, to: target)
                    } else {
                        do {
                            try copy(source, to: target) { bytes in
                                meter.add(bytes)
                                pause?.waitWhilePaused { isCancelled?() == true }
                                return isCancelled?() != true
                            }
                        } catch {
                            // Nothing was at the target before, so a half-copied folder can go.
                            try? remove(target)
                            throw error
                        }
                        if isMove { try remove(source) }
                    }
                    report.succeeded.append(target)
                } catch {
                    fail(source, error)
                    if report.cancelled { break }
                }
            }
        }

        var done = FileOperationProgress(completed: total, total: total, currentName: "")
        done.itemFraction = 1
        progress?(done)
        return report
    }
}
