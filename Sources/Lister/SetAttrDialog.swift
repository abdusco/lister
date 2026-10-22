import AppKit
import ListerCore

/// Opus's Change Attributes & Timestamps dialog (SetAttr with no arguments),
/// with the attributes a Mac has: Locked and Hidden. The description is the
/// Finder comment.
final class SetAttrDialog {
    private let lockedCheck = NSButton(checkboxWithTitle: "Locked (read-only)", target: nil, action: nil)
    private let hiddenCheck = NSButton(checkboxWithTitle: "Hidden", target: nil, action: nil)
    private let createdCheck = NSButton(checkboxWithTitle: "Set creation time", target: nil, action: nil)
    private let modifiedCheck = NSButton(checkboxWithTitle: "Set last modified time", target: nil, action: nil)
    private let createdPicker = NSDatePicker()
    private let modifiedPicker = NSDatePicker()
    private let commentField = NSTextField()
    private let recurseCheck = NSButton(checkboxWithTitle: "Apply to the contents of folders", target: nil, action: nil)
    private let items: [URL]
    private let originalComment: String

    init(items: [URL]) {
        self.items = items
        let comments = Set(items.map { AttributeEngine.finderComment(of: $0) ?? "" })
        originalComment = comments.count == 1 ? comments.first! : ""
    }

    private func tristate(_ check: NSButton, _ values: [Bool]) {
        check.allowsMixedState = true
        if values.allSatisfy({ $0 }) { check.state = .on }
        else if values.allSatisfy({ !$0 }) { check.state = .off }
        else { check.state = .mixed }
    }

    private func accessory() -> NSView {
        tristate(lockedCheck, items.map(AttributeEngine.isLocked))
        tristate(hiddenCheck, items.map(AttributeEngine.isHidden))
        for picker in [createdPicker, modifiedPicker] {
            picker.datePickerStyle = .textFieldAndStepper
            picker.datePickerElements = [.yearMonthDay, .hourMinuteSecond]
            picker.dateValue = Date()
            picker.setContentHuggingPriority(.defaultLow, for: .horizontal)
        }
        if let first = items.first,
           let attributes = try? FileManager.default.attributesOfItem(atPath: first.path) {
            if let date = attributes[.creationDate] as? Date { createdPicker.dateValue = date }
            if let date = attributes[.modificationDate] as? Date { modifiedPicker.dateValue = date }
        }
        commentField.stringValue = originalComment
        commentField.placeholderString = "Description (Finder comment)"
        commentField.setContentHuggingPriority(.defaultLow, for: .horizontal)

        func label(_ text: String) -> NSTextField {
            let field = NSTextField(labelWithString: text)
            field.alignment = .right
            return field
        }
        let hasFolders = items.contains { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
        recurseCheck.isHidden = !hasFolders
        let grid = NSGridView(views: [
            [label("Attributes"), lockedCheck],
            [NSView(), hiddenCheck],
            [label("Timestamps"), createdCheck],
            [NSView(), createdPicker],
            [NSView(), modifiedCheck],
            [NSView(), modifiedPicker],
            [label("Description"), commentField],
            [NSView(), recurseCheck],
        ])
        grid.rowSpacing = 6
        grid.columnSpacing = 10
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 1).xPlacement = .fill
        grid.translatesAutoresizingMaskIntoConstraints = false
        let width = grid.widthAnchor.constraint(equalToConstant: 420)
        width.priority = .defaultHigh
        width.isActive = true
        return grid
    }

    func makeAlert() -> NSAlert {
        let alert = NSAlert()
        alert.messageText = items.count == 1 ? "Attributes of “\(items[0].lastPathComponent)”" : "Attributes of \(items.count) items"
        alert.addButton(withTitle: "Change")
        alert.addButton(withTitle: "Cancel")
        alert.accessoryView = accessory()
        FormKeyLoop.prepare(alert)
        return alert
    }

    /// Shows the dialog; returns the request to apply, or nil when cancelled.
    func run() -> SetAttrRequest? {
        let alert = makeAlert()
        guard Interaction.confirm(alert) else { return nil }
        return request()
    }

    /// The request the dialog's current state describes.
    func request() -> SetAttrRequest {
        var request = SetAttrRequest()
        func apply(_ check: NSButton, _ letter: String) {
            switch check.state {
            case .on: request.turnOn += letter
            case .off: request.turnOff += letter
            default: break
            }
        }
        apply(lockedCheck, "r")
        apply(hiddenCheck, "h")
        func absolute(_ date: Date) -> SetAttrRequest.TimeSource {
            let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
            return .absolute(date: DateComponents(year: parts.year, month: parts.month, day: parts.day),
                             time: DateComponents(hour: parts.hour, minute: parts.minute, second: parts.second))
        }
        if createdCheck.state == .on { request.created = absolute(createdPicker.dateValue) }
        if modifiedCheck.state == .on { request.modified = absolute(modifiedPicker.dateValue) }
        if commentField.stringValue != originalComment { request.description = commentField.stringValue }
        request.recurse = recurseCheck.state == .on && !recurseCheck.isHidden
        return request
    }

    /// Test hook: sets the controls as a person would.
    func configure(locked: Bool? = nil, hidden: Bool? = nil, comment: String? = nil, modified: Date? = nil) {
        _ = accessory()
        if let locked { lockedCheck.state = locked ? .on : .off }
        if let hidden { hiddenCheck.state = hidden ? .on : .off }
        if let comment { commentField.stringValue = comment }
        if let modified { modifiedCheck.state = .on; modifiedPicker.dateValue = modified }
    }
}
