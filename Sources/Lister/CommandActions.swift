import AppKit
import ListerCore

/// Every menu item in `AppMenu` points at one of these selectors with
/// `target: nil`, so AppKit walks the responder chain and lands on the key
/// window's controller. That is what makes "the focused pane is the target"
/// work without tracking focus manually.
///
/// The double-`@objc` declarations below are the standard trick for exposing
/// these to the Obj-C runtime while keeping them namespaced in Swift.
@objc protocol FileCommandActions {
    func newWindow(_ sender: Any?)
    func newFolder(_ sender: Any?)
    func newTab(_ sender: Any?)
    func closeTab(_ sender: Any?)
    func reopenClosedTab(_ sender: Any?)

    func openSelection(_ sender: Any?)
    func openSelectionInNewTab(_ sender: Any?)
    func openWith(_ sender: Any?)

    func renameSelection(_ sender: Any?)
    func renameInlineSelection(_ sender: Any?)
    func duplicateSelection(_ sender: Any?)
    func makeAlias(_ sender: Any?)
    func makeSymbolicLink(_ sender: Any?)
    func makeAliasInOtherPane(_ sender: Any?)
    func makeSymbolicLinkInOtherPane(_ sender: Any?)
    func showOriginal(_ sender: Any?)
    func trashSelection(_ sender: Any?)
    func deleteSelection(_ sender: Any?)

    func getInfo(_ sender: Any?)
    func changeAttributes(_ sender: Any?)
    func tagSelection(_ sender: Any?)
    func clearTags(_ sender: Any?)
    func revealInFinder(_ sender: Any?)
    func addToArchive(_ sender: Any?)
    func extractHere(_ sender: Any?)
    func extractToOtherPane(_ sender: Any?)
    func ejectSelection(_ sender: Any?)
    func pasteIntoFolder(_ sender: Any?)

    func selectAll(_ sender: Any?)
    func invertSelection(_ sender: Any?)
    func selectByPattern(_ sender: Any?)
    func deselectByPattern(_ sender: Any?)
    func zoomIn(_ sender: Any?)
    func zoomOut(_ sender: Any?)
    func zoomReset(_ sender: Any?)
    func selectUnmatched(_ sender: Any?)
    func selectNewer(_ sender: Any?)
    func selectDuplicates(_ sender: Any?)
    func selectDifferent(_ sender: Any?)
    func copyPath(_ sender: Any?)
    func moveToFolder(_ sender: Any?)

    func cycleFlatView(_ sender: Any?)
    func setFlatView(_ sender: Any?)
    func viewDetails(_ sender: Any?)
    func viewList(_ sender: Any?)
    func viewIcons(_ sender: Any?)
    func viewColumns(_ sender: Any?)
    func viewThumbnails(_ sender: Any?)
    func largerThumbnails(_ sender: Any?)
    func smallerThumbnails(_ sender: Any?)
    func sortByName(_ sender: Any?)
    func sortByExtension(_ sender: Any?)
    func sortBySize(_ sender: Any?)
    func sortByDate(_ sender: Any?)
    func sortByKind(_ sender: Any?)
    func reverseSort(_ sender: Any?)
    func toggleCheckboxMode(_ sender: Any?)
    func selectionToCheckboxes(_ sender: Any?)
    func checkboxesToSelection(_ sender: Any?)
    func toggleHidden(_ sender: Any?)
    func toggleShowEverything(_ sender: Any?)
    func toggleFormatLock(_ sender: Any?)
    func showFolderFormat(_ sender: Any?)
    func groupBy(_ sender: Any?)
    func groupOff(_ sender: Any?)
    func groupFolders(_ sender: Any?)
    func collapseGroups(_ sender: Any?)
    func expandGroups(_ sender: Any?)
    func refresh(_ sender: Any?)
    func toggleSidebar(_ sender: Any?)
    func toggleViewerPane(_ sender: Any?)
    func focusFilter(_ sender: Any?)
    func filterSelection(_ sender: Any?)
    func findFiles(_ sender: Any?)
    func synchronize(_ sender: Any?)

