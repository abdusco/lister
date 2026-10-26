import Foundation

/// A `Set` command, decoded.
///
/// `Set` is Opus's "change how the Lister looks and behaves" command, and it is
/// the largest command in the program. The argument names and accepted values
/// below are taken from Opus's own grammar table, recovered from `dopus.exe` —
/// see `analysis/commands/grammars.tsv`, entry `VIEW/K[LargeIcons,...]`:
///
/// ```text
/// VIEW/K[LargeIcons,SmallIcons,List,Details,Power,Thumbnails,Tiles,Cycle]
/// STATE/K[Source,Dest,LockOff]
/// TREE/K[On,Off,Toggle,Left,Right,Dual,Source,Dest]
/// DUAL/K[On,Off,Toggle,Horiz,Vert,ToggleLayout,Source,Dest,Right,Left,Remember]
/// SORTBY/K[!sort]  SORTREVERSE/K[On,Off,Toggle,ToggleSmart]  SORTORDER/K[Folders,Files,Mixed,Cycle]
/// ...
/// ```
///
/// Decoding is kept separate from applying, for the same reason as `Go`: the
/// values and their spellings are facts about Opus, while which of them this
/// clone can honour is a property of this clone. Anything recognised but not
/// implemented is named in `unhandled` rather than dropped.
public struct OpusSetRequest: Equatable {

    /// Opus spells most booleans as one of these three words.
    public enum Toggle: String, Equatable {
        case on, off, toggle

        /// The value this word asks for, given the current state.
        public func resolve(current: Bool) -> Bool {
            switch self {
            case .on: return true
            case .off: return false
            case .toggle: return !current
            }
        }
    }

    /// `VIEW=...`. `Power` and `Tiles` have no equivalent here, so only the
    /// modes the clone has are modelled.
    public enum ViewArgument: Equatable {
        case mode(ViewMode)
        case cycle
    }

    /// `SORTORDER=...`.
    public enum SortOrderArgument: String, Equatable {
        /// Folders above files.
        case folders
        /// Files above folders.
        case files
        /// Folders and files interleaved.
        case mixed
        /// Advance to the next arrangement.
        case cycle
    }

    /// `STATE=...` — which pane this one is. Opus's grammar is
    /// `STATE/K[Source,Dest,LockOff]`; `LockOff` has no equivalent here because
    /// there is no lock to release.
    public enum StateArgument: String, Equatable {
        case source, dest
    }

    public var view: ViewArgument?
    public var state: StateArgument?
    public var tree: Toggle?
    public var dual: Toggle?
    /// `NAVLOCK=`: replicate navigation from one file display to the other.
    public var navigationLock: Toggle?
    /// `CHECKBOXMODE=`: use checkboxes instead of selection for operations.
    public var checkboxMode: Toggle?
    public var dualCloseSide: String?
    public var dualRemember = false
    public var dualNewSource = false
    public var statusBar: Toggle?
    /// `SORTBY=` keeps Opus's own spelling; the caller maps it to a sort key.
    public var sortBy: String?
    /// `GROUPBY=` as written, e.g. `size`, `off` or `modified,toggle`.
    public var groupBy: String?
    public var expandableFolders: Toggle?
    public var groupCollapse: Toggle?
    public var sortReverse: Toggle?
    public var sortOrder: SortOrderArgument?
    /// `QUICKFILTER=` or `FILTER=` — a filter pattern, or `!clear` to remove it.
    public var filterPattern: String?
    public var clearsFilter = false
    /// `HIDESYSTEMFILES=` — note the sense is inverted: `On` means hide them.
    public var hidesSystemFiles: Toggle?
    /// `GRIDLINESH=` / `GRIDLINESV=` — horizontal and vertical lines in the
    /// details table.
    /// `FRIENDLYDATES=` — `toggle` is carried as `nil` style with `togglesFriendlyDates`.
    public var friendlyDates: FriendlyDates?
    public var togglesFriendlyDates = false
    public var gridLinesHorizontal: Toggle?
    public var gridLinesVertical: Toggle?

    /// Argument keywords that were present but that the clone does not act on,
    /// upper-cased and in order.
    public var unhandled: [String] = []

