import Foundation

/// A navigable location shown in the sidebar.
///
/// Reference type for the same identity reason as `SidebarSection`.
public final class SidebarEntry: NSObject, Identifiable, @unchecked Sendable {
    public enum Kind: Hashable, Sendable {
        case volume
        case favourite
        case special
        /// A connected SFTP or FTP server.
        case server
    }

    public let id: String
    public let title: String
    public let url: URL
    public let kind: Kind
    /// SF Symbol name, resolved by the UI layer.
    public let symbolName: String
    public let isRemovable: Bool

    public init(id: String, title: String, url: URL, kind: Kind, symbolName: String, isRemovable: Bool = false) {
        self.id = id
        self.title = title
        self.url = url
        self.kind = kind
        self.symbolName = symbolName
        self.isRemovable = isRemovable
        super.init()
    }
}

/// A titled group of entries in the sidebar.
///
/// `NSOutlineView` identifies items by object identity, so this must be a
/// reference type: with a struct the `Any` box passed to `expandItem(_:)` is a
/// different box from the one the data source later returns, and expansion
/// silently does nothing.
public final class SidebarSection: NSObject, Identifiable, @unchecked Sendable {
    public let id: String
    public let title: String
    public var entries: [SidebarEntry]

    public init(id: String, title: String, entries: [SidebarEntry]) {
        self.id = id
        self.title = title
        self.entries = entries
    }
}

public enum SidebarModel {
    /// Standard places Finder surfaces in its sidebar. Opus calls these
    /// "Special Folders" and lets the user re-point them; we resolve them from
    /// the system so they behave correctly for every user account.
    public static func specialFolders() -> [SidebarEntry] {
        let manager = FileManager.default
        let candidates: [(String, FileManager.SearchPathDirectory, String)] = [
            ("Home", .userDirectory, "house"),
            ("Desktop", .desktopDirectory, "menubar.dock.rectangle"),
            ("Documents", .documentDirectory, "doc"),
            ("Downloads", .downloadsDirectory, "arrow.down.circle"),
            ("Movies", .moviesDirectory, "film"),
            ("Music", .musicDirectory, "music.note"),
            ("Pictures", .picturesDirectory, "photo"),
            ("Applications", .applicationDirectory, "square.grid.2x2"),
        ]

        return candidates.compactMap { title, directory, symbol in
            guard let url = try? manager.url(for: directory, in: .userDomainMask,
                                             appropriateFor: nil, create: false) else { return nil }
            return SidebarEntry(id: "special.\(title)", title: title, url: url,
                                kind: .special, symbolName: symbol,
                                isRemovable: title != "Home")
        }
    }

    /// Mounted volumes, with the boot volume first. Opus shows one row per
    /// drive here including network mounts and disk images.
    public static func volumes() -> [SidebarEntry] {
        let manager = FileManager.default
        let keys: [URLResourceKey] = [.volumeNameKey, .volumeIsRemovableKey, .volumeIsInternalKey,
                                      .volumeIsEjectableKey, .volumeIsRootFileSystemKey, .volumeTotalCapacityKey]
        let urls = manager.mountedVolumeURLs(includingResourceValuesForKeys: keys,
                                             options: [.skipHiddenVolumes]) ?? []

        let entries: [SidebarEntry] = urls.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { return nil }
            let name = values.volumeName ?? url.lastPathComponent
            let symbol: String
            if values.volumeIsRootFileSystem == true {
                symbol = "internaldrive"
            } else if values.volumeIsRemovable == true || values.volumeIsEjectable == true {
                symbol = "externaldrive"
            } else {
                symbol = "externaldrive.connected.to.line.below"
            }
            return SidebarEntry(id: "volume.\(url.path)", title: name, url: url,
                                kind: .volume, symbolName: symbol,
                                isRemovable: values.volumeIsRootFileSystem != true)
        }

        // Boot volume first, then alphabetical — matching Finder's sidebar order.
        return entries.sorted { lhs, rhs in
            let lhsRoot = lhs.url.path == "/"
            let rhsRoot = rhs.url.path == "/"
            if lhsRoot != rhsRoot { return lhsRoot }
            return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
        }
    }

    public static func favourites(paths: [String], names: [String: String] = [:]) -> [SidebarEntry] {
        paths.map { path in
            let url = PathUtil.normalize(path: path)
            return SidebarEntry(id: "fav.\(url.path)", title: FavouritesModel.displayName(of: path, names: names),
                                url: url, kind: .favourite, symbolName: "star", isRemovable: true)
        }
    }

    public static func sections() -> [SidebarSection] {
        var result: [SidebarSection] = []
        // Keep the section even when empty: its header and the space below it
        // are where people drop folders to add them.
        result.append(SidebarSection(id: "favourites", title: "Favourites",
                                     entries: favourites(paths: Preferences.shared.favourites,
                                                          names: Preferences.shared.favouriteNames)))
        result.append(SidebarSection(id: "places", title: "Places", entries: specialFolders()))
        result.append(SidebarSection(id: "volumes", title: "Volumes", entries: volumes()))
        let servers = RemoteSessions.shared.connectedServers.map { server in
            SidebarEntry(id: "server.\(server.endpoint.key)", title: server.endpoint.displayName, url: server.url,
                         kind: .server, symbolName: "server.rack", isRemovable: true)
        }
        // SFTP and FTP servers aren't mounted, so they get their own section
        // while connected; SMB and WebDAV shares are volumes.
        if !servers.isEmpty { result.append(SidebarSection(id: "servers", title: "Servers", entries: servers)) }
        return result
    }
}