    func goBack(_ sender: Any?)
    func goForward(_ sender: Any?)
    func goUp(_ sender: Any?)
    func goHome(_ sender: Any?)
    func goDesktop(_ sender: Any?)
    func goDownloads(_ sender: Any?)
    func goApplications(_ sender: Any?)
    func goToFolder(_ sender: Any?)
    func focusLocation(_ sender: Any?)
    func saveQuickGoLocation(_ sender: Any?)
    func connectToServer(_ sender: Any?)
    func disconnectFromServer(_ sender: Any?)
    func openRecentFolder(_ sender: Any?)
    func clearRecentFolders(_ sender: Any?)
    func swapPanes(_ sender: Any?)
    func copyToOtherPane(_ sender: Any?)
    func moveToOtherPane(_ sender: Any?)
    func goToOtherPane(_ sender: Any?)

    func toggleFolderSizes(_ sender: Any?)
    func openInTerminal(_ sender: Any?)
    func showCommandPalette(_ sender: Any?)
    func customizeToolbar(_ sender: Any?)
    func runFunction(_ sender: Any?)
    func runScriptCommand(_ sender: Any?)
    func showPreferences(_ sender: Any?)
}

extension MainWindowController: NSMenuItemValidation {
    private static let viewModeSelectors: [Selector: ViewMode] = [
        #selector(FileCommandActions.viewDetails(_:)): .details,
        #selector(FileCommandActions.viewList(_:)): .list,
        #selector(FileCommandActions.viewIcons(_:)): .icons,
        #selector(FileCommandActions.viewColumns(_:)): .columns,
        #selector(FileCommandActions.viewThumbnails(_:)): .thumbnails,
    ]

    private static let sortKeySelectors: [Selector: SortKey] = [
        #selector(FileCommandActions.sortByName(_:)): .name,
        #selector(FileCommandActions.sortByExtension(_:)): .extensionName,
        #selector(FileCommandActions.sortBySize(_:)): .size,
        #selector(FileCommandActions.sortByDate(_:)): .modified,
        #selector(FileCommandActions.sortByKind(_:)): .kind,
    ]

