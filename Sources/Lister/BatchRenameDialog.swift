import AppKit
import ListerCore

/// The multi-file Rename dialog: the options, and a live preview of every new
/// name with clashes marked, so nothing is renamed that the person has not seen.
///
/// The option names are the ones in Opus's own Rename dialog and language pack.
/// The renaming itself is `BatchRename`; this only gathers its settings.
final class BatchRenameDialog: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate {

    private let names: [String]
    private let others: Set<String>

    private let specField = NSTextField()
    private let findField = NSTextField()
    private let replaceField = NSTextField()
    private let modePopup = NSPopUpButton()
    private let capitalizationPopup = NSPopUpButton()
    private let caseSensitive = NSButton(checkboxWithTitle: "Case sensitive", target: nil, action: nil)
    private let ignoreExtension = NSButton(checkboxWithTitle: "Ignore extension", target: nil, action: nil)
    private let applyAlways = NSButton(checkboxWithTitle: "Apply actions even if pattern doesn’t match", target: nil, action: nil)
    private let numberClashes = NSButton(checkboxWithTitle: "Automatically number files when names clash", target: nil, action: nil)
    private let numbering = NSButton(checkboxWithTitle: "Numbering from:", target: nil, action: nil)
    private let startField = NSTextField(string: "1")
    private let stepField = NSTextField(string: "1")
    private let table = NSTableView()
    private let summary = NSTextField(labelWithString: "")
    private let wildcardRow = NSStackView()
    private let replaceRow = NSStackView()

    /// Set by the caller so OK can be disabled while the plan has a problem.
    var onValidityChange: ((Bool) -> Void)?

    private(set) var entries: [BatchRename.Entry] = []

    /// Entries that would actually be renamed.
    var changes: [BatchRename.Entry] { entries.filter { $0.isChange && $0.problem == nil } }
    var hasProblem: Bool { entries.contains { $0.problem != nil } }

    init(names: [String], others: Set<String>) {
        self.names = names
        self.others = others
        super.init()
    }

    // MARK: - Settings

    var settings: BatchRename {
        var job = BatchRename()
        job.mode = [.wildcard, .findReplace, .regex][max(0, modePopup.indexOfSelectedItem)]
        if job.mode == .wildcard {
            (job.oldPattern, job.newPattern) = BatchRename.parse(spec: specField.stringValue)
        } else {
            job.oldPattern = findField.stringValue
            job.newPattern = replaceField.stringValue
        }
        job.caseSensitive = caseSensitive.state == .on
        job.ignoreExtension = ignoreExtension.state == .on
        job.applyEvenIfNoMatch = applyAlways.state == .on
        job.numberOnClash = numberClashes.state == .on
        job.capitalization = BatchRename.Capitalization.allCases[max(0, capitalizationPopup.indexOfSelectedItem)]
        if numbering.state == .on {
            job.numberingStart = Int(startField.stringValue) ?? 1
            let typed = startField.stringValue.trimmingCharacters(in: .whitespaces)
            job.numberingWidth = typed.hasPrefix("0") ? typed.count : 0
            job.numberingStep = Int(stepField.stringValue) ?? 1
        }
        return job
    }

    // MARK: - View

