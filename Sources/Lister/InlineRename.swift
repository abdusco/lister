import AppKit

/// Turns a label into an in-place text field for renaming, like Finder: the
/// base name is selected, Return or clicking away commits, Esc cancels. The
/// field is a real `NSTextField`, so the usual editing commands, undo and
/// drag selection all work.
final class InlineRenamer: NSObject, NSTextFieldDelegate {
    private weak var field: NSTextField?
    private var commit: ((String) -> Void)?
    private var cancel: (() -> Void)?
    private var finished = true
    private var original = ""
    private var restore: (() -> Void)?

    var isEditing: Bool { !finished }

    func begin(on field: NSTextField, name: String, selectBaseName: Bool,
               commit: @escaping (String) -> Void, cancel: @escaping () -> Void) {
        finish(commit: false)
        self.field = field
        original = field.stringValue
        self.commit = commit
        self.cancel = cancel
        finished = false

        let wasEditable = field.isEditable, wasSelectable = field.isSelectable
        let wasBezeled = field.isBezeled, wasDrawing = field.drawsBackground
        let wasDelegate = field.delegate
        restore = { [weak field] in
            guard let field else { return }
            field.isEditable = wasEditable
            field.isSelectable = wasSelectable
            field.isBezeled = wasBezeled
            field.drawsBackground = wasDrawing
            field.delegate = wasDelegate
        }

        field.stringValue = name
        field.isEditable = true
        field.isSelectable = true
        field.isBezeled = true
        field.bezelStyle = .squareBezel
        field.drawsBackground = true
        field.delegate = self
        field.window?.makeFirstResponder(field)
        if let editor = field.currentEditor() {
            let length = selectBaseName ? (name as NSString).deletingPathExtension.count : name.count
            editor.selectedRange = NSRange(location: 0, length: length)
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            finish(commit: true)
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            finish(commit: false)
            return true
        default:
            return false
        }
    }

    /// Clicking elsewhere ends the edit and keeps what was typed.
    func controlTextDidEndEditing(_ notification: Notification) {
        finish(commit: true)
    }

    func finish(commit shouldCommit: Bool) {
        guard !finished, let field else { return }
        finished = true
        let text = field.stringValue
        if !shouldCommit { field.stringValue = original }
        restore?()
        restore = nil
        field.abortEditing()
        let commit = self.commit, cancel = self.cancel
        self.commit = nil
        self.cancel = nil
        if shouldCommit { commit?(text) } else { cancel?() }
    }
}
