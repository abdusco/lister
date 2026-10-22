import AppKit

/// Use the native field editor for text operations, before window file commands
/// such as Command-Delete can claim the same shortcut.
final class FilterField: NSSearchField, NSSearchFieldDelegate {
    var onActivate: (() -> Void)?
    var onChange: (() -> Void)?
    var onReturnFocus: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        delegate = self
        setAccessibilityLabel("Filter")
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func mouseDown(with event: NSEvent) {
        onActivate?()
        super.mouseDown(with: event)
    }

    override func becomeFirstResponder() -> Bool {
        onActivate?()
        return super.becomeFirstResponder()
    }

    /// Runs before an edit is applied, so the very first edit can be undone too.
    func control(_ control: NSControl, textShouldBeginEditing fieldEditor: NSText) -> Bool {
        (fieldEditor as? NSTextView)?.allowsUndo = true
        return true
    }

    func controlTextDidBeginEditing(_ notification: Notification) {
        onActivate?()
        (currentEditor() as? NSTextView)?.allowsUndo = true
    }

    /// Escape clears the filter, as it does on Opus's filter bar, and hands
    /// focus back to the file display. Return hands focus back and keeps the
    /// filter.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.cancelOperation(_:)):
            if !stringValue.isEmpty {
                stringValue = ""
                onChange?()
            }
            onReturnFocus?()
            return true
        case #selector(NSResponder.insertNewline(_:)):
            onReturnFocus?()
            return true
        case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)):
            onReturnFocus?()
            return true
        default:
            return false
        }
    }

    func controlTextDidChange(_ notification: Notification) { onChange?() }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        handleShortcut(event) || super.performKeyEquivalent(with: event)
    }

    func handleShortcut(_ event: NSEvent) -> Bool {
        guard let editor = currentEditor() as? NSTextView,
              window?.firstResponder === editor else { return false }
        editor.allowsUndo = true
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if event.keyCode == 51, modifiers == .command {
            clearText()
            return true
        }
        let key = event.charactersIgnoringModifiers?.lowercased()
        if key == "z", modifiers == [.command, .shift] {
            if editor.undoManager?.canRedo == true { editor.undoManager?.redo() }
            return true
        }
        guard modifiers == .command else { return false }
        switch key {
        case "a": editor.selectAll(nil)
        case "c": editor.copy(nil)
        case "x": editor.cut(nil)
        case "v": editor.paste(nil)
        case "z":
            if editor.undoManager?.canUndo == true { editor.undoManager?.undo() }
        default: return false
        }
        return true
    }

    @discardableResult
    func clearText() -> Bool {
        guard let editor = currentEditor() as? NSTextView,
              window?.firstResponder === editor else { return false }
        editor.allowsUndo = true
        editor.insertText("",replacementRange: NSRange(location: 0, length: (editor.string as NSString).length))
        return true
    }
}

final class ListerWindow: NSWindow {
    var onFilterShortcut: ((NSEvent) -> Bool)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if InlineRenamer.handleKeyEquivalent(event) { return true }
        if onFilterShortcut?(event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }
}
