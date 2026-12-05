import Foundation

/// View modes a pane can be in. Opus exposes several; the first milestone ships
/// the three that carry the most weight day to day.
public enum ViewMode: String, Codable, CaseIterable, Sendable {
    case details
    case list
    case icons
    case columns
    case thumbnails

    public var displayName: String {
        switch self {
        case .details: return "Details"
        case .list: return "List"
        case .icons: return "Icons"
        case .columns: return "Columns"
        case .thumbnails: return "Thumbnails"
        }
    }
}

/// Global, persistable application preferences.
///
/// Stored in `UserDefaults` under a dedicated suite key prefix so the clone can
/// coexist with other defaults on a developer machine.
/// What happens to checked items when Checkbox Mode is turned off.
public enum CheckboxModeExit: String, CaseIterable, Sendable {
    case clear
    case select
    case addToSelection

    public var title: String {
        switch self {
        case .clear: return "Dismiss the checked items"
        case .select: return "Select the checked items"
        case .addToSelection: return "Add the checked items to the selection"
        }
    }
}

public final class Preferences {
    /// The app's preferences. Replaceable so a self-test run can use a scratch
    /// suite instead of writing into the person's real settings.
    public nonisolated(unsafe) static var shared = Preferences()

    private let defaults: UserDefaults

    // In-memory caches for hot scalar and JSON-backed preferences so scrolling,
    // keystrokes and menu validation do not re-hit UserDefaults or JSONDecoder.
    private var cachedQuickGoLocations: [QuickGoLocation]?
    private var cachedWorkspaces: [Workspace]?
    private var cachedCommandUsage: CommandUsageBook?
    private var cachedSavedFormats: SavedFolderFormats?
    private var cachedDefaultFormatLoaded = false
    private var cachedDefaultFormat: FolderFormat?
    private var cachedLabels: LabelBook?
    private var cachedHotkeys: HotkeyMap?
    private var cachedToolbarButtons: [ToolbarButton]?
    private var cachedDisplayZoom: Double?
    private var cachedThumbnailSize: Int?
    private var cachedFriendlyDates: FriendlyDates?

    public var quickGoLocations: [QuickGoLocation] {
        get {
            if let cachedQuickGoLocations { return cachedQuickGoLocations }
            let value = defaults.data(forKey: "lister.quickGoLocations").flatMap { try? JSONDecoder().decode([QuickGoLocation].self, from: $0) } ?? []
            cachedQuickGoLocations = value
            return value
        }
        set {
            cachedQuickGoLocations = newValue
            defaults.set(try? JSONEncoder().encode(newValue), forKey: "lister.quickGoLocations")
        }
    }

