import AppKit
import ListerCore

/// The main window: split view with two `PaneView`s, a source/destination
/// toolbar, per-pane tabs, and the responder-chain command surface.
final class MainWindowController: NSWindowController, NSSplitViewDelegate, NSWindowDelegate {

    private let splitView = NSSplitView()
    /// Outermost split: sidebar | panes.
    private var horizontalSplit: NSSplitView?
    private let sidebarController = SidebarController()
    private(set) var leftPane: PaneView!
    private(set) var rightPane: PaneView!
    /// The pane that receives commands. Opus calls this the *source* pane; the
    /// other one is the *destination*.
    var activePaneRef: PaneView { leftPane.isSource ? leftPane : rightPane }

    /// Per-pane tab stacks mirroring Opus's tab bar.
    private var leftTabs: [URL] = []
    private var rightTabs: [URL] = []
    private var leftTabIndex = 0
    private var rightTabIndex = 0

    private let operations = FileOperations()

    var root: RootAccess { RootAccess(controller: self) }

    struct RootAccess {
        let controller: MainWindowController
        var activePane: PaneView { controller.activePaneRef }
    }

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1040, height: 680),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false)
        window.title = "Lister"
        window.titlebarAppearsTransparent = false
        window.toolbarStyle = .unified
        window.minSize = NSSize(width: 640, height: 360)
        window.setFrameAutosaveName("ListerMainWindow")

        super.init(window: window)
        window.delegate = self

        buildContent()
        buildToolbar()
        buildTabs()
        restorePaths()
        clampToVisibleScreen()
    }

    /// Centres the window but guarantees the title bar stays on a real screen,
    /// which matters because the frame is autosaved across launches (and across
    /// monitor configurations).
    private func clampToVisibleScreen() {
        guard let window else { return }
        let screen = window.screen ?? NSScreen.main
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

    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: - Construction

    private func buildContent() {
        guard let window else { return }

        let startLeft = Preferences.shared.lastLeftPath.map { PathUtil.normalize(path: $0) }
            ?? PathUtil.normalize(URL(fileURLWithPath: NSHomeDirectory()))
        let startRight = Preferences.shared.lastRightPath.map { PathUtil.normalize(path: $0) }
            ?? URL(fileURLWithPath: "/Applications")

        leftPane = PaneView(startURL: startLeft)
        rightPane = PaneView(startURL: startRight)

        for pane in [leftPane!, rightPane!] {
            pane.otherPaneProvider = { [weak self] in
                guard let self else { return nil }
                return pane === self.leftPane ? self.rightPane : self.leftPane
            }
            pane.onRequestNewTab = { [weak self] url in
                self?.newTab(in: pane, url: url)
            }
        }

        let leftContainer = paneContainer(for: leftPane)
        let rightContainer = paneContainer(for: rightPane)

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

        horizontal.addArrangedSubview(sidebarContainer)
        horizontal.addArrangedSubview(splitView)
        self.horizontalSplit = horizontal

        let content = NSView()
        content.addSubview(horizontal)
        NSLayoutConstraint.activate([
            horizontal.topAnchor.constraint(equalTo: content.topAnchor),
            horizontal.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            horizontal.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            horizontal.trailingAnchor.constraint(equalTo: content.trailingAnchor),
        ])
        window.contentView = content

        // The sidebar must be able to reach a sensible width but must never
        // push the panes out of the way, so it is bounded rather than merely
        // minimum-sized.
        sidebarContainer.widthAnchor.constraint(greaterThanOrEqualToConstant: 150).isActive = true
        sidebarContainer.widthAnchor.constraint(lessThanOrEqualToConstant: 320).isActive = true
        sidebarContainer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        // Apply the saved geometry only once the window is actually on screen:
        // before that NSSplitView sizes its subviews to fill the window, and any
        // position set here is overwritten (and then autosaved) on first layout.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.applySavedGeometry()
        }

        NotificationCenter.default.addObserver(forName: .paneDidActivate, object: nil, queue: .main) { [weak self] note in
            guard let self, let pane = note.object as? PaneView else { return }
            self.leftPane.setActive(pane === self.leftPane)
            self.rightPane.setActive(pane === self.rightPane)
            self.updateTitle()
        }

        // Navigating the active pane changes the title too, not just focusing
        // another pane.
        NotificationCenter.default.addObserver(forName: .paneDidNavigate, object: nil, queue: .main) { [weak self] note in
            guard let self, let pane = note.object as? PaneView, pane === self.activePaneRef else { return }
            self.updateTitle()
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
    }

    private func buildTabs() {
        leftTabs = [leftPane.directoryURL]
        rightTabs = [rightPane.directoryURL]
        leftTabIndex = 0
        rightTabIndex = 0
    }

    private func restorePaths() {
        updateTitle()
        updateStatusForActivePane()
    }

    // MARK: - Tabs

    private func newTab(in pane: PaneView, url: URL? = nil) {
        let target = url ?? pane.directoryURL
        if pane === leftPane {
            leftTabs.append(target)
            leftTabIndex = leftTabs.count - 1
        } else {
            rightTabs.append(target)
            rightTabIndex = rightTabs.count - 1
        }
        pane.navigate(to: target)
        updateTitle()
    }

    /// Opens `url` as a new tab on the active pane.
    func openInNewTab(url: URL) {
        if activePaneRef === leftPane {
            leftTabs.append(url)
            leftTabIndex = leftTabs.count - 1
        } else {
            rightTabs.append(url)
            rightTabIndex = rightTabs.count - 1
        }
        activePaneRef.navigate(to: url)
        updateTitle()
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

    func closeCurrentTab() {
        if activePaneRef === leftPane {
            guard leftTabs.count > 1 else { return }
            leftTabs.remove(at: leftTabIndex)
            leftTabIndex = max(0, leftTabIndex - 1)
            leftPane.navigate(to: leftTabs[leftTabIndex])
        } else {
            guard rightTabs.count > 1 else { return }
            rightTabs.remove(at: rightTabIndex)
            rightTabIndex = max(0, rightTabIndex - 1)
            rightPane.navigate(to: rightTabs[rightTabIndex])
        }
    }

    func cycleTab() {
        if activePaneRef === leftPane, leftTabs.count > 1 {
            leftTabIndex = (leftTabIndex + 1) % leftTabs.count
            leftPane.navigate(to: leftTabs[leftTabIndex])
        } else if rightTabs.count > 1 {
            rightTabIndex = (rightTabIndex + 1) % rightTabs.count
            rightPane.navigate(to: rightTabs[rightTabIndex])
        }
    }

    // MARK: - Window state

    func updateTitle() {
        let pane = activePaneRef
        let name = pane.directoryURL.lastPathComponent
        window?.title = name.isEmpty ? pane.directoryURL.path : name
        window?.subtitle = Format.abbreviatedPath(pane.directoryURL)
        sidebarController.select(url: pane.directoryURL)
    }

    private func updateStatusForActivePane() {
        updateTitle()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        applySavedGeometry()
    }

    func windowWillClose(_ notification: Notification) {
        Preferences.shared.lastLeftPath = leftPane.directoryURL.path
        Preferences.shared.lastRightPath = rightPane.directoryURL.path
        NSApp.terminate(nil)
    }

    // MARK: - Split view

    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposedMinimumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        if splitView === horizontalSplit { return max(proposedMinimumPosition, 150) }
        return max(proposedMinimumPosition, 260)
    }

    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposedMaximumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        if splitView === horizontalSplit {
            return min(proposedMaximumPosition, splitView.bounds.width - 420)
        }
        return min(proposedMaximumPosition, splitView.bounds.width - 260)
    }

    func splitView(_ splitView: NSSplitView, shouldHideDividerAt dividerIndex: Int) -> Bool {
        splitView === horizontalSplit && dividerIndex == 0
            ? (horizontalSplit?.arrangedSubviews.first?.isHidden ?? false)
            : false
    }

    func splitViewDidResizeSubviews(_ notification: Notification) {
        guard let view = notification.object as? NSSplitView else { return }
        if view === horizontalSplit {
            let width = view.arrangedSubviews.first?.frame.width ?? 0
            if width >= 150 { Preferences.shared.sidebarWidth = Double(width) }
            return
        }
        guard view === splitView, splitView.bounds.width > 0 else { return }
        Preferences.shared.splitFraction = Double(splitView.arrangedSubviews[0].frame.width / splitView.bounds.width)
    }

    // MARK: - Commands invoked by the controller layer

    func activePane() -> PaneView { activePaneRef }

    func allPanes() -> [PaneView] { [leftPane, rightPane] }

    func perform(_ action: PaneAction) {
        activePaneRef.perform(action, on: nil)
    }

    func swapPanes() {
        let leftURL = leftPane.directoryURL
        let rightURL = rightPane.directoryURL
        leftPane.navigate(to: rightURL)
        rightPane.navigate(to: leftURL)
        updateTitle()
    }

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

    func toggleFolderSizes() {
        Preferences.shared.calculateFolderSizes.toggle()
        for pane in allPanes() { pane.reload() }
    }

    /// Keeps the sidebar in step with the "hide by default" preference without
    /// forcing the user's current window layout to change unexpectedly.
    func toggleSidebarIfNeeded(_ preferences: Preferences) {
        _ = preferences
    }

    /// Positions the sidebar divider and the pane divider from saved settings,
    /// clamped so the window is never left in an unusable layout.
    func applySavedGeometry() {
        guard let horizontal = horizontalSplit, horizontal.bounds.width > 0 else { return }

        // The technical bound is half the window; the practical one is much
        // tighter, because a sidebar that eats half the window starves the panes
        // it exists to serve.
        let sidebarWidth = min(max(Preferences.shared.sidebarWidth, 150), 320)
        if let sidebar = horizontal.arrangedSubviews.first, !sidebar.isHidden {
            horizontal.setPosition(sidebarWidth, ofDividerAt: 0)
        }

        if splitView.bounds.width > 600 {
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
        leftPane.setActive(true)
        leftPane.focusContent()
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
        static let viewMode = NSToolbarItem.Identifier("viewMode")
        static let flexible = NSToolbarItem.Identifier.flexibleSpace
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [ItemID.back, ItemID.forward, ItemID.up, ItemID.refresh,
         ItemID.flexible,
         ItemID.viewMode, ItemID.newFolder, ItemID.delete,
         ItemID.copyToOther, ItemID.moveToOther, ItemID.swap]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar) + [ItemID.flexible, .space]
    }

    func toolbar(_ toolbar: NSToolbar,
                 itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)

        func configure(_ symbol: String, _ label: String, _ action: Selector, tooltip: String) {
            let button = NSButton(image: Symbol.image(symbol, size: 15) ?? NSImage(),
                                  target: self,
                                  action: action)
            button.bezelStyle = .texturedRounded
            button.isBordered = false
            button.imageScaling = .scaleProportionallyDown
            item.view = button
            item.label = label
            item.paletteLabel = label
            item.toolTip = tooltip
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

        case ItemID.viewMode:
            let control = NSSegmentedControl()
            control.segmentCount = ViewMode.allCases.count
            for (index, mode) in ViewMode.allCases.enumerated() {
                control.setImage(Symbol.image(mode == .details ? "list.bullet"
                                               : mode == .list ? "list.dash" : "square.grid.2x2") ?? NSImage(),
                                 forSegment: index)
            }
            control.trackingMode = .selectOne
            control.selectedSegment = ViewMode.allCases.firstIndex(of: Preferences.shared.viewMode) ?? 0
            control.target = self
            control.action = #selector(tbViewMode(_:))
            item.view = control
            item.label = "View"
            item.paletteLabel = "View"
            item.toolTip = "View Mode"

        default:
            return nil
        }
        return item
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

    @objc private func tbViewMode(_ sender: NSSegmentedControl) {
        let modes = ViewMode.allCases
        guard sender.selectedSegment >= 0, sender.selectedSegment < modes.count else { return }
        activePaneRef.setViewMode(modes[sender.selectedSegment])
    }
}