    /// Updates checkmarks and enabled state for every menu command against the
    /// active pane, window mode, and selection.
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard let action = item.action else { return true }
        let pane = activePaneRef
        return validateViewCommand(item, action, pane)
            ?? validateNavigation(action, pane)
            ?? validateZoomAndUndo(item, action, pane)
            ?? validateTargetCommand(action, pane)
            ?? true
    }

    /// View, sort, grouping and toggle commands, which show a checkmark.
    /// Each validator returns nil for a command that is not one of its own.
    private func validateViewCommand(_ item: NSMenuItem, _ action: Selector, _ pane: PaneView) -> Bool? {
        func mark(_ on: Bool, enabled: Bool = true) -> Bool {
            item.state = on ? .on : .off
            return enabled
        }
        if let mode = Self.viewModeSelectors[action] { return mark(pane.viewMode == mode) }
        if let sortKey = Self.sortKeySelectors[action] { return mark(pane.currentSortOrder.key == sortKey) }

        let inDetails = pane.viewMode == .details
        switch action {
        // Tab belongs to inline rename while a name is being edited.
        case #selector(FileCommandActions.goToOtherPane(_:)):
            return isDualPane && !InlineRenamer.isRenaming
        // ⌥= and ⌥- type ≠ and – while a name is being edited.
        case #selector(FileCommandActions.selectByPattern(_:)), #selector(FileCommandActions.deselectByPattern(_:)):
            return !InlineRenamer.isRenaming
        case #selector(FileCommandActions.reverseSort(_:)):
            return mark(!pane.currentSortOrder.ascending)

        // Grouping (Details view only)
        case #selector(FileCommandActions.groupBy(_:)):
            let raw = item.representedObject as? String
            return mark(raw != nil && pane.grouping?.key.rawValue == raw, enabled: inDetails)
        case #selector(FileCommandActions.groupOff(_:)):
            return mark(pane.grouping == nil, enabled: inDetails)
        case #selector(FileCommandActions.groupFolders(_:)):
            return mark(pane.grouping?.foldersOwnGroup == true, enabled: inDetails && pane.grouping != nil)
        case #selector(FileCommandActions.collapseGroups(_:)), #selector(FileCommandActions.expandGroups(_:)):
            return inDetails && pane.grouping != nil

        case #selector(FileCommandActions.toggleHidden(_:)): return mark(pane.showsHidden)
        case #selector(FileCommandActions.toggleShowEverything(_:)): return mark(pane.showsEverything)
        case #selector(FileCommandActions.toggleFormatLock(_:)): return mark(pane.formatLocked)
        case #selector(FileCommandActions.toggleSidebar(_:)): return mark(isSidebarVisible)
        case #selector(FileCommandActions.toggleFolderSizes(_:)): return mark(Preferences.shared.calculateFolderSizes)
        case #selector(MainWindowController.toggleDualPane(_:)): return mark(isDualPane)
        case #selector(FileCommandActions.toggleViewerPane(_:)): return mark(isViewerPaneVisible)
        case #selector(FileCommandActions.toggleCheckboxMode(_:)): return mark(pane.checkboxMode)
        case #selector(MainWindowController.toggleNavigationLock(_:)): return mark(isNavigationLockOn, enabled: isDualPane)
        case #selector(FileCommandActions.setFlatView(_:)):
            guard let raw = item.representedObject as? String else { return nil }
            return mark(raw == pane.flatView.rawValue)
        default:
            return nil
        }
    }

    /// Navigation, tabs, and dual-pane commands that don't inspect the selection.
    private func validateNavigation(_ action: Selector, _ pane: PaneView) -> Bool? {
        switch action {
        case #selector(FileCommandActions.goBack(_:)): return pane.canGoBack
        case #selector(FileCommandActions.goForward(_:)): return pane.canGoForward
        case #selector(FileCommandActions.goUp(_:)): return pane.canGoUp
        case #selector(FileCommandActions.disconnectFromServer(_:)): return RemotePath.isRemote(pane.directoryURL)
        case #selector(FileCommandActions.closeTab(_:)): return canCloseCurrentTab
        case #selector(FileCommandActions.reopenClosedTab(_:)): return canReopenClosedTab
        case #selector(FileCommandActions.swapPanes(_:)),
             #selector(FileCommandActions.selectUnmatched(_:)),
             #selector(FileCommandActions.selectNewer(_:)),
             #selector(FileCommandActions.selectDifferent(_:)):
            return isDualPane
        default:
            return nil
        }
    }

    /// Zoom, thumbnail size, and Undo / Redo.
    private func validateZoomAndUndo(_ item: NSMenuItem, _ action: Selector, _ pane: PaneView) -> Bool? {
        switch action {
        case #selector(FileCommandActions.zoomIn(_:)):
            if viewerTextHasFocus { return viewerPaneController.canChangeTextSize(by: 1) }
            return Preferences.shared.displayZoom < DisplayZoom.steps.last!
        case #selector(FileCommandActions.zoomOut(_:)):
            if viewerTextHasFocus { return viewerPaneController.canChangeTextSize(by: -1) }
            return Preferences.shared.displayZoom > DisplayZoom.steps.first!
        case #selector(FileCommandActions.zoomReset(_:)):
            if viewerTextHasFocus { return viewerPaneController.canResetTextSize }
            return Preferences.shared.displayZoom != DisplayZoom.standard
        case #selector(FileCommandActions.largerThumbnails(_:)):
            return pane.viewMode == .thumbnails && Preferences.shared.thumbnailSize < ThumbnailSize.steps.last!
        case #selector(FileCommandActions.smallerThumbnails(_:)):
            return pane.viewMode == .thumbnails && Preferences.shared.thumbnailSize > ThumbnailSize.steps.first!
        case Selector(("undo:")):
            item.title = fileUndo.manager.undoMenuItemTitle
            return fileUndo.manager.canUndo && JobQueue.shared.jobs.isEmpty
        case Selector(("redo:")):
            item.title = fileUndo.manager.redoMenuItemTitle
            return fileUndo.manager.canRedo && JobQueue.shared.jobs.isEmpty
        default:
            return nil
        }
    }

    /// The items a command acts on: the checked items in checkbox mode, else the selection.
    private func targetItems(_ pane: PaneView) -> [FileItem] {
        pane.checkboxMode ? pane.checkedItems : pane.selectedItems
    }

    /// The target items, or nil when the folder or any of them is on a server,
    /// where local-only commands do not apply.
    private func localTargets(_ pane: PaneView) -> [FileItem]? {
        guard !RemotePath.isRemote(pane.directoryURL) else { return nil }
        let targets = targetItems(pane)
        return targets.contains { RemotePath.isRemote($0.url) } ? nil : targets
    }

    /// Commands that need a selection, or checked items, to act on.
    private func validateTargetCommand(_ action: Selector, _ pane: PaneView) -> Bool? {
        let targetCount = pane.checkboxMode ? pane.checkedCount : pane.selectionCount
        let hasTargets = targetCount > 0
        let isEditingText = (window?.firstResponder as? NSTextView)?.isEditable == true
        switch action {
        case #selector(FileCommandActions.selectionToCheckboxes(_:)):
            return pane.selectionCount > 0
        case #selector(FileCommandActions.checkboxesToSelection(_:)):
            return pane.checkboxMode && pane.checkedCount > 0
        case #selector(FileCommandActions.copyToOtherPane(_:)), #selector(FileCommandActions.moveToOtherPane(_:)):
            return isDualPane && hasTargets
        case #selector(FileCommandActions.openSelection(_:)),
             #selector(FileCommandActions.renameSelection(_:)),
             #selector(FileCommandActions.renameInlineSelection(_:)),
             #selector(FileCommandActions.duplicateSelection(_:)),
             #selector(FileCommandActions.moveToFolder(_:)):
            return hasTargets
        case #selector(FileCommandActions.deleteSelection(_:)):
            return isEditingText || hasTargets
        case #selector(FileCommandActions.revealInFinder(_:)), #selector(FileCommandActions.openInTerminal(_:)):
            return localTargets(pane) != nil
        case #selector(FileCommandActions.trashSelection(_:)):
            return isEditingText || (hasTargets && localTargets(pane) != nil)
        case #selector(FileCommandActions.makeAliasInOtherPane(_:)), #selector(FileCommandActions.makeSymbolicLinkInOtherPane(_:)):
            return isDualPane && hasTargets && localTargets(pane) != nil
        case #selector(FileCommandActions.makeAlias(_:)),
             #selector(FileCommandActions.makeSymbolicLink(_:)),
             #selector(FileCommandActions.getInfo(_:)),
             #selector(FileCommandActions.changeAttributes(_:)),
             #selector(FileCommandActions.tagSelection(_:)),
             #selector(FileCommandActions.clearTags(_:)),
             #selector(FileCommandActions.addToArchive(_:)),
             #selector(MainWindowController.toggleQuickLook(_:)):
            return hasTargets && localTargets(pane) != nil
        case #selector(FileCommandActions.showOriginal(_:)):
            guard targetCount == 1, let targets = localTargets(pane), targets.count == 1 else { return false }
            return targets[0].isSymlink || targets[0].isAlias
        case #selector(FileCommandActions.openWith(_:)):
            guard hasTargets, let targets = localTargets(pane) else { return false }
            return targets.contains { !$0.isDirectory }
        case #selector(FileCommandActions.extractHere(_:)):
            guard hasTargets, let targets = localTargets(pane) else { return false }
            return targets.allSatisfy { !$0.isDirectory && ArchiveSupport.isArchive($0.url) }
        case #selector(FileCommandActions.extractToOtherPane(_:)):
            guard isDualPane, hasTargets, let targets = localTargets(pane) else { return false }
            return targets.allSatisfy { !$0.isDirectory && ArchiveSupport.isArchive($0.url) }
        case #selector(FileCommandActions.ejectSelection(_:)):
            guard hasTargets, let targets = localTargets(pane) else { return false }
            return targets.contains { VolumeEjector.ejectableVolume($0.url) != nil }
        case #selector(FileCommandActions.pasteIntoFolder(_:)):
            guard targetCount == 1 else { return false }
            let targets = targetItems(pane)
            guard targets.count == 1, targets[0].isDirectory else { return false }
            return NSPasteboard.general.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
                || NSPasteboard.general.data(forType: FileClipboard.remoteItemsType) != nil
        default:
            return nil
        }
    }
}

