import AppKit
import ListerCore

/// Common surface shared by Details, List, Icons/Thumbnails, and Columns views
/// so `PaneView` can dispatch selection, focus, scrolling, checkboxes, rename,
/// and visual refreshes without switching on `viewMode` at every call site.
protocol FileDisplayView: NSView {
    var onPaneActivate: (() -> Void)? { get set }
    var onOpen: ((FileItem) -> Void)? { get set }
    var onToggleCheck: ((FileItem) -> Void)? { get set }
    var onContextAction: ((PaneAction, FileItem) -> Void)? { get set }

    var showsCheckboxes: Bool { get set }
    var checkedURLs: Set<URL> { get set }
    var selectedItems: [FileItem] { get }
    var selectionCount: Int { get }
    var allItems: [FileItem] { get }

    func selectAll()
    func selectRows(_ indexes: IndexSet)
    func scrollAnchor() -> ScrollAnchor?
    func restore(_ anchor: ScrollAnchor)
    func setPreview(_ urls: Set<URL>)
    func scrollToRows(_ rows: IndexSet)
    func focusContent()
    func refreshCheckboxDisplay(for urls: Set<URL>?)
    func refreshCutDisplay()
    func refreshAppearance()
    func refreshGhostDisplay()
    func beginRename(at index: Int?, item: FileItem,
                     commit: @escaping (String) -> Void,
                     cancel: @escaping () -> Void) -> Bool
}

extension FileDetailsView: FileDisplayView {
    func focusContent() { focusTable() }

    func beginRename(at index: Int?, item: FileItem,
                     commit: @escaping (String) -> Void,
                     cancel: @escaping () -> Void) -> Bool {
        index.map { beginRename(at: $0, commit: commit, cancel: cancel) } ?? false
    }
}

extension FileListView: FileDisplayView {
    func focusContent() { focusTable() }

    func beginRename(at index: Int?, item: FileItem,
                     commit: @escaping (String) -> Void,
                     cancel: @escaping () -> Void) -> Bool {
        index.map { beginRename(at: $0, commit: commit, cancel: cancel) } ?? false
    }
}

extension FileIconsView: FileDisplayView {
    func focusContent() { focusCollection() }
    func refreshGhostDisplay() {}

    func beginRename(at index: Int?, item: FileItem,
                     commit: @escaping (String) -> Void,
                     cancel: @escaping () -> Void) -> Bool {
        index.map { beginRename(at: $0, commit: commit, cancel: cancel) } ?? false
    }
}

extension FileColumnsView: FileDisplayView {
    func focusContent() { focusTable() }

    func beginRename(at index: Int?, item: FileItem,
                     commit: @escaping (String) -> Void,
                     cancel: @escaping () -> Void) -> Bool {
        beginRename(item: item, commit: commit, cancel: cancel)
    }
}
