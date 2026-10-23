import Foundation

/// Pure list edits for the Favourites sidebar section.
///
/// The persisted list is ordered, because the sidebar shows it in that order and
/// dragging a row is how the person rearranges it. Paths are stored normalized
/// so a folder dragged in from anywhere matches the entry already there.
public enum FavouritesModel {
    /// Adds paths at `index` (the insertion point in the list before it is
    /// changed), skipping duplicates. A `nil` index appends.
    public static func adding(_ paths: [String], to existing: [String], at index: Int? = nil) -> [String] {
        var result = existing
        var insertion = min(max(index ?? result.count, 0), result.count)
        for path in paths {
            let normalized = PathUtil.normalize(path: path).path
            guard !contains(normalized, in: result) else { continue }
            result.insert(normalized, at: insertion)
            insertion += 1
        }
        return result
    }

    /// Removes every entry that points at `path`.
    public static func removing(_ path: String, from existing: [String]) -> [String] {
        let normalized = PathUtil.normalize(path: path).path
        return existing.filter { PathUtil.normalize(path: $0).path != normalized }
    }

    /// Moves `path` to `index` in the resulting list. The destination is clamped
    /// to the list's bounds, and an unknown path leaves the list alone.
    public static func moving(_ path: String, to index: Int, in existing: [String]) -> [String] {
        guard let source = Self.index(of: path, in: existing) else { return existing }
        var result = existing
        let moved = result.remove(at: source)
        let destination = min(max(index, 0), result.count)
        result.insert(moved, at: destination)
        return result
    }

    /// The index of the entry for `path`, comparing normalized paths.
    public static func index(of path: String, in existing: [String]) -> Int? {
        let normalized = PathUtil.normalize(path: path).path
        return existing.firstIndex { PathUtil.normalize(path: $0).path == normalized }
    }

    /// Whether the list already has an entry for `path`.
    public static func contains(_ path: String, in existing: [String]) -> Bool {
        index(of: path, in: existing) != nil
    }

    /// The name shown for a favourite: the one given to it, else the folder's.
    public static func displayName(of path: String, names: [String: String]) -> String {
        let url = PathUtil.normalize(path: path)
        if let name = names[url.path], !name.isEmpty { return name }
        return url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent
    }

    /// The list ordered by display name, as Opus's Sort button does.
    public static func sorted(_ existing: [String], names: [String: String]) -> [String] {
        existing.sorted {
            displayName(of: $0, names: names).localizedStandardCompare(displayName(of: $1, names: names)) == .orderedAscending
        }
    }
}