extension MainWindowController: FileCommandActions {

    // MARK: Windows and tabs

    @objc func newWindow(_ sender: Any?) {
        (NSApp.delegate as? AppDelegate)?.newWindow(sender)
    }

    @objc func newFolder(_ sender: Any?) {
        activePaneRef.perform(.newFolder, on: nil)
    }

    @objc func newTab(_ sender: Any?) {
        newTabInActivePane()
    }

    @objc func closeTab(_ sender: Any?) {
        closeCurrentTab()
    }

    @objc func reopenClosedTab(_ sender: Any?) {
        reopenLastClosedTab()
    }

    // MARK: Opening

    @objc func openSelection(_ sender: Any?) { activePaneRef.openSelection() }

    @objc func openSelectionInNewTab(_ sender: Any?) {
        let selection = activePaneRef.selectedItems
        let target = (selection.first?.isBrowsable == true ? selection.first?.url : nil)
            ?? activePaneRef.directoryURL
        openInNewTab(url: target)
    }

    @objc func openWith(_ sender: Any?) { activePaneRef.perform(.openWith, on: nil) }

    // MARK: Item verbs

    @objc func renameSelection(_ sender: Any?) { activePaneRef.perform(.rename, on: nil) }
    @objc func renameInlineSelection(_ sender: Any?) { activePaneRef.perform(.renameInline, on: nil) }
    @objc func duplicateSelection(_ sender: Any?) { activePaneRef.perform(.duplicate, on: nil) }
    @objc func makeAlias(_ sender: Any?) { activePaneRef.perform(.makeLink(symbolic: false, inOtherPane: false), on: nil) }
    @objc func makeSymbolicLink(_ sender: Any?) { activePaneRef.perform(.makeLink(symbolic: true, inOtherPane: false), on: nil) }
    @objc func makeAliasInOtherPane(_ sender: Any?) { activePaneRef.perform(.makeLink(symbolic: false, inOtherPane: true), on: nil) }
    @objc func makeSymbolicLinkInOtherPane(_ sender: Any?) { activePaneRef.perform(.makeLink(symbolic: true, inOtherPane: true), on: nil) }
    @objc func showOriginal(_ sender: Any?) { activePaneRef.perform(.showOriginal, on: nil) }
    @objc func trashSelection(_ sender: Any?) {
        // The menu may claim Command-Delete before the field's key handler.
        // Editing text must never dispatch a file operation.
        if let editor = window?.firstResponder as? NSTextView, editor.isEditable {
            if !allPanes().contains(where: { $0.clearEditingFilter() }) {
                editor.deleteToBeginningOfLine(sender)
            }
            return
        }
        activePaneRef.perform(.trash, on: nil)
    }

