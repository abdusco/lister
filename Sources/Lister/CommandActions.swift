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

/// Resolves the active window's controller from the responder chain, creating
/// one when a document-less app receives a command with no open window.
private func currentController(sender: Any?) -> MainWindowController? {
    if let controller = NSApp.keyWindow?.windowController as? MainWindowController {
        return controller
    }
    if let controller = NSApp.mainWindow?.windowController as? MainWindowController {
        return controller
    }
    if let view = sender as? NSView, let controller = view.window?.windowController as? MainWindowController {
        return controller
    }
    return nil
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

        // Tab belongs to inline rename while a name is being edited.
        if action == #selector(FileCommandActions.goToOtherPane(_:)) {
            return isDualPane && !InlineRenamer.isRenaming
        }
        // ⌥= and ⌥- type ≠ and – while a name is being edited.
        if action == #selector(FileCommandActions.selectByPattern(_:))
            || action == #selector(FileCommandActions.deselectByPattern(_:)) {
            return !InlineRenamer.isRenaming
        }

        // View modes
        if let mode = Self.viewModeSelectors[action] {
            item.state = pane.viewMode == mode ? .on : .off
            return true
        }

        // Sort order
        if let sortKey = Self.sortKeySelectors[action] {
            item.state = pane.currentSortOrder.key == sortKey ? .on : .off
            return true
        }
        if action == #selector(FileCommandActions.reverseSort(_:)) {
            item.state = !pane.currentSortOrder.ascending ? .on : .off
            return true
        }

        // Grouping (Details view only)
        if action == #selector(FileCommandActions.groupBy(_:)) {
            let raw = item.representedObject as? String
            item.state = (raw != nil && pane.grouping?.key.rawValue == raw) ? .on : .off
            return pane.viewMode == .details
        }
        if action == #selector(FileCommandActions.groupOff(_:)) {
            item.state = pane.grouping == nil ? .on : .off
            return pane.viewMode == .details
        }
        if action == #selector(FileCommandActions.groupFolders(_:)) {
            item.state = pane.grouping?.foldersOwnGroup == true ? .on : .off
            return pane.viewMode == .details && pane.grouping != nil
        }
        if action == #selector(FileCommandActions.collapseGroups(_:))
            || action == #selector(FileCommandActions.expandGroups(_:)) {
            return pane.viewMode == .details && pane.grouping != nil
        }

        // Toggles with checkmarks
        if action == #selector(FileCommandActions.toggleHidden(_:)) {
            item.state = pane.showsHidden ? .on : .off
            return true
        }
        if action == #selector(FileCommandActions.toggleShowEverything(_:)) {
            item.state = pane.showsEverything ? .on : .off
            return true
        }
        if action == #selector(FileCommandActions.toggleFormatLock(_:)) {
            item.state = pane.formatLocked ? .on : .off
            return true
        }
        if action == #selector(FileCommandActions.toggleSidebar(_:)) {
            item.state = isSidebarVisible ? .on : .off
            return true
        }
        if action == #selector(FileCommandActions.toggleFolderSizes(_:)) {
            item.state = Preferences.shared.calculateFolderSizes ? .on : .off
            return true
        }
        if action == #selector(MainWindowController.toggleDualPane(_:)) {
            item.state = isDualPane ? .on : .off
            return true
        }
        if action == #selector(FileCommandActions.toggleViewerPane(_:)) {
            item.state = isViewerPaneVisible ? .on : .off
            return true
        }
        if action == #selector(FileCommandActions.toggleCheckboxMode(_:)) {
            item.state = pane.checkboxMode ? .on : .off
            return true
        }
        if action == #selector(MainWindowController.toggleNavigationLock(_:)) {
            item.state = isNavigationLockOn ? .on : .off
            return isDualPane
        }
        if action == #selector(FileCommandActions.setFlatView(_:)),
           let raw = item.representedObject as? String {
            item.state = raw == pane.flatView.rawValue ? .on : .off
            return true
        }

        // Navigation & tabs
        if action == #selector(FileCommandActions.goBack(_:)) { return pane.canGoBack }
        if action == #selector(FileCommandActions.goForward(_:)) { return pane.canGoForward }
        if action == #selector(FileCommandActions.goUp(_:)) { return pane.canGoUp }
        if action == #selector(FileCommandActions.disconnectFromServer(_:)) {
            return RemotePath.isRemote(pane.directoryURL)
        }
        if action == #selector(FileCommandActions.closeTab(_:)) { return canCloseCurrentTab }
        if action == #selector(FileCommandActions.reopenClosedTab(_:)) { return canReopenClosedTab }

        // Dual-pane commands that don't inspect selection
        if action == #selector(FileCommandActions.swapPanes(_:))
            || action == #selector(FileCommandActions.selectUnmatched(_:))
            || action == #selector(FileCommandActions.selectNewer(_:))
            || action == #selector(FileCommandActions.selectDifferent(_:)) {
            return isDualPane
        }

        // Zoom & thumbnails
        if viewerTextHasFocus {
            if action == #selector(FileCommandActions.zoomIn(_:)) { return viewerPaneController.canChangeTextSize(by: 1) }
            if action == #selector(FileCommandActions.zoomOut(_:)) { return viewerPaneController.canChangeTextSize(by: -1) }
            if action == #selector(FileCommandActions.zoomReset(_:)) { return viewerPaneController.canResetTextSize }
        }
        if action == #selector(FileCommandActions.zoomIn(_:)) { return Preferences.shared.displayZoom < DisplayZoom.steps.last! }
        if action == #selector(FileCommandActions.zoomOut(_:)) { return Preferences.shared.displayZoom > DisplayZoom.steps.first! }
        if action == #selector(FileCommandActions.zoomReset(_:)) { return Preferences.shared.displayZoom != DisplayZoom.standard }
        if action == #selector(FileCommandActions.largerThumbnails(_:)) {
            return pane.viewMode == .thumbnails && Preferences.shared.thumbnailSize < ThumbnailSize.steps.last!
        }
        if action == #selector(FileCommandActions.smallerThumbnails(_:)) {
            return pane.viewMode == .thumbnails && Preferences.shared.thumbnailSize > ThumbnailSize.steps.first!
        }

        // Undo / redo
        if action == Selector(("undo:")) {
            item.title = fileUndo.manager.undoMenuItemTitle
            return fileUndo.manager.canUndo && JobQueue.shared.jobs.isEmpty
        }
        if action == Selector(("redo:")) {
            item.title = fileUndo.manager.redoMenuItemTitle
            return fileUndo.manager.canRedo && JobQueue.shared.jobs.isEmpty
        }

        if action == #selector(FileCommandActions.selectionToCheckboxes(_:)) {
            return pane.selectionCount > 0
        }
        if action == #selector(FileCommandActions.checkboxesToSelection(_:)) {
            return pane.checkboxMode && pane.checkedCount > 0
        }

        // Only actions below need selection/target inspection.
        let targetCount = pane.checkboxMode ? pane.checkedCount : pane.selectionCount
        let hasTargets = targetCount > 0
        if action == #selector(FileCommandActions.copyToOtherPane(_:))
            || action == #selector(FileCommandActions.moveToOtherPane(_:)) {
            return isDualPane && hasTargets
        }
        if action == #selector(FileCommandActions.openSelection(_:))
            || action == #selector(FileCommandActions.renameSelection(_:))
            || action == #selector(FileCommandActions.renameInlineSelection(_:))
            || action == #selector(FileCommandActions.duplicateSelection(_:))
            || action == #selector(FileCommandActions.moveToFolder(_:)) {
            return hasTargets
        }
        if action == #selector(FileCommandActions.deleteSelection(_:)) {
            return (window?.firstResponder as? NSTextView)?.isEditable == true || hasTargets
        }

        let directoryIsRemote = RemotePath.isRemote(pane.directoryURL)
        if action == #selector(FileCommandActions.revealInFinder(_:))
            || action == #selector(FileCommandActions.openInTerminal(_:)) {
            if directoryIsRemote { return false }
            let targets = pane.checkboxMode ? pane.checkedItems : pane.selectedItems
            return !targets.contains { RemotePath.isRemote($0.url) }
        }
        if action == #selector(FileCommandActions.trashSelection(_:)) {
            if (window?.firstResponder as? NSTextView)?.isEditable == true { return true }
            guard hasTargets, !directoryIsRemote else { return false }
            let targets = pane.checkboxMode ? pane.checkedItems : pane.selectedItems
            return !targets.contains { RemotePath.isRemote($0.url) }
        }

        // Everything below requires `targets` (and returns false immediately when empty).
        if action == #selector(FileCommandActions.makeAliasInOtherPane(_:))
            || action == #selector(FileCommandActions.makeSymbolicLinkInOtherPane(_:)) {
            guard isDualPane, hasTargets, !directoryIsRemote else { return false }
            let targets = pane.checkboxMode ? pane.checkedItems : pane.selectedItems
            return !targets.contains { RemotePath.isRemote($0.url) }
        }
        if action == #selector(FileCommandActions.makeAlias(_:))
            || action == #selector(FileCommandActions.makeSymbolicLink(_:))
            || action == #selector(FileCommandActions.getInfo(_:))
            || action == #selector(FileCommandActions.changeAttributes(_:))
            || action == #selector(FileCommandActions.tagSelection(_:))
            || action == #selector(FileCommandActions.clearTags(_:))
            || action == #selector(FileCommandActions.addToArchive(_:))
            || action == #selector(MainWindowController.toggleQuickLook(_:)) {
            guard hasTargets, !directoryIsRemote else { return false }
            let targets = pane.checkboxMode ? pane.checkedItems : pane.selectedItems
            return !targets.contains { RemotePath.isRemote($0.url) }
        }
        if action == #selector(FileCommandActions.showOriginal(_:)) {
            guard targetCount == 1, !directoryIsRemote else { return false }
            let targets = pane.checkboxMode ? pane.checkedItems : pane.selectedItems
            return targets.count == 1 && !RemotePath.isRemote(targets[0].url) && (targets[0].isSymlink || targets[0].isAlias)
        }
        if action == #selector(FileCommandActions.openWith(_:)) {
            guard hasTargets, !directoryIsRemote else { return false }
            let targets = pane.checkboxMode ? pane.checkedItems : pane.selectedItems
            return !targets.contains { RemotePath.isRemote($0.url) } && targets.contains { !$0.isDirectory }
        }
        if action == #selector(FileCommandActions.extractHere(_:)) {
            guard hasTargets, !directoryIsRemote else { return false }
            let targets = pane.checkboxMode ? pane.checkedItems : pane.selectedItems
            return !targets.contains { RemotePath.isRemote($0.url) } && targets.allSatisfy { !$0.isDirectory && ArchiveSupport.isArchive($0.url) }
        }
        if action == #selector(FileCommandActions.extractToOtherPane(_:)) {
            guard isDualPane, hasTargets, !directoryIsRemote else { return false }
            let targets = pane.checkboxMode ? pane.checkedItems : pane.selectedItems
            return !targets.contains { RemotePath.isRemote($0.url) } && targets.allSatisfy { !$0.isDirectory && ArchiveSupport.isArchive($0.url) }
        }
        if action == #selector(FileCommandActions.ejectSelection(_:)) {
            guard hasTargets, !directoryIsRemote else { return false }
            let targets = pane.checkboxMode ? pane.checkedItems : pane.selectedItems
            return !targets.contains { RemotePath.isRemote($0.url) } && targets.contains { VolumeEjector.ejectableVolume($0.url) != nil }
        }
        if action == #selector(FileCommandActions.pasteIntoFolder(_:)) {
            guard targetCount == 1 else { return false }
            let targets = pane.checkboxMode ? pane.checkedItems : pane.selectedItems
            guard targets.count == 1, targets[0].isDirectory else { return false }
            return NSPasteboard.general.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
                || NSPasteboard.general.data(forType: FileClipboard.remoteItemsType) != nil
        }
        return true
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

