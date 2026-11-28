import AppKit
import ListerCore
import ServiceManagement

/// The Settings window closes with ⌘W and Esc, like any Mac settings window.
/// Esc is only seen when nothing else wanted it, so it still cancels key
/// recording and clears a search field first.
final class SettingsWindow: NSWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        NSApp.activationPolicy() == .prohibited ? frameRect : super.constrainFrameRect(frameRect, to: screen)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if flags == .command, event.charactersIgnoringModifiers == "w" {
            performClose(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) { performClose(sender) }
}

/// The Settings window: Opus's Preferences, cut down to the pages that have
/// something behind them here. See `docs/settings-survey.md` for what Opus has
/// and what was left out.
///
/// Settings are written straight to `UserDefaults` as they change, so there is
/// no Apply or OK: changes are pushed into every open window immediately, as on
/// the Opus pages that carry the auto-apply mark.
final class PreferencesWindow: NSWindowController {
    private static var shared: PreferencesWindow?

    static let tabs: [(id: String, title: String, symbol: String)] = [
        ("general", "General", "gearshape"),
        ("viewer", "Viewer", "sidebar.right"),
        ("system", "System", "macwindow"),
        ("favourites", "Favourites", "star"),
        ("saved", "Saved", "tray.full"),
        ("workspaces", "Workspaces", "rectangle.split.2x1"),
        ("labels", "Labels", "paintpalette"),
        ("scripts", "Scripts", "curlybraces"),
        ("hotkeys", "Hotkeys", "keyboard"),
        ("toolbars", "Toolbars", "menubar.rectangle"),
    ]

    private let sidebar = NSTableView()
    private let scroll = NSScrollView(frame: NSRect(x: 201, y: 0, width: 739, height: 700))
    private var pages: [NSViewController] = []
    private var pageIndex = 0
    private var pageConstraints: [NSLayoutConstraint] = []

    /// Opens Settings, optionally on a page (`Prefs PAGE=` in Opus).
    static func present(page: String? = nil) {
        let controller = shared ?? PreferencesWindow()
        shared = controller
        if let page, let index = tabs.firstIndex(where: { $0.id == page.lowercased() }) {
            controller.selectPage(index)
        }
        controller.window?.makeKeyAndOrderFront(nil)
        if NSApp.activationPolicy() == .prohibited { controller.window?.setFrameOrigin(NSPoint(x: -20000, y: -20000)) }
        if NSApp.activationPolicy() != .prohibited { NSApp.activate(ignoringOtherApps: true) }
    }

    static var current: PreferencesWindow? { shared }

    var selectedPage: String { Self.tabs[pageIndex].id }

    var hasVisibleSidebarAndPage: Bool {
        return (sidebar.enclosingScrollView?.frame.width ?? 0) >= 150 && scroll.frame.width >= 700
    }

    var sidebarLabelsFit: Bool {
        sidebar.layoutSubtreeIfNeeded()
        return Self.tabs.indices.allSatisfy { row in
            guard let cell = sidebar.view(atColumn: 0, row: row, makeIfNecessary: true) as? NSTableCellView,
                  let label = cell.textField else { return false }
            cell.layoutSubtreeIfNeeded()
            return label.frame.width >= label.attributedStringValue.size().width
                && cell.bounds.contains(label.frame)
        }
    }

    func viewController(for page: String) -> NSViewController? {
        guard let index = Self.tabs.firstIndex(where: { $0.id == page }) else { return nil }
        return pages[index]
    }

