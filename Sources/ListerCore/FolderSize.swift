import Foundation

/// Total size of a folder's contents, for the "Show folder sizes" option.
///
/// Opus shows the sum of the logical file sizes beneath a folder, so that is
/// what this returns. Symbolic links are counted as links, not followed, which
/// keeps a loop from running forever and stops a link out of the folder from
/// inflating its size.
public enum FolderSize {

    public struct Result: Equatable, Sendable {
        public var bytes: Int64
        public var files: Int
        public var folders: Int
    }

    /// Walks `url` and sums its files. Returns `nil` if `isCancelled` became
    /// true before the walk finished, so a caller never shows a partial total.
    /// Entries that cannot be read are skipped rather than failing the folder.
    public static func compute(_ url: URL, isCancelled: () -> Bool = { false }) -> Result? {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]
        guard let walker = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: keys,
            options: [],
            errorHandler: { _, _ in true }) else { return Result(bytes: 0, files: 0, folders: 0) }

        var result = Result(bytes: 0, files: 0, folders: 0)
        for case let entry as URL in walker {
            if isCancelled() { return nil }
            guard let values = try? entry.resourceValues(forKeys: Set(keys)) else { continue }
            if values.isSymbolicLink == true {
                result.files += 1
                result.bytes += Int64(values.fileSize ?? 0)
            } else if values.isDirectory == true {
                result.folders += 1
            } else {
                result.files += 1
                result.bytes += Int64(values.fileSize ?? 0)
            }
        }
        return result
    }
}
