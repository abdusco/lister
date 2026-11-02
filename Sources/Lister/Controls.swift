import AppKit
import ListerCore

// MARK: - Symbols

enum Symbol {
    static func image(_ name: String, size: CGFloat = 14, weight: NSFont.Weight = .regular) -> NSImage? {
        let configuration = NSImage.SymbolConfiguration(pointSize: size, weight: weight)
        return NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration)
    }

    static func button(_ name: String, accessibility: String, target: AnyObject?, action: Selector?) -> NSButton {
        let image = image(name) ?? NSImage()
        let button = NSButton(image: image, target: target, action: action)
        button.bezelStyle = .texturedRounded
        button.isBordered = false
        button.imageScaling = .scaleProportionallyDown
        button.setAccessibilityLabel(accessibility)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.widthAnchor.constraint(equalToConstant: 26).isActive = true
        button.heightAnchor.constraint(equalToConstant: 22).isActive = true
        return button
    }
}

// MARK: - Activation-aware controls

/// Any pane subview that should make its pane the active (source) pane when
/// clicked. AppKit would otherwise leave focus wherever it was.
protocol PaneActivating: AnyObject {
    var onPaneActivate: (() -> Void)? { get set }
}

class ActivatingView: NSView, PaneActivating {
    var fileDropTarget: FileDropTarget?
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { fileDropTarget?.update(sender) ?? [] }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { fileDropTarget?.update(sender) ?? [] }
    override func draggingExited(_ sender: NSDraggingInfo?) { fileDropTarget?.clear() }
    override func draggingEnded(_ sender: NSDraggingInfo) { fileDropTarget?.clear() }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { fileDropTarget?.accept(sender) ?? false }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        fileDropTarget?.drawPaneBorder()
        fileDropTarget?.drawRowHighlight()
    }
    var onPaneActivate: (() -> Void)?
    /// Runs after activation on a click, so the pane can hand keyboard focus to
    /// its listing instead of leaving it on this view.
    var onPaneClick: (() -> Void)?

    override var acceptsFirstResponder: Bool { true }

    override func mouseDown(with event: NSEvent) {
        onPaneActivate?()
        onPaneClick?()
        super.mouseDown(with: event)
    }

    override func becomeFirstResponder() -> Bool {
        onPaneActivate?()
        return super.becomeFirstResponder()
    }

    /// Routes a right-click in empty pane space to the same menu the listings
    /// use, so "New Folder" and "Paste" are reachable without selecting a file.
    override func menu(for event: NSEvent) -> NSMenu? {
        onPaneActivate?()
        if let controller = window?.windowController as? MainWindowController {
            controller.activePaneRef.selectRows([])
        }
        let folder = (window?.windowController as? MainWindowController)?.activePaneRef.currentURL
        return ContextMenuBuilder.build(hasSelection: false, folder: folder) { [weak self] action in
            guard let self else { return }
            self.onContextAction?(action)
        }
    }

    /// Set by containers that want empty-space context menus.
    var onContextAction: ((PaneAction) -> Void)?
}

protocol TableContextMenuProvider: AnyObject {
    func tableView(_ tableView: NSTableView, menuFor event: NSEvent) -> NSMenu?
}

protocol CollectionContextMenuProvider: AnyObject {
    func collectionView(_ collectionView: NSCollectionView, menuFor event: NSEvent) -> NSMenu?
}

/// AppKit's alternating-row colours are opaque. Drawing our own translucent
/// stripe lets pane-level feedback show through and keeps the contrast subtle
/// in both appearances; the system's light/dark alternating colours were far
/// too strong over the pane background.
final class TintedTableRowView: NSTableRowView {
    var index = 0
    var isPreviewed = false {
        didSet { needsDisplay = true }
    }

    /// A label's background colour, drawn under the row when it isn't selected.
    var labelBackground: NSColor? {
        didSet { if labelBackground != oldValue { needsDisplay = true } }
    }

    override func drawBackground(in dirtyRect: NSRect) {
        if !isSelected, let labelBackground {
            labelBackground.setFill()
            dirtyRect.fill()
        } else if !isSelected, index % 2 == 1 {
            NSColor.labelColor.withAlphaComponent(0.035).setFill()
            dirtyRect.fill()
        }
        drawPreviewEdge()
    }

    override func drawSelection(in dirtyRect: NSRect) {
        super.drawSelection(in: dirtyRect)
        drawPreviewEdge()
    }

    private func drawPreviewEdge() {
        guard isPreviewed else { return }
        NSColor.controlAccentColor.setFill()
        NSRect(x: 1, y: 0, width: 5, height: bounds.height).fill()
    }
}