    @objc func deleteSelection(_ sender: Any?) {
        if let editor = window?.firstResponder as? NSTextView, editor.isEditable {
            editor.deleteWordBackward(sender)
            return
        }
        activePaneRef.perform(.delete, on: nil)
    }
    @objc func getInfo(_ sender: Any?) { activePaneRef.perform(.getInfo, on: nil) }
    @objc func changeAttributes(_ sender: Any?) { activePaneRef.perform(.attributes, on: nil) }
    @objc func tagSelection(_ sender: Any?) {
        if let name = (sender as? NSMenuItem)?.representedObject as? String { activePaneRef.perform(.tag(name), on: nil) }
    }
    @objc func clearTags(_ sender: Any?) { activePaneRef.perform(.clearTags, on: nil) }
    @objc func revealInFinder(_ sender: Any?) { activePaneRef.perform(.revealInFinder, on: nil) }
    @objc func addToArchive(_ sender: Any?) {
        guard let raw = (sender as? NSMenuItem)?.representedObject as? String,
              let format = ArchiveSupport.Format(rawValue: raw) else { return }
        activePaneRef.perform(.archive(format), on: nil)
    }
    @objc func extractHere(_ sender: Any?) { activePaneRef.perform(.extractHere, on: nil) }
    @objc func extractToOtherPane(_ sender: Any?) { activePaneRef.perform(.extractToOtherPane, on: nil) }
    @objc func ejectSelection(_ sender: Any?) { activePaneRef.perform(.eject, on: nil) }
    @objc func pasteIntoFolder(_ sender: Any?) { activePaneRef.perform(.pasteIntoFolder, on: nil) }