    init() {
        for tab in Self.tabs {
            let controller: NSViewController
            switch tab.id {
            case "general": controller = GeneralSettingsViewController()
            case "viewer": controller = ViewerSettingsViewController()
            case "system": controller = SystemSettingsViewController()
            case "favourites": controller = FavouritesSettingsViewController()
            case "saved": controller = SavedSettingsViewController()
            case "workspaces": controller = WorkspaceSettingsViewController()
            case "labels": controller = LabelsSettingsViewController()
            case "scripts": controller = ScriptSettingsViewController()
            case "toolbars": controller = ToolbarsSettingsViewController()
            default: controller = HotkeysViewController()
            }
            controller.title = tab.title
            pages.append(controller)
        }
        let window = SettingsWindow(contentRect: NSRect(x: 0, y: 0, width: 940, height: 700),
                                    styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                    backing: .buffered, defer: false)
        window.title = "Settings"
        // The window server can briefly reposition an ordered test window.
        if NSApp.activationPolicy() == .prohibited { window.alphaValue = 0 }
        window.contentMinSize = NSSize(width: 940, height: 700)
        window.autorecalculatesKeyViewLoop = false
        super.init(window: window)
        let rootController = NSViewController()
        rootController.view = NSView(frame: NSRect(x: 0, y: 0, width: 940, height: 700))
        for page in pages { rootController.addChild(page) }
        window.contentViewController = rootController
        window.setContentSize(NSSize(width: 940, height: 700))
        let sidebarScroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 200, height: 700))
        sidebarScroll.translatesAutoresizingMaskIntoConstraints = false
        sidebarScroll.hasVerticalScroller = true
        sidebarScroll.drawsBackground = false
        sidebar.style = .sourceList
        sidebar.headerView = nil
        sidebar.rowHeight = 30
        let categoryColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("page"))
        categoryColumn.width = 200
        categoryColumn.resizingMask = .autoresizingMask
        sidebar.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        sidebar.addTableColumn(categoryColumn)
        sidebar.delegate = self
        sidebar.dataSource = self
        sidebar.setAccessibilityLabel("Settings categories")
        sidebarScroll.documentView = sidebar
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        let divider = NSBox(frame: NSRect(x: 200, y: 0, width: 1, height: 700))
        divider.boxType = .separator
        divider.translatesAutoresizingMaskIntoConstraints = false
        window.contentView?.addSubview(sidebarScroll)
        window.contentView?.addSubview(divider)
        window.contentView?.addSubview(scroll)
        let root = rootController.view
        NSLayoutConstraint.activate([
            root.widthAnchor.constraint(greaterThanOrEqualToConstant: 940),
            root.heightAnchor.constraint(greaterThanOrEqualToConstant: 700),
            sidebarScroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            sidebarScroll.topAnchor.constraint(equalTo: root.topAnchor),
            sidebarScroll.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            sidebarScroll.widthAnchor.constraint(equalToConstant: 200),
            divider.leadingAnchor.constraint(equalTo: sidebarScroll.trailingAnchor),
            divider.widthAnchor.constraint(equalToConstant: 1),
            divider.topAnchor.constraint(equalTo: root.topAnchor),
            divider.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: divider.trailingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: root.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        root.layoutSubtreeIfNeeded()
        selectPage(0)
        window.center()
        // Ordinary self-tests are non-activating and keep every test window off-screen.
        if NSApp.activationPolicy() == .prohibited { window.setFrameOrigin(NSPoint(x: -20000, y: -20000)) }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func selectPage(_ index: Int) {
        guard pages.indices.contains(index) else { return }
        pageIndex = index
        sidebar.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        let page = pages[index]
        let view = page.view
        NSLayoutConstraint.deactivate(pageConstraints)
        view.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = view
        pageConstraints = [
            view.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
            view.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            view.heightAnchor.constraint(greaterThanOrEqualTo: scroll.contentView.heightAnchor),
            view.heightAnchor.constraint(greaterThanOrEqualToConstant: page.preferredContentSize.height),
        ]
        let preferredHeight = view.heightAnchor.constraint(equalToConstant: page.preferredContentSize.height)
        preferredHeight.priority = .defaultLow
        pageConstraints.append(preferredHeight)
        NSLayoutConstraint.activate(pageConstraints)
        window?.contentView?.layoutSubtreeIfNeeded()
        scroll.contentView.scroll(to: NSPoint(x: 0, y: max(0, view.frame.height - scroll.contentSize.height)))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    /// Pushes changed preferences into every open window so nothing needs a relaunch.
    static func pushToWindows() {
        let preferences = Preferences.shared
        for window in NSApp.windows {
            guard let controller = window.windowController as? MainWindowController else { continue }
            controller.toggleSidebarIfNeeded(preferences)
            controller.viewerPreferencesChanged()
            for pane in controller.allPanes() { pane.syncPreferences() }
        }
    }
}

extension PreferencesWindow: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int { Self.tabs.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let tab = Self.tabs[row]
        let cell = NSTableCellView()
        let image = NSImageView(image: NSImage(systemSymbolName: tab.symbol, accessibilityDescription: tab.title) ?? NSImage())
        let label = NSTextField(labelWithString: tab.title)
        label.usesSingleLineMode = true
        label.lineBreakMode = .byTruncatingTail
        image.translatesAutoresizingMaskIntoConstraints = false
        label.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(image)
        cell.addSubview(label)
        cell.imageView = image
        cell.textField = label
        NSLayoutConstraint.activate([
            image.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 8),
            image.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            image.widthAnchor.constraint(equalToConstant: 20),
            image.heightAnchor.constraint(equalToConstant: 20),
            label.leadingAnchor.constraint(equalTo: image.trailingAnchor, constant: 8),
            label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -8),
        ])
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = sidebar.selectedRow
        if row >= 0 && row != pageIndex { selectPage(row) }
    }
}

// MARK: - Layout helpers

/// The border round a list and its footer bar. Drawn rather than set on the
/// layer so the colour follows light and dark mode.
final class ListFrameView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.controlBackgroundColor.setFill()
        bounds.fill()
        NSColor.separatorColor.setStroke()
        let path = NSBezierPath(rect: bounds.insetBy(dx: 0.5, dy: 0.5))
        path.lineWidth = 1
        path.stroke()
    }
}

enum SettingsLayout {
    /// A glyph button for a list's footer bar: `+`, `−` or an SF Symbol.
    static func footerButton(_ glyph: String, _ label: String, target: AnyObject?, action: Selector?) -> NSButton {
        let image: NSImage?
        switch glyph {
        case "+": image = NSImage(named: NSImage.addTemplateName)
        case "-": image = NSImage(named: NSImage.removeTemplateName)
        default: image = NSImage(systemSymbolName: glyph, accessibilityDescription: label)
        }
        let button = NSButton(image: image ?? NSImage(), target: target, action: action)
        button.isBordered = false
        button.bezelStyle = .smallSquare
        button.imagePosition = .imageOnly
        button.toolTip = label
        button.setAccessibilityLabel(label)
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([button.widthAnchor.constraint(equalToConstant: 26),
                                     button.heightAnchor.constraint(equalToConstant: 22)])
        return button
    }

    /// A list with the macOS +/− bar joined to its bottom edge, as in System
    /// Settings: one border round both, with dividers between the buttons.
    static func listWithFooter(_ scroll: NSScrollView, buttons: [NSButton]) -> NSView {
        scroll.borderType = .noBorder
        (scroll.documentView as? NSTableView)?.style = .fullWidth
        scroll.translatesAutoresizingMaskIntoConstraints = false
        let bar = NSStackView()
        bar.orientation = .horizontal
        bar.spacing = 0
        bar.edgeInsets = NSEdgeInsets(top: 0, left: 2, bottom: 0, right: 2)
        for (index, button) in buttons.enumerated() {
            if index > 0 {
                let divider = NSBox()
                divider.boxType = .separator
                divider.translatesAutoresizingMaskIntoConstraints = false
                divider.heightAnchor.constraint(equalToConstant: 14).isActive = true
                bar.addArrangedSubview(divider)
            }
            bar.addArrangedSubview(button)
        }
        bar.translatesAutoresizingMaskIntoConstraints = false
        let line = NSBox()
        line.boxType = .separator
        line.translatesAutoresizingMaskIntoConstraints = false
        let container = ListFrameView()
        container.translatesAutoresizingMaskIntoConstraints = false
        for view in [scroll, line, bar] { container.addSubview(view) }
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: container.topAnchor, constant: 1),
            scroll.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 1),
            scroll.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -1),
            line.topAnchor.constraint(equalTo: scroll.bottomAnchor),
            line.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 1),
            line.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -1),
            bar.topAnchor.constraint(equalTo: line.bottomAnchor),
            bar.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 1),
            bar.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -1),
            bar.heightAnchor.constraint(equalToConstant: 22),
        ])
        return container
    }

    /// Enables a footer's buttons for the current selection: remove needs a
    /// selection, up and down need room to move.
    static func updateFooter(remove: NSButton?, up: NSButton? = nil, down: NSButton? = nil,
                             selection: IndexSet, count: Int) {
        remove?.isEnabled = !selection.isEmpty
        up?.isEnabled = (selection.first ?? 0) > 0
        down?.isEnabled = !selection.isEmpty && (selection.last ?? count) < count - 1
    }

    static func header(_ title: String) -> NSTextField {
        let label = NSTextField(labelWithString: title)
        label.font = .boldSystemFont(ofSize: 13)
        return label
    }

    static func note(_ text: String) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: 11)
        label.textColor = .secondaryLabelColor
        return label
    }

    /// A page: the views stacked from the top with equal side padding, the width
    /// following the window.
    static func page(_ views: [NSView], size: NSSize) -> NSView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        for (index, view) in views.enumerated() where index > 0 {
            if let label = view as? NSTextField, label.font == .boldSystemFont(ofSize: 13) {
                stack.setCustomSpacing(18, after: views[index - 1])
            }
        }
        let root = NSView(frame: NSRect(origin: .zero, size: size))
        root.addSubview(stack)
        let margin: CGFloat = 20
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: margin),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: margin),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -margin),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: root.bottomAnchor, constant: -margin),
        ])
        for view in views where view is NSScrollView || view is NSStackView && view !== stack {
            view.trailingAnchor.constraint(equalTo: stack.trailingAnchor).isActive = true
        }
        FormKeyLoop.install(in: root)
        return root
    }
}

