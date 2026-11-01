import AppKit
import ListerCore

extension Notification.Name {
    static let fileClipboardChanged = Notification.Name("lister.fileClipboardChanged")
}

/// File copy, cut and paste through the system pasteboard.
///
/// Copy puts the files on the pasteboard, so Finder and other apps can paste
/// them. Cut does the same and also marks the files as waiting to move: they
/// show dimmed, and the next paste moves them instead of copying. The mark only
/// holds while the pasteboard still holds that cut, so copying something else
/// first (anywhere) turns it back into an ordinary copy.
///
/// Files on a WebDAV server go out as their `http(s)://` address, which is what
/// other apps (a player, a browser) can use; Lister's own `dav(s)://` URLs
/// travel alongside in a private flavour so pasting in Lister still works.
enum FileClipboard {
    nonisolated(unsafe) private(set) static var cut: Set<String> = []
    nonisolated(unsafe) private static var cutChangeCount = -1

    /// The items as Lister knows them, as JSON strings. Written whenever an item
    /// is on a server, because the public flavours can't describe those.
    static let remoteItemsType = NSPasteboard.PasteboardType("dev.abdus.lister.items")

    static func isCut(_ url: URL) -> Bool {
        !cut.isEmpty && cut.contains(url.standardizedFileURL.path)
    }

    /// What other apps see for an item: a WebDAV item's web address, else the URL.
    static func publicURL(_ url: URL) -> URL { RemotePath.webURL(for: url) ?? url }

    /// The text for an item: its web address, else its path.
    static func text(_ url: URL) -> String {
        RemotePath.webURL(for: url)?.absoluteString ?? url.path
    }

    static func copy(_ urls: [URL], asCut: Bool) {
        guard !urls.isEmpty else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects(urls.map { publicURL($0) as NSURL })
        pasteboard.setString(urls.map(text).joined(separator: "\n"), forType: .string)
        if urls.contains(where: { !$0.isFileURL }),
           let data = try? JSONEncoder().encode(urls.map(\.absoluteString)) {
            pasteboard.setData(data, forType: remoteItemsType)
        }
        let wasCut = cut
        cut = asCut ? Set(urls.map { $0.standardizedFileURL.path }) : []
        cutChangeCount = pasteboard.changeCount
        // Only the cut dimming depends on the clipboard; a plain copy leaves
        // every row as it was, so skip the redraw.
        if cut != wasCut {
            NotificationCenter.default.post(name: .fileClipboardChanged, object: nil)
        }
    }

    /// The files on the pasteboard, and whether the paste should move them.
    static func pending() -> (urls: [URL], move: Bool) {
        let pasteboard = NSPasteboard.general
        let move = !cut.isEmpty && pasteboard.changeCount == cutChangeCount
        // Lister's own copy, which knows about server items; any other app's
        // copy only has file URLs.
        if let data = pasteboard.data(forType: remoteItemsType),
           let strings = try? JSONDecoder().decode([String].self, from: data) {
            let urls = strings.compactMap { URL(string: $0) }
            if !urls.isEmpty { return (urls, move) }
        }
        let urls = (pasteboard.readObjects(forClasses: [NSURL.self],
                                           options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        return (urls, move)
    }

    static func clearCut() {
        guard !cut.isEmpty else { return }
        cut = []
        NotificationCenter.default.post(name: .fileClipboardChanged, object: nil)
    }
}