    /// Decodes a `Set` command. Returns `nil` for any other command.
    public static func decode(_ command: OpusCommandLanguage.Command) -> OpusSetRequest? {
        guard command.isNamed("Set") else { return nil }
        var request = OpusSetRequest()
        var handled: Set<String> = []

        if let value = command.value(of: "VIEW") {
            handled.insert("VIEW")
            request.view = viewArgument(value)
            if request.view == nil { request.unhandled.append("VIEW=\(value)") }
        }
        if let value = command.value(of: "STATE") {
            handled.insert("STATE")
            if let state = StateArgument(rawValue: value.lowercased()) {
                request.state = state
            } else {
                request.unhandled.append("STATE=\(value)")
            }
        }
        if let value = command.value(of: "TREE") {
            handled.insert("TREE")
            request.tree = Toggle(rawValue: value.lowercased())
            if request.tree == nil { request.unhandled.append("TREE=\(value)") }
        }
        if let value = command.value(of: "DUAL") {
            handled.insert("DUAL")
            let options = value.lowercased().split(separator: ",").map(String.init)
            let modes = options.compactMap(Toggle.init(rawValue:))
            if modes.count == 1, options.allSatisfy({ ["on", "off", "toggle", "left", "right", "remember", "source", "dest"].contains($0) }) {
                request.dual = modes[0]
                request.dualCloseSide = options.first { $0 == "left" || $0 == "right" }
                request.dualRemember = options.contains("remember")
                request.dualNewSource = options.contains("source")
            } else {
                request.unhandled.append("DUAL=\(value)")
            }
        }
        if let value = command.value(of: "CHECKBOXMODE") {
            handled.insert("CHECKBOXMODE")
            request.checkboxMode = Toggle(rawValue: value.lowercased())
            if request.checkboxMode == nil { request.unhandled.append("CHECKBOXMODE=\(value)") }
        }
        if let value = command.value(of: "NAVLOCK") {
            handled.insert("NAVLOCK")
            request.navigationLock = Toggle(rawValue: value.lowercased())
            if request.navigationLock == nil { request.unhandled.append("NAVLOCK=\(value)") }
        }
        if let value = command.value(of: "STATUSBAR") {
            handled.insert("STATUSBAR")
            request.statusBar = Toggle(rawValue: value.lowercased())
            if request.statusBar == nil { request.unhandled.append("STATUSBAR=\(value)") }
        }
        if let value = command.value(of: "SORTBY") {
            handled.insert("SORTBY")
            request.sortBy = value
        }
        if let value = command.value(of: "EXPANDABLEFOLDERS") {
            handled.insert("EXPANDABLEFOLDERS")
            let first = value.split(separator: ",").first.map { $0.lowercased() } ?? ""
            request.expandableFolders = Toggle(rawValue: first)
            if request.expandableFolders == nil { request.unhandled.append("EXPANDABLEFOLDERS=\(value)") }
        }
        if let value = command.value(of: "GROUPBY") {
            handled.insert("GROUPBY")
            request.groupBy = value
        }
        if let value = command.value(of: "GROUPCOLLAPSE") {
            handled.insert("GROUPCOLLAPSE")
            request.groupCollapse = Toggle(rawValue: value.lowercased())
            if request.groupCollapse == nil { request.unhandled.append("GROUPCOLLAPSE=\(value)") }
        }
        if let value = command.value(of: "SORTREVERSE") {
            handled.insert("SORTREVERSE")
            request.sortReverse = Toggle(rawValue: value.lowercased())
            if request.sortReverse == nil { request.unhandled.append("SORTREVERSE=\(value)") }
        }
        if let value = command.value(of: "SORTORDER") {
            handled.insert("SORTORDER")
            request.sortOrder = SortOrderArgument(rawValue: value.lowercased())
            if request.sortOrder == nil { request.unhandled.append("SORTORDER=\(value)") }
        }
        if let value = command.value(of: "QUICKFILTER") ?? command.value(of: "FILTER") {
            handled.insert(command.value(of: "QUICKFILTER") != nil ? "QUICKFILTER" : "FILTER")
            if value.lowercased() == "!clear" {
                request.clearsFilter = true
            } else {
                request.filterPattern = value
            }
        }
        if let value = command.value(of: "HIDESYSTEMFILES") {
            handled.insert("HIDESYSTEMFILES")
            request.hidesSystemFiles = Toggle(rawValue: value.lowercased())
            if request.hidesSystemFiles == nil {
                request.unhandled.append("HIDESYSTEMFILES=\(value)")
            }
        }

        if let value = command.value(of: "FRIENDLYDATES") {
            handled.insert("FRIENDLYDATES")
            if value.lowercased() == "toggle" {
                request.togglesFriendlyDates = true
            } else if let style = FriendlyDates(rawValue: value.lowercased()) {
                request.friendlyDates = style
            } else {
                request.unhandled.append("FRIENDLYDATES=\(value)")
            }
        }
        if let value = command.value(of: "GRIDLINESH") {
            handled.insert("GRIDLINESH")
            request.gridLinesHorizontal = Toggle(rawValue: value.lowercased())
            if request.gridLinesHorizontal == nil { request.unhandled.append("GRIDLINESH=\(value)") }
        }
        if let value = command.value(of: "GRIDLINESV") {
            handled.insert("GRIDLINESV")
            request.gridLinesVertical = Toggle(rawValue: value.lowercased())
            if request.gridLinesVertical == nil { request.unhandled.append("GRIDLINESV=\(value)") }
        }

        request.unhandled += command.arguments
            .compactMap(\.keyword)
            .filter { !handled.contains($0) }
        return request
    }

    /// Maps an Opus view-mode name onto the modes this clone has.
    ///
    /// `LargeIcons`, `SmallIcons` and `Tiles` land on the icon view, which is
    /// the closest thing here. `Power` is a hybrid Opus mode with no equivalent
    /// and is reported instead of being silently approximated.
    static func viewArgument(_ value: String) -> ViewArgument? {
        switch value.lowercased() {
        case "largeicons", "smallicons", "tiles": return .mode(.icons)
        case "thumbnails": return .mode(.thumbnails)
        case "list": return .mode(.list)
        case "details": return .mode(.details)
        case "cycle": return .cycle
        default: return nil
        }
    }

    /// Maps Opus's sort-key names onto this clone's sort keys.
    public static func sortKey(named name: String) -> SortKey? {
        switch name.lowercased() {
        case "name": return .name
        case "ext", "extension": return .extensionName
        case "size": return .size
        case "date", "modified", "modifieddate": return .modified
        case "created", "creationdate": return .created
        case "type", "kind", "filetype": return .kind
        default: return nil
        }
    }

    /// The grouping `GROUPBY=` names: a column keyword or one of Opus's synonyms.
    public static func groupKey(named name: String) -> GroupKey? {
        switch name.lowercased() {
        case "name": return .name
        case "ext", "extension": return .extensionName
        case "size", "disksize": return .size
        case "date", "modified", "modifieddate", "accessed": return .modified
        case "created", "creationdate": return .created
        case "type", "kind", "filetype": return .kind
        default: return nil
        }
    }
}
