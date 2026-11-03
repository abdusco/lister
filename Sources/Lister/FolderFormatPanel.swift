import AppKit
import ListerCore

private final class FolderFormatWindow: NSPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        NSApp.activationPolicy() == .prohibited ? frameRect : super.constrainFrameRect(frameRect, to: screen)
    }

    override func cancelOperation(_ sender: Any?) { performClose(sender) }

    // ⌘J toggles the panel the way it opened it; ⌘W closes it.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command,
           let key = event.charactersIgnoringModifiers, key == "w" || key == "j" {
            performClose(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

/// Finder's Show View Options (⌘J) for Opus's folder format: changes apply to
/// the active pane at once, and the buttons save them for the folder, for all
/// folders, or go back to the default.
final class FolderFormatPanel: NSWindowController {
    private let activePane: () -> PaneView?
    let folderLabel = NSTextField(labelWithString: "")
    let pathLabel = NSTextField(labelWithString: "")
    private let sourceLabel = NSTextField(wrappingLabelWithString: "")
    let viewPopup = NSPopUpButton()
    let sortPopup = NSPopUpButton()
    let orderPopup = NSPopUpButton()
    let groupPopup = NSPopUpButton()
    let foldersGroup = NSButton(checkboxWithTitle: "Folders in their own group", target: nil, action: nil)
    private(set) var columnBoxes: [DetailsColumn: NSButton] = [:]
    let thumbnails = NSButton(checkboxWithTitle: "Show thumbnails", target: nil, action: nil)
    let includeSubfolders = NSButton(checkboxWithTitle: "Include sub-folders", target: nil, action: nil)
    let saveButton = NSButton(title: "Save for This Folder", target: nil, action: nil)
    let defaultButton = NSButton(title: "Use as Default…", target: nil, action: nil)
    let resetButton = NSButton(title: "Reset to Default", target: nil, action: nil)
    private var observers: [NSObjectProtocol] = []
    private var positioned = false

    static let columnChoices = DetailsColumn.allCases.filter { $0 != .name && $0 != .location }

    init(activePane: @escaping () -> PaneView?) {
        self.activePane = activePane
        let window = FolderFormatWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 560),
                                        styleMask: [.titled, .closable, .utilityWindow],
                                        backing: .buffered, defer: false)
        window.title = "Folder Format"
        // Keep even AppKit's transient ordering adjustments invisible in tests.
        if NSApp.activationPolicy() == .prohibited { window.alphaValue = 0 }
        window.isFloatingPanel = true
        // Self-test runs never activate the app, so the panel would never show.
        window.hidesOnDeactivate = Interaction.automaticAnswer == nil
        window.isReleasedWhenClosed = false
        super.init(window: window)
        buildContent()
        for name in [Notification.Name.paneFormatChanged, .paneDidNavigate, .paneDidActivate] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                guard let self, self.window?.isVisible == true else { return }
                self.refresh()
            })
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    func present(relativeTo parent: NSWindow?) {
        guard let window else { return }
        if window.isVisible {
            window.performClose(nil)
            return
        }
        refresh()
        if NSApp.activationPolicy() == .prohibited {
            window.setFrameOrigin(NSPoint(x: -20000, y: -20000))
            positioned = true
        } else if !positioned, let parent {
            window.setFrameTopLeftPoint(NSPoint(x: parent.frame.maxX - window.frame.width - 24, y: parent.frame.maxY - 60))
            if !NSScreen.screens.contains(where: { $0.visibleFrame.intersects(window.frame) }) { window.center() }
            positioned = true
        }
        if NSApp.activationPolicy() != .prohibited { showWindow(nil) }
        window.makeKeyAndOrderFront(nil)
        if NSApp.activationPolicy() == .prohibited { window.setFrameOrigin(NSPoint(x: -20000, y: -20000)) }
        window.makeFirstResponder(viewPopup)
    }

    func refresh() {
        guard let pane = activePane() else { return }
        let format = pane.currentFormat
        let url = pane.currentURL
        let path = (url.path as NSString).abbreviatingWithTildeInPath
        folderLabel.stringValue = url.path == "/" ? "/" : FileManager.default.displayName(atPath: url.path)
        pathLabel.stringValue = path
        folderLabel.toolTip = url.path
        pathLabel.toolTip = url.path
        viewPopup.selectItem(at: ViewMode.allCases.firstIndex(of: format.viewMode) ?? 0)
        sortPopup.selectItem(at: SortKey.allCases.firstIndex(of: format.sort.key) ?? 0)
        orderPopup.selectItem(at: format.sort.ascending ? 0 : 1)
        if let grouping = format.grouping {
            groupPopup.selectItem(at: (GroupKey.allCases.firstIndex(of: grouping.key) ?? 0) + 1)
        } else {
            groupPopup.selectItem(at: 0)
        }
        foldersGroup.state = format.grouping?.foldersOwnGroup == true ? .on : .off
        foldersGroup.isEnabled = format.grouping != nil
        thumbnails.state = pane.showsRowThumbnails ? .on : .off
        let visible = Set((format.columns ?? []).map(\.id))
        for (column, box) in columnBoxes { box.state = visible.contains(column.rawValue) ? .on : .off }
        var source = pane.formatSource?.summary ?? "Carried over from the previous folder"
        if pane.formatLocked { source += ". Format Lock is on, so folders keep this format." }
        sourceLabel.stringValue = source
        if case .saved(let path, _) = pane.formatSource, path == pane.currentURL.standardizedFileURL.path {
            includeSubfolders.state = Preferences.shared.savedFormats.entry(forPath: path)?.includeSubfolders == true ? .on : .off
        }
    }

    // MARK: Changes

    @objc func viewChanged(_ sender: Any?) {
        guard let pane = activePane() else { return }
        pane.setViewMode(ViewMode.allCases[max(0, viewPopup.indexOfSelectedItem)])
    }

    @objc func sortChanged(_ sender: Any?) {
        guard let pane = activePane() else { return }
        var order = pane.currentSortOrder
        order.key = SortKey.allCases[max(0, sortPopup.indexOfSelectedItem)]
        order.ascending = orderPopup.indexOfSelectedItem == 0
        pane.setSortOrder(order)
    }

    @objc func groupChanged(_ sender: Any?) {
        guard let pane = activePane() else { return }
        let index = groupPopup.indexOfSelectedItem
        if index <= 0 {
            pane.setGrouping(nil)
        } else {
            let key = GroupKey.allCases[index - 1]
            let own = sender as? NSButton === foldersGroup ? foldersGroup.state == .on : key != .size
            let ascending = pane.grouping?.key == key ? pane.grouping!.ascending : true
            pane.setGrouping(Grouping(key: key, ascending: ascending, foldersOwnGroup: own))
        }
    }

    @objc func thumbnailsChanged(_ sender: Any?) {
        activePane()?.setRowThumbnails(thumbnails.state == .on)
    }

    @objc func columnToggled(_ sender: NSButton) {
        guard let pane = activePane(), let raw = sender.identifier?.rawValue, let column = DetailsColumn(rawValue: raw) else { return }
        var layout = pane.currentFormat.columns ?? []
        if sender.state == .on {
            if !layout.contains(where: { $0.id == raw }) { layout.append(FormatColumn(id: raw, width: Double(column.width))) }
        } else {
            layout.removeAll { $0.id == raw }
        }
        pane.setColumnLayout(layout)
    }

    // MARK: Saving

    @objc func saveForFolder(_ sender: Any?) {
        guard let pane = activePane() else { return }
        pane.saveFormat(for: pane.currentURL, includeSubfolders: includeSubfolders.state == .on)
    }

    @objc func useAsDefault(_ sender: Any?) {
        guard let pane = activePane() else { return }
        let alert = NSAlert()
        alert.messageText = "Use this format for all folders?"
        alert.informativeText = "Folders with a saved or remembered format of their own keep it."
        let clear = NSButton(checkboxWithTitle: "Also forget the formats of other folders", target: nil, action: nil)
        alert.accessoryView = clear
        alert.addButton(withTitle: "Use as Default")
        alert.addButton(withTitle: "Cancel")
        guard Interaction.confirm(alert) else { return }
        pane.saveFormatAsDefault(clearOthers: clear.state == .on)
    }

    @objc func resetToDefault(_ sender: Any?) {
        activePane()?.resetFormat()
    }

    // MARK: Layout

    private func buildContent() {
        guard let content = window?.contentView else { return }
        folderLabel.font = .boldSystemFont(ofSize: 13)
        folderLabel.lineBreakMode = .byTruncatingTail
        pathLabel.font = .systemFont(ofSize: 11)
        pathLabel.textColor = .secondaryLabelColor
        // The middle of a path matters least: keep the root and the folder.
        pathLabel.lineBreakMode = .byTruncatingMiddle
        // Long names must truncate to the panel's width, not widen it.
        for field in [folderLabel, pathLabel] {
            field.usesSingleLineMode = true
            field.cell?.truncatesLastVisibleLine = true
            field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        sourceLabel.font = .systemFont(ofSize: 11)
        sourceLabel.textColor = .secondaryLabelColor

        viewPopup.addItems(withTitles: ViewMode.allCases.map(\.displayName))
        sortPopup.addItems(withTitles: SortKey.allCases.map(\.displayName))
        orderPopup.addItems(withTitles: ["Ascending", "Descending"])
        groupPopup.addItems(withTitles: ["None"] + GroupKey.allCases.map(\.displayName))
        for (control, action) in [(viewPopup, #selector(viewChanged(_:))), (sortPopup, #selector(sortChanged(_:))),
                                  (orderPopup, #selector(sortChanged(_:))), (groupPopup, #selector(groupChanged(_:))),
                                  (foldersGroup, #selector(groupChanged(_:))), (thumbnails, #selector(thumbnailsChanged(_:))),
                                  (saveButton, #selector(saveForFolder(_:))),
                                  (defaultButton, #selector(useAsDefault(_:))), (resetButton, #selector(resetToDefault(_:)))] as [(NSControl, Selector)] {
            control.target = self
            control.action = action
        }

        // Plain stacked rows: a first-baseline NSGridView let the pop-ups
        // overlap the path and each other.
        let titles = ["View:", "Sort by:", "Order:", "Group by:"].map(label)
        let popups = [viewPopup, sortPopup, orderPopup, groupPopup]
        var rows: [NSView] = zip(titles, popups).map { title, popup in
            let row = NSStackView(views: [title, popup])
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 8
            return row
        }
        let indent = NSView()
        indent.translatesAutoresizingMaskIntoConstraints = false
        let checkRow = NSStackView(views: [indent, foldersGroup])
        checkRow.orientation = .horizontal
        checkRow.spacing = 8
        rows.append(checkRow)
        let thumbnailsTitle = label("Rows:")
        let thumbnailsRow = NSStackView(views: [thumbnailsTitle, thumbnails])
        thumbnailsRow.orientation = .horizontal
        thumbnailsRow.alignment = .centerY
        thumbnailsRow.spacing = 8
        thumbnails.toolTip = "Pictures of file contents in the Details and List views"
        rows.append(thumbnailsRow)
        let grid = NSStackView(views: rows)
        grid.orientation = .vertical
        grid.alignment = .leading
        grid.spacing = 10
        for title in titles.dropFirst().map({ $0 as NSView }) + [indent, thumbnailsTitle] {
            title.widthAnchor.constraint(equalTo: titles[0].widthAnchor).isActive = true
        }

        let columns = NSStackView()
        columns.orientation = .vertical
        columns.alignment = .leading
        columns.spacing = 4
        columns.edgeInsets = NSEdgeInsets(top: 6, left: 8, bottom: 6, right: 8)
        for column in Self.columnChoices {
            let box = NSButton(checkboxWithTitle: column.title, target: self, action: #selector(columnToggled(_:)))
            box.identifier = NSUserInterfaceItemIdentifier(column.rawValue)
            columnBoxes[column] = box
            columns.addArrangedSubview(box)
        }
        let flipped = FlippedView()
        flipped.translatesAutoresizingMaskIntoConstraints = false
        columns.translatesAutoresizingMaskIntoConstraints = false
        flipped.addSubview(columns)
        NSLayoutConstraint.activate([
            columns.topAnchor.constraint(equalTo: flipped.topAnchor),
            columns.leadingAnchor.constraint(equalTo: flipped.leadingAnchor),
            columns.trailingAnchor.constraint(equalTo: flipped.trailingAnchor),
            columns.bottomAnchor.constraint(equalTo: flipped.bottomAnchor),
        ])
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.documentView = flipped
        flipped.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor).isActive = true
        let columnsTitle = label("Details columns:")

        let saveRow = NSStackView(views: [saveButton, includeSubfolders])
        saveRow.spacing = 10
        let otherRow = NSStackView(views: [defaultButton, resetButton])
        otherRow.spacing = 10

        for view in [folderLabel, pathLabel, grid, columnsTitle, scroll, sourceLabel, saveRow, otherRow] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
            view.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16).isActive = true
        }
        for view in [folderLabel, pathLabel, scroll, sourceLabel] as [NSView] {
            view.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16).isActive = true
        }
        NSLayoutConstraint.activate([
            folderLabel.topAnchor.constraint(equalTo: content.topAnchor, constant: 14),
            pathLabel.topAnchor.constraint(equalTo: folderLabel.bottomAnchor, constant: 2),
            grid.topAnchor.constraint(equalTo: pathLabel.bottomAnchor, constant: 12),
            columnsTitle.topAnchor.constraint(equalTo: grid.bottomAnchor, constant: 14),
            scroll.topAnchor.constraint(equalTo: columnsTitle.bottomAnchor, constant: 6),
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 190),
            sourceLabel.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 12),
            saveRow.topAnchor.constraint(equalTo: sourceLabel.bottomAnchor, constant: 12),
            otherRow.topAnchor.constraint(equalTo: saveRow.bottomAnchor, constant: 8),
            otherRow.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16),
        ])
        window?.autorecalculatesKeyViewLoop = false
        FormKeyLoop.install(in: content, order: [viewPopup, sortPopup, orderPopup, groupPopup, foldersGroup, thumbnails]
                            + Self.columnChoices.compactMap { columnBoxes[$0] }
                            + [saveButton, includeSubfolders, defaultButton, resetButton])
    }

    private func label(_ text: String) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.alignment = .right
        return field
    }
}
