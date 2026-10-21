import CryptoKit
import Foundation

/// Finds files with identical contents.
///
/// Files are grouped by size first, because only same-sized files can match,
/// and only those groups are read and hashed. Folders are ignored.
public enum Duplicates {

    /// Groups of two or more files with identical contents, each group in the
    /// order the files were given.
    public static func groups(in items: [FileItem]) -> [[FileItem]] {
        let bySize = Dictionary(grouping: items.filter { !$0.isDirectory && $0.size > 0 }, by: \.size)
        var result: [[FileItem]] = []
        for candidates in bySize.values where candidates.count > 1 {
            var byDigest: [String: [FileItem]] = [:]
            for item in candidates {
                guard let digest = digest(of: item.url) else { continue }
                byDigest[digest, default: []].append(item)
            }
            result += byDigest.values.filter { $0.count > 1 }
        }
        let order = Dictionary(uniqueKeysWithValues: items.enumerated().map { ($1.url, $0) })
        return result
            .map { $0.sorted { order[$0.url]! < order[$1.url]! } }
            .sorted { order[$0[0].url]! < order[$1[0].url]! }
    }

    /// Every file that repeats an earlier one: what to select to delete the
    /// extra copies and keep one of each.
    public static func extraCopies(in items: [FileItem]) -> [FileItem] {
        groups(in: items).flatMap { $0.dropFirst() }
    }

    static func digest(of url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try? handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
