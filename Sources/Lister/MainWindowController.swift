import AppKit
import ListerCore

/// The main window: split view with two `PaneView`s, a source/destination
/// toolbar, per-pane tabs, and the responder-chain command surface.
final class MainWindowController: NSWindowController, NSSplitViewDelegate, NSWindowDelegate {

    /// Narrowest to widest the sidebar may be. It starts at the narrow end:
    /// it is a list of places, and the panes are what the window is for.
    static let sidebarWidthRange: ClosedRange<CGFloat> = 120...320
    static let viewerPaneWidthRange: ClosedRange<CGFloat> = 200...640

    private let splitView = NSSplitView()
    private var leftPaneContainer: NSView!
    private var rightPaneContainer: NSView!
    var paneDividerCount: Int { max(0, splitView.arrangedSubviews.count - 1) }
    private(set) var isDualPane = true
    private var changingPaneMode = false
    var findPanel: FindPanelController?
    var syncPanel: SyncPanelController?
    let jobsBar = JobsBar()
    /// Outermost split: sidebar | panes | viewer pane.
    private var horizontalSplit: NSSplitView?
    let sidebarController = SidebarController()
    let viewerPaneController = ViewerPaneController()
    private(set) var leftPane: PaneView!
    private(set) var rightPane: PaneView!
    /// The pane that receives commands. Opus calls this the *source* pane; the
    /// other one is the *destination*.
    var activePaneRef: PaneView { leftPane.isSource ? leftPane : rightPane }

    /// Per-pane tab stacks mirroring Opus's tab bar.
    private var leftTabs: [PaneView.TabState] = []
    private var rightTabs: [PaneView.TabState] = []
    /// Most recent last; Reopen Closed Tab pops from the end.
    private var closedTabs: [(left: Bool, index: Int, state: PaneView.TabState)] = []
    private var leftTabIndex = 0
    private var rightTabIndex = 0

    /// Opus's Navigation Lock. The two folders shown when it was switched on
    /// are the sync base; later navigation is replayed relative to them.
    private(set) var isNavigationLockOn = false
    private var navigationLockLeftBase: URL?
    private var navigationLockRightBase: URL?
    private var applyingNavigationLock = false
    private(set) var navigationLockDesynced = false
    private var navigationLockAlertVisible = false

    let fileUndo = FileUndo()
    let fileInfo = FileInfoPanel()
    private(set) lazy var folderFormat = FolderFormatPanel { [weak self] in self?.activePaneRef }

    override var undoManager: UndoManager? { fileUndo.manager }

    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? { fileUndo.manager }

    @objc func undo(_ sender: Any?) {
        guard JobQueue.shared.jobs.isEmpty else { NSSound.beep(); return }
        fileUndo.manager.undo()
    }

    @objc func redo(_ sender: Any?) {
        guard JobQueue.shared.jobs.isEmpty else { NSSound.beep(); return }
        fileUndo.manager.redo()
    }

    var root: RootAccess { RootAccess(controller: self) }

    struct RootAccess {
        let controller: MainWindowController
        var activePane: PaneView { controller.activePaneRef }
    }

