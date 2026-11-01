import AppKit
import ListerCore

/// The operations Lister's automation layers share.
///
/// JavaScript (`ScriptEngine`) and the Opus command language (`OpusRunner`)
/// both translate onto these, so a behaviour such as "navigate in a new tab"
/// or "copy without an alert" is implemented once. Opus keeps only parsing
/// and the mapping from its keywords; JavaScript keeps only argument
/// conversion and promises.
struct ListerActions {
    let controller: MainWindowController

    // MARK: - Panes

    var panes: [PaneView] { controller.allPanes() }
    var activePane: PaneView { controller.activePaneRef }

    func pane(_ index: Int) -> PaneView? {
        panes.indices.contains(index) ? panes[index] : nil
    }

    func other(than pane: PaneView) -> PaneView { controller.otherPane(besides: pane) }

    func activate(_ pane: PaneView) { controller.makeSource(pane) }

    // MARK: - Navigation

    enum Placement { case pane, newTab, newWindow }

    func go(_ pane: PaneView, to url: URL, placement: Placement = .pane) {
        switch placement {
        case .pane:
            pane.navigate(to: url)
        case .newTab:
            controller.makeSource(pane)
            controller.openInNewTab(url: url)
        case .newWindow:
            controller.openWindow(navigatingTo: url)
        }
    }

    // MARK: - Tabs

    func tabs(_ pane: PaneView) -> (urls: [URL], selected: Int) { controller.tabList(of: pane) }

    /// Shows a tab and makes its pane the source; false when there is no such tab.
    func activateTab(_ pane: PaneView, index: Int) -> Bool {
        guard controller.tabList(of: pane).urls.indices.contains(index) else { return false }
        controller.selectTab(in: pane, index: index)
        return true
    }

    /// False for a missing or locked tab, and for the only tab of the only pane.
    func closeTab(_ pane: PaneView, index: Int) -> Bool { controller.closeTab(in: pane, index: index) }

    enum Step: String { case up, back, forward, refresh }

    func step(_ pane: PaneView, _ step: Step) {
        switch step {
        case .up: pane.goUp()
        case .back: pane.goBack()
        case .forward: pane.goForward()
        case .refresh: pane.reload()
        }
    }

    // MARK: - Selection

    enum Selection: String { case all, none, invert }

    func select(_ pane: PaneView, _ selection: Selection) {
        switch selection {
        case .all: pane.selectAll()
        case .none: pane.deselectAll()
        case .invert: pane.invertSelection()
        }
    }

    func select(_ pane: PaneView, urls: [URL]) {
        let wanted = Set(urls.map { $0.standardizedFileURL.path })
        pane.selectRows(IndexSet(pane.allItems.indices.filter { wanted.contains(pane.allItems[$0].url.standardizedFileURL.path) }))
    }

    /// Opus-style selection by pattern, date, size and so on. With a
    /// `reference` pane, relations (`similar`, matching names) compare to it.
    func select(_ pane: PaneView, matching request: SelectRequest, reference: PaneView? = nil) {
        pane.applySelect(request, reference: reference)
    }

    /// Adds items for which the evaluator expression is true to the selection.
    func select(_ pane: PaneView, expression: String) {
        pane.selectMatching(expression: expression)
    }

    // MARK: - Grouping

    /// The visible Details columns in order.
    func columns(_ pane: PaneView) -> [String] { (pane.currentFormat.columns ?? []).map(\.id) }

    /// Shows exactly `ids` in Details view, in that order; widths already set are kept.
    /// Returns the ids that are not columns.
    @discardableResult
    func setColumns(_ pane: PaneView, _ ids: [String]) -> [String] {
        let current = Dictionary((pane.currentFormat.columns ?? []).map { ($0.id, $0.width) }, uniquingKeysWith: { a, _ in a })
        var unknown: [String] = []
        var layout: [FormatColumn] = []
        for id in ids {
            let width = current[id] ?? DetailsColumn(rawValue: id).map { Double($0.width) }
                ?? ScriptColumns.shared.column(id).map { Double($0.width) }
            guard let width, id != DetailsColumn.location.rawValue else { unknown.append(id); continue }
            layout.append(FormatColumn(id: id, width: width))
        }
        if !layout.contains(where: { $0.id == DetailsColumn.name.rawValue }) {
            layout.insert(FormatColumn(id: DetailsColumn.name.rawValue, width: current[DetailsColumn.name.rawValue] ?? Double(DetailsColumn.name.width)), at: 0)
        }
        pane.setColumnLayout(layout)
        return unknown
    }

