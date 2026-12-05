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
    private static let sizeSteps: [(Int64, String)] = [
        (1, "Empty"), (16 * 1024, "Tiny"), (1 << 20, "Small"),
        (128 << 20, "Medium"), (1 << 30, "Large"),
    ]

    private struct DateThresholds {
        let today: Date
        let yesterday: Date
        let thisWeek: Date
        let lastWeek: Date
        let thisMonth: Date
        let thisYear: Date

        init(now: Date, calendar: Calendar) {
            let start = calendar.startOfDay(for: now)
            today = start
            yesterday = calendar.date(byAdding: .day, value: -1, to: start) ?? start
            thisWeek = calendar.date(byAdding: .day, value: -6, to: start) ?? start
            lastWeek = calendar.date(byAdding: .day, value: -13, to: start) ?? start
            thisMonth = calendar.date(byAdding: .day, value: -30, to: start) ?? start
            thisYear = calendar.date(byAdding: .day, value: -364, to: start) ?? start
        }
    }

    /// Gathers the items of each group together, keeping the incoming (sorted)
    /// order inside every group. Groups are ordered by their own key; the
    /// folders group, when asked for, always comes first.
    public static func arrange(_ items: [FileItem], by grouping: Grouping,
                               now: Date = Date(), calendar: Calendar = .current) -> (items: [FileItem], groups: [ItemGroup]) {
        struct Bucket { var title: String; var order: Int; var sortText: String; var items: [FileItem] }
        let thresholds = (grouping.key == .modified || grouping.key == .created)
            ? DateThresholds(now: now, calendar: calendar)
            : nil
        var buckets: [String: Bucket] = [:]
        for item in items {
            let (title, order, text) = bucket(for: item, grouping, thresholds)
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
        arranged.reserveCapacity(items.count)
        var groups: [ItemGroup] = []
        groups.reserveCapacity(ordered.count)
        for bucket in ordered {
            groups.append(ItemGroup(title: bucket.title, range: arranged.count..<(arranged.count + bucket.items.count)))
            arranged += bucket.items
        }
        return (arranged, groups)
    }

    private static func bucket(for item: FileItem, _ grouping: Grouping, _ thresholds: DateThresholds?)
        -> (title: String, order: Int, text: String) {
        if grouping.foldersOwnGroup && item.isDirectory { return ("Folders", -1, "") }
        switch grouping.key {
        case .name:
            let first = item.name.first.map { String($0).folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).uppercased() } ?? "#"
            let letter = first.first?.isLetter == true ? first : "#"
            return (letter, 0, letter == "#" ? "\u{0}" : letter)
        case .extensionName:
            let ext = item.extensionName
            return (ext.isEmpty ? "No extension" : ext, 0, ext.isEmpty ? "\u{0}" : ext)
        case .kind:
            return (item.kind, 0, item.kind)
        case .size:
            if item.isDirectory { return ("Folders", -1, "") }
            let index = sizeSteps.firstIndex { item.size < $0.0 } ?? sizeSteps.count
            return (index < sizeSteps.count ? sizeSteps[index].1 : "Huge", index, "")
        case .modified:
            return dateBucket(item.modified, thresholds!)
        case .created:
            return dateBucket(item.created, thresholds!)
        }
    }

    /// Older dates have the lower order, so ascending lists the oldest first.
    private static func dateBucket(_ date: Date?, _ thresholds: DateThresholds) -> (String, Int, String) {
        guard let date else { return ("Unknown", 0, "") }
        if date >= thresholds.today { return ("Today", 7, "") }
        if date >= thresholds.yesterday { return ("Yesterday", 6, "") }
        if date >= thresholds.thisWeek { return ("Earlier this week", 5, "") }
        if date >= thresholds.lastWeek { return ("Last week", 4, "") }
        if date >= thresholds.thisMonth { return ("Earlier this month", 3, "") }
        if date >= thresholds.thisYear { return ("Earlier this year", 2, "") }
        return ("A long time ago", 1, "")
    }
}
