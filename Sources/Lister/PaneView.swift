import AppKit
import ListerCore

/// One side of the dual-pane layout.
///
/// Holds the navigation history, the current directory's listing, the view mode
/// and the selection. The window routes commands to exactly one *active* pane,
/// and cross-pane operations read from `activePane` and write to `otherPane`.
final class PaneView: NSViewController {

    // MARK: - Controls

    let pathBar = PathBar()
    let tabBar = FolderTabBar()
    private let filterField = FilterField()
    private let filterOptionsButton = NSButton()
    private let filterCountLabel = NSTextField(labelWithString: "")
    private let statusBar = StatusBarView()
    private let statusSeparator = Separator.horizontal()
    private let statusArea = NSView()
    private var statusAreaHeight: NSLayoutConstraint!
    private let contentHost = ActivatingView()
    private let findBar = FindBar()
    private let paneDropTint = PaneDropTintView()
    private let paneDropFeedback = PaneDropFeedbackView()
    private let directoryWatcher = DirectoryWatcher()
    private var externalRefreshWork: DispatchWorkItem?
    private var externalRefreshPending = false
    private var pendingMetadataPaths = Set<String>()
    private var pendingFullRescan = false
    private var inlineRenameActive = false
    private var findSnapshot: Set<URL> = []
    private var lastFind = ""
    private var findMovedSelection = false
    private var findClickMonitor: Any?
    private var findMatches: [Int] = []
    /// Rows the find bar would select. They are previewed with a left edge
    /// until Return commits them, so the real selection is never lost while
    /// the person is still deciding.
    private var previewRows = IndexSet()
    /// The listing views' bottom edges, raised while the find bar is open so it
    /// sits below the last row instead of covering it.
    private var contentBottoms: [NSLayoutConstraint] = []

    private func setFindBarSpace(_ open: Bool) {
        for bottom in contentBottoms { bottom.constant = open ? -28 : 0 }
    }

    /// Test access: how far the listing's bottom edge is raised for the bar.
    var listingBottomInset: CGFloat { -(contentBottoms.first?.constant ?? 0) }
    private(set) var detailsView: FileDetailsView!
    private(set) var listView: FileListView!
    private(set) var iconsView: FileIconsView!
    private(set) var columnsView: FileColumnsView!

    private let model = DirectoryModel()
    private let operations = FileOperations()

    // MARK: - State

    private(set) var currentURL: URL
    private var backStack: [URL] = []
    private var forwardStack: [URL] = []
    private var listing: DirectoryListing?
    /// The order the listing on screen was sorted with, so a refresh knows it
    /// can slot a changed entry into place instead of sorting the folder again.
    private var appliedOrder: ListingSort?
    private(set) var viewMode: ViewMode = Preferences.shared.viewMode
    private var sortOrder: ListingSort = Preferences.shared.sortOrder
    private var filter = FileFilter(pattern: "", showHidden: Preferences.shared.showHidden)
    private var isActivePane = false
    private var folderSizes: [URL: Int64] = [:]
    private var folderSizesToRecalculate: Set<URL> = []
    private var sizedFolder: URL?
    private var sizingJob: FolderSizingJob?
    private var loadGeneration = 0
    /// True while a directory read is in flight. External-change events that
    /// arrive meanwhile are coalesced into one refresh after it finishes,
    /// rather than starting overlapping reads that discard each other.
    private var reloadInFlight = false
    /// Whether the listing for the current folder has arrived.
    var isLoaded: Bool { !reloadInFlight && listing?.url == currentURL }
    /// Test access: start the same in-place refresh an external change uses.
    func refreshFromDiskForTesting() {
        externalRefreshPending = true
        refreshFromDisk()
    }
    private(set) var flatView: FlatView = .off
    private var pendingSelection: Set<URL>?
    /// Find results shown in place of a folder listing (Opus's results
    /// collection). They stay until the pane navigates elsewhere.
    private var collection: [FileItem]?
    private var collectionBase: URL?
    /// Items hidden by `Select HIDESEL` / `HIDEUNSEL`. A re-read reveals them,
    /// as Opus's manual says.
    private var hiddenByUser: Set<URL> = []
    /// What the previous selection command removed, for `Select RESELECT`.
    private var lastDeselected: Set<URL> = []
    /// Opus's checkbox mode: file operations use checked items and selection
    /// commands change their check state.
    private(set) var checkboxMode = false
    private var checkedURLs: Set<URL> = []
    /// Files a command chosen from the command palette was aimed at. That
    /// command runs a run-loop turn after the sheet closes, and the sheet hands
    /// key focus back to the file display as it goes, so a held arrow key can
    /// move the selection first. The captured files stand in for the selection
    /// until the command has run, then `perform` clears them.
    var pendingCommandTargets: [FileItem]?
    /// Whether the command now running was started by a key that asks for a
    /// toast. Captured before an alert or inline editor takes over, because the
    /// key event is gone by the time the operation actually starts.
    private var announcesActionToast = false
    var isShowingCollection: Bool { collection != nil && collectionBase == currentURL }

    /// What the path bar says: the folder, or the results collection.
    func updatePathBar() {
        if isShowingCollection, let collection {
            pathBar.showCollection(
                name: "Find Results",
                detail: "\(collection.count) item\(collection.count == 1 ? "" : "s") found in \(currentURL.path)")
        } else {
            pathBar.update(url: ArchiveSupport.displayURL(for: currentURL))
        }
    }

    func showCollection(_ items: [FileItem], base: URL) {
        collection = items
        collectionBase = PathUtil.normalize(base)
        if currentURL != collectionBase {
            navigate(to: base)
            return
        }
        reload()
    }
    /// The selection each folder had when it was last left, so Back, Forward
    /// and Up return to it, as the Opus manual says its history does.
    private var selectionByFolder: [URL: Set<URL>] = [:]

    private func rememberSelection() {
        guard listing?.url == currentURL else { return }
        selectionByFolder[currentURL] = Set(selectedItems.map(\.url))
    }

    enum TabLock: Int, CaseIterable {
        case unlocked, locked, allowChanges, reuseUnlocked

        var title: String {
            switch self {
            case .unlocked: return "Unlocked"
            case .locked: return "Locked"
            case .allowChanges: return "Locked (Allow Folder Changes)"
            case .reuseUnlocked: return "Locked (Reuse Unlocked Tab)"
            }
        }
    }
    var tabLock: TabLock = .unlocked
    var tabHome: URL?
    var onLockedNavigation: ((URL) -> Void)?

    struct TabState {
        var url: URL
        var back: [URL] = []
        var forward: [URL] = []
        var viewMode: ViewMode
        var sortOrder: ListingSort
        var filter: FileFilter
        var selection: Set<URL> = []
        var flatView: FlatView = .off
        var lock: TabLock = .unlocked
        var home: URL?
        var resolveFormatOnRestore = false
    }

    func captureTab() -> TabState {
        TabState(url: currentURL, back: backStack, forward: forwardStack,
                 viewMode: viewMode, sortOrder: sortOrder, filter: filter,
                 selection: pendingSelection ?? Set(selectedItems.map(\.url)),
                  flatView: flatView, lock: tabLock, home: tabHome)
    }

    /// Trades everything a pane shows with `other` without reading the disk:
    /// folder, history, the loaded listing, view mode, sort, filter, folder
    /// totals and selection. Each pane then redraws from the listing it was
    /// handed. A pane whose load was still in flight has no listing to hand
    /// over, so it loads its new folder instead.
    func exchangeContents(with other: PaneView) {
        let mine = Set(selectedItems.map(\.url))
        let theirs = Set(other.selectedItems.map(\.url))

        swap(&currentURL, &other.currentURL)
        swap(&tabLock, &other.tabLock)
        swap(&tabHome, &other.tabHome)
        swap(&backStack, &other.backStack)
        swap(&forwardStack, &other.forwardStack)
        swap(&listing, &other.listing)
        swap(&appliedOrder, &other.appliedOrder)
        swap(&viewMode, &other.viewMode)
        swap(&sortOrder, &other.sortOrder)
        swap(&grouping, &other.grouping)
        swap(&groups, &other.groups)
        swap(&filter, &other.filter)
        swap(&flatView, &other.flatView)
        swap(&folderSizes, &other.folderSizes)
        swap(&folderSizesToRecalculate, &other.folderSizesToRecalculate)
        swap(&sizedFolder, &other.sizedFolder)
        swap(&formatLocked, &other.formatLocked)
        swap(&collection, &other.collection)
        swap(&collectionBase, &other.collectionBase)
        swap(&checkboxMode, &other.checkboxMode)
        swap(&checkedURLs, &other.checkedURLs)
        swap(&hiddenByUser, &other.hiddenByUser)

        pendingSelection = theirs
        other.pendingSelection = mine
        for pane in [self, other] {
            // Anything in flight was started for the folder the pane just gave up.
            pane.loadGeneration += 1
            pane.filterField.stringValue = pane.filter.pattern
            pane.syncCheckboxSettings()
            pane.applyViewMode()
            pane.updatePathBar()
            if pane.listing != nil { pane.applyListing() } else { pane.reload() }
        }
    }

    /// `resolveFormat` shows the folder's own format (remembered, saved or
    /// default) instead of the one in `state`, as a freshly opened tab should.
    func restoreTab(_ state: TabState, resolveFormat: Bool = false) {
        tabLock = state.lock
        tabHome = state.home
        currentURL = state.url
        backStack = state.back
        forwardStack = state.forward
        viewMode = state.viewMode
        sortOrder = state.sortOrder
        filter = state.filter
        flatView = state.flatView
        filterField.stringValue = filter.pattern
        pendingSelection = state.selection
        listing = nil
        if resolveFormat || state.resolveFormatOnRestore { applyRememberedFormat() }
        applyViewMode()
        updatePathBar()
        reload()
    }
    /// The current folder's volume, read once per folder for the status bar.
    private var volume: VolumeInfo?
    /// The parsed status bar definition, so the bar is not re-parsed on every
    /// selection change.
    private let statusBarDefinition = StatusBarDefinition(Preferences.shared.statusBarDefinition)

    /// Set by the window: resolves where "other pane" points.
    var otherPaneProvider: (() -> PaneView?)?

    /// Tabs for this pane. The window owns creation; the pane owns its list.
    var onRequestNewTab: ((URL) -> Void)?

