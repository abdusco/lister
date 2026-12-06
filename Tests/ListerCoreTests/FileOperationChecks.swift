import Foundation

final class CancelBox: @unchecked Sendable { var value = false }

func runFileOperationChecks() {
    // MARK: - Job queues

    if want("Job queues") {
        let devices: [String: StorageDevice] = [
            "/int": StorageDevice(device: "disk3", volume: "/", isFixed: true),
            "/int2": StorageDevice(device: "disk3", volume: "/System/Volumes/Data", isFixed: true),
            "/ext": StorageDevice(device: "disk4", volume: "/Volumes/FIVER", isFixed: false),
            "/usb": StorageDevice(device: "disk5", volume: "/Volumes/USB", isFixed: false),
        ]
        func device(_ url: URL) -> StorageDevice? {
            devices.first { url.path == $0.key || url.path.hasPrefix($0.key + "/") }?.value
        }
        func url(_ path: String) -> URL { URL(fileURLWithPath: path) }
        func lane(_ request: FileOperationRequest, _ others: [(FileOperationRequest, JobLane)] = []) -> JobLane {
            JobLanes.lane(for: request, others: others.map { (request: $0.0, lane: $0.1) }, device: device)
        }
        let copyToExt = FileOperationRequest(kind: .copy, sources: [url("/int/a/big.mkv")], destination: url("/ext/v"))
        checkEqual(lane(copyToExt), .queue("disk4"), "a copy to an external drive queues on that drive")
        checkEqual(lane(FileOperationRequest(kind: .copy, sources: [url("/ext/v/b")], destination: url("/int/x"))),
                   .queue("disk4"), "a copy from an external drive to the internal one queues on the external drive")
        checkEqual(lane(FileOperationRequest(kind: .copy, sources: [url("/int/a")], destination: url("/int2/x"))),
                   .queue("disk3"), "copies within the internal disk share its queue across volumes")
        checkEqual(lane(FileOperationRequest(kind: .copy, sources: [url("/int/a")], destination: url("/usb/x"))),
                   .queue("disk5"), "a copy to another external drive gets its own queue")
        checkEqual(lane(FileOperationRequest(kind: .move, sources: [url("/int/a/c")], destination: url("/int/b"))),
                   .immediate, "a move within one volume runs at once")
        checkEqual(lane(FileOperationRequest(kind: .move, sources: [url("/int/a/c")], destination: url("/ext/b"))),
                   .queue("disk4"), "a move across volumes queues like a copy")
        for kind in [FileOperationKind.trash, .delete, .rename, .newFolder, .alias, .symlink] {
            checkEqual(lane(FileOperationRequest(kind: kind, sources: [url("/int/a/other")], destination: url("/int/a"))),
                       .immediate, "\(kind) does not wait for copies")
        }
        checkEqual(lane(FileOperationRequest(kind: .trash, sources: [url("/int/a/big.mkv")]), [(copyToExt, .queue("disk4"))]),
                   .queue("disk4"), "trashing a file a queued copy reads waits behind that copy")
        checkEqual(lane(FileOperationRequest(kind: .trash, sources: [url("/int/a")]), [(copyToExt, .queue("disk4"))]),
                   .queue("disk4"), "trashing the folder holding a queued copy's source waits behind it")
        checkEqual(lane(FileOperationRequest(kind: .trash, sources: [url("/int/a/big")]), [(copyToExt, .queue("disk4"))]),
                   .immediate, "a look-alike name does not wait")
        checkEqual(lane(FileOperationRequest(kind: .delete, sources: [url("/ext/v/big.mkv")]), [(copyToExt, .queue("disk4"))]),
                   .queue("disk4"), "deleting a queued copy's target waits behind it")

        typealias Slot = JobLanes.Slot
        let a = JobLane.queue("disk4"), b = JobLane.queue("disk5")
        checkEqual(JobLanes.ready([Slot(lane: a, started: false, paused: false), Slot(lane: a, started: false, paused: false),
                                   Slot(lane: b, started: false, paused: false)]), [0, 2],
                   "one job per queue starts, queues run side by side")
        checkEqual(JobLanes.ready([Slot(lane: a, started: true, paused: false), Slot(lane: .immediate, started: false, paused: false)]),
                   [1], "an immediate job starts while a copy runs")
        checkEqual(JobLanes.ready([Slot(lane: a, started: true, paused: true), Slot(lane: a, started: false, paused: false)]),
                   [1], "a paused job hands its queue to the next job")
        let resumed = [Slot(lane: a, started: true, paused: true, wantsResume: true), Slot(lane: a, started: true, paused: false),
                       Slot(lane: a, started: false, paused: false)]
        checkEqual(JobLanes.ready(resumed), [], "a resumed job waits while its queue is busy")
        check(JobLanes.resumeMustWait(0, in: resumed), "resuming in a busy queue has to wait")
        checkEqual(JobLanes.ready([resumed[0], Slot(lane: a, started: false, paused: false)]), [0],
                   "a resumed job goes before jobs queued after it")
        check(!JobLanes.resumeMustWait(0, in: [Slot(lane: a, started: true, paused: true)]), "resuming in a free queue does not wait")
        checkEqual(JobLanes.ready([Slot(lane: a, started: false, paused: true), Slot(lane: a, started: false, paused: false)]),
                   [0, 1], "a job queued paused starts paused without holding its queue")
        checkEqual(JobLanes.ready([Slot(lane: a, started: true, paused: true),
                                   Slot(lane: a, started: false, paused: false, blocked: true),
                                   Slot(lane: .immediate, started: false, paused: false, blocked: true)]),
                   [], "a job using a paused job's files waits for it")
        let trashSource = FileOperationRequest(kind: .trash, sources: [url("/int/a/big.mkv")])
        let unrelated = FileOperationRequest(kind: .copy, sources: [url("/int/z")], destination: url("/usb/z"))
        checkEqual(JobLanes.holders(for: trashSource, others: [unrelated, copyToExt]), [1],
                   "the job reading a file holds it")
        checkEqual(JobLanes.holders(for: FileOperationRequest(kind: .trash, sources: [url("/int/a/big.mkv2")]), others: [copyToExt]), [],
                   "a look-alike name is not held")
        checkEqual(JobLanes.holders(for: FileOperationRequest(kind: .trash, sources: [url("/ext/v")]), others: [copyToExt]), [0],
                   "the folder a copy writes into is held")
        checkEqual(StorageDevice.wholeDisk("/dev/disk4s1"), "disk4", "a partition belongs to its whole disk")
        checkEqual(StorageDevice.wholeDisk("/dev/rdisk12s3s1"), "disk12", "a raw APFS snapshot belongs to its disk")
        checkEqual(StorageDevice.wholeDisk("map auto_home"), nil, "a non-disk mount has no whole disk")
        check(StorageDevice.of(FileManager.default.temporaryDirectory.appendingPathComponent("missing/child")) != nil,
              "a missing path resolves through its nearest existing folder")
    }

    // MARK: - Cancelling operations

    if want("Cancelling operations") {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cancel-\(UUID().uuidString)")
        let target = root.appendingPathComponent("to")
        try? FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        var sources: [URL] = []
        for name in ["a", "b", "c"] {
            let url = root.appendingPathComponent(name)
            try? name.write(to: url, atomically: true, encoding: .utf8)
            sources.append(url)
        }
        let request = FileOperationRequest(kind: .copy, sources: sources, destination: target, policy: .keepBoth)
        let all = FileOperations().perform(request, isCancelled: nil)
        check(!all.cancelled && all.succeeded.count == 3, "an uncancelled copy finishes")
        for name in ["a", "b", "c"] { try? FileManager.default.removeItem(at: target.appendingPathComponent(name)) }
        let none = FileOperations().perform(request, isCancelled: { true })
        check(none.cancelled && none.succeeded.isEmpty, "a cancelled copy stops before copying")
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - Copy progress, pause and ghosts

    if want("Copy progress, pause and ghosts") {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("progress-\(UUID().uuidString)")
        let target = root.appendingPathComponent("to")
        let folder = root.appendingPathComponent("folder")
        try? fm.createDirectory(at: folder.appendingPathComponent("inner"), withIntermediateDirectories: true)
        try? fm.createDirectory(at: target, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let big = root.appendingPathComponent("big.bin")
        try? Data(count: 8 << 20).write(to: big)
        try? Data(count: 1000).write(to: folder.appendingPathComponent("inner/a"))
        try? Data(count: 24).write(to: folder.appendingPathComponent("b"))

        let request = FileOperationRequest(kind: .copy, sources: [big, folder], destination: target)
        checkEqual(request.plannedTargets.map(\.target.lastPathComponent), ["big.bin", "folder"], "ghosts: planned targets")
        var updates: [FileOperationProgress] = []
        let report = FileOperations().perform(request, progress: { updates.append($0) })
        check(report.succeeded.count == 2 && report.failures.isEmpty, "copy progress: copies a file and a folder")
        checkEqual(fm.contents(atPath: target.appendingPathComponent("folder/inner/a").path)?.count, 1000, "copy progress: folder contents arrive")
        let totals = updates.filter { $0.bytesTotal > 0 }
        checkEqual(totals.first?.bytesTotal, Int64(8 << 20) + 1024, "copy progress: total bytes counted up front")
        checkEqual(totals.last?.bytesCompleted, Int64(8 << 20) + 1024, "copy progress: every byte is counted")
        check(totals.contains { $0.currentTarget?.lastPathComponent == "folder" }, "copy progress: reports the item being written")
        checkEqual(totals.compactMap(\.itemOutcome).filter { $0 == .completed }.count, 2,
                   "copy progress: reports each completed item")
        var meterUpdates: [FileOperationProgress] = []
        let meter = ByteMeter(total: 100, count: 1) { meterUpdates.append($0) }
        meter.begin(index: 0, name: "test", target: target, size: 100)
        meter.add(20)
        meter.credit(30)
        meter.finishItem()
        checkEqual(meterUpdates.last?.bytesCompleted, 100, "copy progress: credited bytes advance progress")
        checkEqual(meterUpdates.last?.bytesTransferred, 20, "copy progress: credited bytes do not count as transferred")
        var outcomes: [FileOperationItemOutcome] = []
        let missing = root.appendingPathComponent("missing")
        _ = FileOperations().perform(FileOperationRequest(kind: .copy, sources: [big, missing], destination: target, policy: .skip), progress: { update in
            if let outcome = update.itemOutcome { outcomes.append(outcome) }
        })
        check(outcomes.count == 2 && outcomes[0] == .skipped && outcomes[1] == .failed,
              "copy progress: item outcomes distinguish skipped and failed files")
        checkEqual(request.plannedTargets.count, 0, "ghosts: nothing planned once the names are taken")

        let gate = PauseGate()
        gate.pause()
        let start = Date()
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { gate.resume() }
        try? fm.removeItem(at: target.appendingPathComponent("big.bin"))
        let paused = FileOperations().perform(FileOperationRequest(kind: .copy, sources: [big], destination: target), pause: gate)
        check(Date().timeIntervalSince(start) >= 0.25 && paused.succeeded.count == 1, "pause: a paused copy waits, then finishes")

        try? fm.removeItem(at: target.appendingPathComponent("big.bin"))
        try? fm.removeItem(at: target.appendingPathComponent("folder"))
        let flag = CancelBox()
        let cancelled = FileOperations().perform(FileOperationRequest(kind: .copy, sources: [folder, big], destination: target),
                                                 isCancelled: { flag.value }) { update in
            if update.bytesCompleted > 0 { flag.value = true }
        }
        check(cancelled.cancelled && !fm.fileExists(atPath: target.appendingPathComponent("big.bin").path),
              "cancel: a copy stops partway and leaves nothing half-written")

        let values = try? big.resourceValues(forKeys: Set(FileItem.resourceKeys))
        let ghost = FileItem(ghostOf: FileItem(url: big, values: values!), at: target.appendingPathComponent("big 2.bin"))
        check(ghost.name == "big 2.bin" && ghost.size == Int64(8 << 20), "ghosts: a placeholder takes the new name and the source's size")
    }


    // MARK: - Archives

    if want("Archives", slow: true) {
        check(ArchiveSupport.isArchive(URL(fileURLWithPath: "/x/a.zip")), "zip is an archive")
        check(ArchiveSupport.isArchive(URL(fileURLWithPath: "/x/a.TAR.GZ")), "tar.gz is an archive")
        check(ArchiveSupport.isArchive(URL(fileURLWithPath: "/x/a.7z")), "7z is an archive")
        check(!ArchiveSupport.isArchive(URL(fileURLWithPath: "/x/a.txt")), "text is not an archive")
        check(!ArchiveSupport.isArchive(URL(fileURLWithPath: "/x/a.gz")), "a bare gz is not browsed")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("arch-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: root.appendingPathComponent("in/sub"), withIntermediateDirectories: true)
        try? "x".write(to: root.appendingPathComponent("in/sub/f.txt"), atomically: true, encoding: .utf8)
        let tar = Process()
        tar.executableURL = URL(fileURLWithPath: "/usr/bin/bsdtar")
        tar.arguments = ["-cf", root.appendingPathComponent("a.tar").path, "-C", root.appendingPathComponent("in").path, "sub"]
        try? tar.run(); tar.waitUntilExit()
        let archive = root.appendingPathComponent("a.tar")
        let contents = try? ArchiveSupport.unpack(archive)
        check(contents != nil && FileManager.default.fileExists(atPath: contents!.appendingPathComponent("sub/f.txt").path), "unpacking creates the contents")
        check(ArchiveSupport.isUnpacked(archive), "an unpacked archive is cached")
        if let contents {
            checkEqual(ArchiveSupport.displayURL(for: contents.appendingPathComponent("sub")).path, archive.standardizedFileURL.appendingPathComponent("sub").path, "contents show under the archive's path")
            checkEqual(ArchiveSupport.parentOutOfArchive(of: contents)?.path, root.standardizedFileURL.path, "the archive's top sits in its folder")
        }
        checkEqual(ArchiveSupport.split(archive.appendingPathComponent("sub"))?.relative, "sub", "a path through an archive is split")
        for format in ArchiveSupport.Format.allCases {
            let out = ArchiveSupport.newArchiveURL(named: "made", format: format, in: root)
            try? ArchiveSupport.create([root.appendingPathComponent("in/sub")], at: out, format: format)
            let into = root.appendingPathComponent("out-\(format.rawValue)")
            try? ArchiveSupport.extract(out, into: into)
            check(FileManager.default.fileExists(atPath: into.appendingPathComponent("sub/f.txt").path), "\(format.displayName) archive round-trips")
        }
        checkEqual(ArchiveSupport.baseName(of: URL(fileURLWithPath: "/x/a.tar.gz")), "a", "base name drops a compound extension")
        checkEqual(ArchiveSupport.newArchiveURL(named: "a.tar", format: .tarGzip, in: root).lastPathComponent, "a.tar.tar.gz", "new archive name")
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - Restoring from Trash

    if want("Restoring from Trash") {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("lister-restore-\(UUID().uuidString)")
        try! fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let stored = root.appendingPathComponent("trashed.txt")
        let original = root.appendingPathComponent("original.txt")
        try! Data("trashed contents".utf8).write(to: stored)
        let item = TrashedItem(originalURL: original, trashURL: stored)
        let engine = FileOperations()
        try! Data("replacement".utf8).write(to: original)
        let conflict = engine.applyUndo([.restore(item)])
        checkEqual(conflict.failures.count, 1, "Trash undo refuses an occupied original path")
        checkEqual(try? String(contentsOf: original, encoding: .utf8), "replacement", "Trash undo never overwrites a replacement")
        check(fm.fileExists(atPath: stored.path), "conflicted restore leaves the item in Trash")
        try! fm.removeItem(at: original)
        let restored = engine.applyUndo([.restore(item)])
        checkEqual(restored.succeeded, [original], "Trash undo restores the original name")
        checkEqual(try? String(contentsOf: original, encoding: .utf8), "trashed contents", "Trash undo restores the original contents")
        checkEqual(engine.applyUndo([.restore(item)]).failures.count, 1, "an emptied Trash item is reported as unrestorable")
    }

    // MARK: - Per-item conflict choices

    if want("Per-item conflict choices") {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("lister-conflicts-\(UUID().uuidString)")
        let from = root.appendingPathComponent("from")
        let to = root.appendingPathComponent("to")
        try! fm.createDirectory(at: from, withIntermediateDirectories: true)
        try! fm.createDirectory(at: to, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        func write(_ text: String, _ url: URL, age: TimeInterval) {
            try! Data(text.utf8).write(to: url)
            try! fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -age)], ofItemAtPath: url.path)
        }
        func read(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }
        let names = ["old.txt", "newer.txt", "typed.txt", "free.txt"]
        for name in names {
            write("incoming \(name)", from.appendingPathComponent(name), age: name == "newer.txt" ? 10 : 1000)
            if name != "free.txt" { write("existing \(name)", to.appendingPathComponent(name), age: 100) }
        }
        var request = FileOperationRequest(kind: .copy, sources: names.map { from.appendingPathComponent($0) },
                                           destination: to, policy: .stop)
        checkEqual(request.conflicts.map(\.source.lastPathComponent), ["old.txt", "newer.txt", "typed.txt"],
                   "conflicts lists only the clashing sources")
        func key(_ name: String) -> String { from.appendingPathComponent(name).standardizedFileURL.path }
        request.choices = [key("old.txt"): ConflictChoice(policy: .keepNewer),
                           key("newer.txt"): ConflictChoice(policy: .keepNewer),
                           key("typed.txt"): ConflictChoice(policy: .replace, newName: "typed copy.txt")]
        let report = FileOperations().perform(request)
        checkEqual(report.failures.count, 0, "per-item choices resolve every conflict")
        checkEqual(read(to.appendingPathComponent("old.txt")), "existing old.txt", "Keep Newer skips an older incoming file")
        checkEqual(read(to.appendingPathComponent("newer.txt")), "incoming newer.txt", "Keep Newer replaces with a newer incoming file")
        checkEqual(read(to.appendingPathComponent("typed.txt")), "existing typed.txt", "a typed name leaves the existing file alone")
        checkEqual(read(to.appendingPathComponent("typed copy.txt")), "incoming typed.txt", "a typed name copies under that name")
        checkEqual(read(to.appendingPathComponent("free.txt")), "incoming free.txt", "items without a conflict are copied")
        for step in report.undoSteps {
            if case .restore(let item) = step { try? fm.removeItem(at: item.trashURL) }
        }

        let renameOld = FileOperations().perform(FileOperationRequest(
            kind: .copy, sources: [from.appendingPathComponent("old.txt")], destination: to, policy: .renameOld))
        checkEqual(read(to.appendingPathComponent("old.txt")), "incoming old.txt", "Rename Old puts the incoming file under its own name")
        checkEqual(read(to.appendingPathComponent("old 2.txt")), "existing old.txt", "Rename Old keeps the existing file under a free name")
        _ = FileOperations().applyUndo(renameOld.undoSteps)
        checkEqual(read(to.appendingPathComponent("old.txt")), "existing old.txt", "undoing Rename Old restores the existing file")
        check(!fm.fileExists(atPath: to.appendingPathComponent("old 2.txt").path), "undoing Rename Old removes the free name")
    }

    // MARK: - File operation inverse journals

    if want("File operation inverse journals") {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("lister-file-undo-\(UUID().uuidString)")
        try! fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let source = root.appendingPathComponent("source.txt")
        let destination = root.appendingPathComponent("destination")
        try! fm.createDirectory(at: destination, withIntermediateDirectories: true)
        try! Data("original data".utf8).write(to: source)
        let engine = FileOperations()
        let replacedURL = destination.appendingPathComponent(source.lastPathComponent)
        try! Data("old destination".utf8).write(to: replacedURL)
        let replacement = engine.perform(FileOperationRequest(kind: .copy, sources: [source], destination: destination, policy: .replace))
        let restoredReplacement = engine.applyUndo(replacement.undoSteps)
        checkEqual(try? String(contentsOf: replacedURL, encoding: .utf8), "old destination", "Undo replacement restores the old destination")
        let redoneReplacement = engine.applyUndo(restoredReplacement.undoSteps)
        checkEqual(try? String(contentsOf: replacedURL, encoding: .utf8), "original data", "Redo replacement restores the new destination")
        // Remove only Trash entries produced from this unique test fixture.
        for report in [replacement, restoredReplacement, redoneReplacement] {
            for step in report.undoSteps {
                if case .restore(let item) = step { try? fm.removeItem(at: item.trashURL) }
            }
        }
        try! fm.removeItem(at: replacedURL)
        for kind in [FileOperationKind.copy, .newFolder, .move] {
            let request = FileOperationRequest(kind: kind, sources: kind == .newFolder ? [] : [source],
                                               destination: destination, newName: "created")
            let report = engine.perform(request)
            check(!report.undoSteps.isEmpty && report.failures.isEmpty, "\(kind): records inverse steps")
            let target = report.succeeded[0]
            let undo = engine.applyUndo(report.undoSteps)
            check(undo.failures.isEmpty && !fm.fileExists(atPath: target.path), "\(kind): Undo removes the result")
            check(fm.fileExists(atPath: source.path), "\(kind): Undo preserves or restores the source")
            let redo = engine.applyUndo(undo.undoSteps)
            check(redo.failures.isEmpty && fm.fileExists(atPath: target.path), "\(kind): Redo recreates the result")
            // Only these generated fixtures; leave no test items in the real Trash.
            if kind == .copy { try! fm.removeItem(at: target) }
        }
    }

    // MARK: - Refusing unsafe copies and moves

    if want("Refusing unsafe copies and moves") {
        let ops = FileOperations()
        for kind in [FileOperationKind.copy, .move] {
            let tree = TestTree("a/", "a/f.txt", "a/sub/", "ab/", "keep.txt")
            let before = tree.snapshot()
            var request = FileOperationRequest(kind: kind, sources: [tree.url("keep.txt"), tree.url("a")],
                                               destination: tree.url("a/sub"), policy: .keepBoth)
            var report = ops.perform(request)
            check(!report.failures.isEmpty && report.succeeded.isEmpty, "\(kind): a folder into itself is refused")
            checkEqual(tree.snapshot(), before, "\(kind): a refused folder leaves every source untouched")
            request.destination = tree.url("a")
            report = ops.perform(request)
            check(!report.failures.isEmpty && report.succeeded.isEmpty, "\(kind): a folder into its own top is refused")
            checkEqual(tree.snapshot(), before, "\(kind): the same-folder refusal changes nothing")
        }
        let tree = TestTree("a/", "a/f.txt", "ab/")
        let report = ops.perform(FileOperationRequest(kind: .copy, sources: [tree.url("a")], destination: tree.url("ab"), policy: .keepBoth))
        check(report.failures.isEmpty && tree.snapshot().contains("ab/a/f.txt"), "a look-alike prefix (a into ab) still copies")
        for policy in [ConflictPolicy.replace, .renameOld] {
            let single = TestTree("f.txt", "other.txt")
            let result = ops.perform(FileOperationRequest(kind: .copy, sources: [single.url("f.txt")], destination: single.root, policy: policy))
            check(!result.failures.isEmpty && result.succeeded.isEmpty, "\(policy): an item is never replaced by itself")
            checkEqual(single.snapshot(), ["f.txt", "other.txt"], "\(policy): the item stays where it was")
            checkEqual(try? String(contentsOf: single.url("f.txt"), encoding: .utf8), "f.txt", "\(policy): the item keeps its contents")
        }
        let beside = TestTree("f.txt")
        let copied = ops.perform(FileOperationRequest(kind: .copy, sources: [beside.url("f.txt")], destination: beside.root, policy: .keepBoth))
        check(copied.failures.isEmpty && beside.snapshot() == ["f 2.txt", "f.txt"], "Keep Both still copies beside the original")
    }

    // MARK: - Undo identity

    if want("Undo identity") {
        let ops = FileOperations()
        func replace(_ url: URL, with text: String) {
            try? FileManager.default.removeItem(at: url)
            try? Data(text.utf8).write(to: url)
        }
        func text(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }

        let copyTree = TestTree("f.txt", "dest/")
        let copy = ops.perform(FileOperationRequest(kind: .copy, sources: [copyTree.url("f.txt")], destination: copyTree.url("dest")))
        replace(copyTree.url("dest/f.txt"), with: "someone else")
        var undo = ops.applyUndo(copy.undoSteps)
        check(!undo.failures.isEmpty, "undo copy: a replaced copy is refused")
        checkEqual(copyTree.snapshot(), ["dest/", "dest/f.txt", "f.txt"], "undo copy: the replacement stays in place")
        checkEqual(text(copyTree.url("dest/f.txt")), "someone else", "undo copy: the replacement keeps its contents")

        let renameTree = TestTree("a.txt")
        var rename = FileOperationRequest(kind: .rename, sources: [renameTree.url("a.txt")])
        rename.newName = "b.txt"
        let renamed = ops.perform(rename)
        replace(renameTree.url("b.txt"), with: "someone else")
        undo = ops.applyUndo(renamed.undoSteps)
        check(!undo.failures.isEmpty, "undo rename: a replaced item is refused")
        checkEqual(renameTree.snapshot(), ["b.txt"], "undo rename: the replacement stays in place")

        let moveTree = TestTree("f.txt", "dest/")
        let moved = ops.perform(FileOperationRequest(kind: .move, sources: [moveTree.url("f.txt")], destination: moveTree.url("dest")))
        replace(moveTree.url("dest/f.txt"), with: "someone else")
        undo = ops.applyUndo(moved.undoSteps)
        check(!undo.failures.isEmpty, "undo move: a replaced item is refused")
        checkEqual(moveTree.snapshot(), ["dest/", "dest/f.txt"], "undo move: the replacement stays in place")

        let folderTree = TestTree()
        let made = ops.perform(FileOperationRequest(kind: .newFolder, sources: [], destination: folderTree.root, newName: "new"))
        try? FileManager.default.removeItem(at: folderTree.url("new"))
        try? FileManager.default.createDirectory(at: folderTree.url("new/inner"), withIntermediateDirectories: true)
        undo = ops.applyUndo(made.undoSteps)
        check(!undo.failures.isEmpty, "undo new folder: a replaced folder is refused")
        checkEqual(folderTree.snapshot(), ["new/", "new/inner/"], "undo new folder: the replacement keeps its contents")

        let trashTree = TestTree("trash/f.txt", "orig/")
        let item = TrashedItem(originalURL: trashTree.url("orig/f.txt"), trashURL: trashTree.url("trash/f.txt"))
        replace(trashTree.url("trash/f.txt"), with: "another file")
        undo = ops.applyUndo([.restore(item)])
        check(!undo.failures.isEmpty, "undo trash: a replaced Trash item is refused")
        checkEqual(trashTree.snapshot(), ["orig/", "trash/", "trash/f.txt"], "undo trash: nothing moves out of the Trash")

        let batch = TestTree("a.txt", "b.txt")
        let plan = [BatchRename.Entry(oldName: "a.txt", newName: "b.txt", problem: nil),
                    BatchRename.Entry(oldName: "b.txt", newName: "a.txt", problem: nil)]
        let swap = ops.applyRenames(plan, in: batch.root)
        undo = ops.applyUndo(swap.undoSteps)
        check(undo.failures.isEmpty, "undo still works for an untouched batch rename")
        checkEqual(text(batch.url("a.txt")), "a.txt", "undo returns each file to its own name")
        let redo = ops.applyUndo(undo.undoSteps)
        check(redo.failures.isEmpty && text(batch.url("a.txt")) == "b.txt", "redo still works after an identity-checked undo")
    }

    // MARK: - Sources with the same name

    if want("Sources with the same name") {
        let ops = FileOperations()
        for kind in [FileOperationKind.copy, .move] {
            for policy in [ConflictPolicy.replace, .renameOld, .keepNewer, .stop] {
                let tree = TestTree("one/n.txt", "two/N.txt", "dest/")
                let before = tree.snapshot()
                let report = ops.perform(FileOperationRequest(kind: kind, sources: [tree.url("one/n.txt"), tree.url("two/N.txt")],
                                                              destination: tree.url("dest"), policy: policy))
                check(!report.failures.isEmpty && report.succeeded.isEmpty, "\(kind) \(policy): two sources with one name are refused")
                checkEqual(tree.snapshot(), before, "\(kind) \(policy): the refusal changes nothing")
            }
        }
        let both = TestTree("one/n.txt", "two/n.txt", "dest/")
        let kept = ops.perform(FileOperationRequest(kind: .copy, sources: [both.url("one/n.txt"), both.url("two/n.txt")],
                                                    destination: both.url("dest"), policy: .keepBoth))
        check(kept.failures.isEmpty && both.snapshot().filter { $0.hasPrefix("dest/") } == ["dest/", "dest/n 2.txt", "dest/n.txt"],
              "Keep Both copies sources that share a name")
        let skipped = TestTree("one/n.txt", "two/n.txt", "dest/")
        let skip = ops.perform(FileOperationRequest(kind: .copy, sources: [skipped.url("one/n.txt"), skipped.url("two/n.txt")],
                                                    destination: skipped.url("dest"), policy: .skip))
        checkEqual(try? String(contentsOf: skipped.url("dest/n.txt"), encoding: .utf8), "one/n.txt", "Skip keeps the first of two same-name sources")
        check(skip.failures.isEmpty && skip.skipped.count == 1, "Skip leaves the second same-name source")
        let renamed = TestTree("one/n.txt", "two/n.txt", "dest/")
        var request = FileOperationRequest(kind: .copy, sources: [renamed.url("one/n.txt"), renamed.url("two/n.txt")],
                                           destination: renamed.url("dest"), policy: .replace)
        request.choices[renamed.url("two/n.txt").standardizedFileURL.path] = ConflictChoice(policy: .replace, newName: "m.txt")
        check(ops.perform(request).failures.isEmpty && renamed.snapshot().filter { $0.hasPrefix("dest/") } == ["dest/", "dest/m.txt", "dest/n.txt"],
              "a typed new name resolves the clash")
        let distinct = TestTree("one/a.txt", "two/b.txt", "dest/")
        check(ops.perform(FileOperationRequest(kind: .copy, sources: [distinct.url("one/a.txt"), distinct.url("two/b.txt")],
                                               destination: distinct.url("dest"), policy: .replace)).failures.isEmpty,
              "sources with different names copy with Replace")
    }

    // MARK: - Finder aliases

    if want("Finder aliases") {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("lister-alias-\(UUID().uuidString)")
        let destination = root.appendingPathComponent("destination")
        try! fm.createDirectory(at: destination, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let source = root.appendingPathComponent("original.txt")
        try! Data("alias target".utf8).write(to: source)
        let engine = FileOperations()
        let made = engine.perform(FileOperationRequest(kind: .alias, sources: [source], destination: destination, policy: .keepBoth))
        let alias = destination.appendingPathComponent("original.txt alias")
        check(made.failures.isEmpty && made.succeeded == [alias] && fm.fileExists(atPath: alias.path),
              "alias: dropping with Command-Option creates a Finder alias file")
        let resolved = try? URL(resolvingAliasFileAt: alias, options: [])
        let isAlias = (try? alias.resourceValues(forKeys: [.isAliasFileKey]))?.isAliasFile == true
        check(isAlias && resolved?.standardizedFileURL == source.standardizedFileURL,
              "alias: Finder recognizes the alias and it resolves to the dragged file")
        let undo = engine.applyUndo(made.undoSteps)
        check(undo.failures.isEmpty && !fm.fileExists(atPath: alias.path), "alias: Undo removes the alias")
        let again = engine.applyUndo(undo.undoSteps)
        check(again.failures.isEmpty && fm.fileExists(atPath: alias.path), "alias: Redo restores the alias")
        try? fm.removeItem(at: alias)

        let here = engine.perform(FileOperationRequest(kind: .alias, sources: [source], policy: .keepBoth))
        let besideAlias = root.appendingPathComponent("original.txt alias")
        check(here.succeeded == [besideAlias] && fm.fileExists(atPath: besideAlias.path),
              "alias: with no destination the alias goes beside its original")
    }

    // MARK: - Symbolic links

    if want("Symbolic links") {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("lister-symlink-\(UUID().uuidString)")
        let other = root.appendingPathComponent("other")
        try! fm.createDirectory(at: other, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let source = root.appendingPathComponent("notes.txt")
        try! Data("link target".utf8).write(to: source)
        let engine = FileOperations()

        let beside = engine.perform(FileOperationRequest(kind: .symlink, sources: [source], policy: .keepBoth))
        let link = root.appendingPathComponent("notes link.txt")
        check(beside.failures.isEmpty && beside.succeeded == [link], "symlink: one made beside its original is named \"… link\"")
        check((try? fm.destinationOfSymbolicLink(atPath: link.path)) == source.path, "symlink: it points at the original's full path")
        let again = engine.perform(FileOperationRequest(kind: .symlink, sources: [source], policy: .keepBoth))
        check(again.succeeded.count == 1 && again.succeeded[0] != link, "symlink: a second link gets a free name")

        let elsewhere = engine.perform(FileOperationRequest(kind: .symlink, sources: [source], destination: other, policy: .keepBoth))
        let linked = other.appendingPathComponent("notes.txt")
        check(elsewhere.succeeded == [linked] && (try? String(contentsOf: linked, encoding: .utf8)) == "link target",
              "symlink: in another folder it keeps the original's name and reads through")
        let undo = engine.applyUndo(elsewhere.undoSteps)
        check(undo.failures.isEmpty && (try? fm.destinationOfSymbolicLink(atPath: linked.path)) == nil
              && fm.fileExists(atPath: source.path), "symlink: Undo removes the link and leaves the original")

        try! fm.removeItem(at: source)
        let dangling = engine.perform(FileOperationRequest(kind: .symlink, sources: [source], destination: root, policy: .skip))
        check(dangling.skipped == [source], "symlink: an existing dangling link still counts as taken")
    }

    // MARK: - Command palette search

    if want("Command palette search") {
        let commands = [
            CommandSearchItem(id: "newFolder", title: "New Folder", detail: "File", keywords: "create directory"),
            CommandSearchItem(id: "findFiles", title: "Find Files", detail: "Tools"),
            CommandSearchItem(id: "refresh", title: "Refresh", detail: "View"),
            CommandSearchItem(id: "reverse", title: "Reverse Sort Order", detail: "View ▸ Sort"),
            CommandSearchItem(id: "selectAll", title: "Select All", detail: "Edit"),
            CommandSearchItem(id: "icons", title: "Icons", detail: "View"),
            CommandSearchItem(id: "checkbox", title: "Checkbox Mode", detail: "View"),
        ]

        let initials = CommandSearch.rank(commands, query: "nf")
        checkEqual(initials.first?.item.id, "newFolder", "palette: initials find New Folder")
        check(initials.first?.item.title == "New Folder", "palette: a fuzzy match keeps the command's title")

        let path = CommandSearch.rank(commands, query: "view icons")
        checkEqual(path.first?.item.id, "icons", "palette: words can match title and menu path")

        let sort = CommandSearch.rank(commands, query: "reverse sort")
        checkEqual(sort.first?.item.id, "reverse", "palette: every word must match somewhere")

        let mixed = CommandSearch.rank(commands, query: "chk mode")
        checkEqual(mixed.first?.item.id, "checkbox", "palette: skipped characters and words both match")

        check(CommandSearch.rank(commands, query: "zzzz").isEmpty, "palette: no match returns nothing")

        let now = Date(timeIntervalSince1970: 1_000_000)
        var usage = CommandUsageBook()
        for _ in 0..<6 { usage.record("refresh", at: now) }
        let frequent = CommandSearch.rank(commands, query: "re", usage: usage)
        checkEqual(frequent.first?.item.id, "refresh", "palette: frequency breaks a fuzzy-score tie")

        let empty = CommandSearch.rank(commands, query: "", usage: usage)
        checkEqual(empty.first?.item.id, "refresh", "palette: the empty query starts with the most-used command")
        checkEqual(empty.count, commands.count, "palette: the empty query lists every command")

        usage.reset()
        checkEqual(usage.usage(for: "refresh").count, 0, "palette usage can be cleared")
    }

}