// MARK: - General

final class GeneralSettingsViewController: NSViewController {
    private let showHidden = NSButton(checkboxWithTitle: "Show hidden files", target: nil, action: nil)
    private let foldersFirst = NSButton(checkboxWithTitle: "Folders before files", target: nil, action: nil)
    private let caseSensitive = NSButton(checkboxWithTitle: "Case-sensitive sorting", target: nil, action: nil)
    private let folderSizes = NSButton(checkboxWithTitle: "Show folder sizes", target: nil, action: nil)
    private let expandable = NSButton(checkboxWithTitle: "Expandable folders", target: nil, action: nil)
    private let confirmDelete = NSButton(checkboxWithTitle: "Ask before deleting permanently", target: nil, action: nil)
    private let serverCommands = NSButton(checkboxWithTitle: "Use server commands for SFTP folders", target: nil, action: nil)
    private let checkboxExit = NSPopUpButton()
    private let checkboxExitLabel = NSTextField(labelWithString: "When turned off:")
    private let renameSelection = NSPopUpButton()
    private let renameSelectionLabel = NSTextField(labelWithString: "Default selection:")
    private let renameRetain = NSButton(checkboxWithTitle: "Keep cursor position", target: nil, action: nil)
    private let graphsSeparate = NSButton(checkboxWithTitle: "Separate file and folder size scales", target: nil, action: nil)
    private let graphsBehindSize = NSButton(checkboxWithTitle: "Show graphs behind the Size column", target: nil, action: nil)
    private let arrowsWrap = NSButton(checkboxWithTitle: "Arrow keys wrap between rows", target: nil, action: nil)
    private let listThumbnails = NSButton(checkboxWithTitle: "Show thumbnails in Details and List", target: nil, action: nil)

    override func loadView() {
        let controls = [showHidden, foldersFirst, caseSensitive, folderSizes, expandable, confirmDelete, serverCommands, renameRetain,
                        graphsSeparate, graphsBehindSize, arrowsWrap, listThumbnails]
        for control in controls {
            control.target = self
            control.action = #selector(apply)
        }
        renameSelection.addItems(withTitles: InlineRenameSelection.allCases.map(\.title))
        renameSelection.target = self
        renameSelection.action = #selector(apply)
        let renameRow = NSStackView(views: [renameSelectionLabel, renameSelection])
        renameRow.orientation = .horizontal
        renameRow.alignment = .firstBaseline
        renameRow.spacing = 8
        renameRetain.toolTip = "Keep the cursor offset when moving to the next or previous file during inline rename."
        let renaming = NSStackView(views: [renameRow, renameRetain])
        renaming.orientation = .vertical
        renaming.alignment = .leading
        renaming.spacing = 6
        checkboxExit.addItems(withTitles: CheckboxModeExit.allCases.map(\.title))
        checkboxExit.target = self
        checkboxExit.action = #selector(apply)
        let checkboxRow = NSStackView(views: [checkboxExitLabel, checkboxExit])
        checkboxRow.orientation = .horizontal
        checkboxRow.alignment = .firstBaseline
        checkboxRow.spacing = 8
        expandable.toolTip = "Open folders in place inside the Details view."
        graphsSeparate.toolTip = "Scale relative size bars for files and folders independently."
        let listing = NSStackView(views: [showHidden, foldersFirst, caseSensitive, folderSizes, expandable,
                                          graphsSeparate, graphsBehindSize])
        listing.orientation = .vertical
        listing.alignment = .leading
        listing.spacing = 6
        let serverNote = SettingsLayout.note("Deletes and copies whole folders with rm -rf and cp -Rp on the server. Faster, but runs commands through your SSH login. Off: item by item over SFTP.")
        serverNote.preferredMaxLayoutWidth = 460
        let operations = NSStackView(views: [confirmDelete])
        operations.orientation = .vertical
        operations.alignment = .leading
        let servers = NSStackView(views: [serverCommands, serverNote])
        servers.orientation = .vertical
        servers.alignment = .leading
        servers.spacing = 4
        let arrowsNote = SettingsLayout.note("In the Icons and Thumbnails views, Left and Right go on to the previous or next row instead of stopping at its edge.")
        arrowsNote.preferredMaxLayoutWidth = 460
        let thumbnailsNote = SettingsLayout.note("Replaces the small icon of photos, videos, PDFs and similar files with a picture of their contents. Files on network volumes and servers keep their icon.")
        thumbnailsNote.preferredMaxLayoutWidth = 460
        let grid = NSStackView(views: [arrowsWrap, arrowsNote, listThumbnails, thumbnailsNote])
        grid.orientation = .vertical
        grid.alignment = .leading
        grid.spacing = 4
        let size = NSSize(width: 520, height: 620)
        let page = SettingsLayout.page([SettingsLayout.header("File Displays"), listing,
                                        SettingsLayout.header("Icons and Thumbnails"), grid,
                                        SettingsLayout.header("Checkbox Mode"), checkboxRow,
                                        SettingsLayout.header("Inline Rename"), renaming,
                                        SettingsLayout.header("File Operations"), operations,
                                        SettingsLayout.header("Servers"), servers,
                                        SettingsLayout.note("Changes apply to every open window straight away.")],
                                       size: size)
        view = page
        preferredContentSize = size
        reload()
    }

