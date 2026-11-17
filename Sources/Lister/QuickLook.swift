import AppKit
import ListerCore
import Quartz

/// Quick Look for the active pane's selection, shown in the system preview
/// panel. It follows the selection while it is open, so arrowing through the
/// list previews each item in turn, as in Finder.
extension MainWindowController: QLPreviewPanelDataSource, QLPreviewPanelDelegate {

    /// The window controller is in the responder chain, so the panel finds it
    /// here and asks to be controlled.
    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }

    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = self
        panel.delegate = self
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = nil
        panel.delegate = nil
    }

    /// Space, or Quick Look in the File menu: opens the panel, or closes it.
    @objc func toggleQuickLook(_ sender: Any?) {
        // In checkbox mode Space checks and unchecks the selected rows, as in
        // Opus, instead of opening Quick Look.
        if activePaneRef.checkboxMode, !activePaneRef.selectedItems.isEmpty {
            activePaneRef.toggleCheckedForSelection()
            return
        }
        guard let panel = QLPreviewPanel.shared() else { return }
        if QLPreviewPanel.sharedPreviewPanelExists(), panel.isVisible {
            panel.orderOut(nil)
        } else if !activePaneRef.selectedItems.isEmpty {
            panel.makeKeyAndOrderFront(nil)
        }
    }

    /// Called when the selection changes, to keep an open panel current. A
    /// refresh that leaves the same files selected (new files arriving in the
    /// folder) leaves the panel alone, so its zoom and pan survive.
    func refreshQuickLook() {
        guard QLPreviewPanel.sharedPreviewPanelExists(), let panel = QLPreviewPanel.shared(), panel.isVisible else { return }
        let urls = activePaneRef.selectedItems.map { $0.url.standardizedFileURL }
        guard urls != Self.previewedURLs else { return }
        Self.previewedURLs = urls
        Self.quickLookReloads += 1
        panel.reloadData()
        // With the same item count and index the panel keeps its cached item,
        // e.g. after a delete moved the next file into the deleted one's row.
        panel.refreshCurrentPreviewItem()
    }

    nonisolated(unsafe) private static var previewedURLs: [URL] = []
    /// How many times Lister reloaded the panel; the self-test reads it.
    nonisolated(unsafe) static var quickLookReloads = 0

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        Self.previewedURLs = activePaneRef.selectedItems.map { $0.url.standardizedFileURL }
        return Self.previewedURLs.count
    }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        let items = activePaneRef.selectedItems
        guard items.indices.contains(index) else { return nil }
        let item = items[index]
        if let web = RemotePath.webURL(for: item.url) { return WebPreviewItem(url: web, title: item.name) }
        return item.url as NSURL
    }

    /// Arrow keys pressed in the panel move the selection in the list behind it.
    func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        guard event.type == .keyDown else { return false }
        switch event.keyCode {
        case 125, 126, 123, 124:
            window?.firstResponder?.keyDown(with: event)
            return true
        default:
            return false
        }
    }
}

/// A file on a WebDAV server, previewed by its `http(s)://` address and titled
/// with its name rather than the address. Equal by address, because the panel
/// asks for its items often and reloads the preview when it gets a different one.
private final class WebPreviewItem: NSObject, QLPreviewItem {
    let url: URL
    let title: String

    init(url: URL, title: String) {
        self.url = url
        self.title = title
    }

    var previewItemURL: URL? { url }
    var previewItemTitle: String? { title }

    override func isEqual(_ object: Any?) -> Bool { (object as? WebPreviewItem)?.url == url }
    override var hash: Int { url.hashValue }
}
