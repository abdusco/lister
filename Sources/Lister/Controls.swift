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
        ContextMenuBuilder.build(hasSelection: false) { [weak self] action in
            guard let self else { return }
            self.onContextAction?(action)
        }
    }

    /// Set by containers that want empty-space context menus.
    var onContextAction: ((PaneAction) -> Void)?
}

class ActivatingTableView: NSTableView, PaneActivating {
    var onPaneActivate: (() -> Void)?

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

        if modifiers.isEmpty, event.keyCode == 123 || event.keyCode == 124,
           pane.expandWithArrow(right: event.keyCode == 124) {
            return true
        }
        if modifiers.isEmpty, event.keyCode == 123 || event.keyCode == 124 { return false }

        switch (event.keyCode, modifiers) {
        case (49, []):
            controller.toggleQuickLook(nil)
        case (36, []), (76, []):
            controller.openSelection(nil)
        case (51, []):
            controller.goUp(nil)
        case (126, [.command]):
            controller.goUp(nil)
        case (125, [.option]):
            pane.expandSelection(true)
        case (126, [.option]):
            pane.expandSelection(false)
        case (125, [.command]):
            controller.openSelection(nil)
        case (123, [.command]):
            controller.goBack(nil)
        case (124, [.command]):
            controller.goForward(nil)
        case (48, []), (48, [.shift]):
            controller.goToOtherPane(nil)
        case (48, [.control]):
            controller.cycleTab()
        case (120, []):
            controller.renameSelection(nil)
        case (96, []):
            controller.copyToOtherPane(nil)
        case (97, []):
            controller.moveToOtherPane(nil)
        case (98, []):
            controller.newFolder(nil)
        case (100, []):
            controller.trashSelection(nil)
        case (99, []):
            pane.findNext(forward: true)
        case (99, [.shift]):
            pane.findNext(forward: false)
        default:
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
        }
        return true
    }
}

final class ActivatingCollectionView: NSCollectionView, PaneActivating {
    var onPaneActivate: (() -> Void)?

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