    override func viewWillAppear() { reload() }

    private func reload() {
        let preferences = Preferences.shared
        showHidden.state = preferences.showHidden ? .on : .off
        foldersFirst.state = preferences.foldersFirst ? .on : .off
        caseSensitive.state = preferences.caseSensitiveSort ? .on : .off
        folderSizes.state = preferences.calculateFolderSizes ? .on : .off
        expandable.state = preferences.expandableFolders ? .on : .off
        confirmDelete.state = preferences.confirmDelete ? .on : .off
        serverCommands.state = preferences.serverCommands ? .on : .off
        checkboxExit.selectItem(at: CheckboxModeExit.allCases.firstIndex(of: preferences.checkboxModeExit) ?? 1)
        renameSelection.selectItem(at: InlineRenameSelection.allCases.firstIndex(of: preferences.inlineRenameSelection) ?? 0)
        renameRetain.state = preferences.inlineRenameRetainCursor ? .on : .off
        graphsSeparate.state = preferences.graphsSeparateFilesFolders ? .on : .off
        graphsBehindSize.state = preferences.sizeGraphsBehindSize ? .on : .off
        arrowsWrap.state = preferences.iconArrowsWrap ? .on : .off
        listThumbnails.state = preferences.listThumbnails ? .on : .off
    }

    @objc private func apply() {
        let preferences = Preferences.shared
        preferences.showHidden = showHidden.state == .on
        preferences.foldersFirst = foldersFirst.state == .on
        preferences.caseSensitiveSort = caseSensitive.state == .on
        preferences.calculateFolderSizes = folderSizes.state == .on
        preferences.expandableFolders = expandable.state == .on
        preferences.confirmDelete = confirmDelete.state == .on
        preferences.serverCommands = serverCommands.state == .on
        preferences.checkboxModeExit = CheckboxModeExit.allCases[max(0, checkboxExit.indexOfSelectedItem)]
        preferences.inlineRenameSelection = InlineRenameSelection.allCases[max(0, renameSelection.indexOfSelectedItem)]
        preferences.inlineRenameRetainCursor = renameRetain.state == .on
        preferences.graphsSeparateFilesFolders = graphsSeparate.state == .on
        preferences.sizeGraphsBehindSize = graphsBehindSize.state == .on
        preferences.iconArrowsWrap = arrowsWrap.state == .on
        preferences.listThumbnails = listThumbnails.state == .on
        PreferencesWindow.pushToWindows()
    }

    /// Test hook: flips a control as a click would.
    func click(_ name: String) {
        let box: NSButton? = ["hidden": showHidden, "expandable": expandable, "confirm": confirmDelete, "serverCommands": serverCommands,
                              "foldersFirst": foldersFirst, "caseSensitive": caseSensitive,
                              "folderSizes": folderSizes, "graphsSeparate": graphsSeparate,
                              "graphsBehindSize": graphsBehindSize, "arrowsWrap": arrowsWrap][name]
        guard let box else { return }
        _ = view
        box.state = box.state == .on ? .off : .on
        apply()
    }
}

// MARK: - Viewer

/// The viewer pane: how large its text is, whether the info strip shows, and
/// whether plain text uses the text view.
final class ViewerSettingsViewController: NSViewController {
    private let textSize = NSPopUpButton()
    private let textSizeLabel = NSTextField(labelWithString: "Text size:")
    private let showInfo = NSButton(checkboxWithTitle: "Show the file info strip", target: nil, action: nil)
    private let plainText = NSButton(checkboxWithTitle: "Show plain text files as text", target: nil, action: nil)

    override func loadView() {
        textSize.addItems(withTitles: Preferences.viewerTextSizes.map { "\(Int($0)) pt" })
        for control in [textSize, showInfo, plainText] as [NSControl] {
            control.target = self
            control.action = #selector(apply)
        }
        let sizeRow = NSStackView(views: [textSizeLabel, textSize])
        sizeRow.orientation = .horizontal
        sizeRow.alignment = .firstBaseline
        sizeRow.spacing = 8
        let infoNote = SettingsLayout.note("The strip above the preview names the file and shows its kind, size and date.")
        infoNote.preferredMaxLayoutWidth = 460
        let plainNote = SettingsLayout.note("Plain text (.txt, .log, .md) is otherwise previewed by Quick Look. The text view is monospaced, selectable, and shows the first 1 MB of a large file. Source code and other text files always use the text view.")
        plainNote.preferredMaxLayoutWidth = 460
        let size = NSSize(width: 520, height: 330)
        view = SettingsLayout.page([SettingsLayout.header("Text"), sizeRow, plainText, plainNote,
                                    SettingsLayout.header("File Info"), showInfo, infoNote,
                                    SettingsLayout.note("Changes apply to every open window straight away.")],
                                   size: size)
        preferredContentSize = size
        reload()
    }

    override func viewWillAppear() { reload() }

    private func reload() {
        let preferences = Preferences.shared
        textSize.selectItem(at: Preferences.viewerTextSizes.firstIndex(of: preferences.viewerTextSize) ?? 2)
        showInfo.state = preferences.viewerShowInfo ? .on : .off
        plainText.state = preferences.viewerPlainTextAsText ? .on : .off
    }

    @objc private func apply() {
        let preferences = Preferences.shared
        preferences.viewerTextSize = Preferences.viewerTextSizes[max(0, textSize.indexOfSelectedItem)]
        preferences.viewerShowInfo = showInfo.state == .on
        preferences.viewerPlainTextAsText = plainText.state == .on
        PreferencesWindow.pushToWindows()
    }

