// Run after ./build.sh:
// swiftc -O -I build/module -L build/module -lListerCore scripts/benchmark-directory.swift -o /path/to/benchmark-directory
// /path/to/benchmark-directory [file-count]
// Compares the old full-prefetch path with the current reader on one fixture.
import Foundation
import ListerCore

let count = CommandLine.arguments.dropFirst().first.flatMap(Int.init) ?? 10_000
precondition(count > 0)
let fm = FileManager.default
let root = fm.temporaryDirectory.appendingPathComponent("lister-kind-benchmark-\(UUID().uuidString)")
try fm.createDirectory(at: root, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: root) }
for index in 0..<count {
    let ext = ["txt", "md", "pdf", "png"][index % 4]
    try Data().write(to: root.appendingPathComponent(String(format: "file-%06d.%@", index, ext)))
}

// Preserve the old full resource-key prefetch and bounded worker strategy, so
// a comparison doesn't accidentally measure removing parallelism as well.
func originalRead() throws -> [FileItem] {
    let children = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: FileItem.resourceKeys)
    let keys = Set(FileItem.resourceKeys)
    let workers = min(8, ProcessInfo.processInfo.activeProcessorCount, children.count)
    let lock = NSLock()
    var batches = Array(repeating: [FileItem](), count: workers)
    DispatchQueue.concurrentPerform(iterations: workers) { worker in
        var items: [FileItem] = []
        for index in stride(from: worker, to: children.count, by: workers) {
            let child = children[index]
            if let values = try? child.resourceValues(forKeys: keys) {
                items.append(FileItem(url: child, values: values))
            }
        }
        lock.lock()
        batches[worker] = items
        lock.unlock()
    }
    return FileSorter.sort(batches.flatMap { $0 }, by: .default)
}

func optimizedRead() -> [FileItem] {
    DirectoryModel.read(url: root, order: .default, filter: FileFilter()).allItems
}

let expected = try originalRead()
precondition(expected.count == count)
precondition(optimizedRead() == expected, "Metadata differs from native full-prefetch results")
var originalTimes: [Double] = []
var optimizedTimes: [Double] = []
for trial in 0..<6 {
    // Alternate order to reduce cache-warming bias; both paths are warmed above.
    for original in (trial % 2 == 0 ? [true, false] : [false, true]) {
        let start = ProcessInfo.processInfo.systemUptime
        let items = original ? try originalRead() : optimizedRead()
        let elapsed = (ProcessInfo.processInfo.systemUptime - start) * 1000
        precondition(items == expected, "Metadata changed during benchmark")
        if original { originalTimes.append(elapsed) } else { optimizedTimes.append(elapsed) }
        print("trial \(trial + 1)\t\(original ? "original" : "optimized")\t\(String(format: "%.1f", elapsed)) ms")
    }
}
func median(_ values: [Double]) -> Double {
    let sorted = values.sorted()
    return (sorted[sorted.count / 2 - 1] + sorted[sorted.count / 2]) / 2
}
let before = median(originalTimes)
let after = median(optimizedTimes)
print(String(format: "%d files, median: %.1f → %.1f ms (%.1f%% less time)", count, before, after, (1 - after / before) * 100))
