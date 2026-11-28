import AppKit
import ListerCore

/// The multi-file Rename dialog: the options, and a live preview of every new
/// name with clashes marked, so nothing is renamed that the person has not seen.
///
/// The option names are the ones in Opus's own Rename dialog and language pack.
/// The renaming itself is `BatchRename`; this only gathers its settings.
final class BatchRenameDialog: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate, NSWindowDelegate {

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
    private var panel: NSPanel?
    private let renameButton = NSButton(title: "Rename", target: nil, action: nil)

    func makeWindow() -> NSPanel {
        if let panel { return panel }
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 680, height: 600),
                            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        panel.title = "Rename \(names.count) Items"
        panel.contentMinSize = NSSize(width: 600, height: 560)
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        let content = panel.contentView!
        let hint = NSTextField(wrappingLabelWithString: "Use / to separate the old and new name patterns, e.g. *.bak/*.doc.")
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor
        hint.setContentHuggingPriority(.required, for: .vertical)
        let form = makeView()
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancelRename))
        cancel.keyEquivalent = "\u{1b}"
        renameButton.target = self
        renameButton.action = #selector(acceptRename)
        renameButton.keyEquivalent = "\r"
        onValidityChange = { [weak self] in self?.renameButton.isEnabled = $0 }
        refresh()
        let buttons = NSStackView(views: [cancel, renameButton])
        buttons.spacing = 8
        for view in [hint, form, buttons] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            hint.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            hint.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            hint.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
            form.topAnchor.constraint(equalTo: hint.bottomAnchor, constant: 12),
            form.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            form.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            form.bottomAnchor.constraint(equalTo: buttons.topAnchor, constant: -16),
            buttons.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            buttons.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16),
        ])
        panel.defaultButtonCell = renameButton.cell as? NSButtonCell
        panel.initialFirstResponder = specField
        panel.autorecalculatesKeyViewLoop = false
        FormKeyLoop.install(in: content, order: [presetPopup, specField, findField, replaceField, modePopup, capitalizationPopup,
                          caseSensitive, ignoreExtension, applyAlways, numberClashes, numbering,
                          startField, stepField, table, cancel, renameButton])
        panel.center()
        if Interaction.automaticAnswer == nil { panel.setFrameAutosaveName("ListerRename.v1") }
        self.panel = panel
        return panel
    }

    func runModal() -> Bool {
        let panel = makeWindow()
        if let first = panel.initialFirstResponder { panel.makeFirstResponder(first) }
        let response = NSApp.runModal(for: panel)
        panel.orderOut(nil)
        return response == .OK && !hasProblem && !changes.isEmpty
    }

    @objc private func acceptRename() {
        guard !hasProblem, !changes.isEmpty else { return }
        NSApp.stopModal(withCode: .OK)
    }

    @objc private func cancelRename() { NSApp.stopModal(withCode: .cancel) }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if NSApp.modalWindow === sender { NSApp.stopModal(withCode: .cancel) }
        return true
    }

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
        let findLabel = label("Find:")
        let replaceLabel = label("Replace:")
        let findInputRow = row([findLabel, findField])
        let replaceInputRow = row([replaceLabel, replaceField])
        replaceRow.setViews([findInputRow, replaceInputRow], in: .leading)
        findLabel.widthAnchor.constraint(equalTo: replaceLabel.widthAnchor).isActive = true
        replaceRow.orientation = .vertical
        replaceRow.alignment = .leading
        replaceRow.spacing = 8
        for inputRow in [findInputRow, replaceInputRow] {
            inputRow.widthAnchor.constraint(equalTo: replaceRow.widthAnchor).isActive = true
        }
        for field in [findField, replaceField] {
            field.setContentHuggingPriority(.defaultLow, for: .horizontal)
            field.widthAnchor.constraint(greaterThanOrEqualToConstant: 240).isActive = true
        }
        findField.setAccessibilityLabel("Find")
        replaceField.setAccessibilityLabel("Replace")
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
        table.usesAlternatingRowBackgroundColors = false
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 120).isActive = true
        scroll.setContentHuggingPriority(.defaultLow, for: .vertical)

        summary.font = .systemFont(ofSize: 11)
        summary.textColor = .secondaryLabelColor

        let stack = NSStackView(views: [
            row([makePresetPopup()]),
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
        for view in stack.arrangedSubviews where view !== scroll {
            view.setContentHuggingPriority(.required, for: .vertical)
            view.setContentCompressionResistancePriority(.required, for: .vertical)
        }
        for view in [scroll, wildcardRow, replaceRow] {
            view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }

        // The preview takes extra height when the panel is resized.
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 560, height: 460))
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            stack.topAnchor.constraint(equalTo: container.topAnchor),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor),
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
        panel?.initialFirstResponder = wildcard ? specField : findField
        if wildcard, findField.currentEditor() != nil || replaceField.currentEditor() != nil {
            panel?.makeFirstResponder(specField)
        } else if !wildcard, specField.currentEditor() != nil {
            panel?.makeFirstResponder(findField)
        }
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

    // MARK: - Presets

    /// Loads settings into the controls (a preset or an earlier rename).
    func load(_ job: BatchRename) {
        switch job.mode {
        case .wildcard:
            modePopup.selectItem(at: 0)
            specField.stringValue = job.oldPattern.isEmpty ? job.newPattern : "\(job.oldPattern)/\(job.newPattern)"
        case .findReplace:
            modePopup.selectItem(at: 1)
            findField.stringValue = job.oldPattern
            replaceField.stringValue = job.newPattern
        case .regex:
            modePopup.selectItem(at: 2)
            findField.stringValue = job.oldPattern
            replaceField.stringValue = job.newPattern
        }
        caseSensitive.state = job.caseSensitive ? .on : .off
        ignoreExtension.state = job.ignoreExtension ? .on : .off
        applyAlways.state = job.applyEvenIfNoMatch ? .on : .off
        numberClashes.state = job.numberOnClash ? .on : .off
        capitalizationPopup.selectItem(at: BatchRename.Capitalization.allCases.firstIndex(of: job.capitalization) ?? 0)
        numbering.state = job.numberingStart == nil ? .off : .on
        if let start = job.numberingStart {
            startField.stringValue = job.numberingWidth > 0 ? String(format: "%0\(job.numberingWidth)d", start) : String(start)
        }
        stepField.stringValue = String(job.numberingStep)
        optionChanged()
    }

    private let presetPopup = NSPopUpButton(title: "Presets", target: nil, action: nil)

    /// The pull-down at the top of the dialog: saved presets, Save As, Delete
    /// and the last ten renames.
    func makePresetPopup() -> NSPopUpButton {
        presetPopup.pullsDown = true
        presetPopup.setContentHuggingPriority(.required, for: .horizontal)
        rebuildPresetMenu()
        return presetPopup
    }

    func rebuildPresetMenu() {
        let menu = presetPopup.menu ?? NSMenu()
        menu.removeAllItems()
        menu.addItem(NSMenuItem(title: "Presets", action: nil, keyEquivalent: ""))
        let presets = Preferences.shared.renamePresets
        for name in presets.keys.sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending }) {
            let item = NSMenuItem(title: name, action: #selector(loadPreset(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = name
            menu.addItem(item)
        }
        if !presets.isEmpty { menu.addItem(.separator()) }
        let save = NSMenuItem(title: "Save Preset As…", action: #selector(savePresetAs), keyEquivalent: "")
        save.target = self
        menu.addItem(save)
        if !presets.isEmpty {
            let delete = NSMenuItem(title: "Delete Preset", action: nil, keyEquivalent: "")
            let deleteMenu = NSMenu()
            for name in presets.keys.sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending }) {
                let item = NSMenuItem(title: name, action: #selector(deletePreset(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = name
                deleteMenu.addItem(item)
            }
            delete.submenu = deleteMenu
            menu.addItem(delete)
        }
        let history = Preferences.shared.renameHistory
        if !history.isEmpty {
            let last = NSMenuItem(title: "Last Renames", action: nil, keyEquivalent: "")
            let lastMenu = NSMenu()
            for (index, job) in history.enumerated() {
                let title = job.mode == .wildcard
                    ? (job.oldPattern.isEmpty ? job.newPattern : "\(job.oldPattern) → \(job.newPattern)")
                    : "\(job.oldPattern) → \(job.newPattern)"
                let item = NSMenuItem(title: title, action: #selector(loadHistory(_:)), keyEquivalent: "")
                item.target = self
                item.tag = index
                lastMenu.addItem(item)
            }
            last.submenu = lastMenu
            menu.addItem(last)
        }
        presetPopup.menu = menu
    }

    @objc private func loadPreset(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String, let job = Preferences.shared.renamePresets[name] else { return }
        load(job)
    }

    @objc private func loadHistory(_ sender: NSMenuItem) {
        let history = Preferences.shared.renameHistory
        guard sender.tag < history.count else { return }
        load(history[sender.tag])
    }

    @objc private func deletePreset(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        var presets = Preferences.shared.renamePresets
        presets[name] = nil
        Preferences.shared.renamePresets = presets
        rebuildPresetMenu()
    }

    @objc private func savePresetAs() {
        let alert = NSAlert()
        alert.messageText = "Save this rename as a preset"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.placeholderString = "Preset name"
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        guard Interaction.confirm(alert) else { return }
        savePreset(named: field.stringValue)
    }

    func savePreset(named name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        var presets = Preferences.shared.renamePresets
        presets[trimmed] = settings
        Preferences.shared.renamePresets = presets
        rebuildPresetMenu()
    }
}
