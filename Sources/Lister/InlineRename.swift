import AppKit
import ListerCore

/// Turns a label into an in-place text field for renaming, like Finder: the
/// base name is selected, Return or clicking away commits, Esc cancels. The
/// field is a real `NSTextField`, so the usual editing commands, undo and
/// drag selection all work.
///
/// On top of that it carries Opus's inline-rename control keys: F2 cycles the
/// selection (stem, extension, all), Control-N/F/E/A select parts, Control-L/U/W/P
/// change case, Control-. turns dots and underscores into spaces, Up/Down/Tab
/// move to the neighbouring file, Control/Shift-Up/Down walk the history of
/// typed names, and Control-Shift-Up/Down (or Control-') copy a neighbour's name.
final class InlineRenamer: NSObject, NSTextFieldDelegate {
    /// What the pane offers while a rename is open: a neighbouring row's name
    /// (offset from the current one) and a request to continue on that row.
    struct Neighbors {
        var item: (Int) -> (name: String, isDirectory: Bool)?
        var move: (Int) -> Bool
    }

    /// Set by the pane before each rename starts; only read while editing.
    nonisolated(unsafe) static var neighbors: Neighbors?
    /// One-shot override for the next rename's initial selection (`Rename INLINE=…`).
    nonisolated(unsafe) static var nextSelection: InlineRenameSelection?
    /// Selection carried to the next file when "retain cursor position" is on.
    nonisolated(unsafe) private static var carriedRange: NSRange?

    private weak var field: NSTextField?
    private var commit: ((String) -> Void)?
    private var cancel: (() -> Void)?
    private var finished = true
    private var original = ""
    private var isDirectory = false
    private var restore: (() -> Void)?
    private var borrowOffset = 0
    private var historyIndex = -1
    private var draft = ""

    var isEditing: Bool { !finished }

    func begin(on field: NSTextField, name: String, isDirectory: Bool,
               commit: @escaping (String) -> Void, cancel: @escaping () -> Void) {
        finish(commit: false)
        self.field = field
        original = field.stringValue
        self.commit = commit
        self.cancel = cancel
        self.isDirectory = isDirectory
        borrowOffset = 0
        historyIndex = -1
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
        Self.active = self
        field.window?.makeFirstResponder(field)
        if let editor = field.currentEditor() {
            let mode = Self.nextSelection ?? Preferences.shared.inlineRenameSelection
            Self.nextSelection = nil
            var range = InlineRenameText.range(mode, in: name, isDirectory: isDirectory)
            if let carried = Self.carriedRange, Preferences.shared.inlineRenameRetainCursor {
                let length = (name as NSString).length
                let location = min(carried.location, length)
                range = NSRange(location: location, length: min(carried.length, length - location))
            }
            Self.carriedRange = nil
            (editor as? NSTextView)?.reveal(range)
            // The field has not been laid out yet, so scroll again once it has.
            DispatchQueue.main.async { [weak editor] in
                guard let editor = editor as? NSTextView else { return }
                editor.scrollRangeToVisible(NSRange(location: NSMaxRange(editor.selectedRange), length: 0))
            }
        }
    }

    /// Whether `client` is the label this renamer is editing; the window asks
    /// before handing out the rename field editor.
    func owns(_ client: Any?) -> Bool { !finished && client as AnyObject? === field }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        // Keys the window did not offer to us first (Tab moves the key view,
        // Control-period can arrive as a cancel command) are still rename keys.
        if let event = NSApp.currentEvent, event.type == .keyDown, handle(event) == nil { return true }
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

    // MARK: - Control keys

    private enum Key {
        static let a: UInt16 = 0, f: UInt16 = 3, w: UInt16 = 13, e: UInt16 = 14
        static let u: UInt16 = 32, l: UInt16 = 37, p: UInt16 = 35, n: UInt16 = 45
        static let quote: UInt16 = 39, period: UInt16 = 47, tab: UInt16 = 48
        static let home: UInt16 = 115, f2: UInt16 = 120, down: UInt16 = 125, up: UInt16 = 126
    }

    /// Test hook: runs a key through the same handler the event monitor uses.
    /// Returns true when the key was taken.
    nonisolated(unsafe) static weak var active: InlineRenamer?
    static var isRenaming: Bool { active?.isEditing == true }

    /// Called by the window before the menu bar sees a key, so Tab and the
    /// Control combinations belong to rename while a name is being edited.
    /// Returns true when the key was taken.
    static func handleKeyEquivalent(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, let active else { return false }
        return active.handle(event) == nil
    }
    func simulate(_ event: NSEvent) -> Bool { handle(event) == nil }

