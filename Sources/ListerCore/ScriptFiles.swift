import CryptoKit
import Foundation

extension Sequence where Element == UInt8 {
    /// Lower-case hexadecimal text, as a digest is usually shown.
    public var hexString: String { map { String(format: "%02x", $0) }.joined() }
}

/// File helpers behind the scripting API that run off the main thread.
public enum ScriptFiles {

    public enum Failure: Error, LocalizedError {
        case unknownAlgorithm(String)
        case tooMany(Int)

        public var errorDescription: String? {
            switch self {
            case .unknownAlgorithm(let name): return "unknown hash \(name); use sha256, sha1, md5, sha384 or sha512"
            case .tooMany(let limit): return "more than \(limit) items; pass a larger limit"
            }
        }
    }

    /// A file's digest as lower-case hex, read in chunks so large files stay
    /// out of memory.
    public static func hash(_ url: URL, algorithm: String) throws -> String {
        switch algorithm.lowercased().replacingOccurrences(of: "-", with: "") {
        case "sha256": return try digest(url, SHA256())
        case "sha1": return try digest(url, Insecure.SHA1())
        case "md5": return try digest(url, Insecure.MD5())
        case "sha384": return try digest(url, SHA384())
        case "sha512": return try digest(url, SHA512())
        default: throw Failure.unknownAlgorithm(algorithm)
        }
    }

    /// Bytes in memory, as lower-case hex.
    public static func hash(_ data: Data, algorithm: String) throws -> String {
        switch algorithm.lowercased().replacingOccurrences(of: "-", with: "") {
        case "sha256": return digest(data, SHA256())
        case "sha1": return digest(data, Insecure.SHA1())
        case "md5": return digest(data, Insecure.MD5())
        case "sha384": return digest(data, SHA384())
        case "sha512": return digest(data, SHA512())
        default: throw Failure.unknownAlgorithm(algorithm)
        }
    }

    private static func digest<H: HashFunction>(_ url: URL, _ hasher: H) throws -> String {
        var hasher = hasher
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().hexString
    }

    private static func digest<H: HashFunction>(_ data: Data, _ hasher: H) -> String {
        var hasher = hasher
        hasher.update(data: data)
        return hasher.finalize().hexString
    }

    /// Everything below a folder, depth first in name order. Symbolic links
    /// are listed but not followed, so a link loop cannot trap the walk.
    public struct Walk {
        public struct Entry {
            public let item: FileItem
            public let relativePath: String
            public let depth: Int
        }

        public var maxDepth: Int
        public var hidden: Bool
        public var limit: Int

        public init(maxDepth: Int = .max, hidden: Bool = false, limit: Int = 100_000) {
            self.maxDepth = maxDepth
            self.hidden = hidden
            self.limit = limit
        }

        public func run(_ root: URL) throws -> [Entry] {
            var entries: [Entry] = []
            try visit(root, prefix: "", depth: 1, into: &entries)
            return entries
        }

        private func visit(_ folder: URL, prefix: String, depth: Int, into entries: inout [Entry]) throws {
            guard depth <= maxDepth else { return }
            let keys = FileItem.resourceKeys
            let children: [URL]
            do {
                children = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys,
                                                                       options: hidden ? [] : [.skipsHiddenFiles])
            } catch where depth > 1 {
                // An unreadable subfolder is skipped; only the starting folder must be readable.
                return
            }
            let items = children.compactMap { child -> FileItem? in
                (try? child.resourceValues(forKeys: Set(keys))).map { FileItem(url: child, values: $0) }
            }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            for item in items {
                guard entries.count < limit else { throw Failure.tooMany(limit) }
                let relative = prefix + item.name
                entries.append(Entry(item: item, relativePath: relative, depth: depth))
                if item.isDirectory, !item.isSymlink, !item.isPackage {
                    try visit(item.url, prefix: relative + "/", depth: depth + 1, into: &entries)
                }
            }
        }
    }
}
