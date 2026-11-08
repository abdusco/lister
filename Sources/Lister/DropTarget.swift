import AppKit
import Darwin
import ListerCore

enum FileDropHighlight {
    case row
    case pane
}

struct FileDropLocation {
    let url: URL
    let rect: NSRect
    /// True only when the pointer is over a folder row, so hovering can open it.
    var springLoads = false
    var highlight: FileDropHighlight = .pane
}

/// The same decision drives the cursor, highlight and eventual operation.
/// Opus's defaults, mapped to Mac keys: no key moves within a volume and copies
/// across volumes; Option copies, Command moves, Command-Option makes an alias
/// (Opus's Ctrl, Shift and Alt). A name clash goes to the conflict prompt, like
/// Opus's `Copy MOVEWHENSAME`; its automatic-rename variant has no modifier.
enum FileDragPolicy {
    static let supported: NSDragOperation = [.copy, .move, .link]
    /// Long enough to avoid opening folders during a quick pass, but short
    /// enough that a deliberate hover does not feel stalled.
    static let springLoadDelay: TimeInterval = 2.0

    static func operation(modifiers: NSEvent.ModifierFlags, allowed: NSDragOperation,
                          sameVolume: Bool) -> NSDragOperation {
        let requested: NSDragOperation
        if modifiers.contains([.command, .option]) { requested = .link }
        else if modifiers.contains(.option) { requested = .copy }
        else if modifiers.contains(.command) { requested = .move }
        else {
            if sameVolume && allowed.contains(.move) { return .move }
            return allowed.contains(.copy) ? .copy : []
        }
        return allowed.contains(requested) ? requested : []
    }

    static func sameVolume(_ sources: [URL], destination: URL) -> Bool {
        guard destination.isFileURL, sources.allSatisfy(\.isFileURL) else { return false }
        var target = stat()
        guard stat(destination.path, &target) == 0 else { return false }
        return sources.allSatisfy {
            var source = stat()
            return lstat($0.path, &source) == 0 && source.st_dev == target.st_dev
        }
    }

    static func accepts(_ sources: [URL], destination: URL, operation: NSDragOperation) -> Bool {
        guard !sources.isEmpty, destination.isFileURL, !operation.isEmpty,
              let values = try? destination.resourceValues(forKeys: [.isDirectoryKey, .isWritableKey]),
              values.isDirectory == true, values.isWritable == true else { return false }
        let target = destination.resolvingSymlinksInPath().standardizedFileURL
        return sources.allSatisfy { source in
            if !source.isFileURL {
                return RemoteEndpoint(url: source) != nil && operation != .link
            }
            guard source.isFileURL, FileManager.default.fileExists(atPath: source.path) else { return false }
            let canonical = source.resolvingSymlinksInPath().standardizedFileURL
            // Component comparisons, not string prefixes: /foo is not /foobar.
            if target.pathComponents.starts(with: canonical.pathComponents) { return false }
            if operation == .move && canonical.deletingLastPathComponent() == target { return false }
            return true
        }
    }

    static func kind(for operation: NSDragOperation) -> FileOperationKind {
        operation == .link ? .alias : operation == .move ? .move : .copy
    }
}

/// Translucent tint behind every listing. This is below the table so alpha row
/// stripes and clear table backgrounds blend over it exactly once.
final class PaneDropTintView: NSView {
    var isActive = false {
        didSet {
            guard isActive != oldValue else { return }
            isHidden = !isActive
            needsDisplay = true
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard isActive else { return }
        NSColor.controlAccentColor.withAlphaComponent(0.10).setFill()
        bounds.fill()
    }
}

/// Visual-only outline above every listing. It passes all hit testing through
/// so the table or collection below still receives the drag.
final class PaneDropFeedbackView: NSView {
    var isActive = false {
        didSet {
            guard isActive != oldValue else { return }
            isHidden = !isActive
            needsDisplay = true
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard isActive else { return }
        NSColor.controlAccentColor.setStroke()
        let border = NSBezierPath(rect: bounds.insetBy(dx: 1, dy: 1))
        border.lineWidth = 2
        border.stroke()
    }
}

/// Installed on the real listing controls, not a mouse-intercepting overlay.
final class FileDropTarget {
    weak var view: NSView?
    let location: (NSPoint) -> FileDropLocation?
    let perform: ([URL], URL, FileOperationKind) -> Void
    /// Opens a hovered folder. Returns false when it cannot be opened.
    var springOpen: ((URL) -> Bool)?
    /// Reports whether a pane-background drop is active, for the pane overlay.
    var onPaneFeedback: ((Bool) -> Void)?
    private(set) var highlight: FileDropLocation?
    private var paneFeedback = false
    private var springURL: URL?
    private var springWork: DispatchWorkItem?

    init(view: NSView, location: @escaping (NSPoint) -> FileDropLocation?,
         perform: @escaping ([URL], URL, FileOperationKind) -> Void) {
        self.view = view
        self.location = location
        self.perform = perform
        view.registerForDraggedTypes([.fileURL, FileClipboard.remoteItemsType])
        // AppKit's default table feedback highlights the whole table for a
        // background drop (`setDropRow(-1, .on)` means "whole table") and can't
        // outline just the visible area. Lister draws row and pane feedback itself.
        (view as? NSTableView)?.draggingDestinationFeedbackStyle = .none
        (view as? NSTableView)?.setDraggingSourceOperationMask(FileDragPolicy.supported, forLocal: true)
        (view as? NSTableView)?.setDraggingSourceOperationMask(FileDragPolicy.supported, forLocal: false)
        (view as? NSCollectionView)?.setDraggingSourceOperationMask(FileDragPolicy.supported, forLocal: true)
        (view as? NSCollectionView)?.setDraggingSourceOperationMask(FileDragPolicy.supported, forLocal: false)
    }