    /// - Parameter restoringSavedPaths: Whether to start in the folders the last
    ///   session left. A self-test run passes `false` so it is reproducible
    ///   rather than depending on whatever the last interactive session did.
    init(restoringSavedPaths: Bool = true) {
        let window = ListerWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1040, height: 680),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false)
        window.title = "Lister"
        window.tabbingMode = .disallowed
        window.titlebarAppearsTransparent = false
        window.toolbarStyle = .unified
        window.minSize = NSSize(width: 640, height: 360)
        // The last size and position come back on the next launch. With none
        // saved, the window fills the screen's usable area. Test runs keep out of
        // it so they cannot leave an off-screen frame behind as the saved one.
        if restoringSavedPaths {
            let name = "ListerMainWindow.v2"
            let hasSavedFrame = UserDefaults.standard.string(forKey: "NSWindow Frame \(name)") != nil
            if !hasSavedFrame, let visible = NSScreen.main?.visibleFrame { window.setFrame(visible, display: false) }
            window.setFrameAutosaveName(name)
        }

        super.init(window: window)
        window.delegate = self
        fileUndo.didChange = { [weak self] in self?.allPanes().forEach { $0.reload() } }
        fileUndo.didFail = { report in
            guard Interaction.automaticAnswer == nil else { return }
            let alert = NSAlert()
            alert.messageText = "The file operation could not be fully undone or redone"
            alert.informativeText = report.failures.map { "\($0.url.lastPathComponent): \($0.message)" }.joined(separator: "\n")
            alert.addButton(withTitle: "OK")
            alert.runModal()
        }

        buildContent(restoringSavedPaths: restoringSavedPaths)
        window.onFilterShortcut = { [weak self] event in
            guard let self else { return false }
            return self.allPanes().contains { $0.handleFilterShortcut(event) }
        }
        buildToolbar()
        NotificationCenter.default.addObserver(forName: ToolbarRegistry.didChange, object: nil,
                                               queue: .main) { [weak self] _ in
            self?.syncToolbarButtons()
        }
        buildTabs()
        restorePaths()
        if restoringSavedPaths, !Preferences.shared.dualPane {
            setDualPane(false, closing: Preferences.shared.singlePaneRight ? "left" : "right")
        }
        clampToVisibleScreen()
    }

    /// Centres the window but guarantees the title bar stays on a real screen,
    /// which matters because the frame is autosaved across launches (and across
    /// monitor configurations).
    private func clampToVisibleScreen(_ target: NSScreen? = nil) {
        guard let window else { return }
        let screen = target ?? window.screen ?? NSScreen.main
        guard let visible = screen?.visibleFrame else {
            window.center()
            return
        }

        var frame = window.frame
        if !frame.intersects(visible) {
            let size = frame.size
            frame.origin = NSPoint(x: visible.midX - size.width / 2,
                                   y: visible.midY - size.height / 2)
        }
        frame.origin.x = min(max(frame.origin.x, visible.minX), max(visible.maxX - frame.width, visible.minX))
        frame.origin.y = min(max(frame.origin.y, visible.minY), max(visible.maxY - frame.height, visible.minY))
        frame.size.width = min(frame.width, visible.width)
        frame.size.height = min(frame.height, visible.height)
        window.setFrame(frame, display: false)
    }

    /// Moves the window onto `screen`, keeping its place relative to the usable
    /// area of the screen it was on. The saved frame always names one display,
    /// so a window opened for the display the user is on has to be carried there.
    func place(on screen: NSScreen) {
        guard let window else { return }
        let target = screen.visibleFrame
        func overlap(_ screen: NSScreen) -> CGFloat {
            let shared = screen.frame.intersection(window.frame)
            return shared.isNull ? 0 : shared.width * shared.height
        }
        let current = NSScreen.screens.max { overlap($0) < overlap($1) }
        guard current != screen else { return }
        let source = current?.visibleFrame ?? target
        var frame = window.frame
        frame.origin.x += target.minX - source.minX
        frame.origin.y += target.minY - source.minY
        window.setFrame(frame, display: false)
        clampToVisibleScreen(screen)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: - Construction

    private func buildContent(restoringSavedPaths: Bool) {
        guard let window else { return }

        let savedLeft = restoringSavedPaths ? Preferences.shared.lastLeftPath : nil
        let savedRight = restoringSavedPaths ? Preferences.shared.lastRightPath : nil
        // A saved local folder can be gone (an unmounted share, a removed
        // disk). Servers aren't checked: that would wait on the network.
        func restored(_ saved: String?) -> URL? {
            guard let saved else { return nil }
            let url = PathUtil.normalize(path: saved)
            guard url.isFileURL else { return url }
            var isDirectory: ObjCBool = false
            return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue ? url : nil
        }
        let startLeft = restored(savedLeft) ?? PathUtil.normalize(URL(fileURLWithPath: NSHomeDirectory()))
        let startRight = restored(savedRight) ?? URL(fileURLWithPath: "/Applications")

        leftPane = PaneView(startURL: startLeft)
        rightPane = PaneView(startURL: startRight)

        wirePaneCallbacks()
        buildLayout(in: window)
        observeNavigation()
    }

    /// Connects each pane and its folder tabs to the window's tab, drop and
    /// navigation-lock handling.
    private func wirePaneCallbacks() {
        for pane in [leftPane!, rightPane!] {
            pane.otherPaneProvider = { [weak self] in
                guard let self, self.isDualPane else { return nil }
                return pane === self.leftPane ? self.rightPane : self.leftPane
            }
            pane.onRequestNewTab = { [weak self] url in
                self?.newTab(in: pane, url: url)
            }
            pane.tabBar.onNew = { [weak self, weak pane] in
                guard let self, let pane else { return }
                self.newTab(in: pane)
            }
            pane.tabBar.onSelect = { [weak self, weak pane] index in
                guard let self, let pane else { return }
                self.selectTab(in: pane, index: index)
            }
            pane.tabBar.onClose = { [weak self, weak pane] index in
                guard let self, let pane else { return }
                self.closeTab(in: pane, index: index)
            }
            pane.tabBar.onLock = { [weak self, weak pane] index, mode in
                guard let self, let pane else { return }
                self.setTabLock(in: pane, index: index, mode: mode)
            }
            pane.tabBar.onDuplicate = { [weak self, weak pane] index in
                guard let self, let pane else { return }
                self.selectTab(in: pane, index: index)
                self.newTab(in: pane)
            }
            pane.tabBar.onMoveTab = { [weak self] sourceIndex, sourceBar, destinationBar, destinationIndex in
                guard let self else { return }
                let source: PaneView = sourceBar === self.leftPane.tabBar ? self.leftPane : self.rightPane
                let destination: PaneView = destinationBar === self.leftPane.tabBar ? self.leftPane : self.rightPane
                self.moveTab(from: source, index: sourceIndex, to: destination, at: destinationIndex)
            }
            pane.tabBar.onDropFiles = { [weak pane] urls, _, folder, kind in
                // A tab is only the destination folder here. Selecting it would
                // pull the folder the user is watching out from under them.
                pane?.acceptDrop(urls: urls, destination: folder, kind: kind, activating: false)
            }
            pane.tabBar.onDropFolders = { [weak self, weak pane] urls in
                DispatchQueue.global(qos: .userInitiated).async {
                    let folders = urls.filter { url in
                        var isDirectory: ObjCBool = false
                        return url.isFileURL && FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
                            && isDirectory.boolValue
                    }
                    DispatchQueue.main.async { [weak self, weak pane] in
                        guard let self, let pane else { return }
                        for folder in folders { self.newTab(in: pane, url: folder) }
                    }
                }
            }
            pane.onLockedNavigation = { [weak self, weak pane] url in
                guard let self, let pane else { return }
                let tabs = pane === self.leftPane ? self.leftTabs : self.rightTabs
                if pane.tabLock == .reuseUnlocked, let index = tabs.firstIndex(where: { $0.lock == .unlocked }) {
                    self.selectTab(in: pane, index: index)
                    pane.navigate(to: url)
                } else {
                    self.newTab(in: pane, url: url)
                }
            }
        }
    }

    /// The panes, sidebar and viewer pane in their split views, with the find,
    /// sync and jobs bars below.
    private func buildLayout(in window: NSWindow) {
        let leftContainer = paneContainer(for: leftPane)
        let rightContainer = paneContainer(for: rightPane)
        leftPaneContainer = leftContainer
        rightPaneContainer = rightContainer

        splitView.isVertical = true
        splitView.translatesAutoresizingMaskIntoConstraints = false
        // `.paneSplitter` gives the user a visible, draggable grip between the
        // two panes; `.thin` looks like a hairline and is hard to hit.
        splitView.dividerStyle = .paneSplitter
        splitView.delegate = self
        splitView.addArrangedSubview(leftContainer)
        splitView.addArrangedSubview(rightContainer)

        // Sidebar beside the panes, separated by a real vertical divider so the
        // user can drag it. Both live in one NSSplitView: divider 0 is the
        // sidebar, divider 1 is the pane split.
        let horizontal = NSSplitView()
        horizontal.isVertical = true
        horizontal.dividerStyle = .thin
        // Prevent AppKit from giving the sidebar a "sidebar material" that
        // visually merges with the pane column headers behind it.
        horizontal.wantsLayer = true
        horizontal.delegate = self
        horizontal.translatesAutoresizingMaskIntoConstraints = false

        // NSSplitView honours setPosition for subviews that opt into auto layout,
        // so the container must not set `translatesAutoresizingMaskIntoConstraints
        // = false` itself — only the child inside it does.
        let sidebarContainer = NSView()
        addChild(sidebarController, to: sidebarContainer)
        sidebarController.onSelect = { [weak self] url in
            self?.root.activePane.navigate(to: url)
        }
        sidebarController.onOpenInNewTab = { [weak self] url in
            self?.openInNewTab(url: url)
        }
        sidebarController.onOpenInOtherPane = { [weak self] url in
            guard let self else { return }
            if !self.isDualPane { self.setDualPane(true) }
            self.otherPane(besides: self.activePaneRef).navigate(to: url)
        }
        sidebarController.onOpenInNewWindow = { [weak self] url in
            self?.openWindow(navigatingTo: url)
        }
        sidebarController.onDropFiles = { [weak self] urls, folder, kind in
            self?.root.activePane.acceptDrop(urls: urls, destination: folder, kind: kind)
        }
        sidebarController.onPasteInto = { [weak self] folder in
            self?.root.activePane.pasteFromClipboard(into: folder)
        }

        horizontal.addArrangedSubview(sidebarContainer)
        horizontal.addArrangedSubview(splitView)

        // Same rule as the sidebar: the container keeps its autoresizing mask.
        let viewerContainer = NSView()
        addChild(viewerPaneController, to: viewerContainer)
        viewerPaneController.onFocusChange = { [weak self] focused in
            self?.leftPane.outlineDimmed = focused
            self?.rightPane.outlineDimmed = focused
        }
        viewerPaneController.onEscape = { [weak self] in self?.activePaneRef.focusContent() }
        viewerContainer.isHidden = !Preferences.shared.viewerPaneVisible
        horizontal.addArrangedSubview(viewerContainer)
        self.horizontalSplit = horizontal

        let content = NSView()
        let findPanel = FindPanelController(targetPane: { [unowned self] in self.activePaneRef })
        self.findPanel = findPanel
        let syncPanel = SyncPanelController(
            targetPane: { [unowned self] in self.activePaneRef },
            otherPane: { [unowned self] in self.isDualPane ? self.otherPane(besides: self.activePaneRef) : nil })
        self.syncPanel = syncPanel
        // The utility panel sits below both panes and collapses out of the
        // layout while hidden.
        let column = NSStackView(views: [horizontal, findPanel, syncPanel, jobsBar])
        column.orientation = .vertical
        column.spacing = 0
        column.alignment = .leading
        column.distribution = .fill
        column.translatesAutoresizingMaskIntoConstraints = false
        horizontal.setContentHuggingPriority(.defaultLow, for: .vertical)
        findPanel.setContentHuggingPriority(.required, for: .vertical)
        syncPanel.setContentHuggingPriority(.required, for: .vertical)
        jobsBar.setContentHuggingPriority(.required, for: .vertical)
        content.addSubview(column)
        NSLayoutConstraint.activate([
            horizontal.widthAnchor.constraint(equalTo: column.widthAnchor),
            findPanel.widthAnchor.constraint(equalTo: column.widthAnchor),
            syncPanel.widthAnchor.constraint(equalTo: column.widthAnchor),
            jobsBar.widthAnchor.constraint(equalTo: column.widthAnchor),
        ])
        // The window uses a full-size content view so the sidebar's material can
        // run to the top edge, which means the content view spans the title bar
        // too. Scroll views inset themselves for that automatically, but the
        // panes' path bar and header are plain views and would otherwise be laid
        // out underneath the toolbar. The safe area is exactly the title bar and
        // toolbar, so everything below it starts where it should.
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: content.safeAreaLayoutGuide.topAnchor),
            column.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            column.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            column.trailingAnchor.constraint(equalTo: content.trailingAnchor),
        ])
        window.contentView = content

        // The sidebar must be able to reach a sensible width but must never
        // push the panes out of the way, so it is bounded rather than merely
        // minimum-sized.
        sidebarContainer.widthAnchor.constraint(greaterThanOrEqualToConstant: Self.sidebarWidthRange.lowerBound).isActive = true
        sidebarContainer.widthAnchor.constraint(lessThanOrEqualToConstant: Self.sidebarWidthRange.upperBound).isActive = true

        // Apply the saved geometry only once the window is actually on screen:
        // before that NSSplitView sizes its subviews to fill the window, and any
        // position set here is overwritten (and then autosaved) on first layout.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.applySavedGeometry()
        }
    }

    private func observeNavigation() {
        NotificationCenter.default.addObserver(forName: .paneDidActivate, object: nil, queue: .main) { [weak self] note in
            guard let self, let pane = note.object as? PaneView,
                  pane === self.leftPane || pane === self.rightPane else { return }
            guard self.isDualPane || pane.view.superview?.isHidden == false else { return }
            self.leftPane.setActive(pane === self.leftPane)
            self.rightPane.setActive(pane === self.rightPane)
            self.refreshTabs()
            self.updateTitle()
        }

        // Navigating the active pane changes the title too, not just focusing
        // another pane.
        NotificationCenter.default.addObserver(forName: .paneDidNavigate, object: nil, queue: .main) { [weak self] note in
            guard let self, let pane = note.object as? PaneView,
                  pane === self.leftPane || pane === self.rightPane else { return }
            self.saveTab(in: pane)
            self.refreshTabs()
            if pane === self.activePaneRef { self.updateTitle() }
            if !pane.isShowingCollection, ArchiveSupport.owner(of: pane.directoryURL) == nil {
                Preferences.shared.recordRecentFolder(pane.directoryURL)
            }
            self.applyNavigationLock(from: pane)
        }

        // Selection changes reach the viewer pane from `PaneView.selectionChanged`.
        for name in [Notification.Name.paneDidNavigate, .paneDidActivate] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                guard let self, let pane = note.object as? PaneView, pane === self.activePaneRef else { return }
                self.refreshViewerPane()
            }
        }
    }

    private func paneContainer(for pane: PaneView) -> NSView {
        let container = NSView()
        addChild(pane, to: container)
        return container
    }

    private func addChild(_ controller: NSViewController, to container: NSView) {
        guard let child = controller.view as NSView? else { return }
        child.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(child)
        NSLayoutConstraint.activate([
            child.topAnchor.constraint(equalTo: container.topAnchor),
            child.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            child.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            child.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        ])
    }

    private func buildToolbar() {
        guard let window else { return }
        let toolbar = NSToolbar(identifier: "ListerMain")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = true
        window.toolbar = toolbar
        window.toolbar?.autosavesConfiguration = true
        syncNavigationLockState()
        // Let AppKit restore the saved layout before adding or removing items.
        DispatchQueue.main.async { [weak self] in self?.syncToolbarButtons() }
    }

    private func buildTabs() {
        leftTabs = [leftPane.captureTab()]
        rightTabs = [rightPane.captureTab()]
        leftTabIndex = 0
        rightTabIndex = 0
        refreshTabs()
    }

    func captureWorkspace(named name: String) -> Workspace {
        saveTab(in: leftPane)
        saveTab(in: rightPane)
        func tabs(_ states: [PaneView.TabState]) -> [WorkspaceTab] {
            states.map { WorkspaceTab(url: $0.url, lock: $0.lock.rawValue, home: $0.home) }
        }
        return Workspace(name: name, left: tabs(leftTabs), right: tabs(rightTabs),
                         leftIndex: leftTabIndex, rightIndex: rightTabIndex,
                         dualPane: isDualPane, sourceRight: activePaneRef === rightPane)
    }

    func restoreWorkspace(_ workspace: Workspace) {
        let savedDualPane = Preferences.shared.dualPane
        let savedSinglePaneRight = Preferences.shared.singlePaneRight
        defer {
            Preferences.shared.dualPane = savedDualPane
            Preferences.shared.singlePaneRight = savedSinglePaneRight
        }
        func states(_ saved: [WorkspaceTab], fallback: PaneView) -> [PaneView.TabState] {
            saved.map { tab in
                var state = fallback.captureTab()
                state.url = tab.url
                state.back = []
                state.forward = []
                state.selection = []
                state.lock = PaneView.TabLock(rawValue: tab.lock) ?? .unlocked
                state.home = tab.home
                state.resolveFormatOnRestore = true
                return state
            }
        }
        // Reconstruct the panes before switching mode: setDualPane can clone a
        // tab when bringing back a previously closed pane.
        if !isDualPane { setDualPane(true, remember: true) }
        leftTabs = states(workspace.left, fallback: leftPane)
        rightTabs = states(workspace.right, fallback: rightPane)
        if leftTabs.isEmpty { leftTabs = [leftPane.captureTab()] }
        if rightTabs.isEmpty { rightTabs = [rightPane.captureTab()] }
        leftTabIndex = min(max(0, workspace.leftIndex), leftTabs.count - 1)
        rightTabIndex = min(max(0, workspace.rightIndex), rightTabs.count - 1)
        leftPane.restoreTab(leftTabs[leftTabIndex], resolveFormat: true)
        rightPane.restoreTab(rightTabs[rightTabIndex], resolveFormat: true)
        makeSource(workspace.sourceRight ? rightPane : leftPane)
        if !workspace.dualPane { setDualPane(false, closing: workspace.sourceRight ? "left" : "right") }
        refreshTabs()
        updateTitle()
    }

    private func restorePaths() {
        updateTitle()
        updateStatusForActivePane()
    }

    // MARK: - Tabs

    private func newTab(in pane: PaneView, url: URL? = nil, selecting selection: [URL] = []) {
        saveTab(in: pane)
        var state = pane.captureTab()
        state.url = PathUtil.normalize(url ?? pane.directoryURL)
        state.back = []
        state.forward = []
        state.selection = Set(selection)
        state.lock = .unlocked
        state.home = nil
        if pane === leftPane {
            leftTabs.append(state)
            leftTabIndex = leftTabs.count - 1
        } else {
            rightTabs.append(state)
            rightTabIndex = rightTabs.count - 1
        }
        pane.restoreTab(state, resolveFormat: true)
        makeSource(pane)
        refreshTabs()
        resetNavigationLockSync()
        updateTitle()
        postTabChange(.paneTabOpened, pane: pane, index: pane === leftPane ? leftTabIndex : rightTabIndex, url: state.url)
    }

    /// Moves a tab within its strip or into the other pane's strip. The moved
    /// tab keeps its folder, history, view format and lock. It becomes the
    /// destination's selected tab; the source falls back to its neighbour if
    /// the tab that left was the one on screen.
    private func moveTab(from sourcePane: PaneView, index sourceIndex: Int,
                         to destinationPane: PaneView, at proposedIndex: Int) {
        saveTab(in: leftPane)
        saveTab(in: rightPane)

        let sourceIsLeft = sourcePane === leftPane
        var sourceTabs = sourceIsLeft ? leftTabs : rightTabs
        guard sourceTabs.indices.contains(sourceIndex), sourceTabs.count > 1 else { return }
        let moved = sourceTabs[sourceIndex]
        let sourceSelection = sourceIsLeft ? leftTabIndex : rightTabIndex

        if sourcePane === destinationPane {
            var tabs = sourceTabs
            var insertion = min(max(proposedIndex, 0), tabs.count)
            tabs.remove(at: sourceIndex)
            if sourceIndex < insertion { insertion -= 1 }
            tabs.insert(moved, at: insertion)
            var selection: Int
            if sourceIndex == sourceSelection {
                selection = insertion
            } else {
                selection = sourceSelection - (sourceIndex < sourceSelection ? 1 : 0)
                if insertion <= selection { selection += 1 }
            }
            selection = min(max(selection, 0), tabs.count - 1)
            if sourceIsLeft {
                leftTabs = tabs
                leftTabIndex = selection
            } else {
                rightTabs = tabs
                rightTabIndex = selection
            }
            refreshTabs()
            resetNavigationLockSync()
            return
        }

        sourceTabs.remove(at: sourceIndex)
        let nextSource = sourceIndex < sourceSelection
            ? sourceSelection - 1
            : min(sourceSelection, sourceTabs.count - 1)
        if sourceIsLeft {
            leftTabs = sourceTabs
            leftTabIndex = nextSource
        } else {
            rightTabs = sourceTabs
            rightTabIndex = nextSource
        }

        var destinationTabs = destinationPane === leftPane ? leftTabs : rightTabs
        let insertion = min(max(proposedIndex, 0), destinationTabs.count)
        destinationTabs.insert(moved, at: insertion)
        if destinationPane === leftPane {
            leftTabs = destinationTabs
            leftTabIndex = insertion
        } else {
            rightTabs = destinationTabs
            rightTabIndex = insertion
        }

        if sourceIndex == sourceSelection {
            sourcePane.restoreTab(sourceTabs[nextSource])
        }
        destinationPane.restoreTab(moved)
        makeSource(destinationPane)
        refreshTabs()
        resetNavigationLockSync()
        updateTitle()
    }

    /// Opens `url` as a new tab on the active pane.
    func openInNewTab(url: URL, selecting selection: [URL] = []) {
        newTab(in: activePaneRef, url: url, selecting: selection)
    }

    /// Opens a new Lister and navigates its active pane to `url`.
    ///
    /// This is Opus's `Go <path> NEW`.
    func openWindow(navigatingTo url: URL) {
        guard let delegate = NSApp.delegate as? AppDelegate else { return }
        delegate.openWindow().activePaneRef.navigate(to: url)
    }

    func newTabInActivePane() {
        openInNewTab(url: activePaneRef.directoryURL)
    }

    var activeTabCount: Int { activePaneRef === leftPane ? leftTabs.count : rightTabs.count }
    var canCloseCurrentTab: Bool {
        activePaneRef.tabLock == .unlocked && (activeTabCount > 1 || isDualPane)
    }

    func closeCurrentTab() {
        closeTab(in: activePaneRef, index: activePaneRef === leftPane ? leftTabIndex : rightTabIndex)
    }

    var canReopenClosedTab: Bool { !closedTabs.isEmpty }

    /// Puts the last closed tab back where it was. If closing it collapsed
    /// its pane, the window returns to dual pane.
    func reopenLastClosedTab() {
        guard let entry = closedTabs.popLast() else { return }
        let pane: PaneView = entry.left ? leftPane : rightPane
        let paneHidden = !isDualPane && pane !== activePaneRef
        if !paneHidden { saveTab(in: pane) }
        var tabs = entry.left ? leftTabs : rightTabs
        let index = min(entry.index, tabs.count)
        tabs.insert(entry.state, at: index)
        if entry.left {
            leftTabs = tabs
            leftTabIndex = index
        } else {
            rightTabs = tabs
            rightTabIndex = index
        }
        pane.restoreTab(entry.state)
        if paneHidden {
            setDualPane(true, remember: true, newSource: true)
        } else {
            makeSource(pane)
            refreshTabs()
        }
        resetNavigationLockSync()
        postTabChange(.paneTabOpened, pane: pane, index: index, url: entry.state.url)
    }

    func cycleTab(by step: Int = 1) {
        let left = activePaneRef === leftPane
        let count = left ? leftTabs.count : rightTabs.count
        guard count > 1 else { return }
        selectTab(in: activePaneRef, index: ((left ? leftTabIndex : rightTabIndex) + step + count) % count)
    }

    private func saveTab(in pane: PaneView) {
        if pane === leftPane, leftTabs.indices.contains(leftTabIndex) {
            leftTabs[leftTabIndex] = pane.captureTab()
        } else if pane === rightPane, rightTabs.indices.contains(rightTabIndex) {
            rightTabs[rightTabIndex] = pane.captureTab()
        }
    }

    func setTabLock(in pane: PaneView, index: Int, mode: PaneView.TabLock) {
        saveTab(in: pane)
        var tabs = pane === leftPane ? leftTabs : rightTabs
        guard tabs.indices.contains(index) else { return }
        if tabs[index].lock == .unlocked || mode == .unlocked {
            tabs[index].home = mode == .unlocked ? nil : tabs[index].url
        }
        tabs[index].lock = mode
        if pane === leftPane { leftTabs = tabs } else { rightTabs = tabs }
        if index == (pane === leftPane ? leftTabIndex : rightTabIndex) {
            pane.tabLock = mode
            pane.tabHome = tabs[index].home
        }
        refreshTabs()
    }

    /// The folders of `pane`'s tabs in strip order, and the shown tab's index.
    /// The shown tab's saved state can lag behind the pane, so its folder is
    /// read from the pane. A hidden pane has no tabs.
    func tabList(of pane: PaneView) -> (urls: [URL], selected: Int) {
        let left = pane === leftPane
        var urls = (left ? leftTabs : rightTabs).map(\.url)
        let selected = left ? leftTabIndex : rightTabIndex
        if urls.indices.contains(selected) { urls[selected] = pane.directoryURL }
        return (urls, selected)
    }

    func selectTab(in pane: PaneView, index: Int) {
        let left = pane === leftPane
        let tabs = left ? leftTabs : rightTabs
        guard tabs.indices.contains(index) else { return }
        let current = left ? leftTabIndex : rightTabIndex
        if index == current, pane.tabLock == .allowChanges, let home = pane.tabHome {
            pane.navigate(to: home)
        }
        if index != current {
            saveTab(in: pane)
            if left { leftTabIndex = index } else { rightTabIndex = index }
            pane.restoreTab(tabs[index])
        }
        makeSource(pane)
        refreshTabs()
        resetNavigationLockSync()
    }

    /// Closes a tab; false when it doesn't exist, is locked, or is the only
    /// tab of the only pane.
    @discardableResult
    func closeTab(in pane: PaneView, index: Int) -> Bool {
        let left = pane === leftPane
        saveTab(in: pane)
        var tabs = left ? leftTabs : rightTabs
        guard tabs.indices.contains(index) else { return false }
        guard tabs[index].lock == .unlocked else { return false }
        let closing = tabs[index].url
        if tabs.count > 1 || isDualPane {
            closedTabs.append((left, index, tabs[index]))
            if closedTabs.count > 20 { closedTabs.removeFirst() }
        }
        if tabs.count == 1 {
            guard isDualPane else { return false }
            setDualPane(false, closing: left ? "left" : "right")
            if left {
                leftTabs = []
                leftTabIndex = 0
            } else {
                rightTabs = []
                rightTabIndex = 0
            }
            refreshTabs()
            postTabChange(.paneTabClosed, pane: pane, index: index, url: closing)
            return true
        }
        let oldIndex = left ? leftTabIndex : rightTabIndex
        tabs.remove(at: index)
        let nextIndex = index < oldIndex ? oldIndex - 1 : min(oldIndex, tabs.count - 1)
        if left {
            leftTabs = tabs
            leftTabIndex = nextIndex
        } else {
            rightTabs = tabs
            rightTabIndex = nextIndex
        }
        if index == oldIndex { pane.restoreTab(tabs[nextIndex]) }
        makeSource(pane)
        refreshTabs()
        resetNavigationLockSync()
        postTabChange(.paneTabClosed, pane: pane, index: index, url: closing)
        return true
    }

    private func postTabChange(_ name: Notification.Name, pane: PaneView, index: Int, url: URL) {
        NotificationCenter.default.post(name: name, object: pane, userInfo: ["index": index, "url": url])
    }

    private func refreshTabs() {
        leftPane.tabBar.update(urls: leftTabs.map(\.url), selected: leftTabIndex,
                               source: leftPane.isSource, side: "left", canCloseLast: isDualPane, locks: leftTabs.map(\.lock))
        rightPane.tabBar.update(urls: rightTabs.map(\.url), selected: rightTabIndex,
                                source: rightPane.isSource, side: "right", canCloseLast: isDualPane, locks: rightTabs.map(\.lock))
    }

    var tabSummary: String {
        "tabs=\(leftTabs.count),\(rightTabs.count) activeTabs=\(leftTabIndex + 1),\(rightTabIndex + 1)"
    }

    // MARK: - Window state

    func updateTitle() {
        let pane = activePaneRef
        let name = pane.directoryURL.lastPathComponent
        window?.title = name.isEmpty ? pane.directoryURL.path : name
        window?.subtitle = Format.abbreviatedPath(pane.directoryURL)
        sidebarController.select(url: pane.directoryURL)
        syncToolbarViewMode()
        syncCheckboxToolbar()
    }

    private func updateStatusForActivePane() {
        updateTitle()
    }

    private var appliedInitialGeometry = false

    func windowDidBecomeKey(_ notification: Notification) {
        guard !appliedInitialGeometry else { return }
        appliedInitialGeometry = true
        applySavedGeometry()
    }

    func windowWillClose(_ notification: Notification) {
        // A server folder needs its whole address; its path alone would
        // come back as a local folder that doesn't exist.
        Preferences.shared.lastLeftPath = PathUtil.identity(leftPane.directoryURL)
        Preferences.shared.lastRightPath = PathUtil.identity(rightPane.directoryURL)
    }

    // MARK: - Split view

    /// Spare window width belongs to the panes. Left alone, NSSplitView resizes
    /// every subview in proportion, so a sidebar that started narrow grew with
    /// the window and ended up a third of it. Only a drag of the divider (or
    /// `setPosition`) changes the sidebar's width.
    func splitView(_ splitView: NSSplitView, shouldAdjustSizeOfSubview view: NSView) -> Bool {
        guard splitView === horizontalSplit else { return true }
        return view !== splitView.arrangedSubviews.first && view !== splitView.arrangedSubviews.last
    }

    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposedMinimumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        if splitView === horizontalSplit {
            if dividerIndex == 1 {
                let sidebarWidth = splitView.arrangedSubviews.first.map { $0.isHidden ? 0 : $0.frame.width } ?? 0
                return max(proposedMinimumPosition, splitView.bounds.width - Self.viewerPaneWidthRange.upperBound, sidebarWidth + 420)
            }
            return max(proposedMinimumPosition, Self.sidebarWidthRange.lowerBound)
        }
        return max(proposedMinimumPosition, 260)
    }

    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposedMaximumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        if splitView === horizontalSplit {
            if dividerIndex == 1 {
                return min(proposedMaximumPosition, splitView.bounds.width - Self.viewerPaneWidthRange.lowerBound)
            }
            return min(proposedMaximumPosition, Self.sidebarWidthRange.upperBound, splitView.bounds.width - 420)
        }
        return min(proposedMaximumPosition, splitView.bounds.width - 260)
    }

    func splitView(_ splitView: NSSplitView, shouldHideDividerAt dividerIndex: Int) -> Bool {
        if splitView === self.splitView { return !isDualPane }
        guard splitView === horizontalSplit else { return false }
        return dividerIndex == 0
            ? (horizontalSplit?.arrangedSubviews.first?.isHidden ?? false)
            : !isViewerPaneVisible
    }

    func splitViewDidResizeSubviews(_ notification: Notification) {
        guard let view = notification.object as? NSSplitView else { return }
        if view === horizontalSplit {
            // Only a drag of the divider is a choice. Layout passes resize the
            // sidebar too, and saving those turned an accidental width into the
            // one restored at every launch.
            let width = view.arrangedSubviews.first?.frame.width ?? 0
            if NSApp.currentEvent?.type == .leftMouseDragged, Self.sidebarWidthRange.contains(width) {
                Preferences.shared.sidebarWidth = Double(width)
            }
            let viewerWidth = viewerPaneWidth
            if NSApp.currentEvent?.type == .leftMouseDragged, isViewerPaneVisible,
               Self.viewerPaneWidthRange.contains(viewerWidth) {
                Preferences.shared.viewerPaneWidth = Double(viewerWidth)
            }
            return
        }
        guard view === splitView, isDualPane, !changingPaneMode, splitView.bounds.width > 0,
              NSApp.currentEvent?.type == .leftMouseDragged else { return }
        Preferences.shared.splitFraction = Double(splitView.arrangedSubviews[0].frame.width / splitView.bounds.width)
    }

    // MARK: - Commands invoked by the controller layer

    func allPanes() -> [PaneView] { [leftPane, rightPane] }

    func otherPane(besides pane: PaneView) -> PaneView {
        pane === leftPane ? rightPane : leftPane
    }

    /// Makes `pane` the source, which is Opus's `Set STATE=Source` and the same
    /// thing clicking in the pane does. The other pane becomes the destination.
    func makeSource(_ pane: PaneView) {
        guard isDualPane || pane === activePaneRef else { return }
        pane.activate()
        pane.focusContent()
        updateTitle()
    }

    func swapPanes() {
        // Exchange what the panes hold rather than navigating both: that is a
        // redraw from memory, not two directory reads.
        saveTab(in: leftPane)
        saveTab(in: rightPane)
        leftPane.exchangeContents(with: rightPane)
        swap(&leftTabs, &rightTabs)
        swap(&leftTabIndex, &rightTabIndex)
        refreshTabs()
        resetNavigationLockSync()
        activePaneRef.focusContent()
        updateTitle()
    }

    /// The sidebar's current width, for the UI checks.
    var sidebarWidth: CGFloat { horizontalSplit?.arrangedSubviews.first?.frame.width ?? 0 }

    /// Whether the sidebar (Opus's folder tree) is showing.
    var isSidebarVisible: Bool {
        guard let sidebar = horizontalSplit?.arrangedSubviews.first else { return false }
        return !sidebar.isHidden
    }

    /// Shows or hides the sidebar. This is Opus's `Set TREE=On|Off|Toggle`.
    func setSidebar(visible: Bool) {
        guard let horizontal = horizontalSplit, let sidebar = horizontal.arrangedSubviews.first else { return }
        guard sidebar.isHidden == visible else { return }
        sidebar.isHidden = !visible
        horizontal.adjustSubviews()
    }

    func toggleSidebar() {
        setSidebar(visible: !isSidebarVisible)
    }

    /// The viewer pane's current width, for the UI checks.
    var viewerPaneWidth: CGFloat { horizontalSplit?.arrangedSubviews.last?.frame.width ?? 0 }

    var isViewerPaneVisible: Bool {
        guard let viewer = horizontalSplit?.arrangedSubviews.last else { return false }
        return !viewer.isHidden
    }

    func setViewerPane(visible: Bool) {
        guard let horizontal = horizontalSplit, let viewer = horizontal.arrangedSubviews.last else { return }
        guard viewer.isHidden == visible else { return }
        viewer.isHidden = !visible
        Preferences.shared.viewerPaneVisible = visible
        horizontal.adjustSubviews()
        if visible {
            positionViewerPane()
            refreshViewerPane(immediately: true)
        } else {
            viewerPaneController.clear()
        }
    }

    /// Points the viewer pane at the active pane's selected file.
    func refreshViewerPane(immediately: Bool = false) {
        guard isViewerPaneVisible else { return }
        let selected = activePaneRef.selectedItems
        let target: ViewerTarget
        var info: FileItem?
        if selected.count > 1 {
            target = .message("\(selected.count) items selected")
        } else if let item = selected.first {
            info = item
            if item.isBrowsable {
                target = .message("Folder")
            } else if RemotePath.isRemote(item.url) || ArchiveSupport.owner(of: item.url) != nil {
                target = .message("Can't preview this file here")
            } else {
                target = FileTypes.previewRoute(of: item, plainTextAsText: Preferences.shared.viewerPlainTextAsText) == .quickLook
                    ? .quickLook(item.url) : .textOrQuickLook(item.url)
            }
        } else {
            target = .message("No file selected")
        }
        viewerPaneController.show(target, info: info, immediately: immediately)
    }

    /// After a change in Settings.
    func viewerPreferencesChanged() {
        guard viewerPaneController.applyPreferences() else { return }
        refreshViewerPane(immediately: true)
    }

    func toggleViewerPane() {
        setViewerPane(visible: !isViewerPaneVisible)
    }

    private func positionViewerPane() {
        guard let horizontal = horizontalSplit, horizontal.bounds.width > 0 else { return }
        let range = Self.viewerPaneWidthRange
        let width = min(max(Preferences.shared.viewerPaneWidth, range.lowerBound), range.upperBound)
        horizontal.setPosition(horizontal.bounds.width - width, ofDividerAt: 1)
    }

    /// Single display keeps the source unless an explicit closing side is given.
    /// Retain the hidden pane's tabs so `remember` can bring them back intact.
    func setDualPane(_ enabled: Bool, closing side: String? = nil, remember: Bool = false, newSource: Bool = false) {
        guard enabled != isDualPane else { return }
        changingPaneMode = true
        defer { changingPaneMode = false }
        if !enabled { _ = setNavigationLock(false) }
        let source = activePaneRef
        if enabled {
            let opened = otherPane(besides: source)
            isDualPane = true
            // Rebuild in left/right order even when the right pane was kept.
            for container in splitView.arrangedSubviews { container.removeFromSuperview() }
            for container in [leftPaneContainer!, rightPaneContainer!] {
                container.isHidden = false
                splitView.addArrangedSubview(container)
            }
            let openedTabs = opened === leftPane ? leftTabs : rightTabs
            if !remember || openedTabs.isEmpty {
                let clone = source.captureTab()
                if opened === leftPane {
                    leftTabs = [clone]
                    leftTabIndex = 0
                } else {
                    rightTabs = [clone]
                    rightTabIndex = 0
                }
                opened.restoreTab(clone)
            }
            splitView.adjustSubviews()
            splitView.setPosition(splitView.bounds.width * Preferences.shared.splitFraction, ofDividerAt: 0)
            makeSource(newSource ? opened : source)
        } else {
            let kept = side == "left" ? rightPane! : (side == "right" ? leftPane! : source)
            makeSource(kept)
            isDualPane = false
            Preferences.shared.singlePaneRight = kept === rightPane
            leftPane.view.superview?.isHidden = kept !== leftPane
            rightPane.view.superview?.isHidden = kept !== rightPane
            let closed = kept === leftPane ? rightPaneContainer! : leftPaneContainer!
            closed.removeFromSuperview()
            splitView.adjustSubviews()
        }
        Preferences.shared.dualPane = enabled
        refreshTabs()
        syncNavigationLockState()
    }

    @objc func toggleDualPane(_ sender: Any?) { setDualPane(!isDualPane) }

    // MARK: - Navigation Lock

    /// Switches Navigation Lock on or off, returning false when there is no
    /// second file display to mirror.
    @discardableResult
    func setNavigationLock(_ enabled: Bool) -> Bool {
        guard !enabled || isDualPane else { return false }
        if enabled {
            if !isNavigationLockOn {
                navigationLockLeftBase = leftPane.directoryURL
                navigationLockRightBase = rightPane.directoryURL
            }
            isNavigationLockOn = true
        } else {
            isNavigationLockOn = false
            navigationLockLeftBase = nil
            navigationLockRightBase = nil
            navigationLockDesynced = false
        }
        syncNavigationLockState()
        return true
    }

    @objc func toggleNavigationLock(_ sender: Any?) {
        guard setNavigationLock(!isNavigationLockOn) else { NSSound.beep(); return }
    }

    /// Makes the folders currently shown the new sync positions. This is the
    /// "reset" action from Opus's out-of-sync message.
    func resetNavigationLockSync() {
        guard isNavigationLockOn, isDualPane else { return }
        navigationLockLeftBase = leftPane.directoryURL
        navigationLockRightBase = rightPane.directoryURL
        navigationLockDesynced = false
        syncNavigationLockState()
    }

    private func syncNavigationLockState() {
        if let item = window?.toolbar?.items.first(where: { $0.itemIdentifier == ItemID.navLock }) {
            item.image = Symbol.image(isNavigationLockOn ? "link.circle.fill" : "link.circle", size: 15)
            item.toolTip = isNavigationLockOn ? "Navigation Lock (On)" : "Navigation Lock"
            item.isEnabled = isDualPane
        }
    }

    private func applyNavigationLock(from pane: PaneView) {
        guard isNavigationLockOn, isDualPane, !applyingNavigationLock,
              let leftBase = navigationLockLeftBase,
              let rightBase = navigationLockRightBase else { return }
        let shown = pane.directoryURL
        guard !pane.isShowingCollection,
              ArchiveSupport.owner(of: shown) == nil else { return }
        let base = pane === leftPane ? leftBase : rightBase
        let targetBase = pane === leftPane ? rightBase : leftBase
        guard let relative = Self.relativePathComponents(of: shown, from: base) else {
            navigationLockDidDesync()
            return
        }
        let target = relative.reduce(targetBase) { $0.appendingPathComponent($1) }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: target.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            navigationLockDidDesync()
            return
        }
        let other = otherPane(besides: pane)
        guard other.directoryURL != target else {
            navigationLockDesynced = false
            return
        }
        navigationLockDesynced = false
        applyingNavigationLock = true
        other.navigate(to: target)
        applyingNavigationLock = false
    }

    private static func relativePathComponents(of url: URL, from base: URL) -> [String]? {
        let baseParts = base.standardizedFileURL.pathComponents
        let parts = url.standardizedFileURL.pathComponents
        guard parts.count >= baseParts.count,
              Array(parts.prefix(baseParts.count)) == baseParts else { return nil }
        return Array(parts.dropFirst(baseParts.count))
    }

    private func navigationLockDidDesync() {
        navigationLockDesynced = true
        guard Interaction.automaticAnswer == nil, let window, !navigationLockAlertVisible else { return }
        navigationLockAlertVisible = true
        let alert = NSAlert()
        alert.messageText = "Navigation Lock is out of sync"
        alert.informativeText = """
            The other file display has no folder matching the new location. \
            Reset the sync position, turn Navigation Lock off, or continue out of sync.
            """
        alert.addButton(withTitle: "Reset Sync Position")
        alert.addButton(withTitle: "Turn Off Navigation Lock")
        alert.addButton(withTitle: "Ignore")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self else { return }
            self.navigationLockAlertVisible = false
            switch response {
            case .alertFirstButtonReturn:
                self.resetNavigationLockSync()
            case .alertSecondButtonReturn:
                _ = self.setNavigationLock(false)
            default:
                break
            }
        }
    }

    func toggleFolderSizes() {
        Preferences.shared.calculateFolderSizes.toggle()
        for pane in allPanes() { pane.reload() }
    }

    /// Keeps the sidebar in step with the "hide by default" preference without
    /// forcing the user's current window layout to change unexpectedly.
    func toggleSidebarIfNeeded(_ preferences: Preferences) {
        _ = preferences
    }

    func reloadSidebar() { sidebarController.reload() }

    /// Positions the sidebar divider and the pane divider from saved settings,
    /// clamped so the window is never left in an unusable layout.
    func applySavedGeometry() {
        guard let horizontal = horizontalSplit, horizontal.bounds.width > 0 else { return }

        // The technical bound is half the window; the practical one is much
        // tighter, because a sidebar that eats half the window starves the panes
        // it exists to serve.
        let range = Self.sidebarWidthRange
        let sidebarWidth = min(max(Preferences.shared.sidebarWidth, range.lowerBound), range.upperBound)
        if let sidebar = horizontal.arrangedSubviews.first, !sidebar.isHidden {
            horizontal.setPosition(sidebarWidth, ofDividerAt: 0)
        }
        if isViewerPaneVisible { positionViewerPane() }

        if isDualPane, splitView.bounds.width > 600 {
            splitView.setPosition(splitView.bounds.width * Preferences.shared.splitFraction, ofDividerAt: 0)
        }

        if ProcessInfo.processInfo.environment["LISTER_DIAGNOSTICS"] != nil {
            let sidebarFrame = horizontal.arrangedSubviews.first?.frame ?? .zero
            NSLog("%@", "[lister] geometry applied sidebarWidth=\(sidebarWidth) " +
                  "horizontal=\(horizontal.frame) sidebar=\(sidebarFrame) " +
                  "containers=\(horizontal.arrangedSubviews.map { $0.frame.width }) " +
                  "split=\(splitView.frame)")
        }
    }

    /// Called once the window is on screen so focus and pane activation land
    /// after AppKit has finished arranging the view hierarchy.
    func didShowWindow() {
        let source = isDualPane ? leftPane! : activePaneRef
        leftPane.setActive(source === leftPane)
        rightPane.setActive(source === rightPane)
        source.focusContent()
        if ProcessInfo.processInfo.environment["LISTER_DIAGNOSTICS"] != nil {
            logWindowGeometry()
        }
    }

    /// Reports the window, titlebar and content geometry. The toolbar shares the
    /// title bar row, so its usable height is the gap between the window frame
    /// and the content layout rect — which is what has to be tall enough for the
    /// toolbar items.
    private func logWindowGeometry() {
        guard let window else { return }
        let titlebar = window.frame.height - window.contentLayoutRect.height
        let closeButton = window.standardWindowButton(.closeButton)
        NSLog("%@", "[lister] window=\(window.frame) visible=\(String(describing: window.screen?.visibleFrame)) " +
              "contentLayout=\(window.contentLayoutRect) contentView=\(String(describing: window.contentView?.frame)) " +
              "titlebarHeight=\(titlebar) closeButton=\(String(describing: closeButton?.frame)) " +
              "toolbarStyle=\(window.toolbarStyle.rawValue) items=\(window.toolbar?.items.count ?? -1)")

        func describe(_ name: String, _ view: NSView?) {
            guard let view else { return }
            NSLog("%@", "[lister]   \(name) \(type(of: view)) windowFrame=\(view.convert(view.bounds, to: nil))")
        }
        describe("horizontal", horizontalSplit)
        describe("leftPane", leftPane?.view)
        describe("rightPane", rightPane?.view)
        if let pane = leftPane?.view {
            for (index, sub) in pane.subviews.enumerated() {
                describe("left[\(index)]", sub)
            }
        }
        for item in window.toolbar?.items ?? [] {
            describe("toolbar.\(item.itemIdentifier.rawValue)", item.view)
        }

        func dump(_ view: NSView, _ depth: Int) {
            guard depth < 5 else { return }
            NSLog("%@", "[lister] " + String(repeating: "  ", count: depth) +
                  "\(type(of: view)) frame=\(view.frame) hidden=\(view.isHidden)")
            for sub in view.subviews { dump(sub, depth + 1) }
        }
        if let frameView = window.contentView?.superview {
            dump(frameView, 0)
        }
    }
}