    private func handle(_ event: NSEvent) -> NSEvent? {
        guard !finished, let field, let editor = field.currentEditor() as? NSTextView,
              field.window?.firstResponder === editor, event.window === field.window else { return event }
        let flags = event.modifierFlags.intersection([.control, .shift, .option, .command])
        guard !flags.contains(.command) else { return event }
        let control = flags.contains(.control), shift = flags.contains(.shift), option = flags.contains(.option)
        let key = event.keyCode

        switch key {
        case Key.f2 where flags.isEmpty:
            let name = editor.string
            editor.reveal(InlineRenameText.cycled(from: editor.selectedRange, in: name, isDirectory: isDirectory))
            return nil
        case Key.tab where flags.isEmpty || flags == .shift:
            return move(shift ? -1 : 1, editor) ? nil : event
        case Key.up, Key.down:
            let direction = key == Key.up ? -1 : 1
            if control && shift { borrow(direction, includeExtension: option, editor); return nil }
            if (control || shift) && !option { stepHistory(direction, editor); return nil }
            if flags.isEmpty { return move(direction, editor) ? nil : event }
            return event
        case Key.quote where control && !shift:
            borrow(-1, includeExtension: option, editor)
            return nil
        case Key.home where control && shift:
            replaceAll(original, in: editor)
            borrowOffset = 0
            historyIndex = -1
            editor.reveal(InlineRenameText.range(Preferences.shared.inlineRenameSelection, in: original, isDirectory: isDirectory))
            return nil
        default:
            break
        }

        guard control, !shift, !option else { return event }
        let name = editor.string
        switch key {
        case Key.a: editor.reveal(InlineRenameText.range(.all, in: name))
        case Key.n, Key.f: editor.reveal(InlineRenameText.range(.name, in: name, isDirectory: isDirectory))
        case Key.e: editor.reveal(InlineRenameText.range(.ext, in: name, isDirectory: isDirectory))
        case Key.l: recase(.lower, editor)
        case Key.u: recase(.upper, editor)
        case Key.w: recase(.capitalizeWords, editor)
        case Key.p: recase(.capitalizeFirst, editor)
        case Key.period: separatorsToSpaces(editor)
        default: return event
        }
        return nil
    }

    private func replace(_ range: NSRange, with text: String, in editor: NSTextView) {
        guard editor.shouldChangeText(in: range, replacementString: text) else { return }
        editor.textStorage?.replaceCharacters(in: range, with: text)
        editor.didChangeText()
    }

    private func replaceAll(_ text: String, in editor: NSTextView) {
        replace(NSRange(location: 0, length: (editor.string as NSString).length), with: text, in: editor)
    }

    private func recase(_ mode: InlineRenameCase, _ editor: NSTextView) {
        let selection = editor.selectedRange
        replaceAll(InlineRenameText.changeCase(editor.string, mode), in: editor)
        let length = (editor.string as NSString).length
        let location = min(selection.location, length)
        editor.reveal(NSRange(location: location, length: min(selection.length, length - location)))
    }

    private func separatorsToSpaces(_ editor: NSTextView) {
        var range = editor.selectedRange
        if range.length == 0 { range = NSRange(location: 0, length: (editor.string as NSString).length) }
        let text = (editor.string as NSString).substring(with: range)
        replace(range, with: InlineRenameText.spacesForSeparators(text), in: editor)
        editor.reveal(range)
    }

    /// Commits this name and continues on the neighbouring file. The pane
    /// opens the next editor as part of the commit, so nothing waits for the
    /// rename to reach the disk.
    private func move(_ direction: Int, _ editor: NSTextView) -> Bool {
        guard let neighbors = Self.neighbors, neighbors.item(direction) != nil else { return false }
        if Preferences.shared.inlineRenameRetainCursor { Self.carriedRange = editor.selectedRange }
        guard neighbors.move(direction) else { Self.carriedRange = nil; return false }
        finish(commit: true)
        return true
    }

    private func borrow(_ direction: Int, includeExtension: Bool, _ editor: NSTextView) {
        guard let neighbor = Self.neighbors?.item(borrowOffset + direction) else { return }
        borrowOffset += direction
        let name = InlineRenameText.borrowing(neighbor.name, into: editor.string, includeExtension: includeExtension,
                                              neighbourIsDirectory: neighbor.isDirectory, currentIsDirectory: isDirectory)
        replaceAll(name, in: editor)
        editor.reveal(InlineRenameText.range(.name, in: name, isDirectory: isDirectory))
    }

    /// Up (older) and down (newer) through names typed before; moving past the
    /// newest brings back what was being typed.
    private func stepHistory(_ direction: Int, _ editor: NSTextView) {
        let names = Preferences.shared.inlineRenameNames
        if historyIndex < 0 { draft = editor.string }
        let next = historyIndex - direction
        guard next >= -1, next < names.count else { return }
        historyIndex = next
        let name = next < 0 ? draft : names[next]
        replaceAll(name, in: editor)
        editor.reveal(InlineRenameText.range(.name, in: name, isDirectory: isDirectory))
    }
}

private extension NSTextView {
    /// Selects `range` and scrolls the field so it is in view, which matters
    /// when a long name is wider than the column.
    func reveal(_ range: NSRange) {
        selectedRange = range
        scrollRangeToVisible(range)
        scrollRangeToVisible(NSRange(location: NSMaxRange(range), length: 0))
    }
}