    /// Test hook: flips a checkbox as a click would.
    func click(_ name: String) {
        _ = view
        guard let box = ["info": showInfo, "plainText": plainText][name] else { return }
        box.state = box.state == .on ? .off : .on
        apply()
    }

    /// Test hook: picks a text size in the popup as a click would.
    func chooseTextSize(_ points: Double) {
        _ = view
        guard let index = Preferences.viewerTextSizes.firstIndex(of: points) else { return }
        textSize.selectItem(at: index)
        apply()
    }
}

// MARK: - System

/// How Lister fits into macOS: where folders from other apps open and whether
/// it stays running like Finder.
final class SystemSettingsViewController: NSViewController {
    private let openTarget = NSPopUpButton()
    private let openTargetLabel = NSTextField(labelWithString: "Open folders from other apps in:")
    private let keepRunning = NSButton(checkboxWithTitle: "Keep running after the last window closes", target: nil, action: nil)
    private let newWindowInSpace = NSButton(checkboxWithTitle: "Open a new Lister when activated with no window in this Space",
                                            target: nil, action: nil)
    private let launchAtLogin = NSButton(checkboxWithTitle: "Open Lister at login", target: nil, action: nil)
    private let defaultStatus = NSTextField(labelWithString: "")
    private let defaultButton = NSButton(title: "Make Lister the Default", target: nil, action: nil)
    private let fileViewer = NSButton(checkboxWithTitle: "Reveal files from other apps in Lister (\"Show in Finder\")", target: nil, action: nil)

    override func loadView() {
        defaultButton.target = self
        defaultButton.action = #selector(toggleDefault)
        defaultButton.setAccessibilityLabel("Default folder viewer")
        fileViewer.target = self
        fileViewer.action = #selector(toggleFileViewer)
        launchAtLogin.target = self
        launchAtLogin.action = #selector(toggleLaunchAtLogin)
        let defaultRow = NSStackView(views: [defaultStatus, defaultButton])
        defaultRow.orientation = .horizontal
        defaultRow.alignment = .centerY
        defaultRow.spacing = 12
        openTarget.addItems(withTitles: ExternalOpenTarget.allCases.map(\.title))
        openTarget.target = self
        openTarget.action = #selector(apply)
        keepRunning.target = self
        keepRunning.action = #selector(apply)
        newWindowInSpace.target = self
        newWindowInSpace.action = #selector(apply)
        let applicationNote = SettingsLayout.note("Spotlight, Alfred and the Dock open a new Lister when every window is in another Space, and bring the existing one forward when it is already in this Space. The Dock icon also opens a Lister when none is open.")
        applicationNote.preferredMaxLayoutWidth = 460
        let application = NSStackView(views: [keepRunning, newWindowInSpace, launchAtLogin, applicationNote])
        application.orientation = .vertical
        application.alignment = .leading
        application.spacing = 6
        let openRow = NSStackView(views: [openTargetLabel, openTarget])
        openRow.orientation = .horizontal
        openRow.alignment = .firstBaseline
        openRow.spacing = 8
        let size = NSSize(width: 520, height: 455)
        view = SettingsLayout.page([SettingsLayout.header("Default File Manager"), defaultRow, fileViewer,
                                    SettingsLayout.note("Folders opened anywhere in macOS go to the default folder viewer. The Desktop, the Trash, Open and Save panels, and apps that call Finder directly stay with Finder."),
                                    SettingsLayout.header("Opening"), openRow,
                                    SettingsLayout.note("Applies to folders opened from Finder, the Dock, the open command and lister:// links. A file opens its folder with the file selected."),
                                    SettingsLayout.header("Application"), application],
                                   size: size)
        preferredContentSize = size
        reload()
    }

    override func viewWillAppear() { reload() }

    private func reload() {
        let preferences = Preferences.shared
        openTarget.selectItem(at: ExternalOpenTarget.allCases.firstIndex(of: preferences.externalOpenTarget) ?? 0)
        keepRunning.state = preferences.keepRunningWithoutWindows ? .on : .off
        newWindowInSpace.state = preferences.newWindowWhenActivatedWithoutActiveSpace ? .on : .off
        let isDefault = SystemIntegration.isDefaultFolderViewer
        defaultStatus.stringValue = isDefault ? "Lister opens folders." : "Finder opens folders."
        defaultButton.title = isDefault ? "Restore Finder" : "Make Lister the Default"
        fileViewer.state = SystemIntegration.isFileViewer ? .on : .off
        switch SystemIntegration.launchAtLoginStatus {
        case .enabled: launchAtLogin.state = .on; launchAtLogin.title = "Open Lister at login"
        case .requiresApproval: launchAtLogin.state = .mixed; launchAtLogin.title = "Open Lister at login (allow it in System Settings ▸ Login Items)"
        default: launchAtLogin.state = .off; launchAtLogin.title = "Open Lister at login"
        }
    }

    @objc private func toggleLaunchAtLogin() {
        let wanted = SystemIntegration.launchAtLoginStatus == .notRegistered || SystemIntegration.launchAtLoginStatus == .notFound
        do {
            try SystemIntegration.setLaunchAtLogin(wanted)
        } catch {
            if Interaction.automaticAnswer == nil { NSAlert(error: error).runModal() }
        }
        if SystemIntegration.launchAtLoginStatus == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
        }
        reload()
    }

    @objc private func toggleDefault() {
        let makeLister = !SystemIntegration.isDefaultFolderViewer
        defaultButton.isEnabled = false
        SystemIntegration.setDefaultFolderViewer(makeLister) { [weak self] error in
            guard let self else { return }
            self.defaultButton.isEnabled = true
            self.reload()
            if let error, Interaction.automaticAnswer == nil {
                NSAlert(error: error).runModal()
            }
        }
    }

    /// Test hook: what the default-viewer row says, without changing anything.
    var defaultSummary: (status: String, button: String) {
        _ = view
        return (defaultStatus.stringValue, defaultButton.title)
    }

    @objc private func toggleFileViewer() {
        SystemIntegration.isFileViewer = fileViewer.state == .on
        reload()
    }

    @objc private func apply() {
        let preferences = Preferences.shared
        preferences.externalOpenTarget = ExternalOpenTarget.allCases[max(0, openTarget.indexOfSelectedItem)]
        preferences.keepRunningWithoutWindows = keepRunning.state == .on
        preferences.newWindowWhenActivatedWithoutActiveSpace = newWindowInSpace.state == .on
    }

    /// Test hook: flips the Space checkbox as a click would.
    func clickNewWindowInSpace() {
        _ = view
        newWindowInSpace.state = newWindowInSpace.state == .on ? .off : .on
        apply()
    }
}