// MARK: - Toolbar

extension MainWindowController: NSToolbarDelegate {
    private enum ItemID {
        static let back = NSToolbarItem.Identifier("back")
        static let forward = NSToolbarItem.Identifier("forward")
        static let up = NSToolbarItem.Identifier("up")
        static let copyToOther = NSToolbarItem.Identifier("copyToOther")
        static let moveToOther = NSToolbarItem.Identifier("moveToOther")
        static let newFolder = NSToolbarItem.Identifier("newFolder")
        static let delete = NSToolbarItem.Identifier("delete")
        static let refresh = NSToolbarItem.Identifier("refresh")
        static let swap = NSToolbarItem.Identifier("swap")
        static let navLock = NSToolbarItem.Identifier("navLock")
        static let checkbox = NSToolbarItem.Identifier("checkbox")
        static let viewMode = NSToolbarItem.Identifier("viewMode")
        static let sidebar = NSToolbarItem.Identifier("sidebar")
        static let viewerPane = NSToolbarItem.Identifier("viewerPane")
        static let dualPane = NSToolbarItem.Identifier("dualPane")
        static let showHidden = NSToolbarItem.Identifier("showHidden")
        static let flatView = NSToolbarItem.Identifier("flatView")
        static let findFiles = NSToolbarItem.Identifier("findFiles")
        static let synchronize = NSToolbarItem.Identifier("synchronize")
        static let folderFormat = NSToolbarItem.Identifier("folderFormat")
        static let commandPalette = NSToolbarItem.Identifier("commandPalette")
        static let openInTerminal = NSToolbarItem.Identifier("openInTerminal")
        static let flexible = NSToolbarItem.Identifier.flexibleSpace
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [ItemID.back, ItemID.forward, ItemID.up, ItemID.refresh,
         ItemID.flexible,
         ItemID.viewMode, ItemID.checkbox, ItemID.newFolder, ItemID.delete,
         ItemID.copyToOther, ItemID.moveToOther, ItemID.swap, ItemID.navLock]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar) + [
            ItemID.sidebar, ItemID.viewerPane, ItemID.dualPane,
            ItemID.showHidden, ItemID.flatView, ItemID.findFiles,
            ItemID.synchronize, ItemID.folderFormat, ItemID.commandPalette,
            ItemID.openInTerminal,
            ItemID.flexible, .space,
        ] + ToolbarRegistry.shared.allowedIdentifiers
    }

    func toolbar(_ toolbar: NSToolbar,
                 itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        if let id = ToolbarRegistry.shared.buttonID(for: itemIdentifier),
           let definition = ToolbarRegistry.shared.definition(for: id) {
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.isBordered = true
            item.target = self
            item.action = #selector(tbCustomButton(_:))
            item.autovalidates = false
            ToolbarRegistry.shared.configure(item, with: definition)
            // The customization palette must still allow an unbound button to
            // be dragged in; only its place in the real toolbar is disabled.
            if !flag { item.isEnabled = true }
            return item
        }

        let item = NSToolbarItem(itemIdentifier: itemIdentifier)

        // Standard toolbar items rather than custom button views, so AppKit
        // styles them: hover highlights, correct metrics and the overflow menu
        // all come from the toolbar itself.
        // Bordered, so the whole button is clickable: an unbordered item is only
        // as big as its 15 pt glyph.
        func configure(_ symbol: String, _ label: String, _ action: Selector, tooltip: String) {
            item.image = Symbol.image(symbol, size: 15)
            item.isBordered = true
            item.label = label
            item.paletteLabel = label
            item.toolTip = tooltip
            item.target = self
            item.action = action
        }

        switch itemIdentifier {
        case ItemID.back: configure("chevron.backward", "Back", #selector(tbBack), tooltip: "Back")
        case ItemID.forward: configure("chevron.forward", "Forward", #selector(tbForward), tooltip: "Forward")
        case ItemID.up: configure("arrow.up", "Up", #selector(tbUp), tooltip: "Enclosing Folder")
        case ItemID.refresh: configure("arrow.clockwise", "Refresh", #selector(tbRefresh), tooltip: "Refresh")
        case ItemID.newFolder: configure("folder.badge.plus", "New Folder", #selector(tbNewFolder), tooltip: "New Folder")
        case ItemID.delete: configure("trash", "Delete", #selector(tbDelete), tooltip: "Move to Trash")
        case ItemID.copyToOther: configure("doc.on.doc", "Copy", #selector(tbCopyToOther), tooltip: "Copy to Other Pane")
        case ItemID.moveToOther: configure("arrow.right.doc.on.clipboard", "Move", #selector(tbMoveToOther), tooltip: "Move to Other Pane")
        case ItemID.swap: configure("arrow.left.arrow.right", "Swap", #selector(tbSwap), tooltip: "Swap Panes")
        case ItemID.navLock: configure("link.circle", "Nav Lock", #selector(tbNavLock), tooltip: "Navigation Lock")
        case ItemID.checkbox: configure("checkmark.square", "Checkboxes", #selector(tbCheckbox), tooltip: "Checkbox Mode")
        case ItemID.sidebar: configure("sidebar.left", "Sidebar", #selector(FileCommandActions.toggleSidebar(_:)), tooltip: "Show Sidebar")
        case ItemID.viewerPane: configure("sidebar.right", "Viewer Pane", #selector(FileCommandActions.toggleViewerPane(_:)), tooltip: "Show Viewer Pane")
        case ItemID.dualPane: configure("rectangle.split.2x1", "Dual Pane", #selector(MainWindowController.toggleDualPane(_:)), tooltip: "Dual Pane")
        case ItemID.showHidden: configure("eye", "Hidden", #selector(FileCommandActions.toggleHidden(_:)), tooltip: "Show Hidden Files")
        case ItemID.flatView: configure("list.bullet.indent", "Flat View", #selector(FileCommandActions.cycleFlatView(_:)), tooltip: "Cycle Flat View")
        case ItemID.findFiles: configure("magnifyingglass", "Find", #selector(FileCommandActions.findFiles(_:)), tooltip: "Find Files")
        case ItemID.synchronize: configure("arrow.triangle.2.circlepath", "Synchronize", #selector(FileCommandActions.synchronize(_:)), tooltip: "Synchronize")
        case ItemID.folderFormat: configure("slider.horizontal.3", "Format", #selector(FileCommandActions.showFolderFormat(_:)), tooltip: "Folder Format")
        case ItemID.commandPalette: configure("command", "Palette", #selector(FileCommandActions.showCommandPalette(_:)), tooltip: "Command Palette")
        case ItemID.openInTerminal: configure("terminal", "Terminal", #selector(FileCommandActions.openInTerminal(_:)), tooltip: "Open in Terminal")

        case ItemID.viewMode:
            // A group rather than an embedded NSSegmentedControl: the toolbar
            // styles its own item groups, and a custom view inside an item does
            // not get that treatment.
            let modes = ViewMode.allCases
            let group = NSToolbarItemGroup(itemIdentifier: itemIdentifier)
            group.subitems = modes.map { mode in
                let subitem = NSToolbarItem(itemIdentifier: NSToolbarItem.Identifier("viewMode.\(mode.rawValue)"))
                subitem.image = Symbol.image(Self.symbolName(for: mode), size: 15)
                subitem.label = mode.displayName
                subitem.paletteLabel = mode.displayName
                subitem.toolTip = mode.displayName
                subitem.target = self
                subitem.action = #selector(tbViewModeItem(_:))
                return subitem
            }
            group.controlRepresentation = .expanded
            group.selectionMode = .selectOne
            group.selectedIndex = modes.firstIndex(of: Preferences.shared.viewMode) ?? 0
            group.label = "View"
            group.paletteLabel = "View"
            group.target = self
            group.action = #selector(tbViewMode(_:))
            return group

        default:
            return nil
        }
        return item
    }

    /// The symbol for a view mode, shared by the toolbar and the pane header.
    static func symbolName(for mode: ViewMode) -> String {
        switch mode {
        case .details: return "list.bullet"
        case .list: return "list.dash"
        case .icons: return "square.grid.2x2"
        case .columns: return "rectangle.split.3x1"
        case .thumbnails: return "photo.on.rectangle"
        }
    }

    @objc private func tbBack() { activePaneRef.goBack() }
    @objc private func tbForward() { activePaneRef.goForward() }
    @objc private func tbUp() { activePaneRef.goUp() }
    @objc private func tbRefresh() { activePaneRef.reload() }
    @objc private func tbNewFolder() { activePaneRef.perform(.newFolder, on: nil) }
    @objc private func tbDelete() { activePaneRef.perform(.trash, on: nil) }
    @objc private func tbCopyToOther() { activePaneRef.perform(.copyToOtherPane, on: nil) }
    @objc private func tbMoveToOther() { activePaneRef.perform(.moveToOtherPane, on: nil) }
    @objc private func tbSwap() { swapPanes() }
    @objc private func tbNavLock() { toggleNavigationLock(nil) }
    @objc private func tbCheckbox() { activePaneRef.toggleCheckboxMode() }

    @objc private func tbCustomButton(_ sender: NSToolbarItem) {
        guard let id = ToolbarRegistry.shared.buttonID(for: sender.itemIdentifier) else { return }
        ToolbarRegistry.shared.run(id, in: self)
    }

    /// Adds, removes and refreshes the script-backed toolbar buttons.
    func syncToolbarButtons() {
        guard let toolbar = window?.toolbar else { return }
        ToolbarRegistry.shared.sync(toolbar)
    }

    func toolbarWillAddItem(_ notification: Notification) {
        guard let item = notification.userInfo?[NSToolbarUserInfoKey.itemKey] as? NSToolbarItem,
              let id = ToolbarRegistry.shared.buttonID(for: item.itemIdentifier) else { return }
        ToolbarRegistry.shared.noteAdded(id)
    }

    func toolbarDidRemoveItem(_ notification: Notification) {
        guard let item = notification.userInfo?[NSToolbarUserInfoKey.itemKey] as? NSToolbarItem,
              let id = ToolbarRegistry.shared.buttonID(for: item.itemIdentifier) else { return }
        ToolbarRegistry.shared.noteRemoved(id)
    }

    /// Keeps the toolbar's checkbox button reflecting the active pane.
    func syncCheckboxToolbar() {
        guard let item = window?.toolbar?.items.first(where: { $0.itemIdentifier == ItemID.checkbox }) else { return }
        item.image = Symbol.image(activePaneRef.checkboxMode ? "checkmark.square.fill" : "checkmark.square", size: 15)
        item.toolTip = activePaneRef.checkboxMode ? "Checkbox Mode (On)" : "Checkbox Mode"
    }

    /// Test hook: clicks the toolbar's view-mode button for `mode`.
    func clickToolbarViewMode(_ mode: ViewMode) -> Bool {
        guard let group = window?.toolbar?.items.first(where: { $0.itemIdentifier == ItemID.viewMode }) as? NSToolbarItemGroup,
              let item = group.subitems.first(where: { $0.itemIdentifier.rawValue == "viewMode.\(mode.rawValue)" }),
              let action = item.action else { return false }
        return NSApp.sendAction(action, to: item.target, from: item)
    }

    @objc private func tbViewModeItem(_ sender: NSToolbarItem) {
        let prefix = "viewMode."
        let raw = sender.itemIdentifier.rawValue
        guard raw.hasPrefix(prefix), let mode = ViewMode(rawValue: String(raw.dropFirst(prefix.count))) else { return }
        activePaneRef.setViewMode(mode)
        syncToolbarViewMode()
    }

    @objc private func tbViewMode(_ sender: NSToolbarItemGroup) {
        let modes = ViewMode.allCases
        guard sender.selectedIndex >= 0, sender.selectedIndex < modes.count else { return }
        activePaneRef.setViewMode(modes[sender.selectedIndex])
    }

    /// Keeps the toolbar's view-mode group showing the active pane's mode, which
    /// the panes can change on their own (`Set VIEW=`, the View menu).
    func syncToolbarViewMode() {
        guard let group = window?.toolbar?.items.first(where: {
            $0.itemIdentifier == ItemID.viewMode
        }) as? NSToolbarItemGroup else { return }
        group.selectedIndex = ViewMode.allCases.firstIndex(of: activePaneRef.viewMode) ?? 0
    }
}