    static func writer(for url: URL) -> NSPasteboardWriting {
        guard !url.isFileURL else { return url as NSURL }
        let item = NSPasteboardItem()
        item.setString(url.absoluteString, forType: FileClipboard.remoteItemsType)
        return item
    }

    static func urls(from pasteboard: NSPasteboard, allowRemote: Bool = false) -> [URL] {
        let urls: [URL] = (pasteboard.pasteboardItems ?? []).compactMap { item in
            if allowRemote, let string = item.string(forType: FileClipboard.remoteItemsType),
               let url = URL(string: string), RemoteEndpoint(url: url) != nil { return url }
            guard let string = item.string(forType: .fileURL), let url = URL(string: string), url.isFileURL else { return nil }
            return url
        }
        var seen = Set<URL>()
        return urls.filter { seen.insert($0.isFileURL ? $0.standardizedFileURL : $0).inserted }
    }

    private func proposal(_ sender: NSDraggingInfo) -> ([URL], FileDropLocation, NSDragOperation)? {
        guard let target = location(sender.draggingLocation) else { return nil }
        // AppKit narrows the reported mask as modifiers change. That is useful
        // for foreign sources, but Lister's own views always support copy, move
        // and link; using the narrowed mask here made the feedback vanish when
        // Command or Control was held.
        let sourceView = sender.draggingSource as? NSView
        let isLocal = sourceView?.window?.windowController is MainWindowController
        let urls = Self.urls(from: sender.draggingPasteboard, allowRemote: isLocal)
        let allowed = isLocal ? FileDragPolicy.supported : sender.draggingSourceOperationMask
        let operation = FileDragPolicy.operation(modifiers: NSEvent.modifierFlags,
                                                allowed: allowed,
                                                sameVolume: FileDragPolicy.sameVolume(urls, destination: target.url))
        guard FileDragPolicy.accepts(urls, destination: target.url, operation: operation) else { return nil }
        return (urls, target, operation)
    }

    func update(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let (_, target, operation) = proposal(sender) else {
            clear()
            return []
        }
        if highlight?.rect != target.rect || highlight?.highlight != target.highlight {
            highlight = target
            view?.needsDisplay = true
        }
        setPaneFeedback(target.highlight == .pane)
        scheduleSpringLoad(target)
        if let event = NSApp.currentEvent { view?.autoscroll(with: event) }
        return operation
    }

    /// Hovering over a folder opens it after a short pause, as Opus's
    /// spring-loaded folders do. Moving to another row restarts the delay.
    private func scheduleSpringLoad(_ target: FileDropLocation) {
        guard target.springLoads, springOpen != nil else {
            cancelSpringLoad()
            return
        }
        guard springURL != target.url else { return }
        cancelSpringLoad()
        springURL = target.url
        let work = DispatchWorkItem { [weak self] in
            guard let self, let springOpen = self.springOpen else { return }
            self.springWork = nil
            self.springURL = nil
            if springOpen(target.url) {
                self.highlight = nil
                self.setPaneFeedback(false)
                self.view?.needsDisplay = true
            }
        }
        springWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + FileDragPolicy.springLoadDelay, execute: work)
    }

    private func cancelSpringLoad() {
        springWork?.cancel()
        springWork = nil
        springURL = nil
    }

    func accept(_ sender: NSDraggingInfo) -> Bool {
        let drop = proposal(sender)
        clear()
        guard let (urls, target, operation) = drop else { return false }
        perform(urls, target.url, FileDragPolicy.kind(for: operation))
        return true
    }

    func clear() {
        cancelSpringLoad()
        setPaneFeedback(false)
        guard highlight != nil else { return }
        highlight = nil
        view?.needsDisplay = true
    }

    private func setPaneFeedback(_ active: Bool) {
        guard paneFeedback != active else { return }
        paneFeedback = active
        onPaneFeedback?(active)
    }

    /// The outline must be drawn after the rows, otherwise it is covered by
    /// their backgrounds. A table's bounds are its whole scrollable document;
    /// visibleRect is the part actually on screen, which is what to outline.
    func drawPaneBorder() {
        guard let highlight, highlight.highlight == .pane, let view else { return }
        NSColor.controlAccentColor.setStroke()
        let border = NSBezierPath(rect: view.visibleRect.insetBy(dx: 1, dy: 1))
        border.lineWidth = 2
        border.stroke()
    }

    func drawRowHighlight() {
        guard let highlight, highlight.highlight == .row else { return }
        let rect = highlight.rect.insetBy(dx: 1, dy: 1)
        let tint = NSColor.controlAccentColor.blended(
            withFraction: 0.18, of: NSColor.controlBackgroundColor)
            ?? NSColor.controlAccentColor
        tint.withAlphaComponent(1).setFill()
        rect.fill()
        NSColor.controlAccentColor.setStroke()
        let border = NSBezierPath(rect: rect)
        border.lineWidth = 2
        border.stroke()
    }

    func draw() {
        drawPaneBorder()
        drawRowHighlight()
    }
}