// MARK: - Favourites

/// The Favourites list as Opus edits it: a table of named entries that can be
/// added, renamed, repointed, reordered by dragging and sorted.
final class FavouritesSettingsViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate {
    let quickLocations = QuickGoSettingsViewController()
    private let table = NSTableView()
    private var favouritesList: NSView?
    private var favouritesHeader: NSView?
    private var addButton = NSButton()
    private var removeButton = NSButton()
    private var upButton = NSButton()
    private var downButton = NSButton()
    private let changeButton = NSButton(title: "Change Folder…", target: nil, action: nil)
    private let sortButton = NSButton(title: "Sort by Name", target: nil, action: nil)
    private let autoSort = NSButton(checkboxWithTitle: "Automatically sort newly added favourites", target: nil, action: nil)
    private var paths: [String] = []
    private var names: [String: String] = [:]
    private static let rowType = NSPasteboard.PasteboardType("dev.abdus.lister.favourite-row")

    override func loadView() {
        for (id, title, width) in [("name", "Name", 170.0), ("path", "Folder", 300.0)] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.title = title
            column.width = width
            table.addTableColumn(column)
        }
        table.rowHeight = 22
        table.allowsMultipleSelection = true
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(doubleClicked)
        table.registerForDraggedTypes([Self.rowType, .fileURL])
        table.setDraggingSourceOperationMask(.move, forLocal: true)
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.heightAnchor.constraint(equalToConstant: 160).isActive = true