class ActivatingTableView: NSTableView, PaneActivating {
    var fileDropTarget: FileDropTarget?
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { fileDropTarget?.update(sender) ?? [] }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { fileDropTarget?.update(sender) ?? [] }
    override func draggingExited(_ sender: NSDraggingInfo?) { fileDropTarget?.clear() }
    override func draggingEnded(_ sender: NSDraggingInfo) { fileDropTarget?.clear() }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { fileDropTarget?.accept(sender) ?? false }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        fileDropTarget?.drawRowHighlight()
    }
    var onPaneActivate: (() -> Void)?

    override func menu(for event: NSEvent) -> NSMenu? {
        onPaneActivate?()
        window?.makeFirstResponder(self)
        return (delegate as? TableContextMenuProvider)?.tableView(self, menuFor: event)
    }

    @objc func copy(_ sender: Any?) { PaneClipboardCommands.run(.copy, from: self) }
    @objc func cut(_ sender: Any?) { PaneClipboardCommands.run(.cut, from: self) }
    @objc func paste(_ sender: Any?) { PaneClipboardCommands.run(.paste, from: self) }

    /// Called with the row when the selected item is clicked again slowly.
    var onSlowClick: ((Int) -> Void)?
    /// When set, only a slow click in this column starts a rename.
    var slowClickColumn: NSUserInterfaceItemIdentifier?
    private let slowClick = SlowClickTracker()

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let clicked = row(at: point)
        let column = column(at: point)
        let onButton = superview.map { hitTest(convert(point, to: $0)) is NSButton } ?? false
        let armed = onSlowClick != nil && !onButton
            && window?.isKeyWindow == true && window?.firstResponder === self
            && clicked >= 0 && selectedRowIndexes == IndexSet(integer: clicked)
            && (slowClickColumn == nil || (column >= 0 && tableColumns[column].identifier == slowClickColumn))
        let start = NSEvent.mouseLocation
        onPaneActivate?()
        super.mouseDown(with: event)
        slowClick.clicked(event, armed: armed, from: start) { [weak self] in
            guard let self, self.selectedRowIndexes == IndexSet(integer: clicked),
                  self.window?.firstResponder === self else { return }
            self.onSlowClick?(clicked)
        }
    }

    override func becomeFirstResponder() -> Bool {
        onPaneActivate?()
        return super.becomeFirstResponder()
    }

    override func keyDown(with event: NSEvent) {
        slowClick.cancel()
        onPaneActivate?()
        if PaneKeys.handle(event) { return }
        super.keyDown(with: event)
    }
}

/// Finder's slow double-click: clicking an item that is already the only
/// selection, then waiting out the double-click interval, renames it. A
/// second click, a drag or a key press in the meantime cancels it.
final class SlowClickTracker {
    private var pending: DispatchWorkItem?

    func cancel() {
        pending?.cancel()
        pending = nil
    }

    /// Call after AppKit has handled the click, so drags have finished.
    func clicked(_ event: NSEvent, armed: Bool, from start: NSPoint, fire: @escaping () -> Void) {
        cancel()
        let end = NSEvent.mouseLocation
        guard armed, event.clickCount == 1,
              event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
              abs(end.x - start.x) <= 3, abs(end.y - start.y) <= 3 else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.pending = nil
            fire()
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + NSEvent.doubleClickInterval, execute: work)
    }
}

/// Copy, cut and paste reach the file displays through the responder chain, so
/// the same menu items still work in text fields.
enum PaneClipboardCommands {
    static func run(_ action: PaneAction, from view: NSView) {
        guard let controller = view.window?.windowController as? MainWindowController else { return }
        controller.activePaneRef.perform(action, on: nil)
    }
}

/// Keyboard commands for every file display: Opus's navigation keys, its
/// function keys, Quick Look on Space, and typing to find, select (`:`) or
/// select by index (`#`).
enum PaneKeys {
    static func handle(_ event: NSEvent) -> Bool {
        guard let controller = event.window?.windowController as? MainWindowController else { return false }
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let pane = controller.activePaneRef

        // Keys the person has bound (or the defaults) run their command; a
        // command that declines, like an arrow key with nothing to expand,
        // leaves the key to the view.
        if let chord = HotkeyRegistry.chord(for: event), let entry = HotkeyRegistry.shared.entry(for: chord) {
            return entry.run(controller)
        }
        if modifiers.isEmpty, event.keyCode == 123 || event.keyCode == 124 { return false }

        guard modifiers.subtracting(.shift).isEmpty,
              let text = event.characters, text.count == 1,
              let scalar = text.unicodeScalars.first,
              !CharacterSet.controlCharacters.contains(scalar),
              !(0xF700...0xF8FF).contains(scalar.value) else { return false }
        if text == "*" {
            controller.focusFilter(nil)
        } else if text == "/" || text == "~" {
            pane.pathBar.beginEditing(initial: text)
        } else {
            pane.beginFind(initial: text)
        }
        return true
    }
}

