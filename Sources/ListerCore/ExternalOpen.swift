import Foundation

/// Where a folder opened from another app (Finder, the Dock, `open`, a
/// `lister://` link) is shown.
public enum ExternalOpenTarget: String, CaseIterable {
    case currentTab
    case newTab
    case newWindow

    public var title: String {
        switch self {
        case .currentTab: return "The current tab"
        case .newTab: return "A new tab"
        case .newWindow: return "A new window"
        }
    }
}

/// Turns the URLs handed to the app by Launch Services into folders to show.
///
/// A folder is shown as itself. A file is shown by opening its parent folder
/// with the file selected, as "reveal" does. Files sharing a parent share one
/// destination, and destinations keep the order they were first named in.
public struct ExternalOpenRequest: Equatable {
    public struct Destination: Equatable {
        public var folder: URL
        public var selection: [URL]

        public init(folder: URL, selection: [URL] = []) {
            self.folder = folder
            self.selection = selection
        }
    }

    public var destinations: [Destination]

    public init(destinations: [Destination]) {
        self.destinations = destinations
    }

    public init(urls: [URL], isDirectory: (URL) -> Bool) {
        var destinations: [Destination] = []
        for raw in urls {
            guard let url = Self.fileURL(from: raw) else { continue }
            let folder: URL
            var selected: URL?
            if isDirectory(url) {
                folder = url.standardizedFileURL
            } else {
                folder = url.deletingLastPathComponent().standardizedFileURL
                selected = url.standardizedFileURL
            }
            if let index = destinations.firstIndex(where: { $0.folder.path == folder.path }) {
                if let selected, !destinations[index].selection.contains(selected) {
                    destinations[index].selection.append(selected)
                }
            } else {
                destinations.append(Destination(folder: folder, selection: selected.map { [$0] } ?? []))
            }
        }
        self.destinations = destinations
    }

    /// The URL scheme Lister registers.
    public static let scheme = "lister"

    /// A file URL as is, or the path carried by a `lister://` link:
    /// `lister:///Users/me/Documents`, `lister://open?path=/Users/me` or
    /// `lister://reveal?path=/Users/me/file.txt`. `~` expands to the home folder.
    public static func fileURL(from url: URL) -> URL? {
        if url.isFileURL { return url }
        guard url.scheme?.lowercased() == scheme else { return nil }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        var path = components?.queryItems?.first(where: { $0.name == "path" })?.value
        if path == nil || path?.isEmpty == true {
            let host = components?.host ?? ""
            let rest = components?.path ?? ""
            path = ["open", "reveal", ""].contains(host.lowercased()) ? rest : "/" + host + rest
        }
        guard var path, !path.isEmpty else { return nil }
        if path.hasPrefix("~") { path = (path as NSString).expandingTildeInPath }
        guard path.hasPrefix("/") else { return nil }
        return URL(fileURLWithPath: path)
    }
}