        addButton = SettingsLayout.footerButton("+", "Add Favourites", target: self, action: #selector(addClicked))
        removeButton = SettingsLayout.footerButton("-", "Remove", target: self, action: #selector(removeSelected))
        upButton = SettingsLayout.footerButton("chevron.up", "Move Up", target: self, action: #selector(moveUpClicked))
        downButton = SettingsLayout.footerButton("chevron.down", "Move Down", target: self, action: #selector(moveDownClicked))
        let list = SettingsLayout.listWithFooter(scroll, buttons: [addButton, removeButton, upButton, downButton])
        favouritesList = list
        for (button, action) in [(changeButton, #selector(changeClicked)), (sortButton, #selector(sortClicked)),
                                 (autoSort, #selector(autoSortChanged))] {
            button.target = self
            button.action = action
        }
        let buttons = NSStackView(views: [changeButton, NSView(), sortButton])
        buttons.orientation = .horizontal
        buttons.spacing = 8
        buttons.translatesAutoresizingMaskIntoConstraints = false

        addChild(quickLocations)
        let quickView = quickLocations.view
        quickView.translatesAutoresizingMaskIntoConstraints = false
        quickView.heightAnchor.constraint(equalToConstant: 290).isActive = true
        let size = NSSize(width: 560, height: 680)
        let header = SettingsLayout.header("Favourites")
        favouritesHeader = header
        view = SettingsLayout.page([
            header,
            SettingsLayout.note("Shown at the top of the sidebar in this order. Double-click a name to rename it, "
                + "drag rows to reorder them, or drop folders here to add them. Folders that no longer exist are shown in red."),
            list, buttons, autoSort, quickView,
        ], size: size)
        list.widthAnchor.constraint(equalTo: buttons.widthAnchor).isActive = true
        quickView.leadingAnchor.constraint(equalTo: list.leadingAnchor).isActive = true
        quickView.trailingAnchor.constraint(equalTo: list.trailingAnchor).isActive = true
        if let stack = list.superview {
            list.leadingAnchor.constraint(equalTo: stack.leadingAnchor).isActive = true
            list.trailingAnchor.constraint(equalTo: stack.trailingAnchor).isActive = true
            quickView.trailingAnchor.constraint(equalTo: stack.trailingAnchor).isActive = true
            (stack as? NSStackView)?.setCustomSpacing(18, after: autoSort)
        }
        preferredContentSize = size
        FormKeyLoop.install(in: view, order: [table, addButton, removeButton, upButton, downButton,
                                              changeButton, sortButton, autoSort] + quickLocations.controlsForKeyLoop)
        reload()
    }

    override func viewWillAppear() { reload(); quickLocations.reload() }

    var quickLocationsAlignedForTesting: Bool {
        view.layoutSubtreeIfNeeded()
        guard let favouritesList, let favouritesHeader else { return false }
        let favourites = favouritesList.convert(favouritesList.bounds, to: view)
        let quick = quickLocations.view.convert(quickLocations.view.bounds, to: view)
        let header = favouritesHeader.convert(favouritesHeader.bounds, to: view)
        // NSTextField label bounds extend two points beyond their drawn text.
        return abs(favourites.minX - header.minX) <= 3 && abs(favourites.minX - quick.minX) < 1
            && abs(favourites.maxX - quick.maxX) < 1 && abs(view.bounds.maxX - quick.maxX - 20) < 2
    }

    var quickLocationsVisibleForTesting: Bool {
        guard let clip = view.enclosingScrollView?.contentView else { return false }
        let quick = quickLocations.view.convert(quickLocations.view.bounds, to: clip)
        return clip.bounds.contains(quick.insetBy(dx: 1, dy: 1))
    }

    var quickLocationsSpacingForTesting: CGFloat {
        let previous = autoSort.convert(autoSort.bounds, to: view)
        let next = quickLocations.view.convert(quickLocations.view.bounds, to: view)
        return view.isFlipped ? next.minY - previous.maxY : previous.minY - next.maxY
    }

    func addQuickLocation(_ url: URL) {
        let row = quickLocations.add(url: url)
        view.layoutSubtreeIfNeeded()
        quickLocations.view.scrollToVisible(quickLocations.view.bounds)
        quickLocations.editAlias(row: row)
    }

    private func reload() {
        paths = Preferences.shared.favourites.map { PathUtil.normalize(path: $0).path }
        names = Preferences.shared.favouriteNames
        autoSort.state = Preferences.shared.sortNewFavourites ? .on : .off
        table.reloadData()
        updateButtons()
    }

    private func updateButtons() {
        SettingsLayout.updateFooter(remove: removeButton, up: upButton, down: downButton,
                                    selection: table.selectedRowIndexes, count: paths.count)
        changeButton.isEnabled = table.selectedRowIndexes.count == 1
        sortButton.isEnabled = paths.count > 1
    }

    @objc private func moveUpClicked() { moveSelection(by: -1) }
    @objc private func moveDownClicked() { moveSelection(by: 1) }

    /// Moves the selected rows one place, keeping them selected.
    func moveSelection(by offset: Int) {
        let selection = table.selectedRowIndexes
        guard let first = selection.first, let last = selection.last,
              first + offset >= 0, last + offset < paths.count else { return }
        let moving = selection.map { paths[$0] }
        move(moving, toRow: offset < 0 ? first - 1 : last + 2)
    }

    /// Saves the list and names, then refreshes the sidebars.
    private func save(selecting selection: [String]? = nil) {
        let live = Set(paths)
        names = names.filter { live.contains($0.key) }
        Preferences.shared.favourites = paths
        Preferences.shared.favouriteNames = names
        table.reloadData()
        if let selection {
            table.selectRowIndexes(IndexSet(selection.compactMap { paths.firstIndex(of: $0) }), byExtendingSelection: false)
        }
        updateButtons()
        for window in NSApp.windows {
            (window.windowController as? MainWindowController)?.reloadSidebar()
        }
    }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int { paths.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let path = paths[row]
        let exists = FileManager.default.fileExists(atPath: path)
        let cell = NSTableCellView()
        let label = NSTextField(labelWithString: "")
        label.lineBreakMode = .byTruncatingMiddle
        label.font = .systemFont(ofSize: 12)
        label.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(label)
        cell.textField = label
        var leading = cell.leadingAnchor
        if tableColumn?.identifier.rawValue == "name" {
            let icon = NSImageView(image: exists ? NSWorkspace.shared.icon(forFile: path)
                                   : NSImage(systemSymbolName: "questionmark.folder", accessibilityDescription: nil) ?? NSImage())
            icon.imageScaling = .scaleProportionallyUpOrDown
            icon.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(icon)
            cell.imageView = icon
            NSLayoutConstraint.activate([
                icon.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                icon.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                icon.widthAnchor.constraint(equalToConstant: 16), icon.heightAnchor.constraint(equalToConstant: 16),
            ])
            leading = icon.trailingAnchor
            label.stringValue = FavouritesModel.displayName(of: path, names: names)
            label.isEditable = true
            label.delegate = self
            label.tag = row
        } else {
            label.stringValue = (path as NSString).abbreviatingWithTildeInPath
            label.textColor = exists ? .secondaryLabelColor : .systemRed
            label.toolTip = exists ? path : "\(path) no longer exists"
        }
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leading, constant: 4),
            label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
            label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) { updateButtons() }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard let field = notification.object as? NSTextField, field.tag < paths.count else { return }
        rename(row: field.tag, to: field.stringValue)
    }

    @objc private func doubleClicked() {
        let row = table.clickedRow
        guard row >= 0 else { return }
        table.editColumn(0, row: row, with: nil, select: true)
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        let item = NSPasteboardItem()
        item.setString(String(row), forType: Self.rowType)
        return item
    }

    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int,
                   proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
        tableView.setDropRow(row, dropOperation: .above)
        if info.draggingPasteboard.availableType(from: [Self.rowType]) != nil { return .move }
        return droppedFolders(info).isEmpty ? [] : .link
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int,
                   dropOperation: NSTableView.DropOperation) -> Bool {
        if let items = info.draggingPasteboard.pasteboardItems,
           items.contains(where: { $0.string(forType: Self.rowType) != nil }) {
            let moving = items.compactMap { $0.string(forType: Self.rowType).flatMap(Int.init) }
                .filter { $0 < paths.count }.map { paths[$0] }
            move(moving, toRow: row)
            return true
        }
        let folders = droppedFolders(info)
        guard !folders.isEmpty else { return false }
        add(folders.map(\.path), at: row)
        return true
    }

    private func droppedFolders(_ info: NSDraggingInfo) -> [URL] {
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                       options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return urls.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
    }

    // MARK: Actions

    @objc private func addClicked() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        guard let window = view.window else { return }
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK else { return }
            self?.add(panel.urls.map(\.path))
        }
    }

    @objc private func changeClicked() {
        let row = table.selectedRow
        guard row >= 0, let window = view.window else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Choose"
        panel.directoryURL = URL(fileURLWithPath: paths[row]).deletingLastPathComponent()
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.changeFolder(row: row, to: url.path)
        }
    }

    @objc private func removeSelected() {
        let doomed = Set(table.selectedRowIndexes.map { paths[$0] })
        paths.removeAll { doomed.contains($0) }
        save()
    }

    @objc private func sortClicked() { sortByName() }

    @objc private func autoSortChanged() {
        Preferences.shared.sortNewFavourites = autoSort.state == .on
    }

    // MARK: Edits (also used by the self-test)

    func add(_ newPaths: [String], at row: Int? = nil) {
        _ = view
        let before = Set(paths)
        paths = FavouritesModel.adding(newPaths, to: paths, at: row)
        if Preferences.shared.sortNewFavourites { paths = FavouritesModel.sorted(paths, names: names) }
        save(selecting: paths.filter { !before.contains($0) })
    }

    func rename(row: Int, to name: String) {
        let path = paths[row]
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let folderName = FavouritesModel.displayName(of: path, names: [:])
        names[path] = trimmed.isEmpty || trimmed == folderName ? nil : trimmed
        save(selecting: [path])
    }

    func changeFolder(row: Int, to newPath: String) {
        let old = paths[row]
        let normalized = PathUtil.normalize(path: newPath).path
        guard normalized == old || !FavouritesModel.contains(normalized, in: paths) else { return }
        paths[row] = normalized
        names[normalized] = names[old]
        if normalized != old { names[old] = nil }
        save(selecting: [normalized])
    }

    func move(_ moving: [String], toRow row: Int) {
        let above = paths.prefix(row).filter { moving.contains($0) }.count
        var rest = paths.filter { !moving.contains($0) }
        rest.insert(contentsOf: moving, at: min(max(row - above, 0), rest.count))
        paths = rest
        save(selecting: moving)
    }

    func sortByName() {
        paths = FavouritesModel.sorted(paths, names: names)
        save()
    }

    /// Test access: selects rows as a click would.
    func selectRowsForTesting(_ rows: IndexSet) {
        table.selectRowIndexes(rows, byExtendingSelection: false)
    }

    /// Test access: each row's shown name and path.
    var rowsForTesting: [(name: String, path: String)] {
        _ = view
        return paths.map { (FavouritesModel.displayName(of: $0, names: names), $0) }
    }
}

