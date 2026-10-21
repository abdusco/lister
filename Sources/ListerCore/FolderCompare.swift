import Foundation

/// Compares one listing against another by name, for Select Unmatched / Newer.
///
/// Names are compared without regard to case, as Opus does on Windows and as
/// the default Mac volume does. Modification times within two seconds count as
/// equal, since some volumes store coarser timestamps than others.
public enum FolderCompare {

    public enum Criterion: Sendable {
        /// Items whose name does not appear in the other listing.
        case unmatched
        /// Items that are newer than the same-named item in the other listing,
        /// or that the other listing does not have.
        case newer
        /// Items whose name is in both listings but whose size or date differs.
        case different
    }

    public static let timestampTolerance: TimeInterval = 2

    public static func select(_ criterion: Criterion, in items: [FileItem], against other: [FileItem]) -> IndexSet {
        var counterpart: [String: FileItem] = [:]
        for item in other { counterpart[item.name.lowercased()] = item }

        return IndexSet(items.enumerated().compactMap { index, item in
            let twin = counterpart[item.name.lowercased()]
            switch criterion {
            case .unmatched:
                return twin == nil ? index : nil
            case .newer:
                guard let twin else { return index }
                return isNewer(item, than: twin) ? index : nil
            case .different:
                guard let twin else { return nil }
                return differs(item, twin) ? index : nil
            }
        })
    }

    static func isNewer(_ a: FileItem, than b: FileItem) -> Bool {
        guard !a.isDirectory, let x = a.modified, let y = b.modified else { return false }
        return x.timeIntervalSince(y) > timestampTolerance
    }

    static func differs(_ a: FileItem, _ b: FileItem) -> Bool {
        if a.isDirectory || b.isDirectory { return a.isDirectory != b.isDirectory }
        if a.size != b.size { return true }
        guard let x = a.modified, let y = b.modified else { return false }
        return abs(x.timeIntervalSince(y)) > timestampTolerance
    }
}
