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

final class ActivatingTableView: NSTableView, PaneActivating {
    var onPaneActivate: (() -> Void)?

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
        if QuickLookKey.isSpace(event) { return QuickLookKey.toggle() }
        super.keyDown(with: event)
    }
}

/// Space previews the selection with Quick Look, in every file display.
enum QuickLookKey {
    static func isSpace(_ event: NSEvent) -> Bool {
        event.keyCode == 49 && event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
    }

    static func toggle() {
        NSApp.sendAction(#selector(MainWindowController.toggleQuickLook(_:)), to: nil, from: nil)
    }
}

final class ActivatingCollectionView: NSCollectionView, PaneActivating {
    var onPaneActivate: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        onPaneActivate?()
        if QuickLookKey.isSpace(event) { return QuickLookKey.toggle() }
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
