import Foundation

/// Recognises a SQLite database by the 16 bytes every database file starts with,
/// whatever its extension (`.db`, `.sqlite`, `.store`, none).
public enum SQLiteSignature {
    public static let header = Data("SQLite format 3\0".utf8)

    public static func matches(prefix: Data) -> Bool {
        prefix.starts(with: header)
    }
}
