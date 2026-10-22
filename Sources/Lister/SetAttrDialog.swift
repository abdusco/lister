import AppKit
import ListerCore

/// Opus's Change Attributes & Timestamps dialog (SetAttr with no arguments),
/// with the attributes a Mac has: Locked and Hidden. The description is the
/// Finder comment.
final class SetAttrDialog: NSObject, NSWindowDelegate {
    private let lockedCheck = NSButton(checkboxWithTitle: "Locked (read-only)", target: nil, action: nil)
    private let hiddenCheck = NSButton(checkboxWithTitle: "Hidden", target: nil, action: nil)
    private let createdCheck = NSButton(checkboxWithTitle: "Set creation time", target: nil, action: nil)
    private let modifiedCheck = NSButton(checkboxWithTitle: "Set last modified time", target: nil, action: nil)
    private let createdPicker = NSDatePicker()
    private let modifiedPicker = NSDatePicker()
    private let commentField = NSTextField()
    private let commentCheck = NSButton(checkboxWithTitle: "Change Finder comment", target: nil, action: nil)
    private let recurseCheck = NSButton(checkboxWithTitle: "Apply to the contents of folders", target: nil, action: nil)
    private let items: [URL]
    private let originalComment: String
    private var panel: NSPanel?

    init(items: [URL]) {
        self.items = items
        let comments = Set(items.map { AttributeEngine.finderComment(of: $0) ?? "" })
        originalComment = comments.count == 1 ? comments.first! : ""
        super.init()
    }

    private func tristate(_ check: NSButton, _ values: [Bool]) {
        let mixed = values.contains(true) && values.contains(false)
        check.allowsMixedState = mixed
        if mixed { check.state = .mixed }
        else { check.state = values.first == true ? .on : .off }
    }

    private func form() -> NSView {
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
        for check in [createdCheck, modifiedCheck, commentCheck] {
            check.target = self
            check.action = #selector(updateEditors)
        }
        updateEditors()
        let title = NSTextField(labelWithString: items.count == 1 ? items[0].lastPathComponent : "\(items.count) selected items")
        title.font = .boldSystemFont(ofSize: 14)
        title.lineBreakMode = .byTruncatingMiddle
        let hint = NSTextField(wrappingLabelWithString: "Changes apply to every selected item. A dash leaves that attribute unchanged. Unchecked timestamp and comment options keep existing values.")
        hint.textColor = .secondaryLabelColor
        let commentHint = NSTextField(wrappingLabelWithString: "An empty comment clears existing comments when Change Finder comment is checked.")
        commentHint.textColor = .secondaryLabelColor
        commentHint.font = .systemFont(ofSize: 11)
        let hasFolders = items.contains { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
        recurseCheck.isHidden = !hasFolders
        let stack = NSStackView(views: [title, hint, lockedCheck, hiddenCheck,
                                       createdCheck, createdPicker, modifiedCheck, modifiedPicker,
                                       commentCheck, commentField, commentHint, recurseCheck])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        for view in [title, hint, commentField, commentHint] {
            view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        return stack
    }

    @objc private func updateEditors() {
        createdPicker.isEnabled = createdCheck.state == .on
        modifiedPicker.isEnabled = modifiedCheck.state == .on
        commentField.isEnabled = commentCheck.state == .on
    }

    func makeWindow() -> NSPanel {
        if let panel { return panel }
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 580, height: 520),
                            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        panel.title = "Change Attributes"
        panel.contentMinSize = NSSize(width: 540, height: 520)
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        let content = panel.contentView!
        let form = form()
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancel))
        cancel.keyEquivalent = "\u{1b}"
        let apply = NSButton(title: "Apply Changes", target: self, action: #selector(accept))
        apply.keyEquivalent = "\r"
        let buttons = NSStackView(views: [cancel, apply])
        buttons.spacing = 8
        for view in [form, buttons] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            form.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            form.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            form.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            form.bottomAnchor.constraint(lessThanOrEqualTo: buttons.topAnchor, constant: -20),
            buttons.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            buttons.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20),
        ])
        panel.defaultButtonCell = apply.cell as? NSButtonCell
        panel.initialFirstResponder = lockedCheck
        panel.autorecalculatesKeyViewLoop = false
        FormKeyLoop.install(in: content, order: [lockedCheck, hiddenCheck, createdCheck, createdPicker,
                                               modifiedCheck, modifiedPicker, commentCheck, commentField,
                                               recurseCheck, cancel, apply])
        panel.center()
        self.panel = panel
        return panel
    }

    /// Shows the dialog; returns the request to apply, or nil when cancelled.
    func run() -> SetAttrRequest? {
        let panel = makeWindow()
        if let answer = Interaction.automaticAnswer { return answer ? request() : nil }
        if let first = panel.initialFirstResponder { panel.makeFirstResponder(first) }
        let response = NSApp.runModal(for: panel)
        panel.orderOut(nil)
        guard response == .OK else { return nil }
        return request()
    }

    @objc private func accept() {
        panel?.makeFirstResponder(nil)
        NSApp.stopModal(withCode: .OK)
    }

    @objc private func cancel() { NSApp.stopModal(withCode: .cancel) }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if NSApp.modalWindow === sender { NSApp.stopModal(withCode: .cancel) }
        return true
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
        if commentCheck.state == .on { request.description = commentField.stringValue }
        request.recurse = recurseCheck.state == .on && !recurseCheck.isHidden
        return request
    }

    /// Test hook: sets the controls as a person would.
    func configure(locked: Bool? = nil, hidden: Bool? = nil, comment: String? = nil, modified: Date? = nil) {
        _ = makeWindow()
        if let locked { lockedCheck.state = locked ? .on : .off }
        if let hidden { hiddenCheck.state = hidden ? .on : .off }
        if let comment { commentCheck.state = .on; commentField.stringValue = comment }
        if let modified { modifiedCheck.state = .on; modifiedPicker.dateValue = modified }
        updateEditors()
    }
}
