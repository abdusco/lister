import AppKit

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
        fileDropTarget?.drawPaneTint()
        super.draw(dirtyRect)
        fileDropTarget?.drawPaneBorder()
        fileDropTarget?.drawRowHighlight()
    }
    var onPaneActivate: (() -> Void)?

    override var acceptsFirstResponder: Bool { true }

    override func mouseDown(with event: NSEvent) {
        onPaneActivate?()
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
        return ContextMenuBuilder.build(hasSelection: false) { [weak self] action in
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
/// stripe lets pane-level feedback show through while rows still alternate.
final class TintedTableRowView: NSTableRowView {
    var index = 0

    override func drawBackground(in dirtyRect: NSRect) {
        guard !isSelected, index % 2 == 1 else { return }
        let tint = NSColor.alternatingContentBackgroundColors.last ?? .controlBackgroundColor
        tint.withAlphaComponent(0.5).setFill()
        dirtyRect.fill()
    }
}

class ActivatingTableView: NSTableView, PaneActivating {
    var fileDropTarget: FileDropTarget?
    private var lastFeedbackRow = -1

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let operation = fileDropTarget?.update(sender) ?? []
        updateNativeDropFeedback()
        return operation
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let operation = fileDropTarget?.update(sender) ?? []
        updateNativeDropFeedback()
        return operation
    }
    override func draggingExited(_ sender: NSDraggingInfo?) {
        fileDropTarget?.clear()
        clearNativeDropFeedback()
    }
    override func draggingEnded(_ sender: NSDraggingInfo) {
        fileDropTarget?.clear()
        clearNativeDropFeedback()
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let accepted = fileDropTarget?.accept(sender) ?? false
        clearNativeDropFeedback()
        return accepted
    }
    /// Use NSTableView's own `.on` destination feedback for folder rows. It
    /// draws above alternating backgrounds correctly and disappears with the
    /// drag without custom row painting. The pane outline remains custom.
    private func updateNativeDropFeedback() {
        guard let highlight = fileDropTarget?.highlight, highlight.highlight == .row else {
            clearNativeDropFeedback()
            return
        }
        let point = NSPoint(x: highlight.rect.midX, y: highlight.rect.midY)
        let row = row(at: point)
        guard row != lastFeedbackRow else { return }
        lastFeedbackRow = row
        setDropRow(row, dropOperation: .on)
        needsDisplay = true
    }

    private func clearNativeDropFeedback() {
        guard lastFeedbackRow != -1 else { return }
        lastFeedbackRow = -1
        setDropRow(-1, dropOperation: .on)
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        fileDropTarget?.drawPaneTint()
        super.draw(dirtyRect)
        fileDropTarget?.drawPaneBorder()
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

    override func mouseDown(with event: NSEvent) {
        onPaneActivate?()
        super.mouseDown(with: event)
    }

    override func becomeFirstResponder() -> Bool {
        onPaneActivate?()
        return super.becomeFirstResponder()
    }

    override func keyDown(with event: NSEvent) {
        onPaneActivate?()
        if PaneKeys.handle(event) { return }
        super.keyDown(with: event)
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
        fileDropTarget?.drawPaneTint()
        super.draw(dirtyRect)
        fileDropTarget?.drawPaneBorder()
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

    override func keyDown(with event: NSEvent) {
        onPaneActivate?()
        if PaneKeys.handle(event) { return }
        super.keyDown(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        onPaneActivate?()
        super.mouseDown(with: event)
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