/// Fallback implementer. Any responder-chain hop that does not reach a window
/// controller lands here, so the menu items never appear dead.
final class CommandFallback: NSResponder, FileCommandActions {
    @objc func newWindow(_ sender: Any?) { (NSApp.delegate as? AppDelegate)?.newWindow(sender) }
    @objc func showPreferences(_ sender: Any?) { PreferencesWindow.present() }

    @objc func newFolder(_ sender: Any?) {}
    @objc func newTab(_ sender: Any?) {}
    @objc func customizeToolbar(_ sender: Any?) {}
    @objc func closeTab(_ sender: Any?) {}
    @objc func reopenClosedTab(_ sender: Any?) {}
    @objc func openSelection(_ sender: Any?) {}
    @objc func openSelectionInNewTab(_ sender: Any?) {}
    @objc func openWith(_ sender: Any?) {}
    @objc func renameSelection(_ sender: Any?) {}
    @objc func renameInlineSelection(_ sender: Any?) {}
    @objc func duplicateSelection(_ sender: Any?) {}
    @objc func makeAlias(_ sender: Any?) {}
    @objc func makeSymbolicLink(_ sender: Any?) {}
    @objc func makeAliasInOtherPane(_ sender: Any?) {}
    @objc func makeSymbolicLinkInOtherPane(_ sender: Any?) {}
    @objc func showOriginal(_ sender: Any?) {}
    @objc func trashSelection(_ sender: Any?) {}
    @objc func deleteSelection(_ sender: Any?) {}
    @objc func getInfo(_ sender: Any?) {}
    @objc func changeAttributes(_ sender: Any?) {}
    @objc func tagSelection(_ sender: Any?) {}
    @objc func clearTags(_ sender: Any?) {}
    @objc func revealInFinder(_ sender: Any?) {}
    @objc func addToArchive(_ sender: Any?) {}
    @objc func extractHere(_ sender: Any?) {}
    @objc func extractToOtherPane(_ sender: Any?) {}
    @objc func ejectSelection(_ sender: Any?) {}
    @objc func pasteIntoFolder(_ sender: Any?) {}
    override func selectAll(_ sender: Any?) {}
    @objc func invertSelection(_ sender: Any?) {}
    @objc func selectByPattern(_ sender: Any?) {}
    @objc func deselectByPattern(_ sender: Any?) {}
    @objc func zoomIn(_ sender: Any?) {}
    @objc func zoomOut(_ sender: Any?) {}
    @objc func zoomReset(_ sender: Any?) {}
    @objc func selectUnmatched(_ sender: Any?) {}
    @objc func selectNewer(_ sender: Any?) {}
    @objc func selectDuplicates(_ sender: Any?) {}
    @objc func selectDifferent(_ sender: Any?) {}
    @objc func copyPath(_ sender: Any?) {}
    @objc func moveToFolder(_ sender: Any?) {}
    @objc func cycleFlatView(_ sender: Any?) {}
    @objc func setFlatView(_ sender: Any?) {}
    @objc func viewDetails(_ sender: Any?) {}
    @objc func viewList(_ sender: Any?) {}
    @objc func viewIcons(_ sender: Any?) {}
    @objc func viewColumns(_ sender: Any?) {}
    @objc func viewThumbnails(_ sender: Any?) {}
    @objc func largerThumbnails(_ sender: Any?) {}
    @objc func smallerThumbnails(_ sender: Any?) {}
    @objc func sortByName(_ sender: Any?) {}
    @objc func sortByExtension(_ sender: Any?) {}
    @objc func sortBySize(_ sender: Any?) {}
    @objc func sortByDate(_ sender: Any?) {}
    @objc func sortByKind(_ sender: Any?) {}
    @objc func reverseSort(_ sender: Any?) {}
    @objc func toggleCheckboxMode(_ sender: Any?) {}
    @objc func selectionToCheckboxes(_ sender: Any?) {}
    @objc func checkboxesToSelection(_ sender: Any?) {}
    @objc func toggleHidden(_ sender: Any?) {}
    @objc func toggleShowEverything(_ sender: Any?) {}
    @objc func toggleFormatLock(_ sender: Any?) {}
    @objc func showFolderFormat(_ sender: Any?) {}
    @objc func groupBy(_ sender: Any?) {}
    @objc func groupOff(_ sender: Any?) {}
    @objc func groupFolders(_ sender: Any?) {}
    @objc func collapseGroups(_ sender: Any?) {}
    @objc func expandGroups(_ sender: Any?) {}
    @objc func refresh(_ sender: Any?) {}
    @objc func toggleSidebar(_ sender: Any?) {}
    @objc func toggleViewerPane(_ sender: Any?) {}
    @objc func focusFilter(_ sender: Any?) {}
    @objc func filterSelection(_ sender: Any?) {}
    @objc func findFiles(_ sender: Any?) {}
    @objc func synchronize(_ sender: Any?) {}
    @objc func goBack(_ sender: Any?) {}
    @objc func goForward(_ sender: Any?) {}
    @objc func goUp(_ sender: Any?) {}
    @objc func goHome(_ sender: Any?) {}
    @objc func goDesktop(_ sender: Any?) {}
    @objc func goDownloads(_ sender: Any?) {}
    @objc func goApplications(_ sender: Any?) {}
    @objc func goToFolder(_ sender: Any?) {}
    @objc func focusLocation(_ sender: Any?) {}
    @objc func saveQuickGoLocation(_ sender: Any?) {}
    @objc func connectToServer(_ sender: Any?) {}
    @objc func disconnectFromServer(_ sender: Any?) {}
    @objc func openRecentFolder(_ sender: Any?) {}
    @objc func clearRecentFolders(_ sender: Any?) {}
    @objc func swapPanes(_ sender: Any?) {}
    @objc func copyToOtherPane(_ sender: Any?) {}
    @objc func moveToOtherPane(_ sender: Any?) {}
    @objc func goToOtherPane(_ sender: Any?) {}
    @objc func toggleFolderSizes(_ sender: Any?) {}
    @objc func openInTerminal(_ sender: Any?) {}
    @objc func showCommandPalette(_ sender: Any?) {}
    @objc func runFunction(_ sender: Any?) {}
    @objc func runScriptCommand(_ sender: Any?) {}
}
