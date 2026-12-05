import CryptoKit
import Foundation

/// Finds files with identical contents.
///
/// Files are grouped by size first, because only same-sized files can match,
/// and only those groups are read and hashed. Folders are ignored.
public enum Duplicates {

    private static let sampleSize = 8192

    /// Groups of two or more files with identical contents, each group in the
    /// order the files were given.
    public static func groups(in items: [FileItem]) -> [[FileItem]] {
        let bySize = Dictionary(grouping: items.filter { !$0.isDirectory && $0.size > 0 }, by: \.size)
        let sizeBuckets = bySize.values.filter { $0.count > 1 }
        guard !sizeBuckets.isEmpty else { return [] }

        // Stage 1: for files larger than 2 * sampleSize, pre-filter by hashing
        // the first and last 8 KB so non-matching same-size files avoid full reads.
        var fullHashBuckets: [[FileItem]] = []
        for candidates in sizeBuckets {
            let fileSize = candidates[0].size
            if fileSize <= Int64(sampleSize * 2) {
                fullHashBuckets.append(candidates)
            } else {
                let partialDigests = hashAll(candidates) { partialDigest(of: $0.url, size: fileSize) }
                var byPartial: [Data: [FileItem]] = [:]
                for (index, item) in candidates.enumerated() {
                    if let d = partialDigests[index] { byPartial[d, default: []].append(item) }
                }
                for group in byPartial.values where group.count > 1 {
                    fullHashBuckets.append(group)
                }
            }
        }

        // Stage 2: full SHA-256 on surviving candidates.
        var result: [[FileItem]] = []
        for candidates in fullHashBuckets {
            let digests = hashAll(candidates) { rawDigest(of: $0.url) }
            var byDigest: [Data: [FileItem]] = [:]
            for (index, item) in candidates.enumerated() {
                if let d = digests[index] { byDigest[d, default: []].append(item) }
            }
            result += byDigest.values.filter { $0.count > 1 }
        }

        let order = Dictionary(uniqueKeysWithValues: items.enumerated().map { ($1.url, $0) })
        return result
            .map { $0.sorted { order[$0.url]! < order[$1.url]! } }
            .sorted { order[$0[0].url]! < order[$1[0].url]! }
    }

    private static func hashAll(_ items: [FileItem], compute: @Sendable (FileItem) -> Data?) -> [Data?] {
        if items.count < 4 {
            return items.map(compute)
        }
        let workers = min(4, ProcessInfo.processInfo.activeProcessorCount, items.count)
        var output = Array<Data?>(repeating: nil, count: items.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: workers) { worker in
            var local: [(Int, Data)] = []
            for index in stride(from: worker, to: items.count, by: workers) {
                if let d = compute(items[index]) { local.append((index, d)) }
            }
            lock.lock()
            for (index, d) in local { output[index] = d }
            lock.unlock()
        }
        return output
    }

    /// Every file that repeats an earlier one: what to select to delete the
    /// extra copies and keep one of each.
    public static func extraCopies(in items: [FileItem]) -> [FileItem] {
        groups(in: items).flatMap { $0.dropFirst() }
    }

    private static func partialDigest(of url: URL, size: Int64) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        guard let head = try? handle.read(upToCount: sampleSize), !head.isEmpty else { return nil }
        hasher.update(data: head)
        let tailOffset = UInt64(max(0, size - Int64(sampleSize)))
        do {
            try handle.seek(toOffset: tailOffset)
            if let tail = try handle.read(upToCount: sampleSize), !tail.isEmpty {
                hasher.update(data: tail)
            }
        } catch {
            return nil
        }
        return Data(hasher.finalize())
    }

    private static func rawDigest(of url: URL) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try? handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return Data(hasher.finalize())
    }

    static func digest(of url: URL) -> String? {
        rawDigest(of: url)?.map { String(format: "%02x", $0) }.joined()
    }
}
