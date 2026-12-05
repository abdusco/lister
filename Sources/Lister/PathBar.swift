import AppKit
import ListerCore

/// Breadcrumb path control. Navigation buttons live in the Lister toolbar.
///
/// This is Opus's "Path Bar" toolbar mode — always visible, click any segment to
/// jump, and the trailing empty area doubles as the place to drop a folder.
final class PathBar: ActivatingView, NSTextFieldDelegate {
    private let crumbStack = NSStackView()
    private let editor = NSTextField()
    private let suggestions = NSView()
    private let suggestionScroll = NSScrollView()
    private let suggestionStack = NSStackView()
    private var choices: [(title: String, path: String)] = []
    private var selectedChoice: Int?
    private var generation = 0
    private var editingPath = false
    private var problem: String?
    private var searching = false
    private var suggestionRelayoutPending = false
    private var choiceButtons: [(button: NSButton, title: NSTextField, path: NSTextField)] = []
    private var cachedParentDir: (path: String, names: [String])?
    var onFinishEditing: (() -> Void)?
    var onSaveLocation: (() -> Void)?

    var onNavigate: ((URL) -> Void)?
    /// The `coll://` path being shown in place of a folder path, if any.
    private(set) var shownCollection: String?

    private var currentURL: URL = PathUtil.normalize(URL(fileURLWithPath: NSHomeDirectory()))

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        let item = NSMenuItem(title: "Save Quick Location…", action: #selector(saveLocationFromMenu), keyEquivalent: "")
        item.target = self
        menu.addItem(item)
        return menu
    }