    public var quickGoShowsFavourites: Bool {
        get { defaults.object(forKey: "lister.quickGoShowsFavourites") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "lister.quickGoShowsFavourites") }
    }

    public var workspaces: [Workspace] {
        get {
            if let cachedWorkspaces { return cachedWorkspaces }
            let value = defaults.data(forKey: "lister.workspaces").flatMap { try? JSONDecoder().decode([Workspace].self, from: $0) } ?? []
            cachedWorkspaces = value
            return value
        }
        set {
            cachedWorkspaces = newValue
            defaults.set(try? JSONEncoder().encode(newValue), forKey: "lister.workspaces")
        }
    }

    public var defaultWorkspace: String? {
        get { defaults.string(forKey: "lister.defaultWorkspace") }
        set { defaults.set(newValue, forKey: "lister.defaultWorkspace") }
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        register()
    }

    private enum Key {
        static let showHidden = "lister.showHidden"
        static let foldersFirst = "lister.foldersFirst"
        static let caseSensitiveSort = "lister.caseSensitiveSort"
        static let sortKey = "lister.sortKey"
        static let sortAscending = "lister.sortAscending"
        static let viewMode = "lister.viewMode"
        static let sidebarWidth = "lister.sidebarWidth"
        static let viewerPaneVisible = "lister.viewerPaneVisible"
        static let viewerPaneWidth = "lister.viewerPaneWidth"
        static let viewerTextSize = "lister.viewerTextSize"
        static let viewerShowInfo = "lister.viewerShowInfo"
        static let viewerWrap = "lister.viewerWrap"
        static let viewerPlainTextAsText = "lister.viewerPlainTextAsText"
        static let splitFraction = "lister.splitFraction"
        static let calculateFolderSizes = "lister.calculateFolderSizes"
        static let friendlyDates = "lister.friendlyDates"
        static let confirmDelete = "lister.confirmDelete"
        static let runFunctionUsesOpus = "lister.runFunctionUsesOpus"
        static let scriptDebugging = "lister.scriptDebugging"
        static let serverCommands = "lister.serverCommands"
        static let useTrash = "lister.useTrash"
        static let favourites = "lister.favourites"
        static let favouriteNames = "lister.favouriteNames"
        static let sortNewFavourites = "lister.sortNewFavourites"
        static let lastLeftPath = "lister.lastLeftPath"
        static let lastRightPath = "lister.lastRightPath"
        static let statusBarDefinition = "lister.statusBarDefinition"
        static let savedFormats = "lister.savedFolderFormats"
        static let defaultFormat = "lister.defaultFolderFormat"
        static let recentFolders = "lister.recentFolders"
        static let recentServers = "lister.recentServers"
        static let checkboxModeExit = "lister.checkboxModeExit"
        static let commandUsage = "lister.commandUsage"
        static let displayZoom = "lister.displayZoom"
        static let thumbnailSize = "lister.thumbnailSize"
        static let graphsSeparateFilesFolders = "lister.graphsSeparateFilesFolders"
        static let sizeGraphsBehindSize = "lister.sizeGraphsBehindSize"
        static let iconArrowsWrap = "lister.iconArrowsWrap"
        static let listThumbnails = "lister.listThumbnails"
        static let toolbarButtons = "lister.toolbarButtons"
    }

    private func register() {
        defaults.register(defaults: [
            Key.showHidden: false,
            Key.foldersFirst: true,
            Key.caseSensitiveSort: false,
            Key.sortKey: SortKey.name.rawValue,
            Key.sortAscending: true,
            Key.viewMode: ViewMode.details.rawValue,
            Key.sidebarWidth: 120.0,
            Key.viewerPaneVisible: false,
            Key.viewerPaneWidth: 320.0,
            Key.viewerTextSize: 12.0,
            Key.viewerShowInfo: true,
            Key.viewerWrap: true,
            Key.viewerPlainTextAsText: false,
            Key.splitFraction: 0.5,
            Key.calculateFolderSizes: false,
            Key.confirmDelete: true,
            Key.useTrash: true,
            Key.graphsSeparateFilesFolders: true,
            Key.sizeGraphsBehindSize: false,
            Key.iconArrowsWrap: true,
            Key.listThumbnails: true,
        ])
    }

    /// Opus `graphs_separate_files_dirs`: relative size bars scale files and
    /// folders separately; off scales every item against the largest.
    public var graphsSeparateFilesFolders: Bool {
        get { defaults.bool(forKey: Key.graphsSeparateFilesFolders) }
        set { defaults.set(newValue, forKey: Key.graphsSeparateFilesFolders) }
    }

    /// Opus "Show graphs behind size columns": draws the relative size bar
    /// behind the Size column's text.
    /// Left and Right in the Icons and Thumbnails views carry on to the
    /// previous or next row instead of stopping at the edge.
    public var iconArrowsWrap: Bool {
        get { defaults.bool(forKey: Key.iconArrowsWrap) }
        set { defaults.set(newValue, forKey: Key.iconArrowsWrap) }
    }

    /// Details and List rows show a picture of the file's contents in place
    /// of its small icon. Never applied to files on a network volume.
    public var listThumbnails: Bool {
        get { defaults.bool(forKey: Key.listThumbnails) }
        set { defaults.set(newValue, forKey: Key.listThumbnails) }
    }

    public var sizeGraphsBehindSize: Bool {
        get { defaults.bool(forKey: Key.sizeGraphsBehindSize) }
        set { defaults.set(newValue, forKey: Key.sizeGraphsBehindSize) }
    }

    /// Default follows Finder's useful convention: checked rows become the
    /// selection so a subsequent operation does not lose them.
    public var checkboxModeExit: CheckboxModeExit {
        get { defaults.string(forKey: Key.checkboxModeExit).flatMap(CheckboxModeExit.init(rawValue:)) ?? .select }
        set { defaults.set(newValue.rawValue, forKey: Key.checkboxModeExit) }
    }

    public var dualPane: Bool {
        get { defaults.object(forKey: "lister.dualPane") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "lister.dualPane") }
    }

    public var singlePaneRight: Bool {
        get { defaults.bool(forKey: "lister.singlePaneRight") }
        set { defaults.set(newValue, forKey: "lister.singlePaneRight") }
    }

    /// Where folders opened from Finder, the Dock or other apps are shown.
    public var externalOpenTarget: ExternalOpenTarget {
        get { defaults.string(forKey: "lister.externalOpenTarget").flatMap(ExternalOpenTarget.init(rawValue:)) ?? .newTab }
        set { defaults.set(newValue.rawValue, forKey: "lister.externalOpenTarget") }
    }

    /// Whether Lister stays running, like Finder, once its last window closes.
    public var keepRunningWithoutWindows: Bool {
        get { defaults.object(forKey: "lister.keepRunningWithoutWindows") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "lister.keepRunningWithoutWindows") }
    }

    /// Whether activating Lister from Spotlight, Alfred or the Dock opens a
    /// window here when every Lister window sits in another Space. Off, that
    /// activation only brings the app forward, as macOS does by itself.
    public var newWindowWhenActivatedWithoutActiveSpace: Bool {
        get { defaults.object(forKey: "lister.newWindowWhenActivatedWithoutActiveSpace") as? Bool ?? false }
        set { defaults.set(newValue, forKey: "lister.newWindowWhenActivatedWithoutActiveSpace") }
    }

    /// Rename presets by name (Rename dialog ▸ presets), and the last ten renames.
    public var renamePresets: [String: BatchRename] {
        get { defaults.data(forKey: "lister.renamePresets").flatMap { try? JSONDecoder().decode([String: BatchRename].self, from: $0) } ?? [:] }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: "lister.renamePresets") }
    }

    public var renameHistory: [BatchRename] {
        get { defaults.data(forKey: "lister.renameHistory").flatMap { try? JSONDecoder().decode([BatchRename].self, from: $0) } ?? [] }
        set { defaults.set(try? JSONEncoder().encode(Array(newValue.prefix(10))), forKey: "lister.renameHistory") }
    }

    /// Records a rename as the most recent, without repeating one already there.
    public func recordRename(_ job: BatchRename) {
        var history = renameHistory
        history.removeAll { $0 == job }
        history.insert(job, at: 0)
        renameHistory = history
    }

    /// What inline rename selects when it starts (Renaming Files ▸ Default selection mode).
    public var inlineRenameSelection: InlineRenameSelection {
        get { defaults.string(forKey: "lister.inlineRenameSelection").flatMap(InlineRenameSelection.init(rawValue:)) ?? .name }
        set { defaults.set(newValue.rawValue, forKey: "lister.inlineRenameSelection") }
    }

    /// Keep the cursor/selection when Up, Down or Tab moves to another file.
    public var inlineRenameRetainCursor: Bool {
        get { defaults.bool(forKey: "lister.inlineRenameRetainCursor") }
        set { defaults.set(newValue, forKey: "lister.inlineRenameRetainCursor") }
    }

    /// Names typed into inline rename, newest first.
    public var inlineRenameNames: [String] {
        get { defaults.stringArray(forKey: "lister.inlineRenameNames") ?? [] }
        set { defaults.set(Array(newValue.prefix(30)), forKey: "lister.inlineRenameNames") }
    }

    public func recordInlineRenameName(_ name: String) {
        var names = inlineRenameNames
        names.removeAll { $0 == name }
        names.insert(name, at: 0)
        inlineRenameNames = names
    }

    /// Filters saved by name; a quick filter of `?name` applies one.
    public var savedFilters: [String: String] {
        get { (defaults.dictionary(forKey: "lister.savedFilters") as? [String: String]) ?? [:] }
        set { defaults.set(newValue, forKey: "lister.savedFilters") }
    }

    /// Scripts the person allowed to run: file path → SHA-256 of the contents
    /// that were allowed. A changed script has to be allowed again.
    public var trustedScripts: [String: String] {
        get { (defaults.dictionary(forKey: "lister.trustedScripts") as? [String: String]) ?? [:] }
        set { defaults.set(newValue, forKey: "lister.trustedScripts") }
    }

    /// Most recently visited folders, newest first. Stored as paths so the
    /// Go ▸ Recent Folders menu can rebuild itself without keeping URLs alive.
    public var recentFolders: [String] {
        get { defaults.stringArray(forKey: Key.recentFolders) ?? [] }
        set { defaults.set(Array(newValue.prefix(20)), forKey: Key.recentFolders) }
    }

    public func recordRecentFolder(_ url: URL) {
        let path = PathUtil.identity(url)
        var paths = recentFolders
        paths.removeAll { $0 == path }
        paths.insert(path, at: 0)
        recentFolders = paths
    }

    public func removeRecentFolder(_ path: String) {
        recentFolders.removeAll { $0 == path }
    }

    public func clearRecentFolders() {
        recentFolders = []
    }

    /// Servers connected to from Connect to Server, newest first: the
    /// address (never a password) and how to sign in.
    public var recentServers: [RecentServer] {
        get {
            (defaults.array(forKey: Key.recentServers) as? [[String: String]] ?? []).compactMap(RecentServer.init(dictionary:))
        }
        set { defaults.set(Array(newValue.prefix(12)).map(\.dictionary), forKey: Key.recentServers) }
    }

    public func recordRecentServer(_ server: RecentServer) {
        var servers = recentServers
        servers.removeAll { $0.address == server.address }
        servers.insert(server, at: 0)
        recentServers = servers
    }

    public func removeRecentServer(_ address: String) {
        recentServers.removeAll { $0.address == address }
    }

    /// Command-palette usage, used for frequency ranking. It stays in the same
    /// preferences suite as the rest of the settings so a self-test can use a
    /// scratch suite and never touch real usage.
    public var commandUsage: CommandUsageBook {
        get {
            if let cachedCommandUsage { return cachedCommandUsage }
            let value = defaults.data(forKey: Key.commandUsage)
                .flatMap { try? JSONDecoder().decode(CommandUsageBook.self, from: $0) } ?? CommandUsageBook()
            cachedCommandUsage = value
            return value
        }
        set {
            cachedCommandUsage = newValue
            defaults.set(try? JSONEncoder().encode(newValue), forKey: Key.commandUsage)
        }
    }

    public func recordCommandUsage(_ id: String, at date: Date = Date()) {
        var book = commandUsage
        book.record(id, at: date)
        commandUsage = book
    }

    /// Formats automatically remembered per folder for this session only.
    /// Explicitly saved formats and the default are persisted separately.
    private var sessionAutoFormats = AutoFolderFormats()

    public var autoFormats: AutoFolderFormats {
        get { sessionAutoFormats }
        set { sessionAutoFormats = newValue }
    }

    /// Formats saved for particular folders (Folder Format ▸ Save for This Folder).
    public var savedFormats: SavedFolderFormats {
        get {
            if let cachedSavedFormats { return cachedSavedFormats }
            let value = defaults.data(forKey: Key.savedFormats)
                .flatMap { try? JSONDecoder().decode(SavedFolderFormats.self, from: $0) } ?? SavedFolderFormats()
            cachedSavedFormats = value
            return value
        }
        set {
            cachedSavedFormats = newValue
            defaults.set(try? JSONEncoder().encode(newValue), forKey: Key.savedFormats)
        }
    }

    /// Opus's "User Default" format, used where no other format applies.
    public var defaultFormat: FolderFormat? {
        get {
            if cachedDefaultFormatLoaded { return cachedDefaultFormat }
            let value = defaults.data(forKey: Key.defaultFormat)
                .flatMap { try? JSONDecoder().decode(FolderFormat.self, from: $0) }
            cachedDefaultFormat = value
            cachedDefaultFormatLoaded = true
            return value
        }
        set {
            cachedDefaultFormat = newValue
            cachedDefaultFormatLoaded = true
            if let newValue {
                defaults.set(try? JSONEncoder().encode(newValue), forKey: Key.defaultFormat)
            } else {
                defaults.removeObject(forKey: Key.defaultFormat)
            }
        }
    }

    /// Label definitions and filter label assignments (Preferences ▸ Labels).
    public var labels: LabelBook {
        get {
            if let cachedLabels { return cachedLabels }
            let value = defaults.data(forKey: "lister.labels")
                .flatMap { try? JSONDecoder().decode(LabelBook.self, from: $0) } ?? .standard
            cachedLabels = value
            return value
        }
        set {
            cachedLabels = newValue
            defaults.set(try? JSONEncoder().encode(newValue), forKey: "lister.labels")
        }
    }

    /// The person's changes to the default hotkeys.
    public var hotkeys: HotkeyMap {
        get {
            if let cachedHotkeys { return cachedHotkeys }
            let value = defaults.data(forKey: "lister.hotkeys")
                .flatMap { try? JSONDecoder().decode(HotkeyMap.self, from: $0) } ?? HotkeyMap()
            cachedHotkeys = value
            return value
        }
        set {
            cachedHotkeys = newValue
            defaults.set(try? JSONEncoder().encode(newValue), forKey: "lister.hotkeys")
        }
    }

    /// Buttons the person defined for scripts to bind and show.
    public var toolbarButtons: [ToolbarButton] {
        get {
            if let cachedToolbarButtons { return cachedToolbarButtons }
            let value = defaults.data(forKey: Key.toolbarButtons)
                .flatMap { try? JSONDecoder().decode([ToolbarButton].self, from: $0) } ?? []
            cachedToolbarButtons = value
            return value
        }
        set {
            cachedToolbarButtons = newValue
            defaults.set(try? JSONEncoder().encode(newValue), forKey: Key.toolbarButtons)
        }
    }

    /// Whether folders can be opened in place in the Details view.
    public var expandableFolders: Bool {
        get { defaults.object(forKey: "lister.expandableFolders") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "lister.expandableFolders") }
    }

    public var showHidden: Bool {
        get { defaults.bool(forKey: Key.showHidden) }
        set { defaults.set(newValue, forKey: Key.showHidden) }
    }

    public var foldersFirst: Bool {
        get { defaults.bool(forKey: Key.foldersFirst) }
        set { defaults.set(newValue, forKey: Key.foldersFirst) }
    }

    public var caseSensitiveSort: Bool {
        get { defaults.bool(forKey: Key.caseSensitiveSort) }
        set { defaults.set(newValue, forKey: Key.caseSensitiveSort) }
    }

    public var sortOrder: ListingSort {
        get {
            let key = SortKey(rawValue: defaults.string(forKey: Key.sortKey) ?? "") ?? .name
            return ListingSort(key: key,
                               ascending: defaults.bool(forKey: Key.sortAscending),
                               foldersFirst: foldersFirst,
                               caseSensitive: caseSensitiveSort)
        }
        set {
            defaults.set(newValue.key.rawValue, forKey: Key.sortKey)
            defaults.set(newValue.ascending, forKey: Key.sortAscending)
            foldersFirst = newValue.foldersFirst
            caseSensitiveSort = newValue.caseSensitive
        }
    }

    public var viewMode: ViewMode {
        get { ViewMode(rawValue: defaults.string(forKey: Key.viewMode) ?? "") ?? .details }
        set { defaults.set(newValue.rawValue, forKey: Key.viewMode) }
    }

    public var sidebarWidth: Double {
        get { defaults.double(forKey: Key.sidebarWidth) }
        set { defaults.set(newValue, forKey: Key.sidebarWidth) }
    }

    public var viewerPaneVisible: Bool {
        get { defaults.bool(forKey: Key.viewerPaneVisible) }
        set { defaults.set(newValue, forKey: Key.viewerPaneVisible) }
    }

    public var viewerPaneWidth: Double {
        get { defaults.double(forKey: Key.viewerPaneWidth) }
        set { defaults.set(newValue, forKey: Key.viewerPaneWidth) }
    }

    /// Point sizes the Settings popup offers for the viewer pane's text.
    public static let viewerTextSizes: [Double] = [10, 11, 12, 13, 14, 16, 18]

    /// Font size of text in the viewer pane.
    public var viewerTextSize: Double {
        get { defaults.double(forKey: Key.viewerTextSize) }
        set { defaults.set(newValue, forKey: Key.viewerTextSize) }
    }

    /// The name, kind, size and date strip above the preview.
    public var viewerShowInfo: Bool {
        get { defaults.bool(forKey: Key.viewerShowInfo) }
        set { defaults.set(newValue, forKey: Key.viewerShowInfo) }
    }

    /// Whether the viewer pane's text wraps at the pane's edge. Set by the
    /// checkbox in the pane itself.
    public var viewerWrap: Bool {
        get { defaults.bool(forKey: Key.viewerWrap) }
        set { defaults.set(newValue, forKey: Key.viewerWrap) }
    }

    /// Show `.txt`, `.log` and `.md` in the text view rather than Quick Look.
    public var viewerPlainTextAsText: Bool {
        get { defaults.bool(forKey: Key.viewerPlainTextAsText) }
        set { defaults.set(newValue, forKey: Key.viewerPlainTextAsText) }
    }

    public var splitFraction: Double {
        get { defaults.double(forKey: Key.splitFraction) }
        set { defaults.set(newValue, forKey: Key.splitFraction) }
    }

    /// The file display's zoom, one of `DisplayZoom.steps`.
    public var displayZoom: Double {
        get {
            if let cachedDisplayZoom { return cachedDisplayZoom }
            let value = defaults.object(forKey: Key.displayZoom) == nil ? DisplayZoom.standard
                : DisplayZoom.clamp(defaults.double(forKey: Key.displayZoom))
            cachedDisplayZoom = value
            return value
        }
        set {
            let clamped = DisplayZoom.clamp(newValue)
            cachedDisplayZoom = clamped
            defaults.set(clamped, forKey: Key.displayZoom)
        }
    }

    /// The Thumbnails view's picture size in points, one of `ThumbnailSize.steps`.
    public var thumbnailSize: Int {
        get {
            if let cachedThumbnailSize { return cachedThumbnailSize }
            let value = defaults.object(forKey: Key.thumbnailSize) == nil ? ThumbnailSize.standard
                : ThumbnailSize.clamp(defaults.integer(forKey: Key.thumbnailSize))
            cachedThumbnailSize = value
            return value
        }
        set {
            let clamped = ThumbnailSize.clamp(newValue)
            cachedThumbnailSize = clamped
            defaults.set(clamped, forKey: Key.thumbnailSize)
        }
    }

    public var calculateFolderSizes: Bool {
        get { defaults.bool(forKey: Key.calculateFolderSizes) }
        set { defaults.set(newValue, forKey: Key.calculateFolderSizes) }
    }

    public var friendlyDates: FriendlyDates {
        get {
            if let cachedFriendlyDates { return cachedFriendlyDates }
            let value = FriendlyDates(rawValue: defaults.string(forKey: Key.friendlyDates) ?? "") ?? .off
            cachedFriendlyDates = value
            return value
        }
        set {
            cachedFriendlyDates = newValue
            defaults.set(newValue.rawValue, forKey: Key.friendlyDates)
        }
    }

    public var confirmDelete: Bool {
        get { defaults.bool(forKey: Key.confirmDelete) }
        set { defaults.set(newValue, forKey: Key.confirmDelete) }
    }

    /// Whether Run Function takes Opus commands rather than JavaScript.
    public var runFunctionUsesOpus: Bool {
        get { defaults.bool(forKey: Key.runFunctionUsesOpus) }
        set { defaults.set(newValue, forKey: Key.runFunctionUsesOpus) }
    }

    /// Script contexts can be inspected from Safari's Develop menu.
    public var scriptDebugging: Bool {
        get { defaults.bool(forKey: Key.scriptDebugging) }
        set { defaults.set(newValue, forKey: Key.scriptDebugging) }
    }

    /// A custom Scripts folder; nil for the one in Application Support.
    public var scriptsFolder: String? {
        get { defaults.string(forKey: "lister.scriptsFolder") }
        set { defaults.set(newValue, forKey: "lister.scriptsFolder") }
    }

    public var scriptsReloadAutomatically: Bool {
        get { defaults.object(forKey: "lister.scriptsReloadAutomatically") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "lister.scriptsReloadAutomatically") }
    }

    public var scriptsLoadAtStartup: Bool {
        get { defaults.object(forKey: "lister.scriptsLoadAtStartup") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "lister.scriptsLoadAtStartup") }
    }

    /// Whether `lister.exec`/`execSync` may start programs.
    public var scriptsRunPrograms: Bool {
        get { defaults.object(forKey: "lister.scriptsRunPrograms") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "lister.scriptsRunPrograms") }
    }

    /// Whether scripts may use `lister.http`.
    public var scriptsAllowNetwork: Bool {
        get { defaults.object(forKey: "lister.scriptsAllowNetwork") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "lister.scriptsAllowNetwork") }
    }

    /// Lets SFTP delete and copy folders with `rm -rf` and `cp -Rp` run on
    /// the server, rather than item by item. Off unless turned on.
    public var serverCommands: Bool {
        get { defaults.bool(forKey: Key.serverCommands) }
        set { defaults.set(newValue, forKey: Key.serverCommands) }
    }

    public var useTrash: Bool {
        get { defaults.bool(forKey: Key.useTrash) }
        set { defaults.set(newValue, forKey: Key.useTrash) }
    }

    public var favourites: [String] {
        get { defaults.stringArray(forKey: Key.favourites) ?? Self.defaultFavourites }
        set { defaults.set(newValue, forKey: Key.favourites) }
    }

    /// Names given to favourites, keyed by normalized path. A favourite with no
    /// entry shows its folder's name.
    public var favouriteNames: [String: String] {
        get { defaults.dictionary(forKey: Key.favouriteNames) as? [String: String] ?? [:] }
        set { defaults.set(newValue, forKey: Key.favouriteNames) }
    }

    public var sortNewFavourites: Bool {
        get { defaults.bool(forKey: Key.sortNewFavourites) }
        set { defaults.set(newValue, forKey: Key.sortNewFavourites) }
    }

    public var lastLeftPath: String? {
        get { defaults.string(forKey: Key.lastLeftPath) }
        set { defaults.set(newValue, forKey: Key.lastLeftPath) }
    }

    public var lastRightPath: String? {
        get { defaults.string(forKey: Key.lastRightPath) }
        set { defaults.set(newValue, forKey: Key.lastRightPath) }
    }

    /// The status bar definition, in Opus's own syntax. The default is the one
    /// Opus ships, so the bar starts out as the reference program's.
    public var statusBarDefinition: String {
        get { defaults.string(forKey: Key.statusBarDefinition) ?? StatusBarPresets.standard }
        set { defaults.set(newValue, forKey: Key.statusBarDefinition) }
    }

    static var defaultFavourites: [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return ["Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures"]
            .map { home.appendingPathComponent($0).path }
    }
}