    // MARK: Selection

    // Overrides NSResponder.selectAll so Cmd-A reaches the pane's listing.
    override func selectAll(_ sender: Any?) {
        // When a text field has focus, Cmd-A must select text, not files.
        if let responder = window?.firstResponder,
           responder is NSTextView || responder is NSTextField {
            responder.tryToPerform(#selector(NSText.selectAll(_:)), with: sender)
            return
        }
        activePaneRef.selectAll()
    }

    @objc func invertSelection(_ sender: Any?) { activePaneRef.invertSelection() }
    @objc func selectByPattern(_ sender: Any?) { activePaneRef.promptSelectPattern(.add) }
    @objc func deselectByPattern(_ sender: Any?) { activePaneRef.promptSelectPattern(.remove) }
    /// With the viewer pane's text focused, the zoom keys size that text for the
    /// session instead of the whole display (same idea as Cmd-A above).
    private var viewerTextHasFocus: Bool {
        isViewerPaneVisible && viewerPaneController.contains(window?.firstResponder)
    }

    @objc func zoomIn(_ sender: Any?) {
        if viewerTextHasFocus { viewerPaneController.changeTextSize(by: 1); return }
        Zoom.set(DisplayZoom.larger(than: Preferences.shared.displayZoom))
    }
    @objc func zoomOut(_ sender: Any?) {
        if viewerTextHasFocus { viewerPaneController.changeTextSize(by: -1); return }
        Zoom.set(DisplayZoom.smaller(than: Preferences.shared.displayZoom))
    }
    @objc func zoomReset(_ sender: Any?) {
        if viewerTextHasFocus { viewerPaneController.changeTextSize(by: 0); return }
        Zoom.set(DisplayZoom.standard)
    }
    @objc func selectUnmatched(_ sender: Any?) { activePaneRef.selectComparing(.unmatched) }
    @objc func selectNewer(_ sender: Any?) { activePaneRef.selectComparing(.newer) }
    @objc func selectDuplicates(_ sender: Any?) { activePaneRef.selectDuplicates() }
    @objc func selectDifferent(_ sender: Any?) { activePaneRef.selectComparing(.different) }
    @objc func copyPath(_ sender: Any?) { activePaneRef.perform(.copyPath, on: nil) }
    @objc func moveToFolder(_ sender: Any?) { activePaneRef.perform(.moveToFolder, on: nil) }

    // MARK: View

    @objc func cycleFlatView(_ sender: Any?) { activePaneRef.setFlatView(activePaneRef.flatView.next) }
    @objc func setFlatView(_ sender: Any?) {
        guard let item = sender as? NSMenuItem, let raw = item.representedObject as? String,
              let mode = FlatView(rawValue: raw) else { return }
        activePaneRef.setFlatView(mode)
    }
    @objc func viewDetails(_ sender: Any?) { activePaneRef.setViewMode(.details) }
    @objc func viewList(_ sender: Any?) { activePaneRef.setViewMode(.list) }
    @objc func viewIcons(_ sender: Any?) { activePaneRef.setViewMode(.icons) }
    @objc func viewColumns(_ sender: Any?) { activePaneRef.setViewMode(.columns) }
    @objc func viewThumbnails(_ sender: Any?) { activePaneRef.setViewMode(.thumbnails) }
    @objc func largerThumbnails(_ sender: Any?) {
        ThumbnailZoom.set(ThumbnailSize.larger(than: Preferences.shared.thumbnailSize))
    }
    @objc func smallerThumbnails(_ sender: Any?) {
        ThumbnailZoom.set(ThumbnailSize.smaller(than: Preferences.shared.thumbnailSize))
    }

    @objc func sortByName(_ sender: Any?) { sort(.name) }
    @objc func sortByExtension(_ sender: Any?) { sort(.extensionName) }
    @objc func sortBySize(_ sender: Any?) { sort(.size) }
    @objc func sortByDate(_ sender: Any?) { sort(.modified) }
    @objc func sortByKind(_ sender: Any?) { sort(.kind) }

    private func sort(_ key: SortKey) {
        var order = activePaneRef.currentSortOrder
        if order.key == key {
            order.ascending.toggle()
        } else {
            order.key = key
            order.ascending = true
        }
        activePaneRef.setSortOrder(order)
    }

    @objc func reverseSort(_ sender: Any?) {
        var order = activePaneRef.currentSortOrder
        order.ascending.toggle()
        activePaneRef.setSortOrder(order)
    }

    @objc func toggleCheckboxMode(_ sender: Any?) { activePaneRef.toggleCheckboxMode() }
    @objc func selectionToCheckboxes(_ sender: Any?) { activePaneRef.selectionToCheckboxes() }
    @objc func checkboxesToSelection(_ sender: Any?) { activePaneRef.checkboxesToSelection() }

    @objc func toggleHidden(_ sender: Any?) {
        activePaneRef.toggleHidden()
        for pane in allPanes() { pane.syncPreferences() }
    }

    @objc func toggleShowEverything(_ sender: Any?) { activePaneRef.toggleShowEverything() }
    @objc func toggleFormatLock(_ sender: Any?) { activePaneRef.toggleFormatLock() }
    @objc func showFolderFormat(_ sender: Any?) { folderFormat.present(relativeTo: window) }
    @objc func groupBy(_ sender: Any?) {
        if let raw = (sender as? NSMenuItem)?.representedObject as? String, let key = GroupKey(rawValue: raw) {
            activePaneRef.groupBy(key)
        }
    }
    @objc func groupOff(_ sender: Any?) { activePaneRef.setGrouping(nil) }
    @objc func groupFolders(_ sender: Any?) { activePaneRef.toggleFoldersGroup() }
    @objc func collapseGroups(_ sender: Any?) { activePaneRef.collapseGroups(true) }
    @objc func expandGroups(_ sender: Any?) { activePaneRef.collapseGroups(false) }

    @objc func refresh(_ sender: Any?) {
        FileIconProvider.resetCaches()
        activePaneRef.reload()
    }
    @objc func toggleSidebar(_ sender: Any?) { toggleSidebar() }
    @objc func toggleViewerPane(_ sender: Any?) { toggleViewerPane() }
    @objc func focusFilter(_ sender: Any?) { activePaneRef.focusFilter() }
    @objc func filterSelection(_ sender: Any?) { activePaneRef.toggleFilterSelection() }
    @objc func findFiles(_ sender: Any?) {
        guard let findPanel else { return }
        if findPanel.isHidden {
            syncPanel?.close()
            findPanel.present(location: activePaneRef.currentURL)
        } else {
            findPanel.close()
            activePaneRef.focusContent()
        }
    }
    @objc func synchronize(_ sender: Any?) {
        guard let syncPanel else { return }
        if syncPanel.isHidden {
            findPanel?.close()
            syncPanel.present()
        } else {
            syncPanel.close()
            activePaneRef.focusContent()
        }
    }

    // MARK: Navigation

    @objc func goBack(_ sender: Any?) { activePaneRef.goBack() }
    @objc func goForward(_ sender: Any?) { activePaneRef.goForward() }
    @objc func goUp(_ sender: Any?) { activePaneRef.goUp() }

    @objc func goHome(_ sender: Any?) { go(.userDirectory) }
    @objc func goDesktop(_ sender: Any?) { go(.desktopDirectory) }
    @objc func goDownloads(_ sender: Any?) { go(.downloadsDirectory) }
    @objc func goApplications(_ sender: Any?) { go(.applicationDirectory) }

    private func go(_ directory: FileManager.SearchPathDirectory) {
        guard let url = try? FileManager.default.url(for: directory, in: .userDomainMask,
                                                     appropriateFor: nil, create: false) else { return }
        activePaneRef.navigate(to: url)
    }

    @objc func openRecentFolder(_ sender: Any?) {
        guard let path = (sender as? NSMenuItem)?.representedObject as? String else { return }
        if path.contains("://") {
            activePaneRef.navigate(to: PathUtil.normalize(path: path))
            return
        }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            Preferences.shared.removeRecentFolder(path)
            NSSound.beep()
            return
        }
        activePaneRef.navigate(to: URL(fileURLWithPath: path))
    }