final class ActivatingCollectionView: NSCollectionView, PaneActivating {
    var fileDropTarget: FileDropTarget?
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { fileDropTarget?.update(sender) ?? [] }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { fileDropTarget?.update(sender) ?? [] }
    override func draggingExited(_ sender: NSDraggingInfo?) { fileDropTarget?.clear() }
    override func draggingEnded(_ sender: NSDraggingInfo) { fileDropTarget?.clear() }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { fileDropTarget?.accept(sender) ?? false }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        fileDropTarget?.drawRowHighlight()
    }
    var onPaneActivate: (() -> Void)?

    override func menu(for event: NSEvent) -> NSMenu? {
        onPaneActivate?()
        window?.makeFirstResponder(self)
        return (delegate as? CollectionContextMenuProvider)?.collectionView(self, menuFor: event)
    }

    @objc func copy(_ sender: Any?) { PaneClipboardCommands.run(.copy, from: self) }
    @objc func cut(_ sender: Any?) { PaneClipboardCommands.run(.cut, from: self) }
    @objc func paste(_ sender: Any?) { PaneClipboardCommands.run(.paste, from: self) }

    /// Called with the item index when the selected item is clicked again slowly.
    var onSlowClick: ((Int) -> Void)?
    private let slowClick = SlowClickTracker()

    override func keyDown(with event: NSEvent) {
        slowClick.cancel()
        onPaneActivate?()
        if PaneKeys.handle(event) { return }
        if Preferences.shared.iconArrowsWrap, handleWrappingArrow(event) { return }
        super.keyDown(with: event)
    }

    private var wrapCursor: Int?

    /// Left and Right step through items in order, carrying on to the next or
    /// previous row; NSCollectionView stops at the row's edge.
    private func handleWrappingArrow(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.isDisjoint(with: [.command, .option, .control]),
              let key = event.charactersIgnoringModifiers?.unicodeScalars.first?.value,
              key == UInt32(NSLeftArrowFunctionKey) || key == UInt32(NSRightArrowFunctionKey) else { return false }
        return moveWrapping(by: key == UInt32(NSRightArrowFunctionKey) ? 1 : -1,
                            extend: event.modifierFlags.contains(.shift))
    }

    /// Moves the selection one item along, extending it when `extend` is set.
    @discardableResult
    func moveWrapping(by delta: Int, extend: Bool) -> Bool {
        let count = numberOfSections > 0 ? numberOfItems(inSection: 0) : 0
        guard count > 0 else { return false }
        let selected = selectionIndexPaths.map(\.item).sorted()
        let current = wrapCursor.flatMap { selected.contains($0) ? $0 : nil }
            ?? (delta > 0 ? selected.last : selected.first)
        let target = current.map { min(max($0 + delta, 0), count - 1) } ?? (delta > 0 ? 0 : count - 1)
        let path = IndexPath(item: target, section: 0)
        selectionIndexPaths = extend ? selectionIndexPaths.union([path]) : [path]
        wrapCursor = target
        // Programmatic selection doesn't reach the delegate, which reports it.
        delegate?.collectionView?(self, didSelectItemsAt: [path])
        scrollToItems(at: [path], scrollPosition: .nearestHorizontalEdge)
        return true
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let path = indexPathForItem(at: point)
        let onButton = superview.map { hitTest(convert(point, to: $0)) is NSButton } ?? false
        let armed = onSlowClick != nil && !onButton && path != nil
            && window?.isKeyWindow == true && window?.firstResponder === self
            && selectionIndexPaths == Set([path!])
        let start = NSEvent.mouseLocation
        onPaneActivate?()
        super.mouseDown(with: event)
        guard let path else { slowClick.cancel(); return }
        slowClick.clicked(event, armed: armed, from: start) { [weak self] in
            guard let self, self.selectionIndexPaths == [path],
                  self.window?.firstResponder === self else { return }
            self.onSlowClick?(path.item)
        }
    }

    override func becomeFirstResponder() -> Bool {
        onPaneActivate?()
        return super.becomeFirstResponder()
    }
}

/// Text field that reports activation on click and supports a focus hook.
final class ActivatingTextField: NSTextField, PaneActivating {
    var onPaneActivate: (() -> Void)?
    var onFocus: (() -> Void)?

    override var acceptsFirstResponder: Bool { isEditable }

    override func mouseDown(with event: NSEvent) {
        onPaneActivate?()
        super.mouseDown(with: event)
    }

    override func becomeFirstResponder() -> Bool {
        onPaneActivate?()
        onFocus?()
        return super.becomeFirstResponder()
    }
}

// MARK: - Separators

enum Separator {
    static func vertical() -> NSBox {
        let box = NSBox()
        box.boxType = .separator
        box.translatesAutoresizingMaskIntoConstraints = false
        box.heightAnchor.constraint(equalToConstant: 18).isActive = true
        return box
    }

    static func horizontal() -> NSBox {
        let box = NSBox()
        box.boxType = .separator
        box.translatesAutoresizingMaskIntoConstraints = false
        return box
    }
}
