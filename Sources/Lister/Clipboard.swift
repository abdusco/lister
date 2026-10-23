import AppKit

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
enum FileClipboard {
    nonisolated(unsafe) private(set) static var cut: Set<String> = []
    nonisolated(unsafe) private static var cutChangeCount = -1

    static func isCut(_ url: URL) -> Bool {
        !cut.isEmpty && cut.contains(url.standardizedFileURL.path)
    }

    static func copy(_ urls: [URL], asCut: Bool) {
        guard !urls.isEmpty else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects(urls as [NSURL])
        pasteboard.setString(urls.map(\.path).joined(separator: "\n"), forType: .string)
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
        let urls = (pasteboard.readObjects(forClasses: [NSURL.self],
                                           options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        let move = !cut.isEmpty && pasteboard.changeCount == cutChangeCount
        return (urls, move)
    }

    static func clearCut() {
        guard !cut.isEmpty else { return }
        cut = []
        NotificationCenter.default.post(name: .fileClipboardChanged, object: nil)
    }
}