    @objc func clearRecentFolders(_ sender: Any?) {
        Preferences.shared.clearRecentFolders()
    }

    @objc func goToFolder(_ sender: Any?) {
        activePaneRef.pathBar.beginEditing()
    }

    @objc func focusLocation(_ sender: Any?) { goToFolder(sender) }

    @objc func saveQuickGoLocation(_ sender: Any?) {
        let url = activePaneRef.directoryURL
        guard url.isFileURL, RemoteEndpoint(url: url) == nil else { NSSound.beep(); return }
        PreferencesWindow.present(page: "favourites")
        (PreferencesWindow.current?.viewController(for: "favourites") as? FavouritesSettingsViewController)?.addQuickLocation(url)
    }

    @objc func swapPanes(_ sender: Any?) { swapPanes() }
    @objc func copyToOtherPane(_ sender: Any?) { activePaneRef.perform(.copyToOtherPane, on: nil) }
    @objc func moveToOtherPane(_ sender: Any?) { activePaneRef.perform(.moveToOtherPane, on: nil) }

    @objc func goToOtherPane(_ sender: Any?) {
        guard isDualPane else { return }
        let target = activePaneRef === leftPane ? rightPane : leftPane
        target?.activate()
        target?.focusContent()
        updateTitle()
    }

    // MARK: Tools

    @objc func toggleFolderSizes(_ sender: Any?) { toggleFolderSizes() }
    @objc func openInTerminal(_ sender: Any?) { activePaneRef.perform(.openInTerminal, on: nil) }

    @objc func showCommandPalette(_ sender: Any?) {
        CommandPalette.present(for: self)
    }

    @objc func customizeToolbar(_ sender: Any?) {
        window?.toolbar?.runCustomizationPalette(sender)
    }

    @objc func runFunction(_ sender: Any?) {
        RunFunctionSheet.present(for: self)
    }

    /// Runs a command registered by a user script; the menu item carries its id.
    @objc func runScriptCommand(_ sender: Any?) {
        guard let id = (sender as? NSMenuItem)?.representedObject as? String else { return }
        ScriptLibrary.shared.run(id, in: self)
    }

    @objc func showPreferences(_ sender: Any?) {
        PreferencesWindow.present()
    }
}