    // MARK: - Grouping

    func setGrouping(_ pane: PaneView, _ grouping: Grouping?) { pane.setGrouping(grouping) }

    func collapseGroups(_ pane: PaneView, _ collapse: Bool) { pane.collapseGroups(collapse) }

    // MARK: - Display

    func setView(_ pane: PaneView, _ mode: ViewMode) {
        pane.setViewMode(mode)
        controller.syncToolbarViewMode()
    }

    func setFilter(_ pane: PaneView, _ text: String) {
        pane.filterText = text
    }

    func setSort(_ pane: PaneView, key: SortKey? = nil, ascending: Bool? = nil, foldersFirst: Bool? = nil) {
        var order = pane.currentSortOrder
        if let key, key != order.key {
            order.key = key
            order.ascending = true
        }
        if let ascending { order.ascending = ascending }
        if let foldersFirst { order.foldersFirst = foldersFirst }
        pane.setSortOrder(order)
    }

    /// Hidden files are a setting of the whole window, so every pane follows.
    func setShowsHidden(_ shown: Bool) {
        guard shown != activePane.showsHidden else { return }
        activePane.toggleHidden()
        for each in panes { each.syncPreferences() }
    }

    func setStatusBar(_ pane: PaneView, visible: Bool) { pane.setStatusBarVisible(visible) }

    func setDual(_ dual: Bool, closing side: String? = nil, remember: Bool = false, newSource: Bool = false) {
        controller.setDualPane(dual, closing: side, remember: remember, newSource: newSource)
    }

    func setTree(_ visible: Bool) { controller.setSidebar(visible: visible) }

    // MARK: - Files

    /// Starts a file operation from `pane`. With `presentsFailures` false the
    /// caller gets the report and no alert is shown.
    func operate(_ request: FileOperationRequest, from pane: PaneView,
                 presentsFailures: Bool = true,
                 completion: ((FileOperationReport?) -> Void)? = nil) {
        pane.runOperation(request, presentsFailures: presentsFailures, completion: completion)
    }

    /// Renames `items` (the selection by default) in `pane`'s folder. With a
    /// completion the caller gets the report, nil when nothing changed, and no
    /// alert is shown. Returns how many names change.
    @discardableResult
    func rename(_ pane: PaneView, _ job: BatchRename, items: [FileItem]? = nil,
                completion: ((FileOperationReport?) -> Void)? = nil) -> Int {
        pane.renameWithPreset(job, items: items, completion: completion)
    }

    /// Changes attributes and times; nil `urls` means the selection. With a
    /// completion, failures go to it instead of an alert.
    func setAttributes(_ pane: PaneView, _ request: SetAttrRequest, urls: [URL]? = nil,
                       completion: (([String]) -> Void)? = nil) {
        pane.changeAttributes(request, urls: urls, completion: completion)
    }

    /// Applies Finder tags. Returns the files that could not be changed when
    /// `presentsFailures` is false; otherwise those are shown in an alert.
    @discardableResult
    func tag(_ pane: PaneView, _ names: [String], mode: FinderTags.Mode, urls: [URL],
             presentsFailures: Bool = true) -> [URL] {
        if presentsFailures {
            pane.applyTags(names, mode: mode, to: urls)
            return []
        }
        guard !urls.isEmpty else { return [] }
        let failed = FinderTags.apply(names, mode: mode, to: urls)
        pane.reload()
        return failed
    }

    // MARK: - Clipboard

    static var clipboardText: String { NSPasteboard.general.string(forType: .string) ?? "" }

    static func setClipboardText(_ text: String) {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(text, forType: .string)
    }
}

extension MainWindowController {
    var actions: ListerActions { ListerActions(controller: self) }
}