    func makeView() -> NSView {
        specField.placeholderString = "e.g. *.bak/*.doc  or  Holiday *"
        specField.stringValue = "*"
        findField.placeholderString = "Find"
        replaceField.placeholderString = "Replace with"

        modePopup.addItems(withTitles: ["Standard Wildcard Rename", "Find And Replace", "Regular Expressions"])
        let titles = ["None", "All Upper-case", "All Lower-case", "Capitalize First Word",
                      "Capitalize All Words", "Upper-case Extension", "Lower-case Extension"]
        capitalizationPopup.addItems(withTitles: titles)

        for field in [specField, findField, replaceField, startField, stepField] {
            field.delegate = self
        }
        for control in [modePopup, capitalizationPopup] as [NSControl] {
            control.target = self
            control.action = #selector(optionChanged)
        }
        for box in [caseSensitive, ignoreExtension, applyAlways, numberClashes, numbering] {
            box.target = self
            box.action = #selector(optionChanged)
        }
        startField.widthAnchor.constraint(equalToConstant: 56).isActive = true
        stepField.widthAnchor.constraint(equalToConstant: 56).isActive = true

        func row(_ views: [NSView]) -> NSStackView {
            let stack = NSStackView(views: views)
            stack.orientation = .horizontal
            stack.spacing = 8
            stack.alignment = .centerY
            return stack
        }
        func label(_ text: String) -> NSTextField {
            let field = NSTextField(labelWithString: text)
            field.setContentHuggingPriority(.required, for: .horizontal)
            return field
        }

        wildcardRow.setViews([label("New name:"), specField], in: .leading)
        wildcardRow.orientation = .horizontal
        wildcardRow.spacing = 8
        replaceRow.setViews([label("Find:"), findField, label("Replace:"), replaceField], in: .leading)
        replaceRow.orientation = .horizontal
        replaceRow.spacing = 8
        replaceRow.isHidden = true

        let nameColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("old"))
        nameColumn.title = "Current Name"
        nameColumn.width = 230
        let newColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("new"))
        newColumn.title = "New Name"
        newColumn.width = 230
        table.addTableColumn(nameColumn)
        table.addTableColumn(newColumn)
        table.dataSource = self
        table.delegate = self
        table.rowHeight = 18
        table.usesAlternatingRowBackgroundColors = true
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.heightAnchor.constraint(equalToConstant: 180).isActive = true

        summary.font = .systemFont(ofSize: 11)
        summary.textColor = .secondaryLabelColor

        let stack = NSStackView(views: [
            wildcardRow,
            replaceRow,
            row([label("Mode:"), modePopup, label("Capitalization:"), capitalizationPopup]),
            row([caseSensitive, ignoreExtension]),
            applyAlways,
            numberClashes,
            row([numbering, startField, label("by"), stepField]),
            scroll,
            summary,
        ])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        for view in [scroll, wildcardRow, replaceRow] {
            view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }

        // NSAlert sizes its accessory by frame, so the stack lives in a fixed
        // container; otherwise the alert clips whatever does not fit.
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 560, height: 420))
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            stack.topAnchor.constraint(equalTo: container.topAnchor),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: container.bottomAnchor),
        ])
        refresh()
        return container
    }

    // MARK: - Preview

    @objc private func optionChanged() { refresh() }

    func controlTextDidChange(_ notification: Notification) { refresh() }

    /// Recomputes the plan from the current settings and redraws the preview.
    func refresh() {
        let wildcard = modePopup.indexOfSelectedItem <= 0
        wildcardRow.isHidden = !wildcard
        replaceRow.isHidden = wildcard
        caseSensitive.isEnabled = true

        entries = settings.plan(for: names, others: others)
        table.reloadData()

        let problems = entries.filter { $0.problem != nil }.count
        let count = changes.count
        summary.stringValue = problems > 0
            ? "\(problems) name\(problems == 1 ? "" : "s") would clash or be invalid — fix the pattern to continue."
            : "\(count) of \(entries.count) will be renamed."
        summary.textColor = problems > 0 ? .systemRed : .secondaryLabelColor
        onValidityChange?(!hasProblem && count > 0)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { entries.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let column = tableColumn, entries.indices.contains(row) else { return nil }
        let entry = entries[row]
        let text = column.identifier.rawValue == "old" ? entry.oldName : entry.newName
        let field = NSTextField(labelWithString: text)
        field.lineBreakMode = .byTruncatingMiddle
        if entry.problem != nil {
            field.textColor = .systemRed
        } else if !entry.isChange {
            field.textColor = .tertiaryLabelColor
        }
        return field
    }

    // MARK: - Test access

    /// What the preview shows, for the UI checks.
    var previewNames: [String] { entries.map(\.newName) }

    func set(spec: String) {
        specField.stringValue = spec
        refresh()
    }
}
