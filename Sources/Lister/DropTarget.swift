import AppKit

/// Wraps a pane's content area so dropping files onto it performs a copy
/// (Option) or move, exactly like dropping onto a folder in Finder.
///
/// AppKit's `NSTableView` drag destination only handles drops onto rows; a file
/// manager also needs "drop into this folder" for the empty space below the last
/// row, so the drop is intercepted one level up in the view hierarchy.
final class DropOverlayView: NSView {
    /// Receives the dropped URLs plus whether the user held Option.
    var onDrop: (([URL], Bool) -> Void)?
    var onValidate: (([URL]) -> Bool)?

    private var isHighlighted = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        registerForDraggedTypes([.fileURL])
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let urls = urls(from: sender), onValidate?(urls) ?? true else { return [] }
        isHighlighted = true
        needsDisplay = true
        return operation(for: sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let urls = urls(from: sender), onValidate?(urls) ?? true else { return [] }
        return operation(for: sender)
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        isHighlighted = false
        needsDisplay = true
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        isHighlighted = false
        needsDisplay = true
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer {
            isHighlighted = false
            needsDisplay = true
        }
        guard let urls = urls(from: sender), onValidate?(urls) ?? true else { return false }
        let copy = sender.draggingSourceOperationMask.contains(.copy)
            && !sender.draggingSourceOperationMask.contains(.move)
        // Holding Option forces a copy even for an intra-app drag.
        let forceCopy = NSEvent.modifierFlags.contains(.option) || copy
        onDrop?(urls, forceCopy)
        return true
    }

    private func operation(for sender: NSDraggingInfo) -> NSDragOperation {
        if NSEvent.modifierFlags.contains(.option) { return .copy }
        // Same-volume drags default to move; cross-volume to copy.
        return sender.draggingSourceOperationMask.contains(.move) ? .move : .copy
    }

    private func urls(from sender: NSDraggingInfo) -> [URL]? {
        let pasteboard = sender.draggingPasteboard
        let options: [NSPasteboard.ReadingOptionKey: Any] = [
            .urlReadingFileURLsOnly: true,
            .urlReadingContentsConformToTypes: [UTType.fileURL.identifier],
        ]
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL]
        return urls?.isEmpty == false ? urls : nil
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard isHighlighted else { return }
        NSColor.controlAccentColor.withAlphaComponent(0.12).setFill()
        dirtyRect.fill()
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 6, yRadius: 6)
        path.lineWidth = 2
        NSColor.controlAccentColor.withAlphaComponent(0.7).setStroke()
        path.stroke()
    }
}

import UniformTypeIdentifiers
