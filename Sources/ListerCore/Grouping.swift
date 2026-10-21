import Foundation

/// What a listing is grouped by. Opus groups by any column; these are the
/// columns the clone has.
public enum GroupKey: String, Codable, CaseIterable, Sendable {
    case name
    case extensionName
    case size
    case modified
    case created
    case kind

    public var displayName: String {
        switch self {
        case .name: return "Name"
        case .extensionName: return "Ext"
        case .size: return "Size"
        case .modified: return "Date Modified"
        case .created: return "Date Created"
        case .kind: return "Kind"
        }
    }
}

/// The Folder Format's grouping: the column, the order of the groups, and
/// whether folders are always kept in a group of their own.
public struct Grouping: Codable, Equatable, Sendable {
    public var key: GroupKey
    public var ascending: Bool
    public var foldersOwnGroup: Bool

    public init(key: GroupKey, ascending: Bool = true, foldersOwnGroup: Bool = false) {
        self.key = key
        self.ascending = ascending
        self.foldersOwnGroup = foldersOwnGroup
    }
}

public struct ItemGroup: Equatable, Sendable {
    public var title: String
    /// Range of the arranged items that belong to this group.
    public var range: Range<Int>
}

public enum FileGrouper {
    /// Gathers the items of each group together, keeping the incoming (sorted)
    /// order inside every group. Groups are ordered by their own key; the
    /// folders group, when asked for, always comes first.
    public static func arrange(_ items: [FileItem], by grouping: Grouping,
                               now: Date = Date(), calendar: Calendar = .current) -> (items: [FileItem], groups: [ItemGroup]) {
        struct Bucket { var title: String; var order: Int; var sortText: String; var items: [FileItem] }
        var buckets: [String: Bucket] = [:]
        for item in items {
            let (title, order, text) = bucket(for: item, grouping, now, calendar)
            buckets[title, default: Bucket(title: title, order: order, sortText: text, items: [])].items.append(item)
        }
        let isFolders: (Bucket) -> Bool = { $0.order == -1 }
        let ordered = buckets.values.sorted { a, b in
            if isFolders(a) != isFolders(b) { return isFolders(a) }
            if a.order != b.order { return grouping.ascending ? a.order < b.order : a.order > b.order }
            let cmp = a.sortText.localizedStandardCompare(b.sortText)
            return grouping.ascending ? cmp == .orderedAscending : cmp == .orderedDescending
        }
        var arranged: [FileItem] = []
        var groups: [ItemGroup] = []
        for bucket in ordered {
            groups.append(ItemGroup(title: bucket.title, range: arranged.count..<(arranged.count + bucket.items.count)))
            arranged += bucket.items
        }
        return (arranged, groups)
    }

    private static func bucket(for item: FileItem, _ grouping: Grouping, _ now: Date, _ calendar: Calendar)
        -> (title: String, order: Int, text: String) {
        if grouping.foldersOwnGroup && item.isDirectory { return ("Folders", -1, "") }
        switch grouping.key {
        case .name:
            let first = item.name.first.map { String($0).folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).uppercased() } ?? "#"
            let letter = first.first?.isLetter == true ? first : "#"
            return (letter, 0, letter == "#" ? "\u{0}" : letter)
        case .extensionName:
            let ext = item.extensionName.lowercased()
            return (ext.isEmpty ? "No extension" : ext, 0, ext.isEmpty ? "\u{0}" : ext)
        case .kind:
            return (item.kind, 0, item.kind)
        case .size:
            let steps: [(Int64, String)] = [(1, "Empty"), (16 * 1024, "Tiny"), (1 << 20, "Small"),
                                            (128 << 20, "Medium"), (1 << 30, "Large")]
            if item.isDirectory { return ("Folders", -1, "") }
            let index = steps.firstIndex { item.size < $0.0 } ?? steps.count
            return (index < steps.count ? steps[index].1 : "Huge", index, "")
        case .modified:
            return dateBucket(item.modified, now, calendar)
        case .created:
            return dateBucket(item.created, now, calendar)
        }
    }

    /// Older dates have the lower order, so ascending lists the oldest first.
    private static func dateBucket(_ date: Date?, _ now: Date, _ calendar: Calendar) -> (String, Int, String) {
        guard let date else { return ("Unknown", 0, "") }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        switch days {
        case ..<1: return ("Today", 7, "")
        case 1: return ("Yesterday", 6, "")
        case 2..<7: return ("Earlier this week", 5, "")
        case 7..<14: return ("Last week", 4, "")
        case 14..<31: return ("Earlier this month", 3, "")
        case 31..<365: return ("Earlier this year", 2, "")
        default: return ("A long time ago", 1, "")
        }
    }
}