    init(startURL: URL) {
        self.currentURL = PathUtil.normalize(startURL)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    deinit {
        NotificationCenter.default.removeObserver(self)
        externalRefreshWork?.cancel()
        directoryWatcher.stop()
        if let findClickMonitor { NSEvent.removeMonitor(findClickMonitor) }
    }

    // MARK: - View

    override func loadView() {
        directoryWatcher.onChange = { [weak self] changedPaths, metadataPaths, rescan in
            self?.directoryDidChange(changedPaths: changedPaths, metadataPaths: metadataPaths, rescan: rescan)
        }
        let container = ActivatingView()
        container.wantsLayer = true
        container.onPaneActivate = { [weak self] in self?.activate() }
        container.onPaneClick = { [weak self] in self?.focusContent() }

        wirePathBar()
        let header = makeFilterHeader()
        wireContentHost()
        wireStatusArea()
        layOut(container, header: header)
        self.view = container
        applyViewMode()
        observeNotifications()
        syncRowThumbnails()
    }

    private func wirePathBar() {
        pathBar.onNavigate = { [weak self] url in
            self?.activate()
            self?.navigate(to: url)
        }
        pathBar.onFinishEditing = { [weak self] in self?.focusContent() }
        pathBar.onSaveLocation = { [weak self] in
            guard let self, let controller = self.view.window?.windowController as? MainWindowController else { return }
            self.activate()
            controller.saveQuickGoLocation(nil)
        }
    }

    /// The filter field, its options button and the count of shown items.
    private func makeFilterHeader() -> NSView {
        filterField.placeholderString = "Filter"
        filterField.onActivate = { [weak self] in self?.activate() }
        filterField.onChange = { [weak self] in self?.filterChanged() }
        filterField.onReturnFocus = { [weak self] in self?.focusContent() }
        filterField.translatesAutoresizingMaskIntoConstraints = false
        filterField.target = self
        filterField.action = #selector(filterChanged)
        filterField.sendsSearchStringImmediately = true
        filterField.sendsWholeSearchString = false
        filterField.widthAnchor.constraint(greaterThanOrEqualToConstant: 120).isActive = true
        filterField.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        filterField.setContentCompressionResistancePriority(.required, for: .horizontal)

        // Keep the filter's width bounded independently of the folder tabs.
        let header = NSView()
        header.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(filterField)

        filterOptionsButton.bezelStyle = .inline
        filterOptionsButton.isBordered = false
        filterOptionsButton.image = NSImage(systemSymbolName: "line.3.horizontal.decrease.circle", accessibilityDescription: "Filter Options")
        filterOptionsButton.toolTip = "Filter options and file types"
        filterOptionsButton.target = self
        filterOptionsButton.action = #selector(showFilterOptions(_:))
        filterOptionsButton.translatesAutoresizingMaskIntoConstraints = false
        filterCountLabel.font = .systemFont(ofSize: 11)
        filterCountLabel.textColor = .secondaryLabelColor
        filterCountLabel.lineBreakMode = .byClipping
        filterCountLabel.translatesAutoresizingMaskIntoConstraints = false
        filterCountLabel.addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(countLabelClicked)))
        filterCountLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        header.addSubview(filterOptionsButton)
        header.addSubview(filterCountLabel)
        let preferredFilterWidth = filterField.widthAnchor.constraint(equalToConstant: 200)
        preferredFilterWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            header.heightAnchor.constraint(equalToConstant: 26),
            filterField.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            filterOptionsButton.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            filterOptionsButton.trailingAnchor.constraint(equalTo: filterField.leadingAnchor, constant: -4),
            filterOptionsButton.widthAnchor.constraint(equalToConstant: 26),
            filterOptionsButton.heightAnchor.constraint(equalToConstant: 22),
            filterCountLabel.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            filterCountLabel.trailingAnchor.constraint(equalTo: filterOptionsButton.leadingAnchor, constant: -4),
            filterCountLabel.leadingAnchor.constraint(greaterThanOrEqualTo: header.leadingAnchor, constant: 8),
            filterField.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -8),
            filterField.leadingAnchor.constraint(greaterThanOrEqualTo: header.leadingAnchor, constant: 8),
            filterField.widthAnchor.constraint(greaterThanOrEqualToConstant: 120),
            preferredFilterWidth,
        ])
        return header
    }

    /// The four file displays, the find bar and the drop overlays, all in `contentHost`.
    private func wireContentHost() {
        contentHost.translatesAutoresizingMaskIntoConstraints = false
        contentHost.onPaneActivate = { [weak self] in self?.activate() }
        contentHost.onPaneClick = { [weak self] in self?.focusContent() }
        // Right-click on empty space (below the last row) offers New Folder/Paste.
        contentHost.onContextAction = { [weak self] action in
            self?.activate()
            self?.perform(action, on: nil)
        }

        contentHost.fileDropTarget = dropTarget(on: contentHost) { [weak self] _ in
            guard let self else { return nil }
            return FileDropLocation(url: self.currentURL, rect: self.contentHost.visibleRect)
        }
        pathBar.fileDropTarget = dropTarget(on: pathBar, paneOverlay: false) { [weak self] point in
            self?.pathBar.dropLocation(at: point)
        }

        detailsView = FileDetailsView()
        listView = FileListView()
        iconsView = FileIconsView()
        columnsView = FileColumnsView()
        wire(view: detailsView)
        wire(view: listView)
        wire(view: iconsView)
        wire(columns: columnsView)

        paneDropTint.translatesAutoresizingMaskIntoConstraints = false
        contentHost.addSubview(paneDropTint)
        NSLayoutConstraint.activate([
            paneDropTint.topAnchor.constraint(equalTo: contentHost.topAnchor),
            paneDropTint.bottomAnchor.constraint(equalTo: contentHost.bottomAnchor),
            paneDropTint.leadingAnchor.constraint(equalTo: contentHost.leadingAnchor),
            paneDropTint.trailingAnchor.constraint(equalTo: contentHost.trailingAnchor),
        ])

        for child in [detailsView!, listView!, iconsView!, columnsView!] as [NSView] {
            contentHost.addSubview(child)
            let bottom = child.bottomAnchor.constraint(equalTo: contentHost.bottomAnchor)
            contentBottoms.append(bottom)
            NSLayoutConstraint.activate([
                child.topAnchor.constraint(equalTo: contentHost.topAnchor),
                bottom,
                child.leadingAnchor.constraint(equalTo: contentHost.leadingAnchor),
                child.trailingAnchor.constraint(equalTo: contentHost.trailingAnchor),
            ])
            child.isHidden = true
        }

        statusBar.translatesAutoresizingMaskIntoConstraints = false
        statusBar.onHiddenClick = { [weak self] in self?.toggleHiddenInTab() }

        contentHost.addSubview(findBar)
        NSLayoutConstraint.activate([
            findBar.leadingAnchor.constraint(equalTo: contentHost.leadingAnchor),
            findBar.trailingAnchor.constraint(equalTo: contentHost.trailingAnchor),
            findBar.bottomAnchor.constraint(equalTo: contentHost.bottomAnchor),
        ])
        findBar.onChange = { [weak self] in self?.findTextChanged($0) }
        findBar.onCommit = { [weak self] modifiers in
            self?.endFind(keepingSelection: true, modifiers: modifiers)
        }
        findBar.onCancel = { [weak self] in self?.endFind(keepingSelection: false) }
        findBar.onStep = { [weak self] forward in self?.findNext(forward: forward) }

        paneDropFeedback.translatesAutoresizingMaskIntoConstraints = false
        contentHost.addSubview(paneDropFeedback)
        NSLayoutConstraint.activate([
            paneDropFeedback.topAnchor.constraint(equalTo: contentHost.topAnchor),
            paneDropFeedback.bottomAnchor.constraint(equalTo: contentHost.bottomAnchor),
            paneDropFeedback.leadingAnchor.constraint(equalTo: contentHost.leadingAnchor),
            paneDropFeedback.trailingAnchor.constraint(equalTo: contentHost.trailingAnchor),
        ])
    }

    private func wireStatusArea() {
        // The status bar and its separator live in a container whose height can
        // collapse, which is what `Set STATUSBAR=Off` needs. Hiding the views
        // alone would leave the space behind.
        statusArea.translatesAutoresizingMaskIntoConstraints = false
        statusArea.addSubview(statusSeparator)
        statusArea.addSubview(statusBar)
        NSLayoutConstraint.activate([
            statusSeparator.topAnchor.constraint(equalTo: statusArea.topAnchor),
            statusSeparator.leadingAnchor.constraint(equalTo: statusArea.leadingAnchor),
            statusSeparator.trailingAnchor.constraint(equalTo: statusArea.trailingAnchor),

            statusBar.topAnchor.constraint(equalTo: statusSeparator.bottomAnchor),
            statusBar.leadingAnchor.constraint(equalTo: statusArea.leadingAnchor),
            statusBar.trailingAnchor.constraint(equalTo: statusArea.trailingAnchor),
            statusBar.bottomAnchor.constraint(equalTo: statusArea.bottomAnchor),
            statusBar.heightAnchor.constraint(equalToConstant: 22),
        ])
        statusAreaHeight = statusArea.heightAnchor.constraint(equalToConstant: 23)
    }

    /// Stacks the path bar, filter header, files, folder tabs and status bar.
    private func layOut(_ container: NSView, header: NSView) {
        container.addSubview(pathBar)
        container.addSubview(header)
        container.addSubview(contentHost)
        container.addSubview(tabBar)
        container.addSubview(statusArea)

        NSLayoutConstraint.activate([
            pathBar.topAnchor.constraint(equalTo: container.topAnchor),
            pathBar.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            pathBar.trailingAnchor.constraint(equalTo: container.trailingAnchor),

            header.topAnchor.constraint(equalTo: pathBar.bottomAnchor),
            header.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: container.trailingAnchor),

            contentHost.topAnchor.constraint(equalTo: header.bottomAnchor),
            contentHost.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            contentHost.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            contentHost.bottomAnchor.constraint(equalTo: tabBar.topAnchor),

            tabBar.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            tabBar.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            tabBar.bottomAnchor.constraint(equalTo: statusArea.topAnchor),

            statusArea.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            statusArea.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            statusArea.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            statusAreaHeight,
        ])
    }

    private func observeNotifications() {
        NotificationCenter.default.addObserver(self, selector: #selector(selectionChanged(_:)),
                                               name: .paneSelectionChanged, object: nil)
        NotificationCenter.default.addObserver(forName: .jobsChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.jobsDidChange() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didUnmountNotification, object: nil, queue: .main) { [weak self] note in
            let volume = note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL
            MainActor.assumeIsolated { self?.volumeDidUnmount(volume) }
        }
        NotificationCenter.default.addObserver(forName: .remoteServerDisconnected, object: nil, queue: .main) { [weak self] note in
            let key = note.userInfo?["endpoint"] as? String
            MainActor.assumeIsolated {
                guard let self, let key, RemoteEndpoint(url: self.currentURL)?.key == key else { return }
                self.navigate(to: URL(fileURLWithPath: NSHomeDirectory()))
            }
        }
        NotificationCenter.default.addObserver(forName: .fileClipboardChanged, object: nil, queue: .main) { [weak self] _ in
            // Only the dimming changes, so touch the cells on screen instead of
            // reloading every view; a reload of thousands of rows stalled cut/paste.
            MainActor.assumeIsolated {
                self?.detailsView.refreshCutDisplay()
                self?.listView.refreshCutDisplay()
                self?.iconsView.refreshCutDisplay()
                self?.columnsView.refreshCutDisplay()
            }
        }
        NotificationCenter.default.addObserver(forName: .displayZoomChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.detailsView.refreshAppearance()
                self?.listView.refreshAppearance()
                self?.iconsView.refreshAppearance()
                self?.columnsView.refreshAppearance()
            }
        }
        NotificationCenter.default.addObserver(forName: .thumbnailSizeChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.iconsView.refreshAppearance() }
        }
    }

    /// The selection changed in one of the file displays, which the status bar
    /// reports. The notification is global, so only the view that posted it and
    /// belongs to this pane is acted on.
    @objc private func selectionChanged(_ note: Notification) {
        guard let view = note.object as? NSView, view.isDescendant(of: self.view) else { return }
        refreshStatusBar()
        let controller = view.window?.windowController as? MainWindowController
        controller?.refreshQuickLook()
        if controller?.activePaneRef === self { controller?.refreshViewerPane() }
    }

    private func wire(view: FileDetailsView) {
        view.tableView.fileDropTarget = dropTarget(on: view.tableView) { [weak view] point in view?.dropLocation(at: point) }
        view.onPaneActivate = { [weak self] in self?.activate() }
        view.onOpen = { [weak self] item in self?.open(item) }
        view.tableView.slowClickColumn = NSUserInterfaceItemIdentifier(DetailsColumn.name.rawValue)
        view.tableView.onSlowClick = { [weak self, weak view] row in
            guard let index = view?.itemIndex(row: row) else { return }
            self?.renameBySlowClick(index)
        }
        view.onFolderSizeRequested = { [weak self] url in self?.calculateFolderSize(url) }
        view.onToggleExpansion = { [weak self] item in
            self?.activate()
            self?.toggleExpansion(of: item)
        }
        view.onSortRequested = { [weak self] order in self?.setSortOrder(order) }
        view.onColumnsChanged = { [weak self] in self?.rememberFormat() }
        view.onToggleCheck = { [weak self] item in
            self?.activate()
            self?.toggleChecked(item)
        }
        view.onContextAction = { [weak self] action, item in
            self?.activate()
            self?.perform(action, on: item)
        }
    }

    private func wire(view: FileListView) {
        view.tableView.fileDropTarget = dropTarget(on: view.tableView) { [weak view] point in view?.dropLocation(at: point) }
        view.onPaneActivate = { [weak self] in self?.activate() }
        view.onOpen = { [weak self] item in self?.open(item) }
        view.tableView.onSlowClick = { [weak self] row in self?.renameBySlowClick(row) }
        view.onToggleCheck = { [weak self] item in
            self?.activate()
            self?.toggleChecked(item)
        }
        view.onContextAction = { [weak self] action, item in
            self?.activate()
            self?.perform(action, on: item)
        }
    }

    /// A slow second click on the selected item edits its name, as in Finder.
    private func renameBySlowClick(_ index: Int) {
        guard !inlineRenameActive, allItems.indices.contains(index) else { return }
        beginInlineRename(allItems[index])
    }

    private func wire(view: FileIconsView) {
        view.collectionView.fileDropTarget = dropTarget(on: view.collectionView) { [weak view] point in view?.dropLocation(at: point) }
        view.onPaneActivate = { [weak self] in self?.activate() }
        view.onOpen = { [weak self] item in self?.open(item) }
        view.collectionView.onSlowClick = { [weak self] index in self?.renameBySlowClick(index) }
        view.onToggleCheck = { [weak self] item in
            self?.activate()
            self?.toggleChecked(item)
        }
        view.onContextAction = { [weak self] action, item in
            self?.activate()
            self?.perform(action, on: item)
        }
    }

    private func wire(columns view: FileColumnsView) {
        view.onFileDrop = { [weak self] urls, destination, kind in self?.acceptDrop(urls: urls, destination: destination, kind: kind) }
        view.fileDropTarget = dropTarget(on: view) { [weak view] _ in
            guard let view else { return nil }
            return FileDropLocation(url: view.baseURL, rect: view.visibleRect)
        }
        view.onPaneActivate = { [weak self] in self?.activate() }
        view.onOpen = { [weak self] item in self?.open(item) }
        view.onToggleCheck = { [weak self] item in
            self?.activate()
            self?.toggleChecked(item)
        }
        view.onContextAction = { [weak self] action, item in
            self?.activate()
            self?.perform(action, on: item)
        }
        view.asyncLoader = { [weak self] url, completion in
            guard let self else { completion([]); return }
            var filter = self.filter
            filter.pattern = ""
            self.model.load(url: url, order: self.sortOrder, filter: filter, flat: .off) { listing in
                completion(listing.visibleItems)
            }
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        applyRememberedFormat()
        reload()
    }

    // MARK: - Navigation

    func navigate(to url: URL, recordHistory: Bool = true) {
        if NetworkMounts.isMountable(url) {
            connect(statusText: "Connecting to \(url.host ?? "server")…", title: "Could not connect to “\(url.host ?? "")”") { done in
                NetworkMounts.mount(url, allowUI: Interaction.automaticAnswer == nil) { done($0) }
            } then: { [weak self] mounted in
                self?.navigate(to: mounted, recordHistory: recordHistory)
            }
            return
        }
        if let endpoint = RemoteEndpoint(url: url),
           RemotePath.path(of: url).isEmpty || RemoteEndpoint(url: currentURL) != endpoint {
            // Connect first, so a sign-in problem shows instead of an empty folder.
            connect(statusText: "Connecting to \(url.host ?? "server")…", title: "Could not connect to “\(url.host ?? "")”") { done in
                DispatchQueue.global(qos: .userInitiated).async {
                    let result = Result { try RemoteSessions.shared.resolve(url) }
                    DispatchQueue.main.async { MainActor.assumeIsolated { done(result) } }
                }
            } then: { [weak self] resolved in
                self?.navigateDirectly(to: resolved, recordHistory: recordHistory)
            }
            return
        }
        navigateDirectly(to: url, recordHistory: recordHistory)
    }

    /// Test hook: the last reason a server connection failed.
    private(set) var connectionFailure: String?

    /// Runs a connection step, showing progress in the status bar and the
    /// reason in an alert when it fails.
    private func connect(statusText: String, title: String,
                         _ work: (@escaping @MainActor (Result<URL, Error>) -> Void) -> Void,
                         then proceed: @escaping (URL) -> Void) {
        statusBar.update(message: statusText)
        statusBar.beginBusy()
        connectionFailure = nil
        work { [weak self] result in
            guard let self else { return }
            self.statusBar.endBusy()
            switch result {
            case .success(let url):
                proceed(url)
            case .failure(let error):
                DebugLog.shared.error("Connect", "\(title): \(error.localizedDescription)")
                self.refreshStatusBar()
                self.connectionFailure = error.localizedDescription
                if Interaction.automaticAnswer == nil {
                    let alert = NSAlert()
                    alert.messageText = title
                    alert.informativeText = error.localizedDescription
                    alert.runModal()
                }
            }
        }
    }

    private func navigateDirectly(to url: URL, recordHistory: Bool) {
        var target = PathUtil.normalize(url)
        if redirectLockedNavigation(target) { return }
        if let (archive, relative) = ArchiveSupport.split(target) {
            guard ArchiveSupport.isUnpacked(archive) else {
                unpackArchive(archive) { [weak self] in self?.navigate(to: url, recordHistory: recordHistory) }
                return
            }
            let contents = ArchiveSupport.contentsFolder(for: archive)
            target = relative.isEmpty ? contents : PathUtil.normalize(contents.appendingPathComponent(relative))
        }
        guard target != currentURL || listing == nil else { return }

        rememberSelection()
        if recordHistory {
            backStack.append(currentURL)
            forwardStack.removeAll()
        }
        currentURL = target
        clearNavigationFilter()
        flatView = .off
        expandedFolders = []
        invalidateExpandedCache()
        pendingSelection = []
        applyRememberedFormat()
        reload()
        updatePathBar()
        NotificationCenter.default.post(name: .paneDidNavigate, object: self)
    }

    /// Shows `folder` with `selection` selected, as revealing files does.
    func show(_ folder: URL, selecting selection: [URL]) {
        let target = PathUtil.normalize(folder)
        let already = target == currentURL && listing != nil
        navigate(to: target)
        pendingSelection = Set(selection.map { PathUtil.normalize($0) })
        if already { reload() }
    }

    private var unpacking: Set<URL> = []

    /// Unpacks an archive off the main thread, then continues. A failure shows
    /// the reason and leaves the pane where it was.
    private func unpackArchive(_ archive: URL, then proceed: @escaping () -> Void) {
        guard unpacking.insert(archive).inserted else { return }
        statusBar.update(message: "Opening \(archive.lastPathComponent)…")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var failure: Error?
            do { try ArchiveSupport.unpack(archive) } catch { failure = error }
            let outcome = failure
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.unpacking.remove(archive)
                    if let outcome {
                        self.refreshStatusBar()
                        if Interaction.automaticAnswer == nil {
                            let alert = NSAlert()
                            alert.messageText = "“\(archive.lastPathComponent)” could not be opened"
                            alert.informativeText = outcome.localizedDescription
                            alert.runModal()
                        }
                        self.archiveFailure = outcome.localizedDescription
                    } else {
                        proceed()
                    }
                }
            }
        }
    }

    /// Test hook: the last reason an archive could not be opened.
    private(set) var archiveFailure: String?

    func reload(preservingFolderSizes: Bool = false) {
        externalRefreshPending = false
        invalidateExpandedCache()
        let metadataPaths = pendingMetadataPaths
        let fullRescan = pendingFullRescan
        pendingMetadataPaths.removeAll()
        pendingFullRescan = false
        hiddenByUser.removeAll()
        lastDeselected.removeAll()
        if let collection, collectionBase == currentURL {
            sizingJob?.cancel()
            sizingJob = nil
            reloadInFlight = false
            let sorted = FileSorter.sort(collection, by: sortOrder, folderSizes: folderSizes)
            listing = DirectoryListing(url: currentURL, allItems: sorted,
                                       visibleItems: filter.apply(to: sorted, flat: true),
                                       skipped: 0, duration: 0, error: nil)
            appliedOrder = sortOrder
            applyListing()
            return
        }
        collection = nil
        // The path changes before the background read finishes. Do not leave
        // the previous folder's rows under the new path in the meantime.
        if let listing, listing.url != currentURL {
            self.listing = nil
            groups = []
            displayItems = []
            displayDetailItems = []
            updateCurrentFileView()
        }
        // Recalculate after an explicit reload, but keep old totals visible
        // until their replacements arrive instead of flashing unsized rows.
        sizingJob?.cancel()
        sizingJob = nil
        if !preservingFolderSizes { folderSizesToRecalculate.formUnion(folderSizes.keys) }
        let url = currentURL
        let order = sortOrder
        let filter = self.filter
        let flat = flatView
        // An external change rereads only what changed, reusing the listing on
        // screen for everything else. Refresh (⌘R) and a sort or filter change
        // read the folder from scratch.
        let sorted = preservingFolderSizes && !fullRescan && listing?.url == url && flat == .off && appliedOrder == order
            ? listing?.allItems ?? [] : []
        loadGeneration += 1
        let generation = loadGeneration
        reloadInFlight = true
        // Every load ends its own busy mark, even one a newer load has replaced,
        // so the spinner can't be left running.
        statusBar.beginBusy()
        model.load(url: url, order: order, filter: filter, flat: flat, reusing: sorted, invalidating: metadataPaths) { [weak self] result in
            self?.statusBar.endBusy()
            guard let self, self.currentURL == result.url, self.loadGeneration == generation else { return }
            self.reloadInFlight = false
            guard self.filter == filter, self.sortOrder == order, self.flatView == flat else {
                self.reload()
                return
            }
            self.listing = result
            self.appliedOrder = order
            self.applyListing()
            if self.externalRefreshPending { self.scheduleExternalRefresh() }
        }
    }

    /// Re-applies an already-loaded listing without touching the filesystem,
    /// used when only sorting or filtering changed.
    private func reFilterLocally(forceSort: Bool = false) {
        guard let listing, listing.url == currentURL else {
            reload()
            return
        }
        let sorted: [FileItem]
        if forceSort || appliedOrder != sortOrder || sortOrder.key == .size {
            sorted = FileSorter.sort(listing.allItems, by: sortOrder, folderSizes: folderSizes)
            appliedOrder = sortOrder
        } else {
            sorted = listing.allItems
        }
        if pendingSelection == nil { pendingSelection = Set(selectedItems.map(\.url)) }
        let visible = filter.apply(to: sorted, flat: flatView != .off)
        self.listing = DirectoryListing(url: listing.url,
                                        allItems: sorted,
                                        visibleItems: visible,
                                        skipped: listing.skipped,
                                        duration: listing.duration,
                                        error: listing.error)
        applyListing()
    }

    /// Where the pane is, as shown: inside an archive this is the archive's path.
    var displayURL: URL { ArchiveSupport.displayURL(for: currentURL) }

    /// Test hook: rows the Details view shows, group headers included.
    var detailsRowCount: Int { detailsView.rowCount }
    /// Test hook: the names the Details rows display.
    var detailsDisplayedNames: [String] { detailsView.displayedNames }

    /// Redraws the listing after a display preference changed.
    func redisplay() {
        detailsView.redisplay()
    }

    /// The text currently shown for an item's modified date. Used by UI checks.
    func modifiedText(of item: FileItem) -> String {
        Format.date(item.modified, friendly: Preferences.shared.friendlyDates)
    }

    private var hoverSizing: Set<URL> = []

    /// Opus calculates a folder's size when its tooltip is shown, because the
    /// default folder tooltip contains `{foldersize}`. This counts one folder
    /// on request, whether or not automatic calculation is on.
    func calculateFolderSize(_ url: URL) {
        guard folderSizes[url] == nil, !hoverSizing.contains(url) else { return }
        hoverSizing.insert(url)
        let folder = currentURL
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let total = FolderSize.compute(url, isCancelled: { false })
            DispatchQueue.main.async {
                guard let self else { return }
                self.hoverSizing.remove(url)
                guard let total, self.currentURL == folder else { return }
                self.folderSizes[url] = total.bytes
                self.detailsView.setFolderSize(total.bytes, for: url)
                self.refreshStatusBar()
            }
        }
    }

    /// The total calculated for a folder in this listing, once it is ready.
    func calculatedFolderSize(for url: URL) -> Int64? { folderSizes[url] }
    /// Calculates folder totals off the main thread, one folder at a time.
    ///
    /// Totals stay visible during refresh while a new walk recalculates them.
    /// A new job cancels the previous one, so leaving a folder stops the walk.
    private func startFolderSizing(for items: [FileItem]) {
        sizingJob?.cancel()
        sizingJob = nil
        if sizedFolder != currentURL {
            folderSizes = [:]
            folderSizesToRecalculate = []
            sizedFolder = currentURL
        }
        let directories = Set(items.filter(\.isDirectory).map(\.url))
        folderSizes = folderSizes.filter { directories.contains($0.key) }
        folderSizesToRecalculate.formIntersection(directories)
        detailsView.setFolderSizes(folderSizes)
        guard Preferences.shared.calculateFolderSizes, currentURL.isFileURL else { return }

        let pending = items.filter { $0.isDirectory && (folderSizes[$0.url] == nil || folderSizesToRecalculate.contains($0.url)) }.map(\.url)
        guard !pending.isEmpty else { return }
        let job = FolderSizingJob()
        sizingJob = job
        let folder = currentURL
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var pendingBatch: [URL: Int64] = [:]
            var lastFlush = ProcessInfo.processInfo.systemUptime
            func flush(_ batch: [URL: Int64]) {
                guard !batch.isEmpty else { return }
                DispatchQueue.main.async {
                    guard let self, !job.isCancelled, self.currentURL == folder else { return }
                    for (url, bytes) in batch {
                        self.folderSizes[url] = bytes
                        self.folderSizesToRecalculate.remove(url)
                    }
                    self.detailsView.addFolderSizes(batch)
                    self.refreshStatusBar()
                }
            }
            for url in pending {
                guard let total = FolderSize.compute(url, isCancelled: { job.isCancelled }) else { return }
                pendingBatch[url] = total.bytes
                let now = ProcessInfo.processInfo.systemUptime
                if now - lastFlush >= 0.12 {
                    flush(pendingBatch)
                    pendingBatch.removeAll(keepingCapacity: true)
                    lastFlush = now
                }
            }
            if !pendingBatch.isEmpty {
                flush(pendingBatch)
            }
            // Sorting by size is only right once every total is in. Doing it
            // here, once, rather than per folder, because re-applying the
            // listing restarts the job.
            DispatchQueue.main.async {
                guard let self, !job.isCancelled, self.currentURL == folder,
                      self.sortOrder.key == .size else { return }
                self.reFilterLocally(forceSort: true)
            }
        }
    }

    private var appliedListingURL: URL?
    private var displayItems: [FileItem] = []
    private var displayDetailItems: [FileItem] = []

    /// AppKit lays out hidden tables and collection views too. Keep their
    /// contents in the pane and only populate the view the person can see.
    private func updateCurrentFileView() {
        guard isViewLoaded, detailsView != nil else { return }
        let current = listing?.url == currentURL
        let items = current ? displayItems : []
        switch viewMode {
        case .details:
            detailsView.update(items: current ? displayDetailItems : [], baseURL: currentURL,
                               sortOrder: sortOrder, groups: current ? groups : [])
        case .list:
            listView.update(items: items, baseURL: currentURL)
        case .icons, .thumbnails:
            iconsView.update(items: items, baseURL: currentURL)
        case .columns:
            columnsView.update(items: items, baseURL: currentURL)
        }
    }

    private func applyListing() {
        guard let listing else { return }
        // A rebuilt table would destroy the open editor; the rename's own
        // reload arrives while the next row is already being edited.
        if inlineRenameActive {
            listingDeferred = true
            return
        }
        listingDeferred = false
        inlineRenamedNames.removeAll()
        updatePathBar()

        detailsView.setLocationVisible(flatView != .off || isShowingCollection)
        var items = withGhosts(listing.visibleItems.filter { !hiddenByUser.contains($0.url) })
        groups = []
        if let grouping {
            let arranged = FileGrouper.arrange(items, by: grouping)
            items = arranged.items
            groups = arranged.groups
        }
        var detailItems = items
        var depths: [String: Int] = [:]
        let expansionOn = expandableFolders && grouping == nil && flatView == .off && !isShowingCollection
        if expansionOn, !expandedFolders.isEmpty {
            (detailItems, depths) = expanding(items)
        }
        // The table keeps row indexes across an in-place update, so without an
        // explicit selection, rows that took the place of deleted items would
        // stay highlighted. Carry the selection over by path instead.
        // When every selected item disappears from the same folder (a delete
        // or move), the cursor stays at the old row instead of jumping to the
        // top on the next arrow key.
        var fallbackRow: Int?
        // A refresh of the same folder (new files arriving) keeps the selected
        // or top item where it was on screen, instead of jumping the list.
        var anchor: ScrollAnchor?
        let selected = selectedItems
        let selectedPaths = Set(selected.map { $0.url.standardizedFileURL.path })
        // A refresh that carries the current selection over (an external
        // change, a re-sort) keeps the list still too; only a caller asking
        // for a different selection (a new folder, pasted files) scrolls to it.
        let keepsSelection = pendingSelection.map { Set($0.map { $0.standardizedFileURL.path }) == selectedPaths } ?? true
        let sameFolder = appliedListingURL == currentURL
        if sameFolder, keepsSelection {
            anchor = currentScrollAnchor()
        }
        if pendingSelection == nil {
            pendingSelection = Set(selected.map(\.url))
            if sameFolder, let first = selected.first {
                let previous = allItems.map { $0.url.standardizedFileURL.path }
                fallbackRow = previous.firstIndex(of: first.url.standardizedFileURL.path)
            }
        }
        appliedListingURL = currentURL
        startFolderSizing(for: items)
        syncCheckboxSettings()
        detailsView.setExpansion(enabled: expansionOn, expanded: expandedFolders, depths: depths)
        displayItems = items
        displayDetailItems = detailItems
        updateCurrentFileView()
        if let selection = pendingSelection {
            pendingSelection = nil
            // Compared by path: a folder's URL has a trailing slash when it came
            // from a listing and often not when it was built by hand.
            let wanted = Set(selection.map { $0.standardizedFileURL.path })
            let shown = viewMode == .details ? detailItems : items
            var rows = wanted.isEmpty ? IndexSet()
                : IndexSet(shown.indices.filter { wanted.contains(shown[$0].url.standardizedFileURL.path) })
            if rows.isEmpty, let row = fallbackRow, !shown.isEmpty {
                rows = IndexSet(integer: min(row, shown.count - 1))
            }
            selectRows(rows)
            if let anchor { restoreScrollAnchor(anchor) }
            // The row index often stays the same after a delete, so the table
            // posts no selection change; keep an open Quick Look panel current.
            (view.window?.windowController as? MainWindowController)?.refreshQuickLook()
        }
        startPendingRename()
        advanceBatchInlineIfReady()
        // The listing may have been rebuilt by an external change (or a new
        // filter) while the find bar was open; its preview holds row indexes,
        // so recompute it against the listing now on screen.
        if sameFolder { reapplyFind() }

        // Reading the volume is a filesystem call, so only refresh it when the
        // folder changed or we have no volume info yet.
        if !sameFolder || volume == nil {
            let volumeFolder = currentURL
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let info = VolumeInfo.read(for: volumeFolder)
                DispatchQueue.main.async {
                    guard let self, self.currentURL == volumeFolder else { return }
                    guard self.volume != info else { return }
                    self.volume = info
                    self.refreshStatusBar()
                }
            }
        }

        if let error = listing.error {
            statusBar.update(message: "⚠︎ \(error)")
        } else {
            refreshStatusBar()
        }

        updateFilterIndicators()
        updateDirectoryWatch()
        NotificationCenter.default.post(name: .paneDidNavigate, object: self)
        if announcedFolder != currentURL {
            announcedFolder = currentURL
            NotificationCenter.default.post(name: .paneDidShowFolder, object: self)
        }
    }

    // MARK: - Ghosts

    /// Paths of the ghosts last merged into the listing, to tell when the set
    /// changes and the listing needs rebuilding.
    private var shownGhosts: Set<String> = []
    private var ghostSources: [URL: FileItem] = [:]

    /// Adds placeholders for items still being copied into this folder, in
    /// their sorted place, unless the real item is already listed.
    private func withGhosts(_ items: [FileItem]) -> [FileItem] {
        let ghosts = isShowingCollection || flatView != .off ? [] : JobQueue.shared.ghosts(in: currentURL)
        shownGhosts = Set(ghosts.map { PathUtil.identity($0.target) })
        guard !ghosts.isEmpty else { return items }
        let present = Set(items.map { PathUtil.identity($0.url) })
        var extra: [FileItem] = []
        for ghost in ghosts where !present.contains(PathUtil.identity(ghost.target)) {
            if ghostSources[ghost.source] == nil,
               let values = try? ghost.source.resourceValues(forKeys: Set(FileItem.resourceKeys)) {
                ghostSources[ghost.source] = FileItem(url: ghost.source, values: values)
            }
            guard let source = ghostSources[ghost.source] else { continue }
            let item = FileItem(ghostOf: source, at: ghost.target)
            if item.isHidden && !filter.showHidden { continue }
            extra.append(item)
        }
        guard !extra.isEmpty else { return items }
        return FileSorter.sort(items + extra, by: sortOrder)
    }

    /// Rebuilds the listing when ghosts arrive in, or leave, this folder, and
    /// repaints progress on visible cells when active ghosts remain.
    private func jobsDidChange() {
        guard listing != nil, !isShowingCollection else { return }
        let ghosts = Set(JobQueue.shared.ghosts(in: currentURL).map { PathUtil.identity($0.target) })
        if ghosts != shownGhosts {
            if ghosts.isEmpty { ghostSources.removeAll() }
            applyListing()
            return
        }
        guard !ghosts.isEmpty else { return }
        switch viewMode {
        case .details: detailsView.refreshGhostDisplay()
        case .list: listView.refreshGhostDisplay()
        case .columns: columnsView.refreshGhostDisplay()
        case .icons, .thumbnails: break
        }
    }

    // MARK: - Unmounted volumes

    /// A pane showing a volume that was unmounted or ejected (a network share,
    /// a disk) goes to the home folder instead of an empty mount point.
    func volumeDidUnmount(_ volume: URL?) {
        guard let volume, currentURL.isFileURL else { return }
        let root = volume.standardizedFileURL.path
        let here = currentURL.standardizedFileURL.path
        guard here == root || here.hasPrefix(root.hasSuffix("/") ? root : root + "/") else { return }
        navigate(to: URL(fileURLWithPath: NSHomeDirectory()))
    }

    // MARK: - External changes

    /// Follow the folder currently shown. Results collections have no single
    /// directory to watch, so they keep the listing they were built from.
    private func updateDirectoryWatch() {
        if ProcessInfo.processInfo.environment["LISTER_STRESS"] != nil,
           ProcessInfo.processInfo.environment["LISTER_STRESS_WATCH"] == nil {
            directoryWatcher.stop()
            return
        }
        guard !isShowingCollection, currentURL.isFileURL else {
            directoryWatcher.stop()
            return
        }
        directoryWatcher.watch(currentURL)
    }

    private func directoryDidChange(changedPaths: Set<String>, metadataPaths: Set<String>, rescan: Bool) {
        // The watcher keeps watching the previous folder until a listing of the
        // new one arrives, so a change on the Mac can land while the pane is
        // already showing a server. It says nothing about that folder.
        guard currentURL.isFileURL else { return }
        // FSEvents streams are always recursive. When not in Flat View or Columns
        // view, ignore deep descendant writes (e.g. ~/Library/Caches when viewing ~)
        // unless they touch the watched folder directly or an expanded subfolder.
        if !rescan, flatView == .off, viewMode != .columns, !changedPaths.isEmpty,
           let watched = directoryWatcher.watchedPath,
           let resolved = directoryWatcher.resolvedWatchedPath {
            let expandedResolved: Set<String> = expandedFolders.isEmpty ? [] : Set(expandedFolders.flatMap { path -> [String] in
                let r = DirectoryWatcher.canonicalPath(for: path)
                return r == path ? [path] : [path, r]
            })
            let relevant = changedPaths.contains { eventPath in
                if eventPath == watched || eventPath == resolved { return true }
                let parent = Self.parentPath(of: eventPath)
                if parent == watched || parent == resolved { return true }
                if !expandedResolved.isEmpty && (expandedResolved.contains(eventPath) || expandedResolved.contains(parent)) {
                    return true
                }
                return false
            }
            guard relevant else { return }
        }
        // Map resolved metadata paths back to watchedPath prefix when symlinked (e.g. /var vs /private/var).
        if !metadataPaths.isEmpty {
            if let watched = directoryWatcher.watchedPath,
               let resolved = directoryWatcher.resolvedWatchedPath,
               watched != resolved {
                let prefix = resolved == "/" ? "/" : resolved + "/"
                let mappedPrefix = watched == "/" ? "/" : watched + "/"
                for path in metadataPaths {
                    pendingMetadataPaths.insert(path)
                    if path.hasPrefix(prefix) {
                        pendingMetadataPaths.insert(mappedPrefix + path.dropFirst(prefix.count))
                    }
                }
            } else {
                pendingMetadataPaths.formUnion(metadataPaths)
            }
        }
        pendingFullRescan = pendingFullRescan || rescan
        externalRefreshPending = true
        scheduleExternalRefresh()
    }

    private static func parentPath(of path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return "" }
        if slash == path.startIndex { return "/" }
        return String(path[..<slash])
    }

    /// Waits for a quiet 0.25 s so a burst of changes (an unzip, a build)
    /// becomes one reload.
    private func scheduleExternalRefresh() {
        externalRefreshWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.refreshFromDisk() }
        externalRefreshWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    /// A change from another process: reload in place without dropping the
    /// selection or recalculating every folder total already on screen. Sort,
    /// filter, grouping, flat view and view mode carry over as they are. A
    /// manual Refresh, by contrast, recalculates folder totals.
    /// Checked by `--verify-external-refresh`, which changes files from
    /// separate processes rather than from Lister.
    private func refreshFromDisk() {
        guard externalRefreshPending, !reloadInFlight else { return }
        guard !isShowingCollection, currentURL.isFileURL else {
            externalRefreshPending = false
            return
        }
        // Reloading during an in-place rename would destroy its field editor.
        // The find bar survives a reload: applyListing recomputes its preview
        // against the new listing, so what was typed is not lost.
        guard !inlineRenameActive else { return }
        // Deliberately leave `pendingSelection` alone. The read is
        // asynchronous, and arrowing through the list (or Quick Look) while it
        // runs should keep the item the person has reached. `applyListing`
        // carries the selection current at that point over by path, rather
        // than the one from when the refresh started.
        reload(preservingFolderSizes: true)
    }

    /// Test access: whether the current folder is being watched.
    var isWatchingDirectory: Bool { directoryWatcher.isWatching }
    /// Test access: whether the pane-level drop outline is visible.
    var isShowingPaneDropFeedback: Bool { paneDropFeedback.isActive }

    private func resumeDeferredExternalRefresh() {
        guard externalRefreshPending, !inlineRenameActive else { return }
        refreshFromDisk()
    }

    /// The count of what the quick filter hides, and a tint on the options
    /// button while any quick filter is in force.
    private func updateFilterIndicators() {
        let active = filter.hasQuickFilter
        filterOptionsButton.contentTintColor = active ? .controlAccentColor : .secondaryLabelColor
        filterField.textColor = filter.hasInvalidPattern ? .systemRed : .labelColor
        let userHidden = hiddenByUser.count
        if filter.showEverything {
            filterCountLabel.stringValue = userHidden > 0 ? "\(userHidden) hidden" : "Everything"
            filterCountLabel.toolTip = userHidden > 0
                ? "Click to show the items hidden by Select."
                : "Show Everything is on. Click to turn it off."
            return
        }
        filterCountLabel.toolTip = "Click to show the hidden items"
        guard active || userHidden > 0, let listing else {
            filterCountLabel.stringValue = ""
            return
        }
        let shown = listing.visibleItems
        var baseFiles = 0, baseFolders = 0
        for item in listing.allItems {
            if !filter.showHidden && item.isHidden { continue }
            if item.isDirectory { baseFolders += 1 } else { baseFiles += 1 }
        }
        var shownFiles = 0, shownFolders = 0
        for item in shown {
            if item.isDirectory { shownFolders += 1 } else { shownFiles += 1 }
        }
        let hiddenFiles = baseFiles - shownFiles
        let hiddenFolders = baseFolders - shownFolders
        var parts: [String] = []
        if hiddenFiles > 0 { parts.append("\(hiddenFiles) file\(hiddenFiles == 1 ? "" : "s")") }
        if hiddenFolders > 0 { parts.append("\(hiddenFolders) folder\(hiddenFolders == 1 ? "" : "s")") }
        if userHidden > 0 { parts.append("\(userHidden) by Select") }
        filterCountLabel.stringValue = parts.isEmpty ? "" : parts.joined(separator: ", ") + " hidden"
    }

    // MARK: - Filter options

    @objc private func showFilterOptions(_ sender: NSButton) {
        activate()
        let menu = NSMenu()
        func option(_ title: String, _ keyPath: WritableKeyPath<FileFilter, Bool>) {
            let item = NSMenuItem(title: title, action: #selector(toggleFilterOption(_:)), keyEquivalent: "")
            item.target = self
            item.state = filter[keyPath: keyPath] ? .on : .off
            item.representedObject = FilterOption(keyPath: keyPath)
            menu.addItem(item)
        }
        option("Show Everything", \.showEverything)
        let checkboxes = NSMenuItem(title: "Checkbox Mode", action: #selector(toggleCheckboxMode), keyEquivalent: "")
        checkboxes.target = self
        checkboxes.state = checkboxMode ? .on : .off
        menu.addItem(checkboxes)
        menu.addItem(.separator())
        option("Ignore Diacritics", \.ignoreDiacritics)
        option("Match Any Word", \.matchAnyWord)
        option("Partial Matching", \.partialMatching)
        option("Use Regular Expression", \.useRegex)
        menu.addItem(.separator())
        option("Hide Files", \.hideFiles)
        option("Hide Folders", \.hideFolders)
        if flatView != .off { option("Filter Folders in Flat View", \.filterFoldersInFlatView) }
        menu.addItem(.separator())

        let saved = NSMenuItem(title: "Saved Filters", action: nil, keyEquivalent: "")
        let savedMenu = NSMenu()
        for (name, text) in Preferences.shared.savedFilters.sorted(by: { $0.key.localizedStandardCompare($1.key) == .orderedAscending }) {
            let entry = NSMenuItem(title: name, action: #selector(applySavedFilter(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = name
            entry.toolTip = text
            savedMenu.addItem(entry)
        }
        if !savedMenu.items.isEmpty { savedMenu.addItem(.separator()) }
        let save = NSMenuItem(title: "Save Current Filter…", action: #selector(saveCurrentFilter), keyEquivalent: "")
        save.target = self
        save.isEnabled = !filter.pattern.trimmingCharacters(in: .whitespaces).isEmpty
        savedMenu.addItem(save)
        saved.submenu = savedMenu
        menu.addItem(saved)
        menu.addItem(.separator())

        let types = NSMenuItem(title: "File Types", action: nil, keyEquivalent: "")
        types.submenu = fileTypesMenu()
        menu.addItem(types)
        let clear = NSMenuItem(title: "Clear File Types", action: #selector(clearFilterTypes), keyEquivalent: "")
        clear.target = self
        clear.isEnabled = !filter.types.isEmpty
        menu.addItem(clear)

        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 2), in: sender)
    }

    @objc private func applySavedFilter(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String, let text = Preferences.shared.savedFilters[name] else { return }
        filterText = text
    }

    @objc private func saveCurrentFilter() {
        let alert = NSAlert()
        alert.messageText = "Save this filter as"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.placeholderString = "Filter name"
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        guard Interaction.confirm(alert) else { return }
        saveFilter(named: field.stringValue)
    }

    /// Keeps the current filter text under a name, for `?name` and the menu.
    func saveFilter(named name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        var filters = Preferences.shared.savedFilters
        filters[trimmed] = filter.pattern
        Preferences.shared.savedFilters = filters
    }

    private final class FilterOption: NSObject {
        let keyPath: WritableKeyPath<FileFilter, Bool>
        init(keyPath: WritableKeyPath<FileFilter, Bool>) { self.keyPath = keyPath }
    }

    @objc private func toggleFilterOption(_ sender: NSMenuItem) {
        guard let option = sender.representedObject as? FilterOption else { return }
        filter[keyPath: option.keyPath].toggle()
        reFilterLocally()
    }

    private func fileTypesMenu() -> NSMenu {
        let menu = NSMenu()
        let entries = FileTypes.entries(in: listing?.allItems ?? [])
        func add(_ entry: FileTypes.Entry) {
            let item = NSMenuItem(title: "\(entry.title)  (\(entry.count))", action: #selector(toggleFilterType(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = entry.token
            item.state = filter.types.contains(entry.token) ? .on : .off
            menu.addItem(item)
        }
        entries.groups.forEach(add)
        if !entries.groups.isEmpty && !entries.extensions.isEmpty { menu.addItem(.separator()) }
        entries.extensions.forEach(add)
        if menu.items.isEmpty {
            let none = NSMenuItem(title: "No files", action: nil, keyEquivalent: "")
            none.isEnabled = false
            menu.addItem(none)
        }
        return menu
    }

    @objc private func toggleFilterType(_ sender: NSMenuItem) {
        guard let token = sender.representedObject as? String else { return }
        if filter.types.contains(token) { filter.types.remove(token) } else { filter.types.insert(token) }
        reFilterLocally()
    }

    @objc private func clearFilterTypes() {
        filter.types = []
        reFilterLocally()
    }

    /// Evaluates the pane's status bar definition against the current state.
    ///
    /// The definition comes from preferences and is Opus's own syntax, so the bar
    /// changes with `Set STATUSBAR` or a different preset without this changing.
    private func refreshStatusBar() {
        guard let listing else { return }
        var context = StatusBarContext(
            allItems: listing.allItems,
            visibleItems: listing.visibleItems,
            selectedItems: selectedItems,
            viewMode: viewMode,
            isSource: isActivePane,
            showEverything: filter.showEverything,
            formatLock: formatLocked,
            volume: volume,
            folderSizes: folderSizes)
        context.groupCount = groups.count
        statusBar.update(definition: statusBarDefinition, context: context)
    }

    /// The status bar's text as one string. Used by the UI checks, which cannot
    /// measure a drawn bar. Empty when the bar is hidden.
    var statusBarText: String { isStatusBarVisible ? statusBar.accessibilityText : "" }

    /// Whether the status bar is showing. Opus's `Set STATUSBAR`.
    var isStatusBarVisible: Bool { statusAreaHeight.constant > 0 }

    func setStatusBarVisible(_ visible: Bool) {
        guard isStatusBarVisible != visible else { return }
        statusAreaHeight.constant = visible ? 23 : 0
        statusArea.isHidden = !visible
    }

    // MARK: - History

    private func redirectLockedNavigation(_ target: URL) -> Bool {
        guard target != currentURL, tabLock == .locked || tabLock == .reuseUnlocked else { return false }
        onLockedNavigation?(target)
        return true
    }

    private func clearNavigationFilter() {
        filter.pattern = ""
        filterField.stringValue = ""
    }

    func goBack() {
        if let previous = backStack.last, redirectLockedNavigation(previous) { return }
        guard let previous = backStack.popLast() else { return }
        rememberSelection()
        forwardStack.append(currentURL)
        currentURL = previous
        clearNavigationFilter()
        pendingSelection = selectionByFolder[previous] ?? []
        applyRememberedFormat()
        updatePathBar()
        NotificationCenter.default.post(name: .paneDidNavigate, object: self)
        reload()
    }

    func goForward() {
        if let next = forwardStack.last, redirectLockedNavigation(next) { return }
        guard let next = forwardStack.popLast() else { return }
        rememberSelection()
        backStack.append(currentURL)
        currentURL = next
        clearNavigationFilter()
        pendingSelection = selectionByFolder[next] ?? []
        applyRememberedFormat()
        updatePathBar()
        NotificationCenter.default.post(name: .paneDidNavigate, object: self)
        reload()
    }

    var canGoBack: Bool { !backStack.isEmpty }
    var canGoForward: Bool { !forwardStack.isEmpty }
    var canGoUp: Bool {
        ArchiveSupport.parentOutOfArchive(of: currentURL) != nil || PathUtil.parent(of: currentURL) != nil
    }

    /// Opus's `Go UP BACK`: when the folder before this one in the history is
    /// the parent, going up is going back, which keeps the parent's old
    /// selection. Otherwise the folder just left is selected in the parent.
    func goUp() {
        if let outside = ArchiveSupport.parentOutOfArchive(of: currentURL), let (archive, _) = ArchiveSupport.owner(of: currentURL) {
            navigate(to: outside)
            pendingSelection = [archive]
            return
        }
        guard let parent = PathUtil.parent(of: currentURL) else { return }
        let child = currentURL
        if backStack.last == parent {
            goBack()
            if selectionByFolder[parent]?.isEmpty ?? true { pendingSelection = [child] }
            return
        }
        navigate(to: parent)
        pendingSelection = [child]
    }

    // MARK: - Selection & opening

    var selectedItems: [FileItem] {
        switch viewMode {
        case .details: return detailsView.selectedItems
        case .list: return listView.selectedItems
        case .icons, .thumbnails: return iconsView.selectedItems
        case .columns: return columnsView.selectedItems
        }
    }

    var selectionCount: Int {
        switch viewMode {
        case .details: return detailsView.selectionCount
        case .list: return listView.selectionCount
        case .icons, .thumbnails: return iconsView.selectionCount
        case .columns: return columnsView.selectionCount
        }
    }

    var checkedItems: [FileItem] {
        allItems.filter { checkedURLs.contains($0.url) }
    }

    var checkedCount: Int { checkedItems.count }

    /// Test access: whether the cells are showing checkboxes.
    var isShowingCheckboxes: Bool { checkboxMode }

    func setCheckboxMode(_ enabled: Bool) {
        guard checkboxMode != enabled else { return }
        if !enabled {
            let checked = checkedURLs
            checkboxMode = false
            checkedURLs.removeAll()
            syncCheckboxSettings()
            let items = allItems
            let checkedRows = IndexSet(items.indices.filter { checked.contains(items[$0].url) })
            switch Preferences.shared.checkboxModeExit {
            case .clear:
                break
            case .select:
                selectRows(checkedRows)
            case .addToSelection:
                let selected = Set(selectedItems.map(\.url))
                let kept = IndexSet(items.indices.filter { selected.contains(items[$0].url) })
                selectRows(kept.union(checkedRows))
            }
            refreshCheckboxDisplay()
            refreshStatusBar()
            syncCheckboxToolbar()
            return
        }
        checkboxMode = true
        syncCheckboxSettings()
        refreshCheckboxDisplay()
        refreshStatusBar()
        syncCheckboxToolbar()
    }

    private func syncCheckboxToolbar() {
        (view.window?.windowController as? MainWindowController)?.syncCheckboxToolbar()
    }

    @objc func toggleCheckboxMode() { setCheckboxMode(!checkboxMode) }

    func toggleChecked(_ item: FileItem) {
        if checkedURLs.contains(item.url) {
            checkedURLs.remove(item.url)
        } else {
            checkedURLs.insert(item.url)
        }
        refreshCheckboxDisplay(changed: Set([item.url]))
    }

    /// Space in checkbox mode toggles every selected row.
    func toggleCheckedForSelection() {
        let selected = selectedItems
        guard !selected.isEmpty else { return }
        for item in selected {
            if checkedURLs.contains(item.url) { checkedURLs.remove(item.url) }
            else { checkedURLs.insert(item.url) }
        }
        refreshCheckboxDisplay(changed: Set(selected.map(\.url)))
    }

    func selectionToCheckboxes() {
        checkedURLs = Set(selectedItems.map(\.url))
        if !checkboxMode { checkboxMode = true }
        syncCheckboxSettings()
        refreshCheckboxDisplay()
    }

    func checkboxesToSelection() {
        let checked = Set(checkedURLs)
        let items = allItems
        selectRows(IndexSet(items.indices.filter { checked.contains(items[$0].url) }))
    }

    private func syncCheckboxSettings() {
        detailsView.showsCheckboxes = checkboxMode
        detailsView.checkedURLs = checkedURLs
        listView.showsCheckboxes = checkboxMode
        listView.checkedURLs = checkedURLs
        iconsView.showsCheckboxes = checkboxMode
        iconsView.checkedURLs = checkedURLs
        columnsView.showsCheckboxes = checkboxMode
        columnsView.checkedURLs = checkedURLs
    }

    /// Repaints checkboxes in the visible view only. The other views already
    /// have the new `checkedURLs`, so they draw it when they are shown or
    /// scrolled; reloading all four views made Space wait on hidden icon cells.
    private func refreshCheckboxDisplay(changed urls: Set<URL>? = nil) {
        syncCheckboxSettings()
        switch viewMode {
        case .details: detailsView.refreshCheckboxDisplay(for: urls)
        case .list: listView.refreshCheckboxDisplay(for: urls)
        case .icons, .thumbnails: iconsView.refreshCheckboxDisplay(for: urls)
        case .columns: columnsView.refreshCheckboxDisplay(for: urls)
        }
    }

    var allItems: [FileItem] {
        switch viewMode {
        case .details: return detailsView.allItems
        case .list: return listView.allItems
        case .icons, .thumbnails: return iconsView.allItems
        case .columns: return columnsView.allItems
        }
    }

    private func open(_ item: FileItem) {
        if item.isBrowsable || ArchiveSupport.isArchive(item.url) && !item.isDirectory && item.url.isFileURL {
            navigate(to: item.url)
        } else {
            openFiles([item])
        }
    }

    /// Opens documents in their default apps. Remote ones are downloaded to a
    /// cache folder first; changes made there stay local.
    private func openFiles(_ items: [FileItem]) {
        let local = items.filter { $0.url.isFileURL }
        local.forEach { NSWorkspace.shared.open($0.url) }
        let remote = items.filter { !$0.url.isFileURL && !$0.isDirectory }
        guard !remote.isEmpty else { return }
        statusBar.update(message: "Downloading \(remote.count == 1 ? remote[0].name : "\(remote.count) items")…")
        statusBar.beginBusy()
        let cache = FileManager.default.temporaryDirectory.appendingPathComponent("lister-remote-open")
            .appendingPathComponent(UUID().uuidString)
        let request = FileOperationRequest(kind: .copy, sources: remote.map(\.url), destination: cache, policy: .keepBoth)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            try? FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
            let report = FileOperations().perform(request)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.statusBar.endBusy()
                    self?.refreshStatusBar()
                    report.succeeded.forEach { NSWorkspace.shared.open($0) }
                    if !report.failures.isEmpty { self?.presentReport(report) }
                }
            }
        }
    }

    func openSelection() {
        let selection = selectedItems
        guard !selection.isEmpty else { return }
        // Opening many items at once mirrors Finder: folders navigate nowhere,
        // documents open in their default app.
        let enterable: (FileItem) -> Bool = { $0.isBrowsable || (!$0.isDirectory && $0.url.isFileURL && ArchiveSupport.isArchive($0.url)) }
        if selection.count == 1, enterable(selection[0]) {
            navigate(to: selection[0].url)
            return
        }
        openFiles(selection.filter { !enterable($0) })
    }

    func selectAll() {
        if checkboxMode {
            checkedURLs = Set(allItems.map(\.url))
            refreshCheckboxDisplay()
            return
        }
        switch viewMode {
        case .details: detailsView.selectAll()
        case .list: listView.selectAll()
        case .icons, .thumbnails: iconsView.selectAll()
        case .columns: columnsView.selectAll()
        }
    }

    func invertSelection() {
        if checkboxMode {
            let everything = allItems
            checkedURLs = Set(everything.filter { !checkedURLs.contains($0.url) }.map(\.url))
            refreshCheckboxDisplay()
            return
        }
        let selected = Set(selectedItems.map(\.url))
        let everything = allItems
        let inverted = IndexSet(everything.enumerated().compactMap { selected.contains($0.element.url) ? nil : $0.offset })
        selectRows(inverted)
    }

    /// Selects the given rows in whichever view is showing.
    /// Adds the items an evaluator expression is true for to the selection.
    func selectMatching(expression: String) {
        let items = allItems
        var rows = IndexSet(items.indices.filter { ItemEvaluation.matches(expression, items[$0]) })
        let current = Set((checkboxMode ? checkedItems : selectedItems).map(\.url))
        rows.formUnion(IndexSet(items.indices.filter { current.contains(items[$0].url) }))
        if checkboxMode {
            checkedURLs = Set(rows.map { items[$0].url })
            refreshCheckboxDisplay()
        } else {
            selectRows(rows)
        }
    }

    func currentScrollAnchor() -> ScrollAnchor? {
        switch viewMode {
        case .details: return detailsView.scrollAnchor()
        case .list: return listView.scrollAnchor()
        case .icons, .thumbnails: return iconsView.scrollAnchor()
        case .columns: return columnsView.scrollAnchor()
        }
    }

    private func restoreScrollAnchor(_ anchor: ScrollAnchor) {
        switch viewMode {
        case .details: detailsView.restore(anchor)
        case .list: listView.restore(anchor)
        case .icons, .thumbnails: iconsView.restore(anchor)
        case .columns: columnsView.restore(anchor)
        }
    }

    func selectRows(_ indexes: IndexSet) {
        let before = Set(selectedItems.map(\.url))
        switch viewMode {
        case .details: detailsView.selectRows(indexes)
        case .list: listView.selectRows(indexes)
        case .icons, .thumbnails: iconsView.selectRows(indexes)
        case .columns: columnsView.selectRows(indexes)
        }
        lastDeselected = before.subtracting(selectedItems.map(\.url))
    }

    /// `Select RESELECT`: restore the items the previous selection command
    /// removed, when they are still in the listing.
    func reselect() {
        guard !lastDeselected.isEmpty else { return }
        let wanted = Set(lastDeselected.map { $0.standardizedFileURL.path })
        let items = allItems
        selectRows(IndexSet(items.indices.filter { wanted.contains(items[$0].url.standardizedFileURL.path) }))
    }

    /// `Select MAKEVISIBLE`: scroll the first selected item into view without
    /// changing the selection.
    func makeSelectionVisible() {
        let selected = Set(selectedItems.map { $0.url.standardizedFileURL.path })
        guard !selected.isEmpty else { return }
        let items = allItems
        selectRows(IndexSet(items.indices.filter { selected.contains(items[$0].url.standardizedFileURL.path) }))
    }

    /// Applies a pattern to the listing: the Select by Pattern sheet and Opus's
    /// `Select PATTERN=`.
    func selectMatching(_ pattern: String, action: SelectionPattern.Action) {
        let items = allItems
        let matched = SelectionPattern.matches(items.map(\.name), pattern: pattern)
        let selected = Set((checkboxMode ? checkedItems : selectedItems).map(\.url))
        let current = IndexSet(items.enumerated().compactMap { selected.contains($0.element.url) ? $0.offset : nil })
        let result = SelectionPattern.apply(action, matched: matched, to: current)
        if checkboxMode {
            checkedURLs = Set(result.map { items[$0].url })
            refreshCheckboxDisplay()
        } else {
            selectRows(result)
        }
    }

    /// Applies a decoded `Select` request. `reference` is the pane whose names
    /// `SOURCETODEST` / `DESTTOSOURCE` compare against.
    func applySelect(_ request: SelectRequest, reference: PaneView? = nil) {
        let items = allItems
        let source = checkboxMode ? checkedItems : selectedItems
        let selected = Set(source.map(\.url))
        var context = SelectContext(items: items, selection: IndexSet(items.indices.filter { selected.contains(items[$0].url) }))
        if let reference {
            context.referenceNames = reference.allItems.map(\.name)
            context.referenceSelectedNames = (reference.checkboxMode ? reference.checkedItems : reference.selectedItems).map(\.name)
        }
        let result = SelectEngine.apply(request, to: context)
        if checkboxMode {
            checkedURLs = Set(result.map { items[$0].url })
            refreshCheckboxDisplay()
        } else {
            selectRows(result)
        }
    }

    func moveSelection(_ move: SelectEngine.Move, keepSelection: Bool) {
        let items = allItems
        let selected = Set(selectedItems.map(\.url))
        let current = IndexSet(items.indices.filter { selected.contains(items[$0].url) })
        selectRows(SelectEngine.move(move, in: items.count, selection: current, keepSelection: keepSelection))
    }

    /// Selections saved by `Select SAVE`: one per pane, and named ones shared
    /// by every pane.
    private var savedSelection: [URL] = []
    private static var namedSelections: [String: [URL]] = [:]

    func saveSelection(named name: String?) {
        let urls = (checkboxMode ? checkedItems : selectedItems).map(\.url)
        if let name { Self.namedSelections[name] = urls } else { savedSelection = urls }
    }

    func restoreSelection(named name: String?, ignorePath: Bool, keepSelection: Bool) {
        let saved = name.map { Self.namedSelections[$0] ?? [] } ?? savedSelection
        let items = allItems
        let wanted = ignorePath ? Set(saved.map(\.lastPathComponent)) : Set(saved.map { $0.standardizedFileURL.path })
        var restored = IndexSet(items.indices.filter {
            ignorePath ? wanted.contains(items[$0].name) : wanted.contains(items[$0].url.standardizedFileURL.path)
        })
        if keepSelection {
            let selected = Set((checkboxMode ? checkedItems : selectedItems).map(\.url))
            restored.formUnion(IndexSet(items.indices.filter { selected.contains(items[$0].url) }))
        }
        if checkboxMode {
            checkedURLs = Set(restored.map { items[$0].url })
            refreshCheckboxDisplay()
        } else {
            selectRows(restored)
        }
    }

    /// Selects what differs from the other pane, so a copy can follow.
    func selectComparing(_ criterion: FolderCompare.Criterion) {
        guard let other = otherPaneProvider?() else { return }
        selectRows(FolderCompare.select(criterion, in: allItems, against: other.allItems))
    }

    /// Selects every file whose contents repeat an earlier file in the listing.
    func selectDuplicates() {
        let items = allItems
        let extras = Set(Duplicates.extraCopies(in: items).map(\.url))
        selectRows(IndexSet(items.enumerated().compactMap { extras.contains($0.element.url) ? $0.offset : nil }))
    }

    /// Builds the Select by Pattern prompt. Kept separate so the keyboard-focus
    /// check can exercise the real alert without running it.
    func makeSelectPatternAlert(_ action: SelectionPattern.Action) -> (alert: NSAlert, field: NSTextField) {
        let alert = NSAlert()
        alert.messageText = action == .remove ? "Deselect by Pattern" : "Select by Pattern"
        alert.informativeText = "Type part of a name, or a pattern such as *.jpg. Separate several with commas."
        alert.addButton(withTitle: action == .remove ? "Deselect" : "Select")
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        alert.accessoryView = field
        FormKeyLoop.prepare(alert)
        return (alert, field)
    }

    func promptSelectPattern(_ action: SelectionPattern.Action) {
        if Interaction.automaticAnswer != nil { return }
        let prompt = makeSelectPatternAlert(action)
        guard prompt.alert.runModal() == .alertFirstButtonReturn else { return }
        selectMatching(prompt.field.stringValue, action: action)
    }

    /// Deselects everything, which is Opus's `Select NONE`.
    func deselectAll() {
        if checkboxMode {
            checkedURLs.removeAll()
            refreshCheckboxDisplay()
            return
        }
        selectRows(IndexSet())
    }

    /// Hides selected or unselected items in the current view. `pattern` limits
    /// the operation to matching names; `scope` is Opus's `=files` / `=dirs`.
    func hideSelection(hideSelected: Bool, pattern: String?, scope: SelectRequest.Scope) {
        guard let listing else { return }
        let selected = Set(selectedItems.map(\.url))
        func inScope(_ item: FileItem) -> Bool {
            switch scope {
            case .any: return true
            case .files: return !item.isDirectory
            case .dirs: return item.isDirectory
            }
        }
        let candidates = listing.visibleItems.filter {
            !hiddenByUser.contains($0.url) && inScope($0)
        }
        let query = pattern?.trimmingCharacters(in: .whitespaces) ?? ""
        let targets: [FileItem]
        if !query.isEmpty {
            let matched = Set(SelectionPattern.matches(candidates.map(\.name), pattern: query))
            targets = candidates.enumerated().compactMap { index, item in
                let hit = matched.contains(index)
                return hit == hideSelected ? item : nil
            }
        } else {
            targets = candidates.filter { hideSelected ? selected.contains($0.url) : !selected.contains($0.url) }
        }
        guard !targets.isEmpty else { return }
        hiddenByUser.formUnion(targets.map(\.url))
        applyListing()
    }

    /// Reveals items hidden by `Select HIDESEL` / `HIDEUNSEL`, optionally only
    /// files or folders.
    func revealHidden(scope: SelectRequest.Scope) {
        guard !hiddenByUser.isEmpty else { return }
        let items = listing?.allItems ?? []
        let byURL = Dictionary(items.map { ($0.url, $0) }, uniquingKeysWith: { first, _ in first })
        let reveal = hiddenByUser.filter { url in
            guard let item = byURL[url] else { return true }
            switch scope {
            case .any: return true
            case .files: return !item.isDirectory
            case .dirs: return item.isDirectory
            }
        }
        guard !reveal.isEmpty else { return }
        hiddenByUser.subtract(reveal)
        applyListing()
    }

    /// Filter Selection: narrows the view to the selected items, or shows
    /// everything again when a selection filter is already in effect.
    func toggleFilterSelection() {
        if !hiddenByUser.isEmpty {
            revealHidden(scope: .any)
        } else if !selectedItems.isEmpty {
            hideSelection(hideSelected: false, pattern: nil, scope: .any)
        } else {
            NSSound.beep()
        }
    }

    /// Test access: how many items `Select HIDESEL` / `HIDEUNSEL` are hiding.
    var hiddenSelectionCount: Int { hiddenByUser.count }

    func focusContent() {
        switch viewMode {
        case .details: detailsView.focusTable()
        case .list: listView.focusTable()
        case .icons, .thumbnails: iconsView.focusCollection()
        case .columns: columnsView.focusTable()
        }
    }

    // MARK: - Find as you type

    var isFinding: Bool { !findBar.isHidden }

    /// Opens the bar with `initial` already typed: a letter to find, `:` to
    /// select by name, `#` to select by index.
    func beginFind(initial: String) {
        if isFinding { endFind(keepingSelection: false) }
        activate()
        findSnapshot = Set(selectedItems.map(\.url))
        setFindBarSpace(true)
        findBar.show(text: initial)
        watchClicksForFind()
        findTextChanged(initial)
    }

    /// A click anywhere but the bar itself ends the search: once focus has left
    /// the field the bar can no longer be typed into, and its highlights would
    /// describe a selection the click is about to replace.
    private func watchClicksForFind() {
        stopWatchingClicksForFind()
        findClickMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] event in
            guard let self, self.isFinding, let window = self.view.window, event.window === window else { return event }
            let point = self.findBar.convert(event.locationInWindow, from: nil)
            if !self.findBar.bounds.contains(point) { self.endFind(keepingSelection: false) }
            return event
        }
    }

    private func stopWatchingClicksForFind() {
        if let findClickMonitor { NSEvent.removeMonitor(findClickMonitor) }
        findClickMonitor = nil
    }

    private func findTextChanged(_ text: String, keepingSelection: Bool = false, scrolling: Bool = true) {
        let items = allItems
        let names = items.map(\.name)
        let (mode, body) = FindAsYouType.parse(text)
        if mode != .find && findMovedSelection {
            selectRows(IndexSet(items.indices.filter { findSnapshot.contains(items[$0].url) }))
            findMovedSelection = false
        }
        switch mode {
        case .find:
            lastFind = text
            findMatches = FindAsYouType.find(names, text: text)
            previewRows = IndexSet(findMatches)
            findBar.setHint(text.isEmpty ? "" : "\(findMatches.count) match\(findMatches.count == 1 ? "" : "es")")
            // Like Opus, Find moves the selection to a single match; the
            // other matches are only highlighted. A reload under an open bar
            // keeps the selected match when it is still one, so files arriving
            // elsewhere do not pull the selection away.
            let selectedURL = keepingSelection ? selectedItems.first?.url : nil
            let current = selectedURL
                .flatMap { url in items.firstIndex { $0.url == url } }
                .flatMap { findMatches.contains($0) ? $0 : nil }
            if let target = current ?? FindAsYouType.firstMatch(names, matches: findMatches, text: text) {
                selectRows(IndexSet(integer: target))
                findMovedSelection = true
            }
        case .select:
            previewRows = FindAsYouType.select(names, body: body)
            findBar.setHint(body.isEmpty ? "type a name or pattern" : "\(previewRows.count) selected")
        case .expression:
            if let rows = FindAsYouType.selectExpression(items, body: body) {
                previewRows = rows
                findBar.setHint("\(rows.count) selected")
                findBar.setProblem(nil)
            } else {
                let expression = body.drop { $0 == "~" }.dropFirst()
                findBar.setProblem(ItemEvaluation.problem(in: String(expression)))
            }
        case .range:
            let selected = Set(selectedItems.map(\.url))
            let focus = items.firstIndex { findSnapshot.contains($0.url) || selected.contains($0.url) } ?? 0
            previewRows = FindAsYouType.range(body, count: items.count, focus: focus)
            findBar.setHint(body.isEmpty ? "e.g. 5-10, +10, -5" : "\(previewRows.count) selected")
        }
        let urls = Set(previewRows.compactMap { items.indices.contains($0) ? items[$0].url : nil })
        applyPreview(urls)
        if scrolling, !previewRows.isEmpty { scrollToPreview() }
    }

    private func applyPreview(_ urls: Set<URL>) {
        switch viewMode {
        case .details: detailsView.setPreview(urls)
        case .list: listView.setPreview(urls)
        case .icons, .thumbnails: iconsView.setPreview(urls)
        case .columns: columnsView.setPreview(urls)
        }
    }

    /// Recomputes the bar's preview after the listing was rebuilt underneath it
    /// (an external change arriving while the bar is open, or a new filter).
    /// The typed text stays as it is; only the matches and highlights move.
    private func reapplyFind() {
        guard isFinding else { return }
        findTextChanged(findBar.text, keepingSelection: true, scrolling: false)
    }

    private func clearPreview() {
        previewRows = IndexSet()
        applyPreview([])
    }

    private func scrollToPreview() {
        guard !previewRows.isEmpty else { return }
        scrollToRowsForTesting(previewRows)
    }

    func scrollToRowsForTesting(_ rows: IndexSet) {
        switch viewMode {
        case .details: detailsView.scrollToRows(rows)
        case .list: listView.scrollToRows(rows)
        case .icons, .thumbnails: iconsView.scrollToRows(rows)
        case .columns: columnsView.scrollToRows(rows)
        }
    }

    /// Test access: how many rows the find bar is previewing.
    var previewedRowCount: Int { previewRows.count }
    var findBarForTesting: FindBar { findBar }

    /// Return applies what the bar previewed. Shift adds it to the existing
    /// selection, Option-Shift removes it, and Escape leaves the selection
    /// exactly as it was when the bar opened.
    private func endFind(keepingSelection keep: Bool, modifiers: NSEvent.ModifierFlags = []) {
        stopWatchingClicksForFind()
        findBar.hide()
        setFindBarSpace(false)
        let wasFinding = FindAsYouType.parse(findBar.text).mode == .find
        if wasFinding {
            // Find has already put the selection on the match; Return and
            // Escape both leave it there, as in Opus.
        } else if keep {
            let items = allItems
            let preview = IndexSet(previewRows.filter { $0 < items.count })
            let selected = Set(selectedItems.map(\.url))
            let current = IndexSet(items.indices.filter { selected.contains(items[$0].url) })
            let result: IndexSet
            if modifiers.contains(.shift) && modifiers.contains(.option) {
                result = current.subtracting(preview)
            } else if modifiers.contains(.shift) {
                result = current.union(preview)
            } else {
                result = preview
            }
            selectRows(result)
        }
        clearPreview()
        findSnapshot = []
        findMovedSelection = false
        focusContent()
        resumeDeferredExternalRefresh()
    }

    /// F3 and Shift-F3: on to the next match of the last Find.
    func findNext(forward: Bool) {
        guard !lastFind.isEmpty else { return }
        findMatches = FindAsYouType.find(allItems.map(\.name), text: lastFind)
        let current = selectedItems.first.flatMap { item in allItems.firstIndex(of: item) }
        if let next = FindAsYouType.step(findMatches, from: current, forward: forward) {
            selectRows(IndexSet(integer: next))
        }
    }

    /// Test access: types into the bar as a person would.
    func typeIntoFindBar(_ text: String) {
        if !isFinding { beginFind(initial: String(text.prefix(1))) }
        findBar.replaceText(text)
        findTextChanged(text)
    }

    func commitFind(modifiers: NSEvent.ModifierFlags = []) {
        endFind(keepingSelection: true, modifiers: modifiers)
    }
    func cancelFind() { endFind(keepingSelection: false) }

    func focusFilter() {
        view.window?.makeFirstResponder(filterField)
    }

    func handleFilterShortcut(_ event: NSEvent) -> Bool { filterField.handleShortcut(event) }

    func clearEditingFilter() -> Bool { filterField.clearText() }

    // MARK: - Activation

    func activate() {
        guard !isActivePane else { return }
        isActivePane = true
        NotificationCenter.default.post(name: .paneDidActivate, object: self)
    }

    /// True while the viewer pane has the keyboard: the pane is still the
    /// source, but its outline turns grey so only one panel looks focused.
    var outlineDimmed = false {
        didSet { applyOutline() }
    }

    private func applyOutline() {
        let active = isActivePane
        view.layer?.borderWidth = active ? 2 : 0
        view.layer?.cornerRadius = active ? 6 : 0
        let color = outlineDimmed ? NSColor.tertiaryLabelColor : NSColor.controlAccentColor
        view.layer?.borderColor = active ? color.cgColor : nil
    }

    func setActive(_ active: Bool) {
        // No early exit on "unchanged": `activate()` flips the flag first, so the
        // outline must be applied here regardless.
        isActivePane = active
        applyOutline()
        // {ls} reports which pane is the source, so the bar follows focus.
        refreshStatusBar()
    }

    var isSource: Bool { isActivePane }

    /// Test hook: whether the pane is drawn with the active outline.
    var showsActiveOutline: Bool { (view.layer?.borderWidth ?? 0) > 0 }

    // MARK: - View mode / sorting / filtering

    func setViewMode(_ mode: ViewMode) {
        if pendingSelection == nil { pendingSelection = Set(selectedItems.map(\.url)) }
        viewMode = mode
        Preferences.shared.viewMode = mode
        rememberFormat()
        applyViewMode()
        refreshStatusBar()
    }

    /// Grid lines belong to the details table; the other modes have none.
    var showsHorizontalGridLines: Bool {
        get { detailsView.showsHorizontalGridLines }
        set { detailsView.showsHorizontalGridLines = newValue }
    }

    var showsVerticalGridLines: Bool {
        get { detailsView.showsVerticalGridLines }
        set { detailsView.showsVerticalGridLines = newValue }
    }

    private func applyViewMode() {
        detailsView?.isHidden = viewMode != .details
        listView?.isHidden = viewMode != .list
        // Icons and Thumbnails share one collection view in different sizes.
        iconsView?.isHidden = viewMode != .icons && viewMode != .thumbnails
        iconsView?.showsThumbnails = viewMode == .thumbnails
        columnsView?.isHidden = viewMode != .columns
        if listing?.url == currentURL { applyListing() } else { updateCurrentFileView() }
        // A hidden view keeps the check state but may have stale visible cells.
        // Repaint just the newly shown view; no need to rebuild all four.
        refreshCheckboxDisplay()
        focusContent()
    }

    func setFlatView(_ mode: FlatView) {
        guard mode != flatView else { return }
        flatView = mode
        pendingSelection = Set(selectedItems.map(\.url))
        reload()
    }

    func setSortOrder(_ order: ListingSort) {
        sortOrder = order
        Preferences.shared.sortOrder = order
        rememberFormat()
        reFilterLocally()
    }

    /// Labels: tags the files off the main thread, then redraws with the same files selected.
    func applyTags(_ names: [String], mode: FinderTags.Mode, to urls: [URL]) {
        guard !urls.isEmpty else { return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let failed = FinderTags.apply(names, mode: mode, to: urls)
            DispatchQueue.main.async {
                guard let self else { return }
                // Redraw with what is selected now rather than the tagged files: a
                // command chosen in the palette tags the files it was chosen with, and
                // an arrow key pressed as the palette closed may have moved on.
                self.pendingSelection = Set(self.selectedItems.map(\.url))
                self.reload()
                if !failed.isEmpty, Interaction.automaticAnswer == nil {
                    let alert = NSAlert()
                    alert.messageText = "Some tags could not be changed"
                    alert.informativeText = failed.map(\.lastPathComponent).joined(separator: "\n")
                    alert.runModal()
                }
            }
        }
    }

    // MARK: - Archives

    /// SetAttr: with nothing to change the dialog opens; otherwise the request
    /// is applied to `urls` (the selection by default).
    /// With a `completion`, failures go to it rather than to an alert, and no
    /// dialog opens when the request changes nothing.
    func changeAttributes(_ request: SetAttrRequest? = nil, urls: [URL]? = nil,
                          completion: (([String]) -> Void)? = nil) {
        let targets = urls ?? selectedItems.map(\.url)
        guard !targets.isEmpty else { completion?([]); return }
        var change = request ?? SetAttrRequest()
        if !change.changesAnything {
            guard completion == nil, let chosen = SetAttrDialog(items: targets).run() else { completion?([]); return }
            change = chosen
        }
        let final = change
        guard final.changesAnything else { completion?([]); return }
        if let completion {
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let report = AttributeEngine.apply(final, to: targets)
                DispatchQueue.main.async {
                    self?.reload()
                    (self?.view.window?.windowController as? MainWindowController)?.fileInfo.refresh()
                    completion(report.failures)
                }
            }
            return
        }
        runArchiveJob({
            let report = AttributeEngine.apply(final, to: targets)
            if !report.failures.isEmpty { throw AttributeFailure(message: report.failures.joined(separator: "\n")) }
        }, failureTitle: "Some attributes could not be changed", then: { [weak self] in
            self?.reload()
            (self?.view.window?.windowController as? MainWindowController)?.fileInfo.refresh()
        })
    }

    /// Runs archive work off the main thread; a failure shows its reason.
    func runArchiveJob(_ work: @escaping @Sendable () throws -> Void,
                       failureTitle: String = "The archive operation failed", then finish: @escaping () -> Void) {
        statusBar.update(message: "Working…")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var failure: Error?
            do { try work() } catch { failure = error }
            let outcome = failure
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if let outcome {
                        self?.archiveFailure = outcome.localizedDescription
                        if Interaction.automaticAnswer == nil {
                            let alert = NSAlert()
                            alert.messageText = failureTitle
                            alert.informativeText = outcome.localizedDescription
                            alert.runModal()
                        }
                    }
                    finish()
                }
            }
        }
    }

    /// Adds files to a new archive beside them, named after the first one.
    func createArchive(_ sources: [URL], format: ArchiveSupport.Format) {
        guard let first = sources.first else { return }
        guard ArchiveSupport.owner(of: currentURL) == nil else {
            archiveFailure = "Archives are read-only."
            return
        }
        let base = sources.count == 1 ? first.deletingPathExtension().lastPathComponent : currentURL.lastPathComponent
        let destination = ArchiveSupport.newArchiveURL(named: base, format: format, in: currentURL)
        pendingSelection = [destination]
        runArchiveJob({ try ArchiveSupport.create(sources, at: destination, format: format) },
                      then: { [weak self] in self?.reload() })
    }

    // MARK: - Expandable folders

    /// Opus's expandable folders: folders open inline in the Details view, their
    /// contents indented beneath them.
    var expandableFolders = Preferences.shared.expandableFolders
    private(set) var expandedFolders: Set<String> = []
    private var expandedCache: [String: [FileItem]] = [:]
    private var expandedLoading: Set<String> = []
    private var expandedGeneration = 0

    private func invalidateExpandedCache() {
        expandedGeneration += 1
        expandedCache.removeAll(keepingCapacity: true)
        expandedLoading.removeAll(keepingCapacity: true)
    }

    private func expanding(_ items: [FileItem]) -> ([FileItem], [String: Int]) {
        var result: [FileItem] = []
        var depths: [String: Int] = [:]
        var childFilter = filter
        childFilter.pattern = ""
        let generation = expandedGeneration
        func add(_ list: [FileItem], depth: Int) {
            for item in list {
                result.append(item)
                let path = item.url.standardizedFileURL.path
                depths[path] = depth
                guard item.isBrowsable, item.isDirectory, expandedFolders.contains(path) else { continue }
                if let cached = expandedCache[path] {
                    add(cached, depth: depth + 1)
                } else if !expandedLoading.contains(path) {
                    expandedLoading.insert(path)
                    model.load(url: item.url, order: sortOrder, filter: childFilter, flat: .off) { [weak self] listing in
                        guard let self else { return }
                        self.expandedLoading.remove(path)
                        guard self.expandedGeneration == generation else { return }
                        self.expandedCache[path] = listing.visibleItems
                        if self.expandedFolders.contains(path) {
                            self.applyListing()
                        }
                    }
                }
            }
        }
        add(items, depth: 0)
        return (result, depths)
    }

    func toggleExpansion(of item: FileItem) {
        let path = item.url.standardizedFileURL.path
        if !expandedFolders.insert(path).inserted {
            expandedFolders = expandedFolders.filter { $0 != path && !$0.hasPrefix(path + "/") }
        }
        applyListing()
    }

    /// Left and Right in the Details view, as in Finder's list: Right opens the
    /// selected folder, Left closes it, or on anything else selects the folder
    /// it is in. Returns false when the key is not for this (so it passes on).
    func expandWithArrow(right: Bool) -> Bool {
        guard expandableFolders, viewMode == .details, grouping == nil, flatView == .off,
              selectedItems.count == 1, let item = selectedItems.first else { return false }
        let path = item.url.standardizedFileURL.path
        let isFolder = item.isBrowsable && item.isDirectory
        if right {
            guard isFolder, !expandedFolders.contains(path) else { return false }
            expandSelection(true)
            return true
        }
        if isFolder, expandedFolders.contains(path) {
            expandSelection(false)
            return true
        }
        let parent = item.url.deletingLastPathComponent().standardizedFileURL.path
        guard let index = allItems.firstIndex(where: { $0.url.standardizedFileURL.path == parent }) else { return false }
        selectRows(IndexSet(integer: index))
        return true
    }

    /// Alt+Down and Alt+Up: opens or closes the selected folders.
    func expandSelection(_ expand: Bool) {
        guard expandableFolders, viewMode == .details else { return }
        var changed = false
        for item in selectedItems where item.isBrowsable && item.isDirectory {
            let path = item.url.standardizedFileURL.path
            if expand {
                changed = expandedFolders.insert(path).inserted || changed
            } else if expandedFolders.contains(path) {
                expandedFolders = expandedFolders.filter { $0 != path && !$0.hasPrefix(path + "/") }
                changed = true
            }
        }
        if changed { reFilterLocally() }
    }

    func setExpandableFolders(_ on: Bool) {
        expandableFolders = on
        if !on {
            expandedFolders = []
            invalidateExpandedCache()
        }
        reFilterLocally()
    }

    // MARK: - Folder formats

    /// Opus's format lock: while on, navigating does not change the format.
    var formatLocked = false

    /// Keeps the current format as this folder's automatic format.
    func rememberFormat() {
        guard !isShowingCollection else { return }
        var formats = Preferences.shared.autoFormats
        formats.remember(currentFormat, for: currentURL)
        Preferences.shared.autoFormats = formats
        formatSource = .remembered
        NotificationCenter.default.post(name: .paneFormatChanged, object: self)
    }

    /// Where the format on show came from; `nil` when it was carried over from
    /// the previous folder.
    private(set) var formatSource: FolderFormatSource?

    var currentFormat: FolderFormat {
        FolderFormat(viewMode: viewMode, sort: sortOrder, grouping: grouping, columns: detailsView.columnLayout,
                     thumbnails: thumbnailsOverride)
    }

    /// This folder's own choice of row thumbnails; `nil` follows Settings.
    private(set) var thumbnailsOverride: Bool?

    var showsRowThumbnails: Bool { thumbnailsOverride ?? Preferences.shared.listThumbnails }

    func setRowThumbnails(_ on: Bool?) {
        guard on != thumbnailsOverride else { return }
        thumbnailsOverride = on
        syncRowThumbnails()
        rememberFormat()
    }

    /// Hands the effective choice to the Details and List rows and redraws
    /// them when it changed.
    private func syncRowThumbnails() {
        let on = showsRowThumbnails
        guard detailsView.showsThumbnails != on || listView.showsThumbnails != on else { return }
        detailsView.showsThumbnails = on
        listView.showsThumbnails = on
        detailsView.refreshAppearance()
        listView.refreshAppearance()
    }

    static var factoryFormat: FolderFormat {
        FolderFormat(viewMode: .details, sort: .default, grouping: nil, columns: FileDetailsView.defaultColumnLayout)
    }

    func setColumnLayout(_ layout: [FormatColumn]) {
        detailsView.applyColumnLayout(layout)
        rememberFormat()
    }

    /// Save for This Folder: keeps the format on show for `folder` (and its
    /// sub-folders, if asked) until it is removed.
    func saveFormat(for folder: URL, includeSubfolders: Bool) {
        var saved = Preferences.shared.savedFormats
        saved.save(currentFormat, for: folder, includeSubfolders: includeSubfolders)
        Preferences.shared.savedFormats = saved
        var remembered = Preferences.shared.autoFormats
        remembered.forget(folder)
        Preferences.shared.autoFormats = remembered
        formatSource = FolderFormatResolver.resolve(for: currentURL, remembered: remembered, saved: saved,
                                                    userDefault: Preferences.shared.defaultFormat)?.source
        NotificationCenter.default.post(name: .paneFormatChanged, object: self)
    }

    /// Use as Default: the format on show becomes the one for every folder
    /// without its own. `clearOthers` also drops every saved and remembered format.
    func saveFormatAsDefault(clearOthers: Bool) {
        Preferences.shared.defaultFormat = currentFormat
        var remembered = Preferences.shared.autoFormats
        remembered.forget(currentURL)
        if clearOthers {
            remembered = AutoFolderFormats()
            Preferences.shared.savedFormats = SavedFolderFormats()
        }
        Preferences.shared.autoFormats = remembered
        formatSource = FolderFormatResolver.resolve(for: currentURL, remembered: remembered, saved: Preferences.shared.savedFormats,
                                                    userDefault: Preferences.shared.defaultFormat)?.source
        NotificationCenter.default.post(name: .paneFormatChanged, object: self)
    }

    /// Reset to Default: forgets this folder's own formats and shows the
    /// default (or the factory format when no default has been saved).
    func resetFormat() {
        var remembered = Preferences.shared.autoFormats
        remembered.forget(currentURL)
        Preferences.shared.autoFormats = remembered
        var saved = Preferences.shared.savedFormats
        saved.forget(currentURL)
        Preferences.shared.savedFormats = saved
        let resolved = FolderFormatResolver.resolve(for: currentURL, remembered: remembered, saved: saved,
                                                    userDefault: Preferences.shared.defaultFormat)
        apply(resolved?.format ?? Self.factoryFormat)
        formatSource = resolved?.source
        reFilterLocally()
        refreshStatusBar()
        NotificationCenter.default.post(name: .paneFormatChanged, object: self)
    }

    /// How the listing is grouped, if it is. Remembered with the folder's format.
    private(set) var grouping: Grouping?
    private(set) var groups: [ItemGroup] = []

    func setGrouping(_ new: Grouping?) {
        guard new != grouping else { return }
        grouping = new
        if new == nil { detailsView.expandAllGroups() }
        rememberFormat()
        reFilterLocally()
    }

    /// Groups by `key`; choosing the key already in use reverses the group order.
    func groupBy(_ key: GroupKey) {
        if let current = grouping, current.key == key {
            var reversed = current
            reversed.ascending.toggle()
            setGrouping(reversed)
        } else {
            setGrouping(Grouping(key: key, foldersOwnGroup: key != .size))
        }
    }

    func toggleFoldersGroup() {
        guard var current = grouping else { return }
        current.foldersOwnGroup.toggle()
        setGrouping(current)
    }

    func collapseGroups(_ collapse: Bool) {
        if collapse { detailsView.collapseAllGroups() } else { detailsView.expandAllGroups() }
    }

    /// Applies the folder's format — remembered, saved or default — unless the
    /// format is locked. Folders with none leave the display as it is.
    private func applyRememberedFormat() {
        guard !formatLocked else { return }
        guard let resolved = FolderFormatResolver.resolve(for: currentURL, remembered: Preferences.shared.autoFormats,
                                                          saved: Preferences.shared.savedFormats,
                                                          userDefault: Preferences.shared.defaultFormat) else {
            formatSource = nil
            return
        }
        apply(resolved.format)
        formatSource = resolved.source
    }

    private func apply(_ format: FolderFormat) {
        grouping = format.grouping
        if grouping == nil { detailsView.expandAllGroups() }
        sortOrder = format.sort
        sortOrder.foldersFirst = Preferences.shared.foldersFirst
        sortOrder.caseSensitive = Preferences.shared.caseSensitiveSort
        if let columns = format.columns { detailsView.applyColumnLayout(columns) }
        thumbnailsOverride = format.thumbnails
        syncRowThumbnails()
        if viewMode != format.viewMode {
            viewMode = format.viewMode
            applyViewMode()
        }
    }

    func toggleFormatLock() {
        formatLocked.toggle()
        refreshStatusBar()
    }

    var currentSortOrder: ListingSort { sortOrder }

    private var filterDebounceWork: DispatchWorkItem?

    @objc private func filterChanged() {
        let resolved = Self.resolvedFilter(filterField.stringValue)
        guard filter.pattern != resolved else { return }
        filter.pattern = resolved
        filterDebounceWork?.cancel()
        if (listing?.allItems.count ?? 0) > 1000 {
            let work = DispatchWorkItem { [weak self] in self?.reFilterLocally() }
            filterDebounceWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: work)
        } else {
            reFilterLocally()
        }
    }

    /// `?name` stands for the saved filter of that name, as a quick filter does
    /// in Opus. Anything else is used as typed.
    static func resolvedFilter(_ text: String) -> String {
        guard text.hasPrefix("?") else { return text }
        let name = String(text.dropFirst()).split(separator: ":", maxSplits: 1).first.map(String.init) ?? ""
        return Preferences.shared.savedFilters[name] ?? text
    }

    var filterText: String {
        get { filterField.stringValue }
        set {
            filterField.stringValue = newValue
            filter.pattern = Self.resolvedFilter(newValue)
            reFilterLocally()
        }
    }

    func toggleHidden() {
        filter.showHidden.toggle()
        Preferences.shared.showHidden = filter.showHidden
        syncedShowHidden = filter.showHidden
        reFilterLocally()
    }

    /// The status bar's hidden count: shows or hides hidden files in this tab
    /// only, leaving the Settings default alone.
    func toggleHiddenInTab() {
        filter.showHidden.toggle()
        reFilterLocally()
    }

    /// Test access: clicks the status bar's hidden count.
    func clickStatusBarHiddenCount() -> Bool { statusBar.clickHiddenCount() }

    /// Test access: the status bar's busy spinner.
    var isShowingSpinner: Bool { statusBar.isShowingSpinner }

    var showsHidden: Bool { filter.showHidden }

    var showsEverything: Bool { filter.showEverything }

    func toggleShowEverything() {
        filter.showEverything.toggle()
        reFilterLocally()
    }

    @objc private func countLabelClicked() {
        if !hiddenByUser.isEmpty {
            revealHidden(scope: .any)
        } else if filter.showEverything || filterCountLabel.stringValue.hasSuffix("hidden") {
            toggleShowEverything()
        }
    }

    private var syncedFolderSizes = Preferences.shared.calculateFolderSizes
    private var syncedShowHidden = Preferences.shared.showHidden
    private var syncedLabels = LabelRendering.generation

    func syncPreferences() {
        let preferences = Preferences.shared
        detailsView.syncGraphPreferences()
        syncRowThumbnails()
        // Most Settings toggles do not concern the listing at all; rebuilding
        // every pane for them is what made a checkbox click feel slow.
        let hiddenChanged = syncedShowHidden != preferences.showHidden
        syncedShowHidden = preferences.showHidden
        if syncedFolderSizes && !preferences.calculateFolderSizes {
            folderSizes = [:]
            folderSizesToRecalculate = []
            detailsView.setFolderSizes([:])
        }
        let changed = hiddenChanged
            || sortOrder.foldersFirst != preferences.foldersFirst
            || sortOrder.caseSensitive != preferences.caseSensitiveSort
            || expandableFolders != preferences.expandableFolders
            || syncedFolderSizes != preferences.calculateFolderSizes
        syncedFolderSizes = preferences.calculateFolderSizes
        if syncedLabels != LabelRendering.generation {
            syncedLabels = LabelRendering.generation
            if !changed { reFilterLocally() }
        }
        guard changed else { return }
        if hiddenChanged { filter.showHidden = preferences.showHidden }
        // The sort key and view mode belong to the folder's format now; only the
        // global sort options are shared.
        sortOrder.foldersFirst = preferences.foldersFirst
        sortOrder.caseSensitive = preferences.caseSensitiveSort
        if expandableFolders != preferences.expandableFolders {
            setExpandableFolders(preferences.expandableFolders)
        } else {
            reFilterLocally()
        }
    }

    // MARK: - Commands

    /// Where an alias or symbolic link points, if it still exists.
    static func original(of url: URL) -> URL? {
        let resolved: URL?
        if let link = try? FileManager.default.destinationOfSymbolicLink(atPath: url.path) {
            resolved = URL(fileURLWithPath: link, relativeTo: url.deletingLastPathComponent()).standardizedFileURL
        } else {
            resolved = try? URL(resolvingAliasFileAt: url, options: [.withoutUI, .withoutMounting])
        }
        guard let resolved, resolved.standardizedFileURL != url.standardizedFileURL,
              FileManager.default.fileExists(atPath: resolved.path) else { return nil }
        return resolved.standardizedFileURL
    }

    func perform(_ action: PaneAction, on item: FileItem?) {
        let pinned = pendingCommandTargets
        pendingCommandTargets = nil
        let selection = selectedItems
        let operationSelection = pinned
            ?? (checkboxMode && !checkedItems.isEmpty ? checkedItems : selection)
        let targets = operationSelection.isEmpty ? (item.map { [$0] } ?? []) : operationSelection
        // A key event is gone once a confirmation alert or an inline editor
        // takes over. Remember its toast choice for the operation it starts.
        let announces = HotkeyRegistry.shared.announcesOperation(for: NSApp.currentEvent)
        let previousAnnounces = announcesActionToast
        announcesActionToast = announces
        defer { announcesActionToast = previousAnnounces }

        switch action {
        case .open:
            if let item, selection.isEmpty { open(item) } else { openSelection() }
        case .openInNewTab:
            let folders = targets.filter(\.isDirectory)
            if folders.isEmpty { onRequestNewTab?(currentURL) }
            else { for folder in folders { onRequestNewTab?(folder.url) } }
        case .openWith:
            openWith(targets)
        case .openWithApp(let app):
            let files = targets.filter { !$0.isDirectory }.map(\.url)
            NSWorkspace.shared.open(files, withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
        case .setDefaultApp(let app):
            OpenWithApps.setDefault(app, for: targets.filter { !$0.isDirectory }.map(\.url), window: view.window)
        case .chooseDefaultApp:
            let files = targets.filter { !$0.isDirectory }.map(\.url)
            guard let type = OpenWithApps.commonType(of: files),
                  let app = OpenWithApps.chooseApplication(message: "Choose the application to open all \(OpenWithApps.typeName(type)) files.")
            else { return }
            OpenWithApps.setDefault(app, for: files, window: view.window)
        case .revealInFinder:
            SystemIntegration.revealInFinder(targets.isEmpty ? [currentURL] : targets.map(\.url))
        case .openInTerminal:
            openInTerminal()
        case .eject:
            for target in targets {
                if let volume = VolumeEjector.ejectableVolume(target.url) { VolumeEjector.eject(volume) }
            }
        case .tag(let name):
            applyTags([name], mode: .toggle, to: targets.map(\.url))
        case .clearTags:
            applyTags([], mode: .replace, to: targets.map(\.url))
        case .attributes:
            changeAttributes(urls: targets.map(\.url))
        case .archive(let format):
            createArchive(targets.map(\.url), format: format)
        case .extractHere:
            let folder = currentURL
            let archives = targets.map(\.url).filter { ArchiveSupport.isArchive($0) }
            runArchiveJob({
                for archive in archives {
                    let base = ArchiveSupport.baseName(of: archive)
                    var destination = folder.appendingPathComponent(base, isDirectory: true)
                    var number = 2
                    while FileManager.default.fileExists(atPath: destination.path) {
                        destination = folder.appendingPathComponent("\(base) \(number)", isDirectory: true)
                        number += 1
                    }
                    try ArchiveSupport.extract(archive, into: destination)
                }
            }, then: { [weak self] in self?.reload() })
        case .extractToOtherPane:
            guard let other = otherPaneProvider?() else { break }
            let archives = targets.map(\.url).filter { ArchiveSupport.isArchive($0) }
            let destination = other.currentURL
            runArchiveJob({
                for archive in archives { try ArchiveSupport.extract(archive, into: destination) }
            }, then: { [weak other] in other?.reload() })
        case .getInfo:
            showInfo(for: targets)
        case .rename:
            if targets.count > 1 {
                promptBatchRename(targets, announcesToast: announces)
            } else if let first = targets.first {
                beginInlineRename(first, announcesToast: announces)
            }
        case .renameInline:
            beginBatchInlineRename(targets, announcesToast: announces)
        case .duplicate:
            runOperation(FileOperationRequest(kind: .duplicate, sources: targets.map(\.url)))
        case .makeLink(let symbolic, let inOtherPane):
            guard !targets.isEmpty else { return }
            var destination: URL?
            if inOtherPane {
                guard let other = otherPaneProvider?()?.currentURL else { NSSound.beep(); return }
                destination = other
            }
            runOperation(FileOperationRequest(kind: symbolic ? .symlink : .alias, sources: targets.map(\.url),
                                              destination: destination, policy: .keepBoth))
        case .showOriginal:
            guard let item = targets.first, let original = Self.original(of: item.url) else { NSSound.beep(); return }
            navigate(to: original.deletingLastPathComponent())
            pendingSelection = [original]
        case .trash:
            confirmAndRun(kind: .trash, targets: targets)
        case .delete:
            confirmAndRun(kind: .delete, targets: targets)
        case .newFolder:
            createFolderInline(announcesToast: announces)
        case .copy:
            FileClipboard.copy(targets.map(\.url), asCut: false)
        case .cut:
            FileClipboard.copy(targets.map(\.url), asCut: true)
        case .paste:
            pasteFromClipboard()
        case .pasteIntoFolder:
            guard let folder = targets.first, targets.count == 1, folder.isDirectory else { return }
            pasteFromClipboard(into: folder.url)
        case .copyToOtherPane:
            guard let destination = otherPaneProvider?()?.currentURL else {
                promptTransferToFolder(targets, move: false)
                return
            }
            runOperation(FileOperationRequest(kind: .copy, sources: targets.map(\.url),
                                              destination: destination, policy: .stop))
        case .moveToOtherPane:
            guard let destination = otherPaneProvider?()?.currentURL else {
                promptTransferToFolder(targets, move: true)
                return
            }
            runOperation(FileOperationRequest(kind: .move, sources: targets.map(\.url),
                                              destination: destination, policy: .stop))
        case .moveToFolder:
            if let first = targets.first { promptMoveToFolder(first) }
        case .copyPath:
            let paths = (targets.isEmpty ? [currentURL] : targets.map(\.url))
                .map(FileClipboard.text)
                .joined(separator: "\n")
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(paths, forType: .string)
        case .selectAll:
            selectAll()
        case .invertSelection:
            invertSelection()
        case .refresh:
            reload()
        case .sortBy(let key):
            var order = sortOrder
            order.key = key
            setSortOrder(order)
        case .changeView(let mode):
            setViewMode(mode)
        }
    }

    // MARK: - Inline rename

    /// Pastes what is on the pasteboard into this folder: a move if it was cut
    /// here, otherwise a copy (a copy into its own folder gets a new name).
    func pasteFromClipboard(into folder: URL? = nil) {
        let destination = folder ?? currentURL
        var (urls, move) = FileClipboard.pending()
        if move { urls = urls.filter { PathUtil.identity($0.deletingLastPathComponent()) != PathUtil.identity(destination) } }
        if folder != nil {
            // A folder cannot be pasted into itself or one of its own subfolders.
            let target = destination.resolvingSymlinksInPath().standardizedFileURL.pathComponents
            // Only within one place: a server's /files is not the Mac's /files.
            urls = urls.filter {
                RemoteEndpoint(url: $0) != RemoteEndpoint(url: destination)
                    || !target.starts(with: $0.resolvingSymlinksInPath().standardizedFileURL.pathComponents)
            }
        }
        guard !urls.isEmpty else { return }
        runOperation(FileOperationRequest(kind: move ? .move : .copy, sources: urls, destination: destination,
                                          policy: .stop), selectResults: folder == nil)
        if move { FileClipboard.clearCut() }
    }

    /// A folder just created that should be selected and put into rename mode
    /// as soon as the listing shows it.
    private var pendingRename: URL?
    /// Remaining items in a Batch Inline Rename run.
    private var batchInlineQueue: [FileItem] = []
    private var batchInlineAnnouncesToast = false
    private var pendingBatchInlineAdvance = false
    private var listingDeferred = false
    /// The folder `paneDidShowFolder` was last posted for; refreshes of the same folder are not announced.
    private var announcedFolder: URL?
    /// New names given during a run of Up/Down moves, before the listing shows them.
    private var inlineRenamedNames: [String: String] = [:]
    /// The row Up/Down/Tab asked to edit next, picked up when the commit runs.
    private var inlineChainNext: FileItem?

    private func flushDeferredListing() {
        guard listingDeferred else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.listingDeferred, !self.inlineRenameActive else { return }
            self.applyListing()
        }
    }

    /// Renames several selected items one after another in their rows. Each
    /// accepted name advances to the next item; Escape stops the run.
    func beginBatchInlineRename(_ items: [FileItem], announcesToast: Bool = false) {
        batchInlineQueue = items
        batchInlineAnnouncesToast = announcesToast
        startNextBatchInlineRename()
    }

    private func startNextBatchInlineRename() {
        while !batchInlineQueue.isEmpty {
            let queued = batchInlineQueue.removeFirst()
            guard let item = allItems.first(where: {
                $0.url.standardizedFileURL == queued.url.standardizedFileURL
            }) else { continue }
            if beginInlineRename(item, announcesToast: batchInlineAnnouncesToast,
                                 then: { [weak self] in self?.queueBatchInlineAdvance() }) {
                return
            }
        }
    }

    /// The rename reload finishes after the operation completion, so wait for
    /// the listing to be installed before opening the next row's editor.
    private func queueBatchInlineAdvance() {
        guard !batchInlineQueue.isEmpty else {
            pendingBatchInlineAdvance = false
            return
        }
        pendingBatchInlineAdvance = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.advanceBatchInlineIfReady()
        }
    }

    private func advanceBatchInlineIfReady() {
        guard pendingBatchInlineAdvance, !inlineRenameActive else { return }
        pendingBatchInlineAdvance = false
        startNextBatchInlineRename()
    }

    /// `Rename INLINE[=mode]`: inline rename on the first selected item. With
    /// `single`, several selected items open the Rename dialog instead.
    func renameInline(selection: InlineRenameSelection?, single: Bool) {
        let targets = selectedItems
        if single && targets.count > 1 {
            perform(.rename, on: nil)
            return
        }
        guard let first = targets.first else { return }
        InlineRenamer.nextSelection = selection
        if !beginInlineRename(first, announcesToast: announcesActionToast) { InlineRenamer.nextSelection = nil }
    }

    /// Edits `item`'s name in place, in whichever view mode is showing.
    @discardableResult
    func beginInlineRename(_ item: FileItem, announcesToast: Bool = false,
                           then finished: (() -> Void)? = nil) -> Bool {
        let index = allItems.firstIndex(where: { $0.url.standardizedFileURL == item.url.standardizedFileURL })
        if viewMode != .columns {
            guard let index else { return false }
            selectRows(IndexSet(integer: index))
        }
        let proceed: () -> Void = finished ?? { [weak self] in self?.queueBatchInlineAdvance() }
        let commit: (String) -> Void = { [weak self] text in
            guard let self else { return }
            let next = self.inlineChainNext
            self.inlineChainNext = nil
            self.inlineRenameActive = false
            self.focusContent()
            let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, name != item.name else {
                self.resumeDeferredExternalRefresh()
                proceed()
                if let next { self.beginInlineRename(next, announcesToast: announcesToast) } else { self.flushDeferredListing() }
                return
            }
            Preferences.shared.recordInlineRenameName(name)
            let target = item.url.deletingLastPathComponent().appendingPathComponent(name)
            let caseOnly = name.lowercased() == item.name.lowercased()
            if !caseOnly, itemExists(at: target) {
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = "The name “\(name)” is already taken"
                alert.informativeText = "Choose a different name."
                if Interaction.automaticAnswer == nil { alert.runModal() }
                DispatchQueue.main.async {
                    guard self.beginInlineRename(item, announcesToast: announcesToast, then: finished),
                          let editor = self.view.window?.firstResponder as? NSTextView else { return }
                    editor.string = name
                    editor.selectAll(nil)
                }
                return
            }
            if next == nil { self.pendingSelection = [target] }
            self.inlineRenamedNames[item.name] = name
            self.runOperation(FileOperationRequest(kind: .rename, sources: [item.url], newName: name, policy: .stop),
                              announcesToast: announcesToast,
                              completion: { _ in proceed() })
            if let next { self.beginInlineRename(next, announcesToast: announcesToast) }
        }
        let cancel: () -> Void = { [weak self] in
            self?.batchInlineQueue.removeAll()
            self?.inlineChainNext = nil
            self?.inlineRenameActive = false
            self?.focusContent()
            self?.resumeDeferredExternalRefresh()
            self?.flushDeferredListing()
        }
        if viewMode == .columns {
            InlineRenamer.neighbors = nil
        } else {
            let url = item.url.standardizedFileURL
            let neighbour: (Int) -> Int? = { [weak self] offset in
                guard let items = self?.allItems,
                      let at = items.firstIndex(where: { $0.url.standardizedFileURL == url }),
                      items.indices.contains(at + offset) else { return nil }
                return at + offset
            }
            InlineRenamer.neighbors = InlineRenamer.Neighbors(
                item: { [weak self] offset in
                    guard let self, let i = neighbour(offset) else { return nil }
                    let neighbor = self.allItems[i]
                    return (self.inlineRenamedNames[neighbor.name] ?? neighbor.name, neighbor.isDirectory)
                },
                move: { [weak self] offset in
                    guard let self, let i = neighbour(offset) else { return false }
                    self.batchInlineQueue.removeAll()
                    self.inlineChainNext = self.allItems[i]
                    return true
                })
        }
        let started: Bool
        switch viewMode {
        case .details: started = index.map { detailsView.beginRename(at: $0, commit: commit, cancel: cancel) } ?? false
        case .list: started = index.map { listView.beginRename(at: $0, commit: commit, cancel: cancel) } ?? false
        case .icons, .thumbnails: started = index.map { iconsView.beginRename(at: $0, commit: commit, cancel: cancel) } ?? false
        case .columns: started = columnsView.beginRename(item: item, commit: commit, cancel: cancel)
        }
        if started { inlineRenameActive = true }
        return started
    }

    /// Creates the folder at once and lets the person name it in place.
    private func createFolderInline(announcesToast: Bool = false) {
        let request = FileOperationRequest(kind: .newFolder, sources: [], destination: currentURL, newName: "untitled folder")
        let undo = (view.window?.windowController as? MainWindowController)?.fileUndo
        operations.run(request, progress: { _ in }) { [weak self] report in
            undo?.record(report)
            guard let self else { return }
            if !report.failures.isEmpty { self.presentReport(report); return }
            self.notifyOperationFinished(request, report: report, announces: announcesToast)
            self.pendingRename = report.succeeded.first
            self.reload()
        }
    }

    private func startPendingRename() {
        guard let url = pendingRename else { return }
        pendingRename = nil
        guard let item = allItems.first(where: { $0.url.standardizedFileURL.path == url.standardizedFileURL.path }) else { return }
        beginInlineRename(item)
    }

    // MARK: - Single-item dialogs


    /// The multi-file Rename dialog. Nothing runs until the preview is clean.
    private func promptBatchRename(_ items: [FileItem], announcesToast: Bool = false) {
        // A headless run cannot answer a dialog, and must never rename anything.
        guard Interaction.automaticAnswer == nil else { return }

        let renamed = Set(items.map(\.name))
        let others = Set((listing?.allItems ?? []).map(\.name)).subtracting(renamed)
        let dialog = BatchRenameDialog(names: items.map(\.name), others: others)

        guard dialog.runModal() else { return }
        let changes = dialog.changes
        guard !changes.isEmpty else { return }
        Preferences.shared.recordRename(dialog.settings)
        applyRenameChanges(changes, announcesToast: announcesToast)
    }

    /// Renames the selection with a saved preset, without opening the dialog
    /// (Opus's `Rename PRESET=`). Returns how many items changed.
    @discardableResult
    func renameWithPreset(_ job: BatchRename, items: [FileItem]? = nil,
                          completion: ((FileOperationReport?) -> Void)? = nil) -> Int {
        let targets = items ?? selectedItems
        guard !targets.isEmpty else { completion?(nil); return 0 }
        let others = Set((listing?.allItems ?? []).map(\.name)).subtracting(targets.map(\.name))
        let changes = job.plan(for: targets.map(\.name), others: others).filter { $0.isChange && $0.problem == nil }
        guard !changes.isEmpty else { completion?(nil); return 0 }
        Preferences.shared.recordRename(job)
        applyRenameChanges(changes, completion: completion)
        return changes.count
    }

    private func applyRenameChanges(_ changes: [BatchRename.Entry], announcesToast: Bool = false,
                                    completion: ((FileOperationReport?) -> Void)? = nil) {
        let folder = currentURL
        let engine = operations
        let undo = (view.window?.windowController as? MainWindowController)?.fileUndo
        let selected = selectedItems.map(\.url)
        let newNames = Dictionary(changes.map { ($0.oldName, $0.newName) }, uniquingKeysWith: { first, _ in first })
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let report = engine.applyRenames(changes, in: folder)
            // The selection follows the files to their new names. A failed
            // run puts items back, so only names that now exist are used.
            let reselect = selected.map { url -> URL in
                guard url.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL,
                      let name = newNames[url.lastPathComponent] else { return url }
                let renamed = folder.appendingPathComponent(name)
                return FileManager.default.fileExists(atPath: renamed.path) ? renamed : url
            }
            DispatchQueue.main.async {
                undo?.record(report)
                self?.pendingSelection = Set(reselect)
                self?.reload()
                self?.notifyOperationFinished(FileOperationRequest(kind: .rename, sources: report.succeeded),
                                              report: report, announces: announcesToast)
                if let completion {
                    completion(report)
                    return
                }
                guard !report.failures.isEmpty, Interaction.automaticAnswer == nil else { return }
                let failure = NSAlert()
                failure.messageText = "Some items could not be renamed"
                failure.informativeText = report.failures
                    .map { "\($0.url.lastPathComponent): \($0.message)" }.joined(separator: "\n")
                failure.runModal()
            }
        }
    }

    private func promptMoveToFolder(_ item: FileItem) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Move Here"
        panel.message = "Choose a destination folder for “\(item.name)”."
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        runOperation(FileOperationRequest(kind: .move, sources: [item.url],
                                          destination: destination, policy: .stop))
    }

    private func promptTransferToFolder(_ items: [FileItem], move: Bool) {
        guard !items.isEmpty, Interaction.automaticAnswer == nil else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = move ? "Move Here" : "Copy Here"
        panel.message = "Choose a destination folder for \(items.count) selected item(s)."
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        runOperation(FileOperationRequest(kind: move ? .move : .copy, sources: items.map(\.url),
                                          destination: destination, policy: .stop))
    }

    private func openWith(_ items: [FileItem]) {
        let files = items.filter { !$0.isDirectory }
        guard let first = files.first,
              let app = OpenWithApps.chooseApplication(message: "Choose an application to open “\(first.name)”.") else { return }
        NSWorkspace.shared.open(files.map(\.url), withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
    }

    private func openInTerminal() {
        let terminal = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
        let configuration = NSWorkspace.OpenConfiguration()
        NSWorkspace.shared.open([currentURL], withApplicationAt: terminal, configuration: configuration) { _, _ in }
    }

    private func showInfo(for items: [FileItem]) {
        guard !items.isEmpty,
              let controller = view.window?.windowController as? MainWindowController else { return }
        controller.fileInfo.changeAttributes = { [weak self] urls in self?.changeAttributes(urls: urls) }
        controller.fileInfo.present(items.map(\.url), relativeTo: view.window)
    }

    private func confirmAndRun(kind: FileOperationKind, targets: [FileItem]) {
        guard !targets.isEmpty else { return }
        // Self-test runs must still opt in before touching files.
        guard Interaction.automaticAnswer != false else { return }
        // Servers have no Trash, so there a trash is a delete. It is always
        // confirmed: the "ask before deleting" setting is for local files.
        let onServer = targets.contains { RemotePath.isRemote($0.url) }
        let kind: FileOperationKind = onServer ? .delete : kind
        let verb = kind == .trash ? "Move to Trash" : (onServer ? "Delete" : "Delete Immediately")

        if kind == .delete, onServer || Preferences.shared.confirmDelete {
            let alert = NSAlert()
            alert.alertStyle = .critical
            alert.messageText = "\(verb) \(targets.count) item\(targets.count == 1 ? "" : "s")?"
            let names = targets.prefix(5).map(\.name).joined(separator: ", ")
            alert.informativeText = onServer
                ? "\(names)\(targets.count > 5 ? ", …" : "")\n\nThe server has no Trash. This cannot be undone."
                : "This cannot be undone."
            alert.addButton(withTitle: verb)
            alert.addButton(withTitle: "Cancel")
            guard Interaction.confirm(alert) else { return }
        }

        runOperation(FileOperationRequest(kind: kind, sources: targets.map(\.url)))
    }

    // MARK: - Operation plumbing

    /// Wraps conflicts: on a blocked item we ask once and re-run with the chosen
    /// policy, which keeps the engine free of UI concerns.
    func runOperation(_ request: FileOperationRequest, retryOnConflict: Bool = true,
                      selectResults: Bool = false, presentsFailures: Bool = true,
                      scriptsConsulted: Bool = false, announcesToast: Bool? = nil,
                      completion: ((FileOperationReport?) -> Void)? = nil) {
        var request = request
        let announces = announcesToast ?? announcesActionToast
        if !scriptsConsulted {
            guard let changed = ScriptEngine.beforeFileOperation(request) else {
                completion?(nil)
                return
            }
            request = changed
        }
        let isTransfer = request.kind == .copy || request.kind == .move
        if isTransfer, request.policy == .stop {
            guard let resolved = resolveConflicts(request) else {
                completion?(nil)
                return
            }
            request = resolved
        }
        let undo = (view.window?.windowController as? MainWindowController)?.fileUndo
        JobQueue.shared.enqueue(request) { [weak self] report in
            undo?.record(report)
            for failure in report.failures {
                DebugLog.shared.error("Files", "\(PathUtil.identity(failure.url)): \(failure.message)")
            }
            if report.cancelled {
                DebugLog.shared.info("Files", "\(JobQueue.title(for: request)): \(report.summary)")
            }
            guard let self else { return }

            // Copies and moves were resolved item by item up front; re-running
            // a whole move would fail for the items already moved.
            if retryOnConflict, !isTransfer, !report.failures.isEmpty,
               request.policy == .stop || request.policy == .replace {
                let conflict = report.failures.contains { $0.message.contains("already exists") }
                if conflict {
                    let policy = self.askConflictPolicy()
                    if let policy {
                        var retry = request
                        retry.policy = policy
                        self.runOperation(retry, retryOnConflict: policy != .stop, selectResults: selectResults,
                                          presentsFailures: presentsFailures, scriptsConsulted: true,
                                          announcesToast: announces, completion: completion)
                        return
                    }
                }
            }

            // Selected from the report rather than up front: a watcher reload
            // during the job would spend a selection set before the files
            // arrived, and "keep both" can give them new names.
            if selectResults, !report.succeeded.isEmpty {
                self.pendingSelection = Set(report.succeeded)
            }
            self.reload()
            self.otherPaneProvider?()?.reload()

            if presentsFailures, !report.failures.isEmpty {
                self.presentReport(report)
            } else if report.cancelled, report.failures.isEmpty, let window = self.view.window {
                Toast.show(Self.cancellationToastText(request, report: report,
                                                      otherPane: self.otherPaneProvider?()?.currentURL),
                           in: window, duration: 2.5)
            }
            self.notifyOperationFinished(request, report: report, announces: announces)
            completion?(report)
        }
    }

    /// A short toast in the window when a file operation finishes, for a key
    /// that asked for one. Failures and cancellations have their own feedback.
    private func notifyOperationFinished(_ request: FileOperationRequest, report: FileOperationReport,
                                         announces: Bool) {
        guard announces,
              !report.cancelled, report.failures.isEmpty, !report.succeeded.isEmpty,
              let window = view.window,
              let text = Self.operationToastText(request, report: report,
                                                 otherPane: otherPaneProvider?()?.currentURL) else { return }
        Toast.show(text, in: window, duration: 2.5)
    }

    static func operationToastText(_ request: FileOperationRequest, report: FileOperationReport,
                                   otherPane: URL?) -> String? {
        let count = report.succeeded.count
        guard count > 0 else { return nil }
        let items = "\(count) item\(count == 1 ? "" : "s")"
        func destination() -> String {
            guard let url = request.destination else { return "" }
            if let otherPane, PathUtil.identity(url) == PathUtil.identity(otherPane) {
                return " to the other pane"
            }
            return " to “\(url.lastPathComponent)”"
        }
        switch request.kind {
        case .copy: return "Copied \(items)\(destination())"
        case .move: return "Moved \(items)\(destination())"
        case .duplicate: return "Duplicated \(items)"
        case .trash: return "Moved \(items) to the Trash"
        case .delete: return "Deleted \(items)"
        case .alias: return "Made aliases for \(items)\(destination())"
        case .symlink: return "Made symbolic links for \(items)\(destination())"
        case .rename:
            if count == 1, let name = request.newName { return "Renamed to “\(name)”" }
            return "Renamed \(items)"
        case .newFolder:
            if let name = report.succeeded.first?.lastPathComponent { return "Created “\(name)”" }
            return "Created \(items)"
        }
    }

    static func cancellationToastText(_ request: FileOperationRequest, report: FileOperationReport,
                                      otherPane: URL?) -> String {
        guard let completed = operationToastText(request, report: report, otherPane: otherPane) else {
            return "Operation cancelled"
        }
        return "Cancelled · \(completed)"
    }

    /// Asks about each clashing item of a copy or move, as Opus does, and
    /// returns the request with those choices; nil when cancelled. An item
    /// copied into its own folder always gets a free name.
    private func resolveConflicts(_ request: FileOperationRequest) -> FileOperationRequest? {
        var request = request
        let key = { (url: URL) in url.standardizedFileURL.path }
        if let destination = request.destination.map(PathUtil.identity) {
            for source in request.sources where PathUtil.identity(source.deletingLastPathComponent()) == destination {
                request.choices[key(source)] = ConflictChoice(policy: .keepBoth)
            }
        }
        let conflicts = request.conflicts.filter { request.choices[key($0.source)] == nil }
        var forAll: ConflictPolicy?
        for (index, conflict) in conflicts.enumerated() {
            if let forAll {
                request.choices[key(conflict.source)] = ConflictChoice(policy: forAll)
                continue
            }
            let dialog = ConflictDialog(conflict: conflict, isMove: request.kind == .move,
                                        remaining: conflicts.count - index - 1)
            guard let answer = dialog.run() else { return nil }
            request.choices[key(conflict.source)] = answer.choice
            if answer.applyToAll { forAll = answer.choice.policy }
        }
        return request
    }

    private func askConflictPolicy() -> ConflictPolicy? {
        let alert = NSAlert()
        alert.messageText = "An item with the same name already exists"
        alert.informativeText = "Choose how to handle conflicting names in the destination."
        for policy in [ConflictPolicy.replace, .skip, .keepBoth] {
            alert.addButton(withTitle: policy.displayName)
        }
        alert.addButton(withTitle: "Cancel")
        // "Replace" should not be the default action for safety.
        alert.buttons.first?.keyEquivalent = ""

        switch alert.runModal() {
        case .alertFirstButtonReturn: return .replace
        case .alertSecondButtonReturn: return .skip
        case .alertThirdButtonReturn: return .keepBoth
        default: return nil
        }
    }

    private func presentReport(_ report: FileOperationReport) {
        let alert = NSAlert()
        alert.messageText = "Some items could not be processed"
        alert.informativeText = report.failures.prefix(8)
            .map { "\($0.url.lastPathComponent): \($0.message)" }
            .joined(separator: "\n")
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    // MARK: - Drag destination

    private func dropTarget(on view: NSView, paneOverlay: Bool = true,
                            location: @escaping (NSPoint) -> FileDropLocation?) -> FileDropTarget {
        let target = FileDropTarget(view: view, location: location) { [weak self] urls, destination, kind in
            self?.acceptDrop(urls: urls, destination: destination, kind: kind)
        }
        if paneOverlay {
            target.onPaneFeedback = { [weak self] active in
                self?.paneDropTint.isActive = active
                self?.paneDropFeedback.isActive = active
            }
        }
        target.springOpen = { [weak self] url in
            guard let self,
                  url.standardizedFileURL != self.currentURL.standardizedFileURL,
                  (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { return false }
            self.activate()
            self.navigate(to: url)
            return true
        }
        return target
    }

    func acceptDrop(urls: [URL], destination: URL, kind: FileOperationKind, activating: Bool = true) {
        let operation: NSDragOperation = kind == .alias ? .link : kind == .move ? .move : .copy
        guard FileDragPolicy.accepts(urls, destination: destination, operation: operation) else { return }
        if activating { activate() }
        runOperation(FileOperationRequest(kind: kind,
                                          sources: urls,
                                          destination: destination,
                                          policy: .stop))
    }

    /// Current directory, exposed for the window's tab handling and drops.
    var directoryURL: URL { currentURL }
}