    @objc private func saveLocationFromMenu() { onSaveLocation?() }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        build()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        build()
    }

    private func build() {
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 30).isActive = true

        crumbStack.orientation = .horizontal
        crumbStack.alignment = .centerY
        crumbStack.spacing = 0
        crumbStack.translatesAutoresizingMaskIntoConstraints = false
        crumbStack.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let scroll = NSScrollView()
        scroll.hasHorizontalScroller = false
        scroll.hasVerticalScroller = false
        scroll.drawsBackground = false
        scroll.horizontalScrollElasticity = .automatic
        scroll.verticalScrollElasticity = .none
        scroll.translatesAutoresizingMaskIntoConstraints = false

        let clipContent = NSView()
        clipContent.translatesAutoresizingMaskIntoConstraints = false
        clipContent.addSubview(crumbStack)
        scroll.documentView = clipContent

        addSubview(scroll)
        editor.translatesAutoresizingMaskIntoConstraints = false
        editor.delegate = self
        editor.isHidden = true
        editor.placeholderString = "Go to folder"
        editor.setAccessibilityLabel("Go to folder")
        addSubview(editor)

        suggestionStack.orientation = .vertical
        suggestionStack.alignment = .leading
        suggestionStack.spacing = 1
        suggestionStack.edgeInsets = NSEdgeInsets(top: 6, left: 6, bottom: 6, right: 6)
        suggestions.wantsLayer = true
        suggestions.layer?.cornerRadius = 8
        suggestions.layer?.shadowOpacity = 0.25
        suggestions.layer?.shadowRadius = 8
        suggestions.layer?.shadowOffset = CGSize(width: 0, height: -3)
        suggestions.layer?.borderWidth = 1
        suggestions.layer?.borderColor = NSColor.separatorColor.cgColor
        suggestionScroll.drawsBackground = false
        suggestionScroll.hasVerticalScroller = true
        suggestionScroll.autohidesScrollers = true
        suggestionScroll.borderType = .noBorder
        suggestionScroll.documentView = suggestionStack
        suggestionScroll.autoresizingMask = [.width, .height]
        suggestions.addSubview(suggestionScroll)

        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            scroll.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),

            clipContent.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            clipContent.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            clipContent.heightAnchor.constraint(equalTo: scroll.contentView.heightAnchor),
            crumbStack.leadingAnchor.constraint(equalTo: clipContent.leadingAnchor),
            crumbStack.trailingAnchor.constraint(equalTo: clipContent.trailingAnchor),
            crumbStack.centerYAnchor.constraint(equalTo: clipContent.centerYAnchor),
            editor.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            editor.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            editor.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    func beginEditing(initial: String? = nil) {
        editingPath = true
        editor.isHidden = false
        editor.stringValue = initial ?? PathUtil.identity(currentURL)
        window?.makeFirstResponder(editor)
        if let fieldEditor = editor.currentEditor() {
            let length = (editor.stringValue as NSString).length
            fieldEditor.selectedRange = initial == nil ? NSRange(location: 0, length: length) : NSRange(location: length, length: 0)
        }
        if initial != nil { updateSuggestions() }
    }

    override func layout() {
        super.layout()
        guard editingPath, let content = suggestions.superview, !suggestionRelayoutPending else { return }
        let field = editor.convert(editor.bounds, to: content)
        let width = min(max(editor.bounds.width, 24), 560)
        let y = content.isFlipped ? field.maxY + 3 : field.minY - suggestions.frame.height - 3
        guard abs(suggestions.frame.minX - field.minX) > 0.5 || abs(suggestions.frame.minY - y) > 0.5 || abs(suggestions.frame.width - width) > 0.5 else { return }
        suggestionRelayoutPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.suggestionRelayoutPending = false
            if self.editingPath && self.suggestions.superview != nil { self.displayChoices() }
        }
    }

    private func finishEditing(restoreFocus: Bool = true) {
        generation += 1
        editingPath = false
        editor.isHidden = true
        editor.toolTip = nil
        problem = nil
        searching = false
        cachedParentDir = nil
        choiceButtons.removeAll(keepingCapacity: true)
        suggestions.removeFromSuperview()
        if restoreFocus { onFinishEditing?() }
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        if editingPath { finishEditing(restoreFocus: false) }
    }

    func controlTextDidChange(_ notification: Notification) { updateSuggestions() }

    private func displayChoices() {
        guard editingPath, let content = window?.contentView else { suggestions.removeFromSuperview(); return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            suggestions.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
            suggestions.layer?.borderColor = NSColor.separatorColor.cgColor
        }
        for view in suggestionStack.arrangedSubviews {
            suggestionStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        let width = min(max(editor.bounds.width, 24), 560)
        let rowWidth = width - 12
        if let problem {
            let label = NSTextField(labelWithString: problem)
            label.textColor = .systemRed
            label.lineBreakMode = .byTruncatingMiddle
            label.widthAnchor.constraint(equalToConstant: rowWidth).isActive = true
            suggestionStack.addArrangedSubview(label)
        }
        if choices.isEmpty && problem == nil {
            let label = NSTextField(labelWithString: searching ? "Searching…" : "No matching folders")
            label.textColor = .secondaryLabelColor
            label.font = .systemFont(ofSize: 12)
            label.widthAnchor.constraint(equalToConstant: rowWidth).isActive = true
            suggestionStack.addArrangedSubview(label)
        }
        let visibleCount = 8
        var group: String?
        choiceButtons.removeAll(keepingCapacity: true)
        var selectedButton: NSButton?
        for index in choices.indices {
            let choice = choices[index]
            let heading = choice.title.hasPrefix("Saved: ") ? "Quick Locations" : (choice.title.hasPrefix("Favourite: ") ? "Favourites" : nil)
            if let heading, heading != group {
                let label = NSTextField(labelWithString: heading)
                label.font = .systemFont(ofSize: 11, weight: .semibold)
                label.textColor = .secondaryLabelColor
                label.widthAnchor.constraint(equalToConstant: rowWidth).isActive = true
                suggestionStack.addArrangedSubview(label)
                group = heading
            }
            let button = NSButton(title: "", target: self, action: #selector(choiceClicked(_:)))
            button.tag = index
            button.isBordered = false
            button.refusesFirstResponder = true
            button.wantsLayer = true
            button.layer?.cornerRadius = 5
            button.layer?.backgroundColor = (selectedChoice == index ? NSColor.selectedContentBackgroundColor : NSColor.clear).cgColor
            button.translatesAutoresizingMaskIntoConstraints = false
            let titleText = choice.title.replacingOccurrences(of: "Saved: ", with: "").replacingOccurrences(of: "Favourite: ", with: "")
            let title = NSTextField(labelWithString: titleText)
            title.font = .systemFont(ofSize: 12, weight: .medium)
            let path = NSTextField(labelWithString: choice.path)
            path.font = .systemFont(ofSize: 11)
            path.textColor = selectedChoice == index ? .alternateSelectedControlTextColor : .secondaryLabelColor
            title.textColor = selectedChoice == index ? .alternateSelectedControlTextColor : .labelColor
            for label in [title, path] {
                label.lineBreakMode = .byTruncatingMiddle
                label.translatesAutoresizingMaskIntoConstraints = false
                button.addSubview(label)
            }
            NSLayoutConstraint.activate([
                button.widthAnchor.constraint(equalToConstant: rowWidth),
                button.heightAnchor.constraint(equalToConstant: 36),
                title.leadingAnchor.constraint(equalTo: button.leadingAnchor, constant: 8),
                title.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -8),
                title.topAnchor.constraint(equalTo: button.topAnchor, constant: 3),
                path.leadingAnchor.constraint(equalTo: title.leadingAnchor),
                path.trailingAnchor.constraint(equalTo: title.trailingAnchor),
                path.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 1),
            ])
            suggestionStack.addArrangedSubview(button)
            choiceButtons.append((button, title, path))
            if selectedChoice == index { selectedButton = button }
        }
        let count = min(visibleCount, choices.count)
        let totalHeight = CGFloat(choices.count * 37 + (group == nil ? 0 : (choices.contains { $0.title.hasPrefix("Saved: ") } && choices.contains { $0.title.hasPrefix("Favourite: ") } ? 40 : 20)) + 12)
        let height = count > 0 ? min(totalHeight, CGFloat(visibleCount * 37 + 32)) : 34
        let field = editor.convert(editor.bounds, to: content)
        let y = content.isFlipped ? field.maxY + 3 : field.minY - height - 3
        suggestions.frame = NSRect(x: field.minX, y: y, width: width, height: height)
        suggestionScroll.frame = suggestions.bounds
        suggestionStack.frame = NSRect(x: 0, y: 0, width: width, height: max(totalHeight, height))
        if suggestions.superview !== content { content.addSubview(suggestions, positioned: .above, relativeTo: nil) }
        suggestionStack.layoutSubtreeIfNeeded()
        if let selectedButton { suggestionStack.scrollToVisible(selectedButton.frame) }
        else { suggestionScroll.contentView.scroll(to: NSPoint(x: 0, y: max(0, suggestionStack.bounds.height - suggestionScroll.contentView.bounds.height))) }
        suggestionScroll.reflectScrolledClipView(suggestionScroll.contentView)
    }

    @objc private func choiceClicked(_ sender: NSButton) {
        guard choices.indices.contains(sender.tag) else { return }
        replaceEditorText(choices[sender.tag].path)
        commitPath()
    }

    private func replaceEditorText(_ text: String) {
        editor.stringValue = text
        if let fieldEditor = editor.currentEditor() {
            fieldEditor.string = text
            fieldEditor.selectedRange = NSRange(location: (text as NSString).length, length: 0)
        }
    }

    private func updateSuggestions() {
        generation += 1
        let request = generation
        let text = editor.stringValue
        selectedChoice = nil
        editor.toolTip = nil
        problem = nil
        choices = []
        searching = false
        if text.hasPrefix("@"), !text.dropFirst().contains("/") {
            let query = String(text.dropFirst())
            let savedLocations = Preferences.shared.quickGoLocations.filter {
                query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || ($0.alias?.localizedCaseInsensitiveContains(query) ?? false)
            }
            let saved = savedLocations.map { (title: "Saved: \($0.name)" + ($0.alias.map { " (@\($0))" } ?? ""), path: $0.path) }
            let favourites: [(title: String, path: String)] = Preferences.shared.quickGoShowsFavourites ? Preferences.shared.favourites.filter { $0.hasPrefix("/") }.compactMap { path in
                let name = Preferences.shared.favouriteNames[path] ?? (path as NSString).lastPathComponent
                return query.isEmpty || name.localizedCaseInsensitiveContains(query) ? (title: "Favourite: \(name)", path: path) : nil
            } : []
            choices = saved + favourites
            if !query.isEmpty {
                selectedChoice = savedLocations.firstIndex { $0.alias?.caseInsensitiveCompare(query) == .orderedSame }
                    ?? savedLocations.firstIndex { $0.name.caseInsensitiveCompare(query) == .orderedSame }
                    ?? favourites.firstIndex { String($0.title.dropFirst("Favourite: ".count)).caseInsensitiveCompare(query) == .orderedSame }.map { $0 + saved.count }
            }
            if selectedChoice == nil && choices.count == 1 { selectedChoice = 0 }
            displayChoices()
            return
        }
        guard !text.contains("://"), !text.isEmpty else { suggestions.removeFromSuperview(); return }
        let resolved = QuickGo.resolveAlias(text, locations: Preferences.shared.quickGoLocations) ?? text
        guard !resolved.hasPrefix("@") else { choices = []; displayChoices(); return }
        let expanded = (resolved as NSString).expandingTildeInPath
        let base = currentURL.isFileURL ? currentURL.path : NSHomeDirectory()
        let absolute = expanded.hasPrefix("/") ? expanded : (base as NSString).appendingPathComponent(expanded)
        let parent = text.hasSuffix("/") ? absolute : (absolute as NSString).deletingLastPathComponent
        let prefix = text.hasSuffix("/") ? "" : (absolute as NSString).lastPathComponent
        let showHidden = Preferences.shared.showHidden || prefix.hasPrefix(".")
        if let cached = cachedParentDir, cached.path == parent {
            applyDirectoryMatches(cached.names, parent: parent, prefix: prefix, showHidden: showHidden)
            return
        }
        searching = true
        // Keep the existing suggestions in place while a directory read is in
        // flight; shrinking it to a loading row on every keystroke flickers.
        if suggestions.superview == nil { displayChoices() }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let urls = (try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: parent), includingPropertiesForKeys: [.isDirectoryKey], options: [])) ?? []
            let dirNames = urls.compactMap { url -> String? in
                ((try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true) ? url.lastPathComponent : nil
            }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.editingPath, self.generation == request else { return }
                self.cachedParentDir = (parent, dirNames)
                self.applyDirectoryMatches(dirNames, parent: parent, prefix: prefix, showHidden: showHidden)
            }
        }
    }

    private func applyDirectoryMatches(_ dirNames: [String], parent: String, prefix: String, showHidden: Bool) {
        let matches: [(title: String, path: String)] = dirNames.lazy.filter { name in
            (showHidden || !name.hasPrefix(".")) && (prefix.isEmpty || name.range(of: prefix, options: [.anchored, .caseInsensitive]) != nil)
        }.prefix(50).map { (title: $0, path: (parent as NSString).appendingPathComponent($0) + "/") }
        choices = matches
        selectedChoice = prefix.isEmpty ? nil : matches.firstIndex { $0.title.caseInsensitiveCompare(prefix) == .orderedSame }
        if selectedChoice == nil && matches.count == 1 { selectedChoice = 0 }
        searching = false
        displayChoices()
    }

    private func updateChoiceHighlight(from old: Int?, to new: Int?) {
        if let old, choiceButtons.indices.contains(old) {
            let entry = choiceButtons[old]
            entry.button.layer?.backgroundColor = NSColor.clear.cgColor
            entry.title.textColor = .labelColor
            entry.path.textColor = .secondaryLabelColor
        }
        if let new, choiceButtons.indices.contains(new) {
            let entry = choiceButtons[new]
            entry.button.layer?.backgroundColor = NSColor.selectedContentBackgroundColor.cgColor
            entry.title.textColor = .alternateSelectedControlTextColor
            entry.path.textColor = .alternateSelectedControlTextColor
            suggestionStack.scrollToVisible(entry.button.frame)
            suggestionScroll.reflectScrolledClipView(suggestionScroll.contentView)
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.cancelOperation(_:)):
            finishEditing(); return true
        case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveUp(_:)):
            guard !choices.isEmpty else { return true }
            let delta = selector == #selector(NSResponder.moveDown(_:)) ? 1 : -1
            let previous = selectedChoice
            let next = min(max((selectedChoice ?? (delta > 0 ? -1 : choices.count)) + delta, 0), choices.count - 1)
            selectedChoice = next
            if choiceButtons.count == choices.count {
                updateChoiceHighlight(from: previous, to: next)
            } else {
                displayChoices()
            }
            return true
        case #selector(NSResponder.insertTab(_:)):
            if let index = selectedChoice, choices.indices.contains(index) { replaceEditorText(choices[index].path) }
            else if choices.count == 1 { replaceEditorText(choices[0].path) }
            updateSuggestions(); return true
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
            if let index = selectedChoice, choices.indices.contains(index) { replaceEditorText(choices[index].path) }
            commitPath(); return true
        default: return false
        }
    }

    private func commitPath() {
        let raw = editor.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        if raw.contains("://") {
            finishEditing(); onNavigate?(PathUtil.normalize(path: raw)); return
        }
        guard let resolved = raw.hasPrefix("@") ? QuickGo.resolveAlias(raw, locations: Preferences.shared.quickGoLocations) : raw else {
            problem = "Unknown alias"; choices = []; displayChoices(); NSSound.beep(); return
        }
        let expanded = (resolved as NSString).expandingTildeInPath
        let base = currentURL.isFileURL ? currentURL.path : NSHomeDirectory()
        let path = expanded.hasPrefix("/") ? expanded : (base as NSString).appendingPathComponent(expanded)
        let request = generation
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var isDirectory: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
            let destination = isDirectory.boolValue ? path : (path as NSString).deletingLastPathComponent
            DispatchQueue.main.async { [weak self] in
                guard let self, self.editingPath, self.generation == request else { return }
                guard exists else { self.problem = "Folder not found: \(path)"; self.choices = []; self.displayChoices(); NSSound.beep(); return }
                self.finishEditing(); self.onNavigate?(URL(fileURLWithPath: destination))
            }
        }
    }

    var quickGoEditingForTesting: Bool { editingPath }
    var quickGoFocusedForTesting: Bool { window?.firstResponder === editor.currentEditor() }
    var quickGoTextForTesting: String { editor.stringValue }
    var quickGoChoicesForTesting: [String] { choices.map(\.path) }
    var quickGoSelectedPathForTesting: String? { selectedChoice.flatMap { choices.indices.contains($0) ? choices[$0].path : nil } }
    var quickGoProblemForTesting: String? { problem }
    var quickGoPanelVisibleForTesting: Bool { suggestions.superview != nil }
    var quickGoPanelAlignedForTesting: Bool {
        guard let content = suggestions.superview else { return false }
        let field = editor.convert(editor.bounds, to: content)
        let y = content.isFlipped ? field.maxY + 3 : field.minY - suggestions.frame.height - 3
        return abs(suggestions.frame.minX - field.minX) < 1 && abs(suggestions.frame.minY - y) < 1 && suggestions.frame.width <= field.width + 1
    }
    var quickGoSelectionVisibleForTesting: Bool {
        guard let index = selectedChoice,
              let button = suggestionStack.arrangedSubviews.compactMap({ $0 as? NSButton }).first(where: { $0.tag == index }) else { return false }
        return suggestionScroll.documentVisibleRect.intersects(button.frame)
    }
    func quickGoSnapshotForTesting(to path: String) {
        suggestionStack.layoutSubtreeIfNeeded()
        guard let rep = suggestionStack.bitmapImageRepForCachingDisplay(in: suggestionStack.bounds) else { return }
        suggestionStack.cacheDisplay(in: suggestionStack.bounds, to: rep)
        if let data = rep.representation(using: .png, properties: [:]) { try? data.write(to: URL(fileURLWithPath: path)) }
    }
    func quickGoSetTextForTesting(_ text: String) { replaceEditorText(text); updateSuggestions() }
    func quickGoCommandForTesting(_ selector: Selector) {
        guard let textView = editor.currentEditor() as? NSTextView else { return }
        _ = control(editor, textView: textView, doCommandBy: selector)
    }

    /// Shows a results collection instead of a folder path, as Opus does with
    /// `coll://Find Results/`.
    func showCollection(name: String, detail: String) {
        shownCollection = "coll://\(name)/"
        for view in crumbStack.arrangedSubviews {
            crumbStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        let icon = NSImageView(image: NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "Search results")!)
        icon.contentTintColor = .controlAccentColor
        let path = NSTextField(labelWithString: "coll://\(name)/")
        path.font = .systemFont(ofSize: 12, weight: .semibold)
        path.textColor = .controlAccentColor
        let extra = NSTextField(labelWithString: detail)
        extra.font = .systemFont(ofSize: 11)
        extra.textColor = .secondaryLabelColor
        extra.lineBreakMode = .byTruncatingMiddle
        crumbStack.spacing = 6
        for view in [icon, path, extra] { crumbStack.addArrangedSubview(view) }
    }

    /// Rebuilds the breadcrumbs for a new location.
    func update(url: URL) {
        let standardized = url.standardizedFileURL
        if shownCollection == nil, standardized == currentURL, !crumbStack.arrangedSubviews.isEmpty { return }
        shownCollection = nil
        crumbStack.spacing = 0
        currentURL = standardized

        for view in crumbStack.arrangedSubviews {
            crumbStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        let components = PathUtil.breadcrumbs(for: currentURL)
        for (index, component) in components.enumerated() {
            if index > 0 {
                let separator = NSTextField(labelWithString: "›")
                separator.textColor = .tertiaryLabelColor
                separator.font = .systemFont(ofSize: 11)
                crumbStack.addArrangedSubview(separator)
            }

            let button = NSButton(title: component.title, target: self, action: #selector(crumbClicked(_:)))
            button.bezelStyle = .recessed
            button.isBordered = false
            button.font = .systemFont(ofSize: 12, weight: index == components.count - 1 ? .semibold : .regular)
            button.lineBreakMode = .byTruncatingMiddle
            button.attributedTitle = NSAttributedString(
                string: component.title,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 12, weight: index == components.count - 1 ? .semibold : .regular),
                    .foregroundColor: index == components.count - 1 ? NSColor.labelColor : NSColor.secondaryLabelColor,
                ])
            button.sizeToFit()
            button.identifier = NSUserInterfaceItemIdentifier(PathUtil.identity(component.url))
            button.translatesAutoresizingMaskIntoConstraints = false
            crumbStack.addArrangedSubview(button)
        }

        // Scroll so the deepest (current) folder is visible, like Finder.
        DispatchQueue.main.async { [weak self] in
            guard let self, let last = self.crumbStack.arrangedSubviews.last else { return }
            self.crumbStack.scrollToVisible(last.frame)
        }
    }

    /// Test hook: the breadcrumb titles, root first.
    var crumbTitles: [String] { crumbStack.arrangedSubviews.compactMap { ($0 as? NSButton)?.title } }

    @objc private func crumbClicked(_ sender: NSButton) {
        guard let path = sender.identifier?.rawValue else { return }
        onNavigate?(PathUtil.normalize(path: path))
    }

    func dropLocation(at point: NSPoint) -> FileDropLocation? {
        guard shownCollection == nil else { return nil }
        for case let button as NSButton in crumbStack.arrangedSubviews {
            if button.bounds.contains(button.convert(point, from: nil)), let path = button.identifier?.rawValue {
                return FileDropLocation(url: PathUtil.normalize(path: path), rect: convert(button.bounds, from: button),
                                        highlight: .row)
            }
        }
        return FileDropLocation(url: currentURL, rect: bounds)
    }

    func dropLocation(for url: URL) -> FileDropLocation? {
        for case let button as NSButton in crumbStack.arrangedSubviews
        where button.identifier?.rawValue == PathUtil.identity(url) {
            return FileDropLocation(url: url, rect: convert(button.bounds, from: button), highlight: .row)
        }
        return nil
    }

}