// MARK: - Saved

/// The things the person has saved by name, with a way to delete them: saved
/// filters, rename presets and the remembered folder formats.
final class SavedSettingsViewController: NSViewController {
    private let filters = NameListView(title: "Saved filters", note: "Applied by typing ?name in a filter field.")
    private let presets = NameListView(title: "Rename presets", note: "Chosen from the Rename dialog or with Rename PRESET=name.")
    private let formatsLabel = NSTextField(labelWithString: "")
    private let clearFormats = NSButton(title: "Forget Folder Formats", target: nil, action: nil)
    private let savedFormats = NameListView(title: "", note: "Saved with Folder Format (Command-J) ▸ Save for This Folder.")
    private let clearDefault = NSButton(title: "Forget Default Format", target: nil, action: nil)

    override func loadView() {
        filters.onRemove = { [weak self] name in
            var all = Preferences.shared.savedFilters
            all[name] = nil
            Preferences.shared.savedFilters = all
            self?.reload()
        }
        presets.onRemove = { [weak self] name in
            var all = Preferences.shared.renamePresets
            all[name] = nil
            Preferences.shared.renamePresets = all
            self?.reload()
        }
        savedFormats.onRemove = { [weak self] path in
            var all = Preferences.shared.savedFormats
            all.forget(path: path)
            Preferences.shared.savedFormats = all
            self?.reload()
        }
        clearDefault.target = self
        clearDefault.action = #selector(forgetDefaultFormat)
        clearFormats.target = self
        clearFormats.action = #selector(forgetFormats)
        formatsLabel.textColor = .secondaryLabelColor
        formatsLabel.font = .systemFont(ofSize: 11)
        let formats = NSStackView(views: [clearFormats, clearDefault, formatsLabel])
        formats.orientation = .horizontal
        formats.spacing = 10
        let size = NSSize(width: 520, height: 560)
        view = SettingsLayout.page([filters.view, presets.view,
                                    SettingsLayout.header("Folder formats"), savedFormats.view, formats,
                                    SettingsLayout.note("View, sort, grouping and column changes for up to 200 folders are remembered until you quit. On the next launch, saved formats and the default apply.")],
                                   size: size)
        for list in [filters.view, presets.view, savedFormats.view] {
            list.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20).isActive = true
        }
        preferredContentSize = size
        reload()
    }

    override func viewWillAppear() { reload() }

    func reload() {
        filters.names = Preferences.shared.savedFilters.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        presets.names = Preferences.shared.renamePresets.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        let count = Preferences.shared.autoFormats.count
        formatsLabel.stringValue = "\(count) remembered"
        clearFormats.isEnabled = count > 0
        savedFormats.names = Preferences.shared.savedFormats.paths
        clearDefault.isEnabled = Preferences.shared.defaultFormat != nil
    }

    @objc private func forgetDefaultFormat() {
        Preferences.shared.defaultFormat = nil
        reload()
    }

    @objc private func forgetFormats() {
        let alert = NSAlert()
        alert.messageText = "Forget the remembered folder formats?"
        alert.informativeText = "Folders go back to the view and sort you have now."
        alert.addButton(withTitle: "Forget")
        alert.addButton(withTitle: "Cancel")
        guard Interaction.confirm(alert) else { return }
        forgetFormatsNow()
    }

    func forgetFormatsNow() {
        Preferences.shared.autoFormats = AutoFolderFormats()
        reload()
    }

    func removeFilter(_ name: String) { _ = view; filters.removeNamed(name) }
    var filterNames: [String] { _ = view; return filters.names }
}

/// A titled list of names with a Remove button.
final class NameListView: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    var names: [String] = [] { didSet { table.reloadData(); removeButton.isEnabled = table.selectedRow >= 0 } }
    var onRemove: ((String) -> Void)?
    private let table = NSTableView()
    private let removeButton = SettingsLayout.footerButton("-", "Remove", target: nil, action: nil)
    let view: NSStackView

    init(title: String, note: String) {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        table.addTableColumn(column)
        table.headerView = nil
        table.rowHeight = 20
        table.usesAlternatingRowBackgroundColors = false
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.heightAnchor.constraint(equalToConstant: 90).isActive = true
        let list = SettingsLayout.listWithFooter(scroll, buttons: [removeButton])
        view = NSStackView(views: (title.isEmpty ? [] : [SettingsLayout.header(title)]) + [list, SettingsLayout.note(note)])
        super.init()
        table.dataSource = self
        table.delegate = self
        removeButton.target = self
        removeButton.action = #selector(removeSelected)
        removeButton.isEnabled = false
        view.orientation = .vertical
        view.alignment = .leading
        view.spacing = 6
        list.trailingAnchor.constraint(equalTo: view.trailingAnchor).isActive = true
    }

    func numberOfRows(in tableView: NSTableView) -> Int { max(names.count, 1) }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { !names.isEmpty }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let label = NSTextField(labelWithString: names.isEmpty ? "None saved" : names[row])
        label.font = .systemFont(ofSize: 12)
        label.textColor = names.isEmpty ? .tertiaryLabelColor : .labelColor
        label.translatesAutoresizingMaskIntoConstraints = false
        let cell = NSTableCellView()
        cell.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
            label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
            label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) { removeButton.isEnabled = table.selectedRow >= 0 }

    @objc private func removeSelected() {
        guard table.selectedRow >= 0, table.selectedRow < names.count else { return }
        onRemove?(names[table.selectedRow])
    }

    func removeNamed(_ name: String) { onRemove?(name) }
}
