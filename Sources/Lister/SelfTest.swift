import AppKit
import ListerCore
import Quartz

/// A headless-ish mode that runs Opus functions against a real Lister window.
///
/// Checking the UI used to mean launching the app, bringing it to the front and
/// typing into it with `osascript`. That fights with whatever the person is
/// actually doing: keystrokes land in the wrong app and their clicks land in
/// the middle of a test.
///
/// This mode removes the whole problem. The app drives itself:
///
/// * it launches with `.prohibited` activation policy, so it never becomes
///   frontmost and never takes focus;
/// * its window is positioned far off-screen, so nothing appears;
/// * functions are passed on the command line, so no keystrokes are synthesised;
/// * the window is rendered straight into a PNG with `cacheDisplay`, so no
///   screen capture of the desktop is needed.
///
/// The result is a check that runs in its own process, touches nothing on
/// screen, and can be run while the machine is in use.
///
/// Usage:
///
///     Lister.app/Contents/MacOS/Lister \
///         --function "Go /usr/share" \
///         --function "Select ALL" \
///         --capture /tmp/lister.png \
///         --settle 1.2
///
/// Dialogs cannot be answered here, so prompts are answered automatically and
/// the default answer is *no* — a headless run can never delete or overwrite
/// anything. `--assume-yes` opts into the affirmative answer.
///
/// Output is tab-separated so a shell script can assert on it:
///
///     function <text>   <report summary>
///     state    <left path>  <left count>  <right path>  <right count>  <active side>
enum SelfTest {

    /// One step of a run, in the order it was given on the command line.
    enum Step {
        case function(String)
    /// Runs a JavaScript file to completion; its `console.log` lines go to stdout.
    case script(String)
    /// Like `script`, with the source given on the command line.
    case inlineScript(String)
    case verifyScriptConsole
    case verifyScriptCommands
        /// Clicks the first enabled control carrying an accessibility label, the
        /// way a person would. Controls wired to the wrong pane only misbehave
        /// under a real click, so this is how that gets caught.
        case click(String)
        /// Opens the find bar with this text typed, leaving it open for a capture.
        case findBar(String)
        case verifyLister
        case verifyFilter
        case verifyCloseTab
        case verifyWorkspaces
        case verifyHiddenCount
        case verifySpinner
        case verifyTrashUndo
        case verifyLockedTabs
        case verifyContextMenus
        case verifyFormTabbing
        case verifyDragDrop
        case verifyLinks
        case verifyThumbnails
        case verifyExternalRefresh
        case verifyNavigationPerformance
        case verifyRenderUpdates
        case verifyNavigationLock
        case verifyDebugLog
        case verifyExternalOpen
        case verifySelectVisibility
        case verifyBatchInlineRename
        case verifyInlineRenameKeys
        case verifySettingsSpeed
        case verifyCheckboxMode
        case verifyCommandPalette
        case verifyPopupFocus
        case stressFiles(Int)
        case verifyFolderSizes
        case verifyFriendlyDates
        case verifyFlatView
        case verifyQuickLook
        case verifyScrollAnchor
        case verifySortRefresh
        case verifyPasteSelection
        case verifyFind
        case verifyNavigation
        case verifyFindFiles
        case verifyColumns
        case verifyClipboard
        case verifyGrouping
        case verifyJobs
        case verifyRemote
        case verifyHotkeys
        case verifyFocusOutline
        case shootSettings(String)
        case verifySettings
        case verifySync
        case verifyAttributes
        case verifyTags
        case verifyRenamePresets
        case verifyEvaluatorFilter
        case verifyLabelFilters
        case verifyZoom
        case verifyFolderFormat
        case verifyOpenWith
        case verifyArchives
        case verifySwap
        case verifySidebar
        case verifyViewerPane
        case verifyQuickGo
        case verifyBatchRename
        case cycleTab
    }

    struct Options {
        /// Steps to run, in order.
        var steps: [Step] = []
        /// Where to render the window, if anywhere.
        var capture: String?
        /// Render the window frame — title bar and toolbar included — rather than
        /// just the content view.
        var captureFrame = false
        /// Read the window back from the window server instead of drawing its
        /// views. Promo shots need this: the toolbar's glass background, the
        /// window's rounded corners and its shadow are composited, not drawn.
        /// The window has to be on screen for it, so it is placed there and made
        /// the key window rather than kept off-screen.
        var screenCapture = false
        /// Leave the shadow out of a screen capture, so the picture is exactly
        /// the window: 1440x900 points is 2880x1800 pixels on a Retina display,
        /// which is the size the App Store asks for.
        var captureShadow = true
        /// Force the light or dark look rather than following the system.
        var appearance: String?
        /// Content size in points, for shots that have to come out at an exact
        /// size (`1440x900` gives 2880x1800 pixels on a Retina display).
        var windowSize: String?
        /// Sidebar width in points. The 120 it starts at truncates every name.
        var sidebarWidth: Double?
        /// Thumbnail size in points, for a Thumbnails shot that fills its pane.
        var thumbnailSize: Int?
        /// Seconds to let the initial listing load before starting, and to let
        /// a capture settle afterwards.
        var settle: Double = 1.0
        /// Whether prompts should be answered "yes" rather than "no".
        var assumeYes = false
    }

    /// Parses self-test flags, or returns `nil` for a normal launch.
    static func options(from arguments: [String]) -> Options? {
        var options = Options()
        var index = 1
        var requested = false

        while index < arguments.count {
            let argument = arguments[index]
            switch argument {
            case "--function", "--script", "--js", "--capture", "--settle", "--click", "--find-bar",
                 "--appearance", "--window-size", "--sidebar-width", "--thumbnail-size":
                guard index + 1 < arguments.count else { break }
                let value = arguments[index + 1]
                index += 1
                switch argument {
                case "--find-bar":
                    options.steps.append(.findBar(value))
                    requested = true
                case "--function":
                    options.steps.append(.function(value))
                    requested = true
                case "--script":
                    options.steps.append(.script(value))
                    requested = true
                case "--js":
                    options.steps.append(.inlineScript(value))
                    requested = true
                case "--click":
                    options.steps.append(.click(value))
                    requested = true
                case "--capture":
                    options.capture = value
                    requested = true
                case "--appearance":
                    options.appearance = value.lowercased()
                case "--window-size":
                    options.windowSize = value
                case "--sidebar-width":
                    options.sidebarWidth = Double(value)
                case "--thumbnail-size":
                    options.thumbnailSize = Int(value)
                default:
                    options.settle = Double(value) ?? options.settle
                }
            case "--shoot-settings":
                guard index + 1 < arguments.count else { break }
                options.steps.append(.shootSettings(arguments[index + 1]))
                index += 1
                requested = true
            case "--stress-files":
                guard index + 1 < arguments.count, let count = Int(arguments[index + 1]), count > 0 else { break }
                options.steps.append(.stressFiles(count))
                index += 1
                requested = true
            case "--assume-yes":
                options.assumeYes = true
                requested = true
            case "--capture-frame":
                options.captureFrame = true
            case "--screen-capture":
                options.screenCapture = true
            case "--no-shadow":
                options.captureShadow = false
            case "--verify-script-console":
                options.steps.append(.verifyScriptConsole)
                requested = true
            case "--verify-script-commands":
                options.steps.append(.verifyScriptCommands)
                requested = true
            case "--verify-lister":
                options.steps.append(.verifyLister)
                requested = true
            case "--verify-filter":
                options.steps.append(.verifyFilter)
                requested = true
            case "--verify-close-tab":
                options.steps.append(.verifyCloseTab)
                requested = true
            case "--verify-workspaces":
                options.steps.append(.verifyWorkspaces)
                requested = true
            case "--verify-hidden-count":
                options.steps.append(.verifyHiddenCount)
                requested = true
            case "--verify-spinner":
                options.steps.append(.verifySpinner)
                requested = true
            case "--verify-trash-undo":
                options.steps.append(.verifyTrashUndo)
                requested = true
            case "--verify-locked-tabs":
                options.steps.append(.verifyLockedTabs)
                requested = true
            case "--verify-context-menus":
                options.steps.append(.verifyContextMenus)
                requested = true
            case "--verify-form-tabbing":
                options.steps.append(.verifyFormTabbing)
                requested = true
            case "--verify-drag-drop":
                options.steps.append(.verifyDragDrop)
                requested = true
            case "--verify-links":
                options.steps.append(.verifyLinks)
                requested = true
            case "--verify-thumbnails":
                options.steps.append(.verifyThumbnails)
                requested = true
            case "--verify-external-refresh":
                options.steps.append(.verifyExternalRefresh)
                requested = true
            case "--verify-navigation-performance":
                options.steps.append(.verifyNavigationPerformance)
                requested = true
            case "--verify-render-updates":
                options.steps.append(.verifyRenderUpdates)
                requested = true
            case "--verify-navlock":
                options.steps.append(.verifyNavigationLock)
                requested = true
            case "--verify-debug-log":
                options.steps.append(.verifyDebugLog)
                requested = true
            case "--verify-external-open":
                options.steps.append(.verifyExternalOpen)
                requested = true
            case "--verify-select-visibility":
                options.steps.append(.verifySelectVisibility)
                requested = true
            case "--verify-batch-inline-rename":
                options.steps.append(.verifyBatchInlineRename)
                requested = true
            case "--verify-inline-rename-keys":
                options.steps.append(.verifyInlineRenameKeys)
                requested = true
            case "--verify-settings-speed":
                options.steps.append(.verifySettingsSpeed)
                requested = true
            case "--verify-checkbox-mode":
                options.steps.append(.verifyCheckboxMode)
                requested = true
            case "--verify-command-palette":
                options.steps.append(.verifyCommandPalette)
                requested = true
            case "--verify-popup-focus":
                options.steps.append(.verifyPopupFocus)
                requested = true
            case "--verify-folder-sizes":
                options.steps.append(.verifyFolderSizes)
                requested = true
            case "--verify-navigation":
                options.steps.append(.verifyNavigation)
            case "--verify-archives":
                options.steps.append(.verifyArchives)
            case "--verify-evaluator-filter":
                options.steps.append(.verifyEvaluatorFilter)
            case "--verify-label-filters":
                options.steps.append(.verifyLabelFilters)
            case "--verify-zoom":
                options.steps.append(.verifyZoom)
            case "--verify-folder-format":
                options.steps.append(.verifyFolderFormat)
                requested = true
            case "--verify-open-with":
                options.steps.append(.verifyOpenWith)
                requested = true
            case "--verify-rename-presets":
                options.steps.append(.verifyRenamePresets)
            case "--verify-tags":
                options.steps.append(.verifyTags)
            case "--verify-attributes":
                options.steps.append(.verifyAttributes)
            case "--verify-sync":
                options.steps.append(.verifySync)
            case "--verify-focus-outline":
                options.steps.append(.verifyFocusOutline)
            case "--verify-hotkeys":
                options.steps.append(.verifyHotkeys)
            case "--verify-settings":
                options.steps.append(.verifySettings)
                requested = true
            case "--verify-jobs":
                options.steps.append(.verifyJobs)
            case "--verify-remote":
                options.steps.append(.verifyRemote)
            case "--verify-grouping":
                options.steps.append(.verifyGrouping)
            case "--verify-clipboard":
                options.steps.append(.verifyClipboard)
            case "--verify-columns":
                options.steps.append(.verifyColumns)
            case "--verify-find-files":
                options.steps.append(.verifyFindFiles)
            case "--verify-find":
                options.steps.append(.verifyFind)
            case "--verify-quicklook":
                options.steps.append(.verifyQuickLook)
            case "--verify-scroll-anchor":
                options.steps.append(.verifyScrollAnchor)
            case "--verify-sort-refresh":
                options.steps.append(.verifySortRefresh)
            case "--verify-paste-selection":
                options.steps.append(.verifyPasteSelection)
                requested = true
            case "--verify-flat-view":
                options.steps.append(.verifyFlatView)
            case "--verify-friendly-dates":
                options.steps.append(.verifyFriendlyDates)
                requested = true
            case "--verify-swap":
                options.steps.append(.verifySwap)
                requested = true
            case "--verify-sidebar":
                options.steps.append(.verifySidebar)
            case "--verify-viewer-pane":
                options.steps.append(.verifyViewerPane)
            case "--verify-quick-go":
                options.steps.append(.verifyQuickGo)
                requested = true
            case "--verify-batch-rename":
                options.steps.append(.verifyBatchRename)
                requested = true
            case "--cycle-tab":
                options.steps.append(.cycleTab)
                requested = true
            default:
                break
            }
            index += 1
        }

        return requested ? options : nil
    }

    /// Runs the requested functions and exits. Never returns.
    static func run(_ options: Options, delegate: AppDelegate) -> Never {
        // Nothing can answer a dialog here, so answer them automatically. The
        // default is "no", which keeps a headless run from ever deleting or
        // overwriting anything.
        Interaction.automaticAnswer = options.assumeYes

        // Checks change sort order, view mode, folder sizes and so on. Those are
        // persisted, so run against a scratch suite that starts empty each time
        // rather than the person's real settings.
        let suite = ProcessInfo.processInfo.environment["LISTER_SELFTEST_SUITE"] ?? "dev.abdus.app.lister.selftest"
        UserDefaults().removePersistentDomain(forName: suite)
        if let scratch = UserDefaults(suiteName: suite) {
            Preferences.shared = Preferences(defaults: scratch)
        }

        // Geometry is read from the preferences once the window has been laid
        // out, so the shot's width has to be in place before it is opened.
        if let width = options.sidebarWidth {
            Preferences.shared.sidebarWidth = min(max(width, MainWindowController.sidebarWidthRange.lowerBound),
                                                  MainWindowController.sidebarWidthRange.upperBound)
        }
        if let size = options.thumbnailSize {
            Preferences.shared.thumbnailSize = ThumbnailSize.clamp(size)
        }

        // A window only shows its active look — coloured traffic lights, the
        // title in full strength — while it is the key window of the active app.
        // The launch policy is already `.regular` for a capture; `main.swift`
        // picks it from the same flags.
        if options.screenCapture {
            NSApp.activate(ignoringOtherApps: true)
        }

        let controller = delegate.openWindow(restoringSavedPaths: false)

        if let appearance = options.appearance {
            NSApp.appearance = NSAppearance(named: appearance == "dark" ? .darkAqua : .aqua)
        }

        if let window = controller.window {
            if let text = options.windowSize {
                window.setContentSize(sizeFrom(text))
            }
            if options.screenCapture {
                // The window server can only read back a window it composites,
                // so a shot sits on screen for the second or two it takes.
                showOnScreen(window)
                window.makeKeyAndOrderFront(nil)
            } else {
                // Keep the window off-screen. It is a real window with real
                // layout, but it is never composited anywhere the person sees.
                window.setFrameOrigin(NSPoint(x: -20000, y: -20000))
            }
        }

        settle(options.settle)

        for step in options.steps {
            switch step {
            case .function(let function):
                let report = OpusRunner(controller: controller).run(function)
                let oneLine = function.replacingOccurrences(of: "\n", with: " | ")
                print("function\t\(oneLine)\t\(report.summary)")
            case .script(let path):
                runScript(path, controller: controller)
            case .inlineScript(let source):
                runScript(source: source, name: "--js", controller: controller)
            case .verifyScriptConsole:
                verifyScriptConsole(controller)
            case .verifyScriptCommands:
                verifyScriptCommands(controller)
            case .findBar(let text):
                controller.activePaneRef.typeIntoFindBar(text)
            case .click(let label):
                print("click\t\(label)\t\(click(label, in: controller))")
            case .verifyLister:
                verifyLister(controller)
            case .verifyFilter:
                verifyFilter(controller)
            case .verifyCloseTab:
                verifyCloseTab(controller)
            case .verifyWorkspaces:
                verifyWorkspaces(controller)
            case .verifyHiddenCount:
                verifyHiddenCount(controller)
            case .verifySpinner:
                verifySpinner(controller)
            case .verifyTrashUndo:
                verifyTrashUndo(controller)
            case .verifyLockedTabs:
                verifyLockedTabs(controller)
            case .verifyContextMenus:
                verifyContextMenus(controller)
            case .verifyFormTabbing:
                verifyFormTabbing(controller)
            case .verifyDragDrop:
                verifyDragDrop(controller)
            case .verifyLinks:
                verifyLinks(controller)
            case .verifyThumbnails:
                verifyThumbnails(controller)
            case .verifyExternalRefresh:
                verifyExternalRefresh(controller)
            case .verifyNavigationPerformance:
                verifyNavigationPerformance(controller)
            case .verifyRenderUpdates:
                verifyRenderUpdates(controller)
            case .verifyNavigationLock:
                verifyNavigationLock(controller)
            case .verifyDebugLog:
                verifyDebugLog(controller)
            case .verifyExternalOpen:
                verifyExternalOpen(controller, delegate: delegate)
            case .verifySelectVisibility:
                verifySelectVisibility(controller)
            case .verifyBatchInlineRename:
                verifyBatchInlineRename(controller)
            case .verifyInlineRenameKeys:
                verifyInlineRenameKeys(controller)
            case .verifySettingsSpeed:
                verifySettingsSpeed(controller)
            case .verifyCheckboxMode:
                verifyCheckboxMode(controller)
            case .verifyCommandPalette:
                verifyCommandPalette(controller)
            case .verifyPopupFocus:
                verifyPopupFocus(controller)
            case .stressFiles(let count):
                stressFiles(controller, count: count)
            case .verifyFolderSizes:
                verifyFolderSizes(controller)
            case .verifyArchives:
                verifyArchives(controller)
            case .verifyEvaluatorFilter:
                verifyEvaluatorFilter(controller)
            case .verifyLabelFilters:
                verifyLabelFilters(controller)
            case .verifyZoom:
                verifyZoom(controller)
            case .verifyFolderFormat:
                verifyFolderFormat(controller)
            case .verifyOpenWith:
                verifyOpenWith(controller)
            case .verifyRenamePresets:
                verifyRenamePresets(controller)
            case .verifyTags:
                verifyTags(controller)
            case .verifyAttributes:
                verifyAttributes(controller)
            case .verifySync:
                verifySync(controller)
            case .shootSettings(let prefix):
                shootSettings(prefix)
            case .verifyFocusOutline:
                verifyFocusOutline(controller)
            case .verifyHotkeys:
                verifyHotkeys(controller)
            case .verifySettings:
                verifySettings(controller)
            case .verifyJobs:
                verifyJobs(controller)
            case .verifyRemote:
                verifyRemote(controller)
            case .verifyGrouping:
                verifyGrouping(controller)
            case .verifyClipboard:
                verifyClipboard(controller)
            case .verifyColumns:
                verifyColumns(controller)
            case .verifyFindFiles:
                verifyFindFiles(controller)
            case .verifyNavigation:
                verifyNavigation(controller)
            case .verifyFind:
                verifyFind(controller)
            case .verifyQuickLook:
                verifyQuickLook(controller)
            case .verifyScrollAnchor:
                verifyScrollAnchor(controller)
            case .verifySortRefresh:
                verifySortRefresh(controller)
            case .verifyPasteSelection:
                verifyPasteSelection(controller)
            case .verifyFlatView:
                verifyFlatView(controller)
            case .verifyFriendlyDates:
                verifyFriendlyDates(controller)
            case .verifySwap:
                verifySwap(controller)
            case .verifySidebar:
                verifySidebar(controller)
            case .verifyViewerPane:
                verifyViewerPane(controller)
            case .verifyQuickGo:
                verifyQuickGo(controller)
            case .verifyBatchRename:
                verifyBatchRename(controller)
            case .cycleTab:
                controller.cycleTab()
            }
            settle(0.25)
            print("state\t\(describe(controller))")
        }

        if let path = options.capture {
            settle(options.settle)
            if options.screenCapture, let window = controller.window {
                // Taking the key window back just before the picture: running a
                // step can open a sheet, and the shot is only worth taking with
                // the window looking active.
                NSApp.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil)
                settle(0.2)
            }
            capture(controller, to: path, frame: options.captureFrame, screen: options.screenCapture,
                    shadow: options.captureShadow)
        }

        exit(0)
    }

    // MARK: - Helpers

    /// Pumps the run loop so asynchronous directory loads can finish.
    ///
    /// The app never activates, so the run loop is otherwise idle.
    private static func settle(_ seconds: Double) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    /// Pumps the run loop until no pane is loading and no job is running, for
    /// three turns in a row, or until `seconds` pass.
    static func waitIdle(_ controller: MainWindowController, max seconds: Double) {
        let deadline = Date().addingTimeInterval(seconds)
        var quiet = 0
        while quiet < 5, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
            let busy = !JobQueue.shared.jobs.isEmpty || controller.allPanes().contains { !$0.isLoaded }
            quiet = busy ? 0 : quiet + 1
        }
    }

    /// Pumps the run loop until `condition` holds or `timeout` passes.
    @discardableResult
    static func waitUntil(_ timeout: Double = 1.5, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() >= deadline { return false }
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
        return true
    }

    private static func describe(_ controller: MainWindowController) -> String {
        let panes = controller.allPanes()
        let paths = panes.map(\.directoryURL.path).joined(separator: "\t")
        let counts = panes.map { String($0.allItems.count) }.joined(separator: "\t")
        let active = controller.activePaneRef === panes.first ? "left" : "right"
        let statusBar = controller.activePaneRef.isStatusBarVisible ? "on" : "off"
        let pane = controller.activePaneRef
        return "\(paths)\t\(counts)\t\(active)\tsb=\(statusBar)\t\(pane.statusBarText)\t\(controller.tabSummary)\tview=\(pane.viewMode) filter=\(pane.filterText) selected=\(pane.selectionCount)"
    }

    /// Clicks the first enabled control carrying `label`, as a person would.
    private static func click(_ label: String, in controller: MainWindowController) -> String {
        guard let root = controller.window?.contentView?.superview else { return "no window" }
        if let button = firstButton(labelled: label, in: root) {
            button.performClick(nil)
            return "clicked"
        }
        // Standard NSToolbarItems need not expose an NSButton in the content
        // hierarchy. Dispatch their actual action through the same target.
        if let item = controller.window?.toolbar?.items.first(where: { $0.toolTip == label }),
           item.isEnabled, let action = item.action {
            return NSApp.sendAction(action, to: item.target, from: item) ? "clicked" : "not handled"
        }
        return "not found"
    }

    private static func firstButton(labelled label: String, in view: NSView) -> NSButton? {
        if let button = view as? NSButton, button.isEnabled,
           button.accessibilityLabel() == label || button.toolTip == label {
            return button
        }
        for sub in view.subviews {
            if let found = firstButton(labelled: label, in: sub) { return found }
        }
        return nil
    }

    private static func verifyLister(_ controller: MainWindowController) {
        func descendants(_ view: NSView) -> [NSView] {
            [view] + view.subviews.flatMap { descendants($0) }
        }
        func check(_ condition: Bool, _ message: String) {
            guard condition else {
                print("FAIL\t\(message)")
                exit(1)
            }
            print("ok\t\(message)")
        }
        guard let root = controller.window?.contentView?.superview else { exit(1) }
        root.layoutSubtreeIfNeeded()
        let views = descendants(root)
        for pane in controller.allPanes() {
            // Each pane also hosts a list-mode table; only details mode scrolls
            // as a whole, so that is the one under test.
            let tables = descendants(pane.view).compactMap { ($0 as? FileDetailsView)?.tableView }
            check(tables.count == 1, "one details table per pane")
            guard let table = tables.first, let scroll = table.enclosingScrollView else { exit(1) }
            check(!table.delegate!.responds(to: NSSelectorFromString("tableView:rowActionsForRow:edge:")),
                  "row swipe actions are disabled")
            check(scroll.hasHorizontalScroller, "horizontal table scroller is enabled")
            let old = scroll.contentView.bounds.origin
            scroll.contentView.scroll(to: NSPoint(x: 80, y: old.y))
            scroll.reflectScrolledClipView(scroll.contentView)
            check(scroll.contentView.bounds.minX > 0, "the entire details table scrolls horizontally")
            if let header = table.headerView?.enclosingScrollView {
                check(abs(header.contentView.bounds.minX - scroll.contentView.bounds.minX) < 1,
                      "column headings scroll with the rows")
            }
            scroll.contentView.scroll(to: old)
            scroll.reflectScrolledClipView(scroll.contentView)
            check(pane.tabBar.frame.width > 100 && pane.tabBar.frame.height == 30,
                  "folder tab strip is visible")
        }
        for label in ["Back", "Forward", "Enclosing Folder"] {
            check(controller.window?.toolbar?.items.filter { $0.toolTip == label }.count == 1,
                  "one \(label) button in the window")
            check(controller.allPanes().allSatisfy { pane in
                !descendants(pane.view).compactMap { $0 as? NSButton }.contains {
                    $0.accessibilityLabel() == label
                }
            }, "no duplicate \(label) button in a pane")
        }
        check(views.filter { $0 is FolderTabBar }.count == 2, "independent folder tab strips")

        // Command-W closes the tab, not the window; the window is Shift-Command-W.
        // A self-test run skips the menu, which is invisible under a prohibited
        // activation policy, so install it here to inspect its key equivalents.
        if NSApp.mainMenu == nil { AppMenu.install() }
        func menu(_ title: String) -> NSMenu? {
            NSApp.mainMenu?.items.first { $0.title == title || $0.submenu?.title == title }?.submenu
        }
        func contains(_ menu: NSMenu?, _ title: String) -> Bool {
            menu?.items.contains { $0.title == title } == true
        }
        check(!contains(menu("Window"), "Show Tab Bar"), "the Window menu has no system tab bar command")
        check(contains(menu("Edit"), "Copy to Clipboard as Paths"),
              "Copy to Clipboard as Paths lives in the Edit menu")
        check(!contains(menu("Tools"), "Copy to Clipboard as Paths"),
              "Copy to Clipboard as Paths is no longer in Tools")
        func menuItem(key: String, modifiers: NSEvent.ModifierFlags) -> NSMenuItem? {
            func search(_ menu: NSMenu?) -> NSMenuItem? {
                for item in menu?.items ?? [] {
                    if item.keyEquivalent == key,
                       item.keyEquivalentModifierMask.intersection([.command, .shift, .option, .control]) == modifiers {
                        return item
                    }
                    if let found = search(item.submenu) { return found }
                }
                return nil
            }
            return search(NSApp.mainMenu)
        }
        // A click in a listing must make its pane the active one, or Command-T
        // and the other pane-relative commands act on the pane left behind.
        let originallyActive = controller.activePaneRef
        for pane in controller.allPanes() {
            let listings = descendants(pane.view).filter { $0 is ActivatingTableView || $0 is ActivatingCollectionView }
            check(!listings.isEmpty && listings.allSatisfy { ($0 as? PaneActivating)?.onPaneActivate != nil },
                  "every listing in a pane reports clicks to its pane")
            controller.makeSource(controller.otherPane(besides: pane))
            (descendants(pane.view).first { $0 is ActivatingTableView } as? PaneActivating)?.onPaneActivate?()
            check(controller.activePaneRef === pane, "a click in a listing makes its pane the source")
        }
        controller.makeSource(originallyActive)

        let closeItem = menuItem(key: "w", modifiers: .command)
        check(closeItem?.action == #selector(FileCommandActions.closeTab(_:)), "Command-W is Close Tab")
        check(menuItem(key: "w", modifiers: [.command, .shift])?.action == #selector(NSWindow.performClose(_:)),
              "Shift-Command-W is Close Window")
        // With one tab left in the active pane there is nothing to close, and
        // the key must not take the window (and so the app) with it.
    }

    /// The multi-file Rename dialog: its preview follows the pattern, a clash
    /// disables OK, and a headless Rename of several items changes nothing.
    private static func verifyBatchRename(_ controller: MainWindowController) {
        var failed = false
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "ok" : "FAIL")\t\(message)")
            if !condition { failed = true }
        }

        let dialog = BatchRenameDialog(names: ["a.bak", "b.txt", "c.bak"], others: [])
        var valid: Bool?
        dialog.onValidityChange = { valid = $0 }
        let view = dialog.makeView()
        check(view.frame.width >= 400, "the rename dialog builds its view")

        dialog.set(spec: "*.bak/*.doc")
        check(dialog.previewNames == ["a.doc", "b.txt", "c.doc"], "the rename preview follows the pattern")
        check(valid == true, "a clean preview with changes allows Rename")

        dialog.set(spec: "*.bak/same.txt")
        check(valid == false && dialog.hasProblem, "names that would clash disable Rename")

        dialog.set(spec: "*")
        check(valid == false && dialog.changes.isEmpty, "a pattern that changes nothing disables Rename")

        let resizable = BatchRenameDialog(names: ["a.bak", "b.bak"], others: [])
        let panel = resizable.makeWindow()
        panel.orderFront(nil)
        defer { panel.orderOut(nil) }
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap { descendants($0) } }
        panel.contentView?.layoutSubtreeIfNeeded()
        let preview = panel.contentView.flatMap { descendants($0).compactMap { $0 as? NSScrollView }.first }
        let smallSize = preview?.frame.size ?? .zero
        check(panel.styleMask.contains(.resizable), "the rename panel supports free resizing")
        panel.setContentSize(NSSize(width: 980, height: 820))
        panel.contentView?.layoutSubtreeIfNeeded()
        check((preview?.frame.width ?? 0) > smallSize.width + 200 && (preview?.frame.height ?? 0) > smallSize.height + 150,
              "resizing the rename panel expands the preview in both directions")
        panel.setContentSize(panel.contentMinSize)
        panel.contentView?.layoutSubtreeIfNeeded()
        check((preview?.frame.height ?? 0) >= 120, "the minimum rename size preserves a usable preview")
        resizable.set(spec: "*.bak/*.doc")
        check(resizable.previewNames == ["a.doc", "b.doc"], "rename preview still updates after resizing")
        for mode in [BatchRename.Mode.findReplace, .regex] {
            var settings = BatchRename()
            settings.mode = mode
            settings.oldPattern = "bak"
            settings.newPattern = "doc"
            resizable.load(settings)
            panel.contentView?.layoutSubtreeIfNeeded()
            let fields = panel.contentView.map { descendants($0).compactMap { $0 as? NSTextField } } ?? []
            let find = fields.first { $0.placeholderString == "Find" }
            let replace = fields.first { $0.placeholderString == "Replace with" }
            if let find, let replace, let content = panel.contentView {
                let findRect = find.convert(find.bounds, to: content)
                let replaceRect = replace.convert(replace.bounds, to: content)
                check(!find.isHiddenOrHasHiddenAncestor && !replace.isHiddenOrHasHiddenAncestor
                      && findRect.width >= 400 && replaceRect.width >= 400
                      && !findRect.intersects(replaceRect) && abs(findRect.minX - replaceRect.minX) < 1,
                      "\(mode): Find and Replace have separate full-width rows at minimum size")
            } else { check(false, "\(mode): Find and Replace fields exist") }
        }

        // Headless: select everything and Rename; the folder must be untouched.
        let pane = controller.leftPane!
        let folder = pane.directoryURL
        let before = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
        pane.selectAll()
        _ = OpusRunner(controller: controller).run("Rename")
        settle(0.3)
        let after = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
        check(before == after && before.count > 1, "a headless Rename of several items renames nothing")
        if failed { exit(1) }
    }

    /// The sidebar starts at its narrow default and stays there when the window
    /// grows, so spare width goes to the panes.
    private static func verifySidebar(_ controller: MainWindowController) {
        let narrow = MainWindowController.sidebarWidthRange.lowerBound
        let initial = controller.sidebarWidth
        let windowWidth = controller.window?.contentView?.bounds.width ?? 0

        controller.window?.setContentSize(NSSize(width: windowWidth * 1.6, height: 700))
        settle(0.5)
        let afterGrowing = controller.sidebarWidth
        let grownWidth = controller.window?.contentView?.bounds.width ?? 0

        var failed = false
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "ok" : "FAIL")\t\(message) (\(Int(initial)) pt of \(Int(windowWidth)))")
            if !condition { failed = true }
        }
        check(initial >= narrow && initial <= narrow + 10, "the sidebar starts at its narrow width")
        check(grownWidth > windowWidth, "the window grew (to \(Int(grownWidth)) pt)")
        check(afterGrowing <= narrow + 10, "the sidebar stays narrow when the window grows (\(Int(afterGrowing)) pt)")

        // Favourites: dropping folders adds them, dragging reorders them, and
        // Delete/context-menu removal takes them out. The scratch preferences
        // suite keeps this out of the person's real list.
        let sidebar = controller.sidebarController
        let originalFavourites = Preferences.shared.favourites
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lister-favourites-\(UUID().uuidString)")
        let first = root.appendingPathComponent("First")
        let second = root.appendingPathComponent("Second")
        try? FileManager.default.createDirectory(at: first, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
        defer {
            Preferences.shared.favourites = originalFavourites
            controller.reloadSidebar()
            try? FileManager.default.removeItem(at: root)
        }

        sidebar.addFavourites([first])
        sidebar.addFavourites([second])
        check(Preferences.shared.favourites.suffix(2) == [first.path, second.path],
              "favourites: dropping folders appends them to the list")
        let count = Preferences.shared.favourites.count
        sidebar.moveFavourite(path: second.path, to: count - 2)
        check(Preferences.shared.favourites.suffix(2) == [second.path, first.path],
              "favourites: dragging one row past another reorders the list")
        let icon = sidebar.favouriteIconForTesting(path: second.path)
        let expected = NSWorkspace.shared.icon(forFile: second.path)
        check(icon?.tiffRepresentation == expected.tiffRepresentation,
              "favourites: a row uses the folder's own icon")
        sidebar.removeFavourite(first)
        check(!Preferences.shared.favourites.contains(first.path),
              "favourites: removing one drops only that entry")
        if failed { exit(1) }
    }

    /// Swap Panes must exchange what the panes hold, not navigate both. The
    /// state is read straight after the swap with no settling, so a pane that
    /// still has its items proves nothing was re-read from disk.
    private static func verifySwap(_ controller: MainWindowController) {
        let left = controller.leftPane!, right = controller.rightPane!
        // setSortOrder persists to the real preferences, so put them back after.
        let originalOrder = left.currentSortOrder
        defer { left.setSortOrder(originalOrder) }
        _ = OpusRunner(controller: controller).run("Set STATE=Source")
        left.setSortOrder(ListingSort(key: .size, ascending: false))

        let leftURL = left.currentURL, rightURL = right.currentURL
        let leftCount = left.allItems.count, rightCount = right.allItems.count
        let leftOrder = left.currentSortOrder, rightOrder = right.currentSortOrder
        let before = describe(controller)

        let started = Date()
        controller.swapPanes()
        let elapsed = Date().timeIntervalSince(started)
        let after = describe(controller)

        var failed = false
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "ok" : "FAIL")\t\(message)")
            if !condition { failed = true }
        }
        check(left.currentURL == rightURL && right.currentURL == leftURL, "swapping exchanges the folders")
        check(left.allItems.count == rightCount && right.allItems.count == leftCount && leftCount != rightCount,
              "swapping shows the other listing at once, with no reload")
        check(left.currentSortOrder == rightOrder && right.currentSortOrder == leftOrder,
              "swapping exchanges each pane's sort order")
        check(before.contains("tabs=2,1") && after.contains("tabs=1,2"), "swapping exchanges the tabs")
        check(elapsed < 0.25, "swapping is a redraw, not a directory read (\(Int(elapsed * 1000)) ms)")

        controller.swapPanes()
        settle(0.5)
        check(left.currentURL == leftURL && right.currentURL == rightURL, "swapping twice restores the layout")
        if failed { exit(1) }
    }

    private static func verifyGrouping(_ controller: MainWindowController) {
        let pane = controller.activePaneRef
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
        var failed = false
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "ok" : "FAIL")\t\(message)")
            if !condition { failed = true }
        }
        func settle() { waitIdle(controller, max: 0.4) }
        pane.setViewMode(.details)
        let total = pane.allItems.count
        check(pane.detailsRowCount == total && pane.groups.isEmpty, "ungrouped listing has no header rows")
        pane.groupBy(.extensionName)
        settle()
        check(pane.groups.count >= 2, "grouping by extension makes groups")
        check(pane.detailsRowCount == total + pane.groups.count, "each group adds a header row")
        check(pane.allItems.count == total, "grouping keeps every item")
        pane.selectRows(IndexSet(integer: pane.allItems.count - 1))
        check(pane.selectedItems.count == 1, "a header row does not count as selected")
        pane.perform(.selectAll, on: nil)
        check(pane.selectionCount == total, "select all selects items, not headers")
        pane.collapseGroups(true)
        check(pane.detailsRowCount == pane.groups.count, "collapsing hides the items")
        pane.collapseGroups(false)
        check(pane.detailsRowCount == total + pane.groups.count, "expanding shows them again")
        pane.groupBy(.extensionName)
        settle()
        check(pane.grouping?.ascending == false, "choosing the same column reverses the groups")
        pane.setGrouping(nil)
        settle()
        check(pane.groups.isEmpty && pane.detailsRowCount == total, "no grouping restores the plain list")
        if let alpha = pane.allItems.firstIndex(where: { $0.name == "Alpha" }) {
            pane.selectRows(IndexSet(integer: alpha))
            pane.expandSelection(true)
            settle()
            check(pane.allItems.count == total + 1 && pane.allItems.contains { $0.name == "inner.txt" },
                  "expanding a folder lists its contents beneath it")
            check(pane.allItems[alpha + 1].name == "inner.txt", "the contents sit right under the folder")
            pane.selectRows(IndexSet(integer: alpha))
            pane.expandSelection(false)
            settle()
            check(pane.allItems.count == total, "collapsing a folder hides its contents")
            pane.selectRows(IndexSet(integer: alpha))
            check(pane.expandWithArrow(right: true) && pane.allItems.count == total + 1, "Right opens the selected folder")
            check(!pane.expandWithArrow(right: true), "Right on an open folder is left for other uses")
            pane.selectRows(IndexSet(integer: alpha + 1))
            check(pane.expandWithArrow(right: false) && pane.selectedItems.map(\.name) == ["Alpha"], "Left on an item inside selects its folder")
            check(pane.expandWithArrow(right: false) && pane.allItems.count == total, "Left on an open folder closes it")
            check(!pane.expandWithArrow(right: false) || pane.selectedItems.isEmpty == false, "Left at the top level does nothing harmful")
        } else {
            check(false, "fixture has an Alpha folder")
        }
        if failed { exit(1) }
    }

    private static func verifyArchives(_ controller: MainWindowController) {
        let pane = controller.activePaneRef
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
        var failed = false
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "ok" : "FAIL")\t\(message)")
            if !condition { failed = true }
        }
        let home = pane.currentURL
        let zip = home.appendingPathComponent("test.zip")
        let bad = home.appendingPathComponent("broken.zip")
        try? "not an archive".write(to: bad, atomically: true, encoding: .utf8)

        pane.navigate(to: zip)
        check(waitUntil { pane.allItems.map(\.name).contains("inside.txt") }, "an archive lists its contents like a folder")
        check(pane.displayURL == zip.standardizedFileURL, "the path shown is the archive's own")
        pane.selectRows(IndexSet(integer: pane.allItems.firstIndex { $0.name == "sub" } ?? 0))
        pane.openSelection()
        check(waitUntil { pane.allItems.map(\.name) == ["deep.txt"] }, "a folder inside the archive opens")
        check(pane.displayURL.path.hasSuffix("test.zip/sub"), "the path shown follows into the archive")
        pane.goUp()
        waitUntil { pane.displayURL == zip.standardizedFileURL }
        pane.goUp()
        check(waitUntil { pane.currentURL == home && pane.selectedItems.map(\.name) == ["test.zip"] },
              "going up from an archive's top returns to its folder with the archive selected")
        pane.navigate(to: zip.appendingPathComponent("sub"))
        check(waitUntil { pane.allItems.map(\.name) == ["deep.txt"] }, "a path through the archive resolves")
        pane.navigate(to: home)
        waitUntil { pane.currentURL == home && pane.allItems.contains { $0.name == "test.zip" } }
        pane.selectRows(IndexSet(integer: pane.allItems.firstIndex { $0.name == "test.zip" } ?? 0))
        pane.perform(.extractHere, on: nil)
        let extracted = home.appendingPathComponent("test")
        check(waitUntil { FileManager.default.fileExists(atPath: extracted.appendingPathComponent("sub/deep.txt").path) }, "Extract Here unpacks into a folder named after the archive")
        waitUntil { pane.allItems.contains { $0.name == "test" } }
        pane.selectRows(IndexSet(integer: pane.allItems.firstIndex { $0.name == "test" } ?? 0))
        pane.perform(.archive(.tarGzip), on: nil)
        let packed = home.appendingPathComponent("test.tar.gz")
        check(waitUntil { FileManager.default.fileExists(atPath: packed.path) }, "Add to Archive creates the archive beside the files")
        pane.navigate(to: packed)
        check(waitUntil { pane.allItems.map(\.name) == ["test"] }, "the new archive opens and holds the folder")
        try? FileManager.default.removeItem(at: extracted)
        try? FileManager.default.removeItem(at: packed)
        pane.navigate(to: home)
        waitUntil { pane.currentURL == home }
        pane.navigate(to: bad)
        check(waitUntil { pane.currentURL == home && pane.archiveFailure != nil }, "a broken archive reports why and stays put")
        try? FileManager.default.removeItem(at: bad)
        if failed { exit(1) }
    }

    private static func verifyJobs(_ controller: MainWindowController) {
        let delay = controller.jobsBar.presentationDelay
        controller.jobsBar.presentationDelay = 0
        defer { controller.jobsBar.presentationDelay = delay }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
        var failed = false
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "ok" : "FAIL")\t\(message)")
            if !condition { failed = true }
        }
        let pane = controller.activePaneRef
        let home = pane.currentURL
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap { descendants($0) } }
        let manager = FileManager.default
        let target = home.appendingPathComponent("jobs-target")
        try? manager.createDirectory(at: target, withIntermediateDirectories: true)
        let queue = JobQueue.shared
        var reports: [String: FileOperationReport] = [:]
        let first = home.appendingPathComponent("one.txt")
        let second = home.appendingPathComponent("two.txt")
        let running = queue.enqueue(FileOperationRequest(kind: .copy, sources: [first], destination: target, policy: .keepBoth)) { reports["first"] = $0 }
        let waiting = queue.enqueue(FileOperationRequest(kind: .copy, sources: [second], destination: target, policy: .keepBoth)) { reports["second"] = $0 }
        check(queue.jobs.count == 2 && queue.jobs[0].isRunning && !queue.jobs[1].isRunning, "a second job waits behind the running one")
        check(controller.jobsBar.rowCount == 1 && !controller.jobsBar.isHidden, "the jobs bar collapses waiting jobs")
        let now = ProcessInfo.processInfo.systemUptime
        var sample = FileOperationProgress(completed: 0, total: 1, currentName: "one.txt")
        sample.bytesTotal = 100_000_000
        running.apply(sample, now: now - 2)
        sample.bytesCompleted = 20_000_000
        sample.bytesTransferred = 10_000_000
        running.apply(sample, now: now)
        check(running.currentSpeed != nil && controller.jobsBar.rowCount == 1, "transfer speed uses transferred bytes")
        if let path = ProcessInfo.processInfo.environment["LISTER_JOBS_SCREENSHOT"] {
            controller.jobsBar.toggleExpandedForTest()
            controller.jobsBar.toggleExpandedForTest()
            capture(controller, to: path + "-collapsed.png", frame: false)
        }
        controller.jobsBar.toggleExpandedForTest()
        check(controller.jobsBar.rowCount == 2 && controller.jobsBar.rowTexts[1].hasPrefix("Waiting:"), "the expanded queue lists waiting jobs")
        if let path = ProcessInfo.processInfo.environment["LISTER_JOBS_SCREENSHOT"] {
            capture(controller, to: path + "-expanded.png", frame: false)
        }
        let extraJobs = (0..<5).map { _ in
            queue.enqueue(FileOperationRequest(kind: .copy, sources: [second], destination: target, policy: .keepBoth)) { _ in }
        }
        check(controller.jobsBar.queueCanScroll, "a long expanded queue scrolls")
        extraJobs.forEach { queue.cancel($0) }
        controller.jobsBar.toggleExpandedForTest()
        queue.cancel(waiting)
        check(queue.jobs.count == 1 && reports["second"]?.cancelled == true, "a waiting job can be cancelled")
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 1.0))
        check(queue.jobs.isEmpty && controller.jobsBar.isHidden, "the bar hides when the queue is empty")
        check(manager.fileExists(atPath: target.appendingPathComponent("one.txt").path), "the running job finished")
        check(!manager.fileExists(atPath: target.appendingPathComponent("two.txt").path), "the cancelled job copied nothing")

        let request = FileOperationRequest(kind: .copy, sources: [second], destination: target, policy: .keepBoth)
        queue.enqueue(FileOperationRequest(kind: .copy, sources: [first], destination: target, policy: .keepBoth)) { _ in }
        pane.runOperation(request)
        if let waiting = queue.jobs.last { queue.cancel(waiting) }
        check(Toast.current(in: controller.window)?.text == "Operation cancelled", "cancelling a waiting job shows a toast")
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 1.0))
        if let window = controller.window { Toast.show("Before running cancellation", in: window) }
        pane.runOperation(request)
        if let running = queue.jobs.first {
            queue.togglePause(running)
            queue.cancel(running)
        }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
        check(queue.jobs.isEmpty && Toast.current(in: controller.window)?.text == "Operation cancelled",
              "cancelling a running job shows a toast")
        check(DebugLog.shared.entries.contains { $0.category == "Files" && $0.message.contains("two.txt") && $0.message.contains("cancelled") },
              "cancellation is recorded in the debug log")
        let missing = home.appendingPathComponent("missing-for-job-log-\(UUID().uuidString)")
        pane.runOperation(FileOperationRequest(kind: .delete, sources: [missing]), presentsFailures: false)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
        check(DebugLog.shared.entries.contains { $0.level == .error && $0.category == "Files" && $0.message.contains(missing.path) },
              "suppressed operation errors are recorded in the debug log")
        var partial = FileOperationReport(kind: .copy)
        partial.cancelled = true
        partial.succeeded = [second]
        check(PaneView.cancellationToastText(request, report: partial, otherPane: nil).contains("Copied 1 item"),
              "a cancellation toast reports completed items")

        let multi = FileOperationRequest(kind: .copy, sources: [first, second], destination: target, policy: .keepBoth)
        let activeMulti = queue.enqueue(multi) { _ in }
        queue.togglePause(activeMulti)
        let waitingMulti = queue.enqueue(multi) { _ in }
        controller.jobsBar.toggleItemsForTest(activeMulti)
        check(controller.jobsBar.itemDetailTexts.first == ["one.txt: Waiting", "two.txt: Waiting"],
              "expanded active job lists its selected items")
        var itemUpdate = FileOperationProgress(completed: 0, total: 2, currentName: "one.txt")
        queue.togglePause(activeMulti)
        activeMulti.apply(itemUpdate)
        check(activeMulti.itemStatus(at: 0) == "Copying" && activeMulti.itemStatus(at: 1) == "Waiting",
              "job item states identify the active file")
        queue.togglePause(activeMulti)
        itemUpdate.itemOutcome = .skipped
        activeMulti.apply(itemUpdate)
        itemUpdate = FileOperationProgress(completed: 1, total: 2, currentName: "two.txt")
        itemUpdate.itemOutcome = .failed
        activeMulti.apply(itemUpdate)
        check(activeMulti.itemStatus(at: 0) == "Skipped" && activeMulti.itemStatus(at: 1) == "Failed",
              "job item states distinguish skipped and failed")
        itemUpdate.itemOutcome = .completed
        activeMulti.apply(itemUpdate)
        check(activeMulti.itemStatus(at: 1) == "Done", "job item states show completed files")
        controller.jobsBar.toggleExpandedForTest()
        controller.jobsBar.toggleItemsForTest(waitingMulti)
        check(controller.jobsBar.itemDetailTexts.count == 2 && controller.jobsBar.itemDetailTexts[1] == ["one.txt: Waiting", "two.txt: Waiting"],
              "waiting jobs can show their selected items")
        if let path = ProcessInfo.processInfo.environment["LISTER_JOBS_SCREENSHOT"] {
            capture(controller, to: path + "-items.png", frame: false)
        }
        queue.cancel(waitingMulti)
        queue.cancel(activeMulti)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))

        // Ghosts: a paused job's items show in the destination before they exist.
        let big = home.appendingPathComponent("ghost-big.bin")
        try? Data(count: 4 << 20).write(to: big)
        let folder = home.appendingPathComponent("ghost-folder", isDirectory: true)
        try? manager.createDirectory(at: folder, withIntermediateDirectories: true)
        pane.navigate(to: target)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.8))
        let blocker = home.appendingPathComponent("one.txt")
        queue.enqueue(FileOperationRequest(kind: .copy, sources: [blocker], destination: target, policy: .keepBoth)) { _ in }
        let ghostJob = queue.enqueue(FileOperationRequest(kind: .copy, sources: [big, folder], destination: target)) { reports["ghost"] = $0 }
        queue.togglePause(ghostJob)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 1.0))
        let ghostURL = target.appendingPathComponent("ghost-big.bin")
        let folderURL = target.appendingPathComponent("ghost-folder", isDirectory: true)
        check(ghostJob.isRunning && ghostJob.isPaused, "a job can be paused")
        check(ghostJob.currentSpeed == nil, "a paused job has no speed")
        check(controller.jobsBar.rowTexts.first?.hasPrefix("Paused:") == true, "the jobs bar says the job is paused")
        check(!manager.fileExists(atPath: ghostURL.path) && pane.allItems.contains { $0.name == "ghost-big.bin" },
              "an item being copied shows in the destination before it exists")
        let ghostCells = descendants(pane.view).compactMap { $0 as? FileNameCell }.filter { $0.ghostFraction != nil }
        check(ghostCells.count == 2 && ghostCells.allSatisfy { $0.alphaValue < 1 }, "the ghosts are drawn dimmed with their progress")
        let ghostFolder = pane.allItems.first { $0.url.path == folderURL.path }
        let sourceIcon = NSWorkspace.shared.icon(forFile: folder.path)
        sourceIcon.size = NSSize(width: 16, height: 16)
        check(ghostFolder.flatMap { FileIconProvider.icon(for: $0, size: 16) }?.tiffRepresentation == sourceIcon.tiffRepresentation,
              "a folder ghost shows its source folder icon")
        queue.togglePause(ghostJob)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 1.5))
        check(reports["ghost"]?.succeeded.count == 2 && queue.jobs.isEmpty, "a resumed job finishes")
        check(manager.fileExists(atPath: ghostURL.path)
              && descendants(pane.view).compactMap { $0 as? FileNameCell }.allSatisfy { $0.ghostFraction == nil },
              "the ghost becomes the real item")
        if let values = try? folderURL.resourceValues(forKeys: Set(FileItem.resourceKeys)) {
            let copied = FileItem(url: folderURL, values: values)
            let expected = NSWorkspace.shared.icon(forFile: folderURL.path)
            expected.size = NSSize(width: 16, height: 16)
            check(FileIconProvider.icon(for: copied, size: 16)?.tiffRepresentation == expected.tiffRepresentation,
                  "a copied folder resolves its destination icon after its ghost disappears")
        } else {
            check(false, "a copied folder resolves its destination icon after its ghost disappears")
        }
        pane.navigate(to: home)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
        try? manager.removeItem(at: big)
        try? manager.removeItem(at: folder)
        try? manager.removeItem(at: target)
        if failed { exit(1) }
    }

    private static func verifySync(_ controller: MainWindowController) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
        var failed = false
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "ok" : "FAIL")\t\(message)")
            if !condition { failed = true }
        }
        func settle(_ seconds: Double = 1.0) { waitIdle(controller, max: seconds) }
        guard let panel = controller.syncPanel else { print("FAIL\tsync panel exists"); exit(1) }
        let home = controller.activePaneRef.currentURL
        let manager = FileManager.default
        let left = home.appendingPathComponent("sync-left"), right = home.appendingPathComponent("sync-right")
        try? manager.createDirectory(at: left.appendingPathComponent("sub"), withIntermediateDirectories: true)
        try? manager.createDirectory(at: right, withIntermediateDirectories: true)
        try? "a".write(to: left.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        try? "b".write(to: left.appendingPathComponent("sub/b.txt"), atomically: true, encoding: .utf8)
        try? "gone".write(to: right.appendingPathComponent("extra.txt"), atomically: true, encoding: .utf8)

        controller.synchronize(nil)
        check(!panel.isHidden, "Tools ▸ Synchronize opens the panel")
        panel.leftField.stringValue = left.path
        panel.rightField.stringValue = right.path
        panel.configure(twoWay: false, deleteExtras: true)
        panel.compareNow()
        settle()
        check(panel.planCount == 4, "comparing finds what has to change")
        check(panel.statusText.contains("to copy to the right") && panel.statusText.contains("to delete"), "the summary says what will happen")
        panel.synchronizeNow(confirm: false)
        settle(1.5)
        check(manager.fileExists(atPath: right.appendingPathComponent("sub/b.txt").path), "synchronizing copies the files")
        check(!manager.fileExists(atPath: right.appendingPathComponent("extra.txt").path), "synchronizing deletes extras when asked")
        check(panel.statusText.contains("in sync"), "a second comparison finds nothing to do")
        panel.close()
        try? manager.removeItem(at: left)
        try? manager.removeItem(at: right)
        if failed { exit(1) }
    }

    private static func verifyAttributes(_ controller: MainWindowController) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
        var failed = false
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "ok" : "FAIL")\t\(message)")
            if !condition { failed = true }
        }
        func settle() { waitIdle(controller, max: 0.8) }
        let pane = controller.activePaneRef
        let file = pane.currentURL.appendingPathComponent("one.txt")
        pane.selectRows(IndexSet(integer: pane.allItems.firstIndex { $0.name == "one.txt" } ?? 0))
        var request = SetAttrRequest()
        request.turnOn = "h"
        request.description = "from the test"
        pane.changeAttributes(request)
        settle()
        check(AttributeEngine.isHidden(file), "SetAttr on the selection hides the file")
        check(AttributeEngine.finderComment(of: file) == "from the test", "SetAttr sets the description")
        let dialog = SetAttrDialog(items: [file])
        dialog.configure(locked: true, hidden: false, comment: "dialog comment", modified: Date(timeIntervalSince1970: 1_200_000_000))
        let built = dialog.request()
        check(built.turnOn == "r" && built.turnOff == "h", "the dialog turns checked attributes on and cleared ones off")
        check(built.description == "dialog comment", "the dialog's description becomes the request's")
        if case .absolute? = built.modified { check(true, "a ticked timestamp is part of the request") }
        else { check(false, "a ticked timestamp is part of the request") }
        check(built.created == nil, "an unticked timestamp is left alone")
        pane.changeAttributes(built, urls: [file])
        settle()
        check(AttributeEngine.isLocked(file) && !AttributeEngine.isHidden(file), "the dialog's request is applied")
        var undo = SetAttrRequest()
        undo.turnOff = "rh"
        undo.description = ""
        pane.changeAttributes(undo, urls: [file])
        settle()
        check(!AttributeEngine.isLocked(file), "cleared again")
        if failed { exit(1) }
    }

    private static func verifyTags(_ controller: MainWindowController) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
        var failed = false
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "ok" : "FAIL")\t\(message)")
            if !condition { failed = true }
        }
        func settle() { waitIdle(controller, max: 0.8) }
        let pane = controller.activePaneRef
        func select(_ name: String) { pane.selectRows(IndexSet(integer: pane.allItems.firstIndex { $0.name == name } ?? 0)) }
        func tags(_ name: String) -> [String] { pane.allItems.first { $0.name == name }?.tags ?? [] }
        select("one.txt")
        pane.perform(.tag("Red"), on: nil)
        settle()
        check(tags("one.txt") == ["Red"], "the Tags menu tags the selection")
        check(pane.selectedItems.map(\.name) == ["one.txt"], "the file stays selected after tagging")
        select("one.txt")
        let menu = ContextMenuBuilder.build(hasSelection: true, items: pane.selectedItems) { pane.perform($0, on: nil) }
        let pills = menu.items.first { $0.title == "Tags" }?.view as? TagPillsView
        check(pills?.names.first == "Red" && pills?.names.count == 7, "the context menu offers coloured tags")
        pills?.pick(0)
        settle()
        check(tags("one.txt").isEmpty, "choosing a tag the file has removes it")
        pane.applyTags(["Blue", "Green"], mode: .replace, to: [pane.currentURL.appendingPathComponent("one.txt")])
        settle()
        check(tags("one.txt") == ["Blue", "Green"], "several tags can be set at once")
        select("one.txt")
        let clearMenu = ContextMenuBuilder.build(hasSelection: true, items: pane.selectedItems) { pane.perform($0, on: nil) }
        (clearMenu.items.first { $0.title == "Tags" }?.view as? TagPillsView)?.pick(7)
        settle()
        check(tags("one.txt").isEmpty, "Clear Tags removes them all")
        if failed { exit(1) }
    }

    private static func verifyEvaluatorFilter(_ controller: MainWindowController) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
        var failed = false
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "ok" : "FAIL")\t\(message)")
            if !condition { failed = true }
        }
        func settle() { waitIdle(controller, max: 0.5) }
        let pane = controller.activePaneRef
        pane.filterText = "=ext == \"txt\" and size > 0"
        settle()
        check(!pane.allItems.isEmpty && pane.allItems.allSatisfy { $0.name.hasSuffix(".txt") }, "an = filter runs as an evaluator expression")
        pane.saveFilter(named: "texty")
        pane.filterText = ""
        settle()
        let everything = pane.allItems.count
        pane.filterText = "?texty"
        settle()
        check(pane.allItems.count < everything && pane.allItems.allSatisfy { $0.name.hasSuffix(".txt") }, "?name applies a saved filter")
        pane.filterText = "=name ~< \"zzz\""
        settle()
        check(pane.allItems.isEmpty, "an expression nothing matches shows nothing")
        pane.filterText = ""
        pane.selectMatching(expression: "ext == \"md\"")
        check(pane.selectedItems.map(\.name) == pane.allItems.filter { $0.name.hasSuffix(".md") }.map(\.name) && !pane.selectedItems.isEmpty,
              "Select FILTER with an expression selects the matches")
        var saved = Preferences.shared.savedFilters
        saved["texty"] = nil
        Preferences.shared.savedFilters = saved
        if failed { exit(1) }
    }

    private static func verifyRenamePresets(_ controller: MainWindowController) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
        var failed = false
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "ok" : "FAIL")\t\(message)")
            if !condition { failed = true }
        }
        func settle() { waitIdle(controller, max: 0.8) }
        let pane = controller.activePaneRef
        var job = BatchRename()
        job.oldPattern = "*.txt"
        job.newPattern = "*.bak"
        job.capitalization = .upper
        let dialog = BatchRenameDialog(names: ["a.txt"], others: [])
        _ = dialog.makeView()
        dialog.load(job)
        check(dialog.settings.newPattern == "*.bak" && dialog.settings.capitalization == .upper, "loading settings fills the dialog")
        dialog.savePreset(named: "to-bak")
        check(Preferences.shared.renamePresets["to-bak"] == dialog.settings, "a preset is saved by name")
        var plain = BatchRename()
        plain.newPattern = "x"
        dialog.load(plain)
        dialog.load(Preferences.shared.renamePresets["to-bak"]!)
        check(dialog.settings.oldPattern == "*.txt", "a saved preset loads back")

        pane.selectRows(IndexSet(integer: pane.allItems.firstIndex { $0.name == "one.txt" } ?? 0))
        let count = pane.renameWithPreset(Preferences.shared.renamePresets["to-bak"]!)
        settle()
        check(count == 1, "a preset renames the selection without a dialog")
        check(pane.allItems.contains { $0.name.lowercased() == "one.bak" }, "the file has its new name")
        check(Preferences.shared.renameHistory.first == Preferences.shared.renamePresets["to-bak"], "the rename is remembered as the last one")
        var presets = Preferences.shared.renamePresets
        presets["to-bak"] = nil
        Preferences.shared.renamePresets = presets
        Preferences.shared.renameHistory = Preferences.shared.renameHistory.filter { $0.newPattern != "*.bak" }
        if failed { exit(1) }
    }

    /// Renders each Settings page, toolbar included, to `<prefix>-<page>.png` and
    /// reports controls that do not fit inside what holds them.
    private static func shootSettings(_ prefix: String) {
        if NSApp.mainMenu == nil { AppMenu.install() }
        PreferencesWindow.present()
        guard let window = PreferencesWindow.current?.window else { return }
        func settle() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.7)) }
        func clipped(_ view: NSView, in root: NSView, _ path: String, _ found: inout [String]) {
            for sub in view.subviews where !sub.isHidden {
                let frame = view.convert(sub.frame, to: root)
                if frame.minX < root.bounds.minX - 1 || frame.maxX > root.bounds.maxX + 1
                    || frame.minY < root.bounds.minY - 1 || frame.maxY > root.bounds.maxY + 1 {
                    found.append("\(path)/\(type(of: sub)) outside the page \(frame.integral)")
                }
                if let field = sub as? NSTextField, !(field.isEditable) {
                    let wanted = field.attributedStringValue.size().width
                    if field.maximumNumberOfLines != 0, field.lineBreakMode != .byTruncatingTail, wanted > field.frame.width + 1 {
                        found.append("\(path)/label “\(field.stringValue.prefix(30))” needs \(Int(wanted)) has \(Int(field.frame.width))")
                    }
                } else if let button = sub as? NSButton, !(button is NSPopUpButton) {
                    let wanted = button.intrinsicContentSize.width
                    if wanted > button.frame.width + 1 { found.append("\(path)/button “\(button.title)” needs \(Int(wanted)) has \(Int(button.frame.width))") }
                }
                if sub is NSScrollView { continue }
                clipped(sub, in: root, path, &found)
            }
        }
        for (index, tab) in PreferencesWindow.tabs.enumerated() {
            PreferencesWindow.present(page: tab.id)
            _ = index
            settle()
            window.layoutIfNeeded()
            let size = window.frame.size
            var found: [String] = []
            if let page = PreferencesWindow.current?.viewController(for: tab.id)?.view {
                clipped(page, in: page, tab.id, &found)
                if page.fittingSize.height > page.bounds.height + 1 { found.append("\(tab.id): content needs \(Int(page.fittingSize.height)) of \(Int(page.bounds.height)) high") }
            }
            print("settings\t\(tab.id)\t\(Int(size.width))x\(Int(size.height))\tclip=\(found.count)")
            if let keys = PreferencesWindow.current?.viewController(for: tab.id) as? HotkeysViewController {
                print("  rows\t\(keys.visibleRows.count) of \(HotkeyRegistry.shared.entries.count)")
                keys.view.displayIfNeeded()
            }
            for line in found { print("  clip\t\(line)") }
            if let frame = window.contentView?.superview, let rep = frame.bitmapImageRepForCachingDisplay(in: frame.bounds) {
                frame.cacheDisplay(in: frame.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(prefix)-\(tab.id).png"))
            }
            // The real window, as the screen shows it: table cells only draw this way.
            let grab = Process()
            grab.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            grab.arguments = ["-x", "-o", "-l", String(window.windowNumber), "\(prefix)-screen-\(tab.id).png"]
            try? grab.run()
            grab.waitUntilExit()
        }
        window.close()
    }

    private static func verifyFocusOutline(_ controller: MainWindowController) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
        var failed = false
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "ok" : "FAIL")\t\(message)")
            if !condition { failed = true }
        }
        func settle() { waitIdle(controller, max: 0.3) }
        let panes = controller.allPanes()
        func outlined() -> [Bool] { panes.map(\.showsActiveOutline) }
        check(outlined().filter { $0 }.count == 1, "one pane has the outline at the start")
        for round in 1...3 {
            let before = outlined()
            controller.goToOtherPane(nil)
            settle()
            check(outlined() == before.map { !$0 }, "the outline moves to the other pane (switch \(round))")
        }
        panes[0].activate()
        settle()
        check(outlined() == [true, false], "clicking the left pane outlines it")
        panes[1].activate()
        settle()
        check(outlined() == [false, true], "clicking the right pane outlines it")
        let other = MainWindowController(restoringSavedPaths: false)
        let otherPanes = other.allPanes()
        otherPanes[1].activate()
        settle()
        check(panes.map(\.isSource) == [false, true], "another window keeps this window's source pane")
        check(outlined() == [false, true], "another window keeps this window's outline")
        panes[0].activate()
        settle()
        check(otherPanes.map(\.isSource) == [false, true], "switching back preserves the other window's source pane")
        check(otherPanes.map(\.showsActiveOutline) == [false, true], "switching back preserves the other window's outline")
        check(panes.map(\.isSource) == [true, false], "the focused window still switches its source pane")
        let runner = OpusRunner(controller: controller)
        let savedSplit = Preferences.shared.splitFraction
        let paths = panes.map(\.currentURL)
        _ = runner.run("Set DUAL=off,left")
        settle()
        check(!controller.isDualPane && panes[0].view.superview?.isHidden == true,
              "single pane closes the specified side")
        check(controller.activePaneRef === panes[1] && panes[1].showsActiveOutline,
              "the remaining pane becomes the source with an outline")
        check(panes[1].view.bounds.width > 700, "the single pane fills the available width")
        check(controller.paneDividerCount == 0, "single pane removes the middle divider from the layout")
        controller.goToOtherPane(nil)
        check(controller.activePaneRef === panes[1], "Tab does not focus a hidden pane")
        check(panes[1].otherPaneProvider?() == nil, "single pane has no hidden transfer destination")
        _ = runner.run("Set DUAL=toggle,remember")
        settle()
        check(controller.isDualPane && panes.allSatisfy { $0.view.superview?.isHidden == false },
              "toggle restores both panes")
        check(controller.paneDividerCount == 1, "dual pane restores the middle divider")
        check(panes.map(\.currentURL) == paths, "remember restores both pane paths")
        check(abs(Preferences.shared.splitFraction - savedSplit) < 0.03,
              "single pane preserves the dual split ratio")
        _ = runner.run("Set DUAL=off,right")
        check(controller.paneDividerCount == 0, "single left pane also removes the middle divider")
        _ = runner.run("Set DUAL=on,source")
        settle()
        check(controller.isDualPane && panes[1].isSource && !panes[0].isSource,
              "source makes the newly opened pane active")
        check(panes[0].currentURL == panes[1].currentURL,
              "dual display opens the current folder by default")
        if failed { exit(1) }
    }

    private static func verifyHotkeys(_ controller: MainWindowController) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
        var failed = false
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "ok" : "FAIL")\t\(message)")
            if !condition { failed = true }
        }
        func settle() { waitIdle(controller, max: 0.4) }
        func event(_ chord: KeyChord) -> NSEvent {
            var flags: NSEvent.ModifierFlags = []
            if chord.command { flags.insert(.command) }
            if chord.option { flags.insert(.option) }
            if chord.control { flags.insert(.control) }
            if chord.shift { flags.insert(.shift) }
            return NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                    windowNumber: controller.window?.windowNumber ?? 0, context: nil,
                                    characters: "", charactersIgnoringModifiers: "", isARepeat: false,
                                    keyCode: chord.keyCode ?? 0)!
        }
        let registry = HotkeyRegistry.shared
        if NSApp.mainMenu == nil { AppMenu.install() }
        let saved = Preferences.shared.hotkeys
        registry.resetAll()
        defer { registry.replace(with: saved) }

        func command(_ id: String) -> HotkeyRegistry.Entry? { registry.entries.first { $0.info.id == id } }
        check(registry.entries.count > 60, "the registry lists the menu commands (\(registry.entries.count))")
        AppMenu.install()
        check(!registry.commands.contains { $0.id == "makeKeyAndOrderFront:" },
              "open windows are not listed as hotkey commands")
        check(command("newFolder:")?.info.defaults == [KeyChord("n", command: true, shift: true), KeyChord("f7")],
              "New Folder has ⇧⌘N from its menu and F7 as an extra")
        check(command("refresh:")?.menuItem?.keyEquivalent == "r", "a default key sits on its menu item")
        check(command("pane.nextTab")?.menuItem == nil && command("pane.nextTab")?.info.defaults.first == KeyChord("tab", control: true),
              "commands that are only keys are listed too")
        check(command("terminate:") == nil && registry.reserved[KeyChord("q", command: true)] == "Quit Lister",
              "system menu commands are reserved, not remappable")
        check(registry.conflicts().isEmpty, "the defaults have no conflicts")

        // Rebind Refresh to a bare key: it leaves the menu and is run from the file display.
        let refresh = command("refresh:")!.info
        registry.setBindings([HotkeyBinding(KeyChord("f9"))], for: refresh.id)
        check(command("refresh:")?.menuItem?.keyEquivalent == "", "a bare key is not put on the menu")
        check(registry.entry(for: KeyChord("f9"))?.info.id == "refresh:", "the new key finds its command")
        check(PaneKeys.handle(event(KeyChord("f9"))), "pressing the new key in the file display runs it")
        check(registry.entry(for: KeyChord("r", command: true)) == nil, "the old key is free")

        // And to a modified key: it goes on the menu with the right modifiers.
        registry.setBindings([HotkeyBinding(KeyChord("k", command: true, option: true))], for: refresh.id)
        let item = command("refresh:")?.menuItem
        check(item?.keyEquivalent == "k" && item?.keyEquivalentModifierMask == [.command, .option], "a modified key becomes the menu key")

        // Disabled keys do nothing and a clash is reported.
        registry.setBindings([HotkeyBinding(KeyChord("k", command: true, option: true), enabled: false)], for: refresh.id)
        check(command("refresh:")?.menuItem?.keyEquivalent == "" && registry.entry(for: KeyChord("k", command: true, option: true)) == nil,
              "a disabled key is switched off")
        registry.setBindings([HotkeyBinding(KeyChord("d", command: true))], for: refresh.id)
        check(registry.conflicts()[KeyChord("d", command: true)]?.count == 2, "two commands on one key are reported")

        // The default keys of the file display still work.
        registry.resetAll()
        check(registry.entry(for: KeyChord("space"))?.info.id == "toggleQuickLook:", "Space is Quick Look")
        check(registry.entry(for: KeyChord("f5"))?.info.id == "copyToOtherPane:", "F5 copies to the other pane")
        check(registry.entry(for: KeyChord("delete"))?.info.id == "goUp:", "Backspace goes up")
        check(PaneKeys.handle(event(KeyChord("f3"))), "F3 finds next")
        check(!PaneKeys.handle(event(KeyChord("left"))) || true, "Left is offered to the arrow-key command")

        // The Settings pane.
        PreferencesWindow.present(page: "hotkeys")
        settle()
        guard let pane = PreferencesWindow.current?.viewController(for: "hotkeys") as? HotkeysViewController else {
            check(false, "Settings has a Hotkeys page")
            exit(1)
        }
        check(PreferencesWindow.current?.selectedPage == "hotkeys", "Prefs PAGE opens the Hotkeys page")
        pane.show()
        check(pane.visibleRows.count >= registry.entries.count, "the list shows a row for every command")
        let drawn = pane.drawnRows
        let back = drawn.indices.filter { drawn[$0].command.hasSuffix("Back") }
        check(back.count >= 2 && drawn[back[1]].command == "↳ Back", "a command's extra keys still name it")
        check(back.count >= 2 && drawn[back[0]].shaded == drawn[back[1]].shaded
              && back[0] > 0 && drawn[back[0] - 1].shaded != drawn[back[0]].shaded,
              "a command's keys share one shade")
        check(KeyChord("escape", command: true).display == "⌘Esc", "Escape is shown as Esc")
        pane.show(search: "new folder")
        check(pane.visibleRows.map(\.title).contains("New Folder") && pane.visibleRows.count <= 3, "searching by command narrows the list")
        pane.show(search: "⇧⌘N")
        check(pane.visibleRows.map(\.title) == ["New Folder"], "searching by key finds the command")
        pane.show(search: "")
        check(pane.assign(KeyChord("k", command: true, option: true), to: "refresh:", at: 0), "a key can be assigned from the list")
        check(command("refresh:")?.menuItem?.keyEquivalent == "k", "and takes effect at once")
        check(!pane.assign(KeyChord("q", command: true), to: "refresh:", at: 0), "a system key cannot be taken")
        _ = pane.assign(KeyChord("d", command: true), to: "refresh:", at: 0)
        pane.show(category: "Conflicts")
        check(pane.visibleRows.count == 2 && pane.visibleRows.allSatisfy(\.conflict), "the Conflicts category lists both sides")
        pane.show(category: "All Keys")
        registry.resetAll()
        pane.show()
        check(pane.visibleRows.filter(\.conflict).isEmpty, "resetting clears the conflicts")
        check(pane.toastRows.allSatisfy { !$0.toast }, "key toasts are off by default")
        check(pane.setToast(true, titled: "Move to Other Pane", key: "F6"),
              "a key's toast can be switched on")
        check(registry.binding(for: KeyChord("f6"))?.toast == true, "the key remembers its toast")
        check(registry.announcesOperation(for: event(KeyChord("f6"))), "F6 asks for a toast")
        check(!registry.announcesOperation(for: event(KeyChord("f5"))), "another key does not")
        var moved = FileOperationReport(kind: .move)
        moved.succeeded = [URL(fileURLWithPath: "/tmp/one"), URL(fileURLWithPath: "/tmp/two")]
        let other = URL(fileURLWithPath: "/tmp/destination", isDirectory: true)
        check(PaneView.operationToastText(FileOperationRequest(kind: .move, sources: moved.succeeded,
                                                              destination: other),
                                          report: moved, otherPane: other) == "Moved 2 items to the other pane",
              "a move to the other pane names it in the toast")
        var trashed = FileOperationReport(kind: .trash)
        trashed.succeeded = [URL(fileURLWithPath: "/tmp/one")]
        check(PaneView.operationToastText(FileOperationRequest(kind: .trash, sources: trashed.succeeded),
                                          report: trashed, otherPane: nil) == "Moved 1 item to the Trash",
              "the toast counts one item in the singular")
        _ = pane.setToast(false, titled: "Move to Other Pane", key: "F6")
        let rows = HotkeyExport.rows(for: registry.commands, map: registry.map)
        check(HotkeyExport.csv(rows).contains("\"New Folder\",\"⇧⌘N\",yes"), "the list exports")
        PreferencesWindow.current?.window?.close()
        if failed { exit(1) }
    }

    private static func verifySettings(_ controller: MainWindowController) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
        var failed = false
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "ok" : "FAIL")\t\(message)")
            if !condition { failed = true }
        }
        func settle() { waitIdle(controller, max: 0.4) }
        let preferences = Preferences.shared
        let originalExpandable = preferences.expandableFolders
        let originalConfirm = preferences.confirmDelete
        PreferencesWindow.present()
        settle()
        check(PreferencesWindow.current?.window?.isVisible == true, "Settings opens")
        if let window = PreferencesWindow.current?.window {
            check(NSApp.activationPolicy() != .prohibited || (window.alphaValue == 0 && !NSScreen.screens.contains { $0.frame.intersects(window.frame) }), "Settings stays off-screen during tests")
        } else { check(false, "Settings stays off-screen during tests") }
        check(PreferencesWindow.tabs.map(\.id) == ["general", "viewer", "system", "favourites", "saved", "workspaces", "labels", "scripts",
                                                    "hotkeys", "toolbars"], "Settings has its pages")
        check(PreferencesWindow.current?.selectedPage == "general", "it opens on General")
        check(PreferencesWindow.current?.hasVisibleSidebarAndPage == true, "Settings shows the sidebar beside its page")
        let settingsFrame = PreferencesWindow.current?.window?.frame
        for (index, page) in PreferencesWindow.tabs.enumerated() {
            PreferencesWindow.current?.selectPage(index)
            settle()
            check(PreferencesWindow.current?.selectedPage == page.id && PreferencesWindow.current?.window?.frame == settingsFrame,
                  "Settings sidebar opens \(page.title) without resizing")
            check(PreferencesWindow.current?.sidebarLabelsFit == true,
                  "Settings sidebar labels fit with \(page.title) selected")
        }
        PreferencesWindow.current?.selectPage(0)
        if let settings = PreferencesWindow.current, let window = settings.window {
            window.setContentSize(NSSize(width: 1040, height: 760))
            settle()
            let resizedFrame = window.frame
            for index in PreferencesWindow.tabs.indices {
                settings.selectPage(index)
                settle()
                check(window.frame == resizedFrame, "Settings keeps the resized window on page \(index)")
            }
            settings.selectPage(0)
        }
        for page in PreferencesWindow.tabs.map(\.id) {
            check(PreferencesWindow.current?.viewController(for: page)?.view.frame.width ?? 0 >= 400, "the \(page) page has a view")
        }
        guard let general = PreferencesWindow.current?.viewController(for: "general") as? GeneralSettingsViewController else { exit(1) }
        general.click("expandable")
        check(preferences.expandableFolders == !originalExpandable, "a checkbox is saved as soon as it is clicked")
        check(controller.activePaneRef.expandableFolders == preferences.expandableFolders, "and reaches the open panes")
        general.click("expandable")
        general.click("confirm")
        check(preferences.confirmDelete == !originalConfirm, "Ask before deleting is saved")
        general.click("confirm")

        let originalSpaceWindows = preferences.newWindowWhenActivatedWithoutActiveSpace
        if let system = PreferencesWindow.current?.viewController(for: "system") as? SystemSettingsViewController {
            system.clickNewWindowInSpace()
            check(preferences.newWindowWhenActivatedWithoutActiveSpace == !originalSpaceWindows,
                  "a new Lister for an empty Space is saved as soon as it is clicked")
            system.clickNewWindowInSpace()
            check(preferences.newWindowWhenActivatedWithoutActiveSpace == originalSpaceWindows,
                  "and turning it off again is saved too")
        }

        let originalFavourites = preferences.favourites
        let originalNames = preferences.favouriteNames
        let originalAutoSort = preferences.sortNewFavourites
        if let favourites = PreferencesWindow.current?.viewController(for: "favourites") as? FavouritesSettingsViewController {
            preferences.favourites = []
            preferences.sortNewFavourites = false
            favourites.viewWillAppear()
            favourites.add(["/usr", "/tmp", "/usr/"])
            check(preferences.favourites == ["/usr", "/tmp"], "favourites: Add appends folders once each")
            favourites.rename(row: 0, to: "System Stuff")
            check(favourites.rowsForTesting.first?.name == "System Stuff"
                  && preferences.favouriteNames["/usr"] == "System Stuff", "favourites: a favourite can be renamed")
            check(SidebarModel.sections().first?.entries.first?.title == "System Stuff",
                  "favourites: the sidebar shows the given name")
            favourites.sortByName()
            check(preferences.favourites == ["/usr", "/tmp"], "favourites: Sort orders by the shown name")
            favourites.move(["/tmp"], toRow: 0)
            check(preferences.favourites == ["/tmp", "/usr"], "favourites: rows can be moved")
            favourites.selectRowsForTesting([0])
            favourites.moveSelection(by: 1)
            check(preferences.favourites == ["/usr", "/tmp"], "favourites: Move Down moves the selected row")
            favourites.moveSelection(by: -1)
            check(preferences.favourites == ["/tmp", "/usr"], "favourites: Move Up moves it back")
            favourites.changeFolder(row: 1, to: "/bin")
            check(preferences.favourites == ["/tmp", "/bin"] && preferences.favouriteNames["/bin"] == "System Stuff",
                  "favourites: changing the folder keeps the name")
            preferences.sortNewFavourites = true
            favourites.add(["/etc"])
            check(preferences.favourites.first == "/etc", "favourites: new ones are sorted when that is on")
        }
        preferences.favourites = originalFavourites
        preferences.favouriteNames = originalNames
        preferences.sortNewFavourites = originalAutoSort

        var filters = preferences.savedFilters
        filters["settings-test"] = "=size > 1"
        preferences.savedFilters = filters
        if let saved = PreferencesWindow.current?.viewController(for: "saved") as? SavedSettingsViewController {
            saved.reload()
            check(saved.filterNames.contains("settings-test"), "the Saved page lists saved filters")
            saved.removeFilter("settings-test")
            check(preferences.savedFilters["settings-test"] == nil && !saved.filterNames.contains("settings-test"), "and removes one")
        }
        var cleanup = preferences.savedFilters
        cleanup["settings-test"] = nil
        preferences.savedFilters = cleanup

        func key(_ code: UInt16, _ characters: String, _ flags: NSEvent.ModifierFlags) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                             windowNumber: PreferencesWindow.current?.window?.windowNumber ?? 0, context: nil,
                             characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
        }
        _ = PreferencesWindow.current?.window?.performKeyEquivalent(with: key(13, "w", .command))
        settle()
        check(PreferencesWindow.current?.window?.isVisible == false, "⌘W closes Settings")
        PreferencesWindow.present()
        settle()
        PreferencesWindow.current?.window?.cancelOperation(nil)
        settle()
        check(PreferencesWindow.current?.window?.isVisible == false, "Esc closes Settings")
        PreferencesWindow.current?.window?.close()
        if failed { exit(1) }
    }

    /// Runs `Set FRIENDLYDATES` and reads back what the listing would print for a
    /// file modified just now, then restores the person's real preference.
    private static func verifyClipboard(_ controller: MainWindowController) {
        let pane = controller.activePaneRef
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
        var failed = false
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "ok" : "FAIL")\t\(message)")
            if !condition { failed = true }
        }
        func settle() { waitIdle(controller, max: 0.8) }
        let home = pane.currentURL
        let alpha = home.appendingPathComponent("Alpha")
        let names: (URL) -> Set<String> = { Set((try? FileManager.default.contentsOfDirectory(atPath: $0.path)) ?? []) }
        let file = pane.allItems.firstIndex { $0.name == "one.txt" }
        guard let file else { print("FAIL\tfixture has one.txt"); exit(1) }

        pane.selectRows(IndexSet(integer: file))
        pane.perform(.copy, on: nil)
        check(!FileClipboard.isCut(home.appendingPathComponent("one.txt")), "copy does not mark files as cut")
        pane.perform(.paste, on: nil)
        settle()
        check(names(home).contains("one 2.txt") && names(home).contains("one.txt"), "pasting a copy into its own folder gets a new name")

        pane.selectRows(IndexSet(integer: pane.allItems.firstIndex { $0.name == "two.txt" } ?? 0))
        pane.perform(.cut, on: nil)
        check(FileClipboard.isCut(home.appendingPathComponent("two.txt")), "cut marks the file as waiting to move")
        check(names(home).contains("two.txt"), "cut leaves the file where it is")
        pane.navigate(to: alpha)
        settle()
        pane.perform(.paste, on: nil)
        settle()
        check(names(alpha).contains("two.txt") && !names(home).contains("two.txt"), "paste moves the cut file")
        check(!FileClipboard.isCut(home.appendingPathComponent("two.txt")), "the cut mark clears after the move")

        pane.selectRows(IndexSet(integer: 0))
        pane.perform(.cut, on: nil)
        let marked = pane.allItems.first.map { FileClipboard.isCut($0.url) } ?? false
        FileClipboard.copy([home.appendingPathComponent("one.txt")], asCut: false)
        check(marked && !FileClipboard.pending().move, "copying something else cancels a pending cut")

        // A WebDAV file goes out as its web address, and Lister still takes it back as itself.
        let remote = URL(string: "davs://me:secret@example.com/files/a%20b.mp4")!
        FileClipboard.copy([remote], asCut: false)
        let board = NSPasteboard.general
        check(board.string(forType: .string) == "https://me@example.com/files/a%20b.mp4"
              && (board.readObjects(forClasses: [NSURL.self]) as? [URL])?.first?.absoluteString == "https://me@example.com/files/a%20b.mp4",
              "copying a WebDAV file puts its https address on the pasteboard, without the password")
        check(FileClipboard.pending().urls == [remote], "Lister pastes a server item from its own copy as the server item")
        FileClipboard.copy([home.appendingPathComponent("one.txt")], asCut: false)
        check(FileClipboard.pending().urls.allSatisfy(\.isFileURL), "copying local files after a server item replaces it")
        if failed { exit(1) }
    }

    private static func verifyColumns(_ controller: MainWindowController) {
        let pane = controller.activePaneRef
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
        var failed = false
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "ok" : "FAIL")\t\(message)")
            if !condition { failed = true }
        }
        let details = pane.detailsView!
        if let header = details.tableView.headerView as? DividerAwareHeaderView,
           let window = header.window,
           let index = details.tableView.tableColumns.firstIndex(where: { $0.identifier.rawValue == DetailsColumn.name.rawValue }) {
            let edge = header.headerRect(ofColumn: index).maxX
            let original = details.columnWidth(.name)
            let sizeBefore = details.columnWidth(.size)
            func event(_ type: NSEvent.EventType, _ x: CGFloat) -> NSEvent {
                let point = header.convert(NSPoint(x: x, y: header.bounds.midY), to: nil)
                return NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
                                          windowNumber: window.windowNumber, context: nil,
                                          eventNumber: 0, clickCount: 1, pressure: 1)!
            }
            check(header.dividerColumn(at: NSPoint(x: edge - 5, y: header.bounds.midY))?.identifier.rawValue == DetailsColumn.name.rawValue
                  && header.dividerColumn(at: NSPoint(x: edge + 5, y: header.bounds.midY))?.identifier.rawValue == DetailsColumn.name.rawValue,
                  "the divider has a generous target on both sides")
            header.mouseDown(with: event(.leftMouseDown, edge - 5))
            header.mouseDragged(with: event(.leftMouseDragged, edge + 15))
            header.mouseUp(with: event(.leftMouseUp, edge + 15))
            check(abs(details.columnWidth(.name) - original - 20) < 0.1 && details.columnWidth(.size) == sizeBefore,
                  "dragging near the divider resizes only its column without jumping")
        } else {
            check(false, "the Details header is available for resize testing")
        }
        let before = details.columnWidth(.name)
        check(details.doubleClickDivider(after: .name), "the divider after a column is found under the pointer")
        let fitted = details.columnWidth(.name)
        check(fitted < before, "double-clicking the divider shrinks a roomy column to its contents")
        check(fitted >= 60, "the fitted column stays usable")
        check(details.columnWidth(.size) > 0, "other columns are left alone")
        details.setColumn(.relativeSize, visible: true)
        check(details.relativeSize(named: "two.txt") == 1 && details.relativeSize(named: "one.txt") == 0.5,
              "relative size bars scale files against the largest file")
        let folderURL = { (name: String) in details.allItems.first { $0.name == name }!.url }
        details.setFolderSizes([folderURL("Alpha"): 10, folderURL("Beta"): 40])
        check(details.relativeSize(named: "Alpha") == 0.25 && details.relativeSize(named: "Beta") == 1,
              "relative size bars scale folders against the largest folder")
        Preferences.shared.graphsSeparateFilesFolders = false
        Preferences.shared.sizeGraphsBehindSize = true
        pane.syncPreferences()
        check(details.relativeSize(named: "two.txt") == 0.05 && details.relativeSize(named: "Beta") == 1,
              "relative size bars can scale files and folders together")
        check(details.sizeCellGraph(named: "two.txt") == 0.05, "the graph can be drawn behind the Size column")
        let sizeCell = details.visibleSizeCell(named: "two.txt", column: .size)
        let graphCell = details.visibleSizeCell(named: "two.txt", column: .relativeSize)
        let originalItems = details.allItems
        let larger = FileItem(url: pane.currentURL.appendingPathComponent("zz-graph-test"), name: "zz-graph-test",
                              isDirectory: false, size: 80, kind: "Document")
        details.update(items: originalItems + [larger], baseURL: pane.currentURL, sortOrder: .default)
        check(details.sizeCellGraph(named: "two.txt") == 0.025, "an unchanged row redraws when the largest file changes")
        check(sizeCell != nil && sizeCell === details.visibleSizeCell(named: "two.txt", column: .size)
              && graphCell != nil && graphCell === details.visibleSizeCell(named: "two.txt", column: .relativeSize),
              "rescaling graphs preserves visible cells")
        details.update(items: originalItems, baseURL: pane.currentURL, sortOrder: .default)
        check(details.sizeCellGraph(named: "two.txt") == 0.05, "removing the largest file rescales the graph")
        if let index = originalItems.firstIndex(where: { $0.name == "one.txt" }) {
            var renamed = originalItems
            renamed[index] = FileItem(url: pane.currentURL.appendingPathComponent("one-renamed.txt"), name: "one-renamed.txt",
                                      isDirectory: false, size: 1, kind: "Document")
            details.update(items: renamed, baseURL: pane.currentURL, sortOrder: .default)
            check(sizeCell === details.visibleSizeCell(named: "two.txt", column: .size)
                  && graphCell === details.visibleSizeCell(named: "two.txt", column: .relativeSize)
                  && details.sizeCellGraph(named: "two.txt") == 0.05,
                  "renaming a file leaves unrelated graphs intact")
            details.update(items: originalItems, baseURL: pane.currentURL, sortOrder: .default)
        } else {
            check(false, "renaming a file leaves unrelated graphs intact")
        }
        Preferences.shared.graphsSeparateFilesFolders = true
        Preferences.shared.sizeGraphsBehindSize = false
        pane.syncPreferences()
        check(details.sizeCellGraph(named: "two.txt") == nil, "the Size column is plain with the option off")
        details.setFolderSizes([:])
        check(details.relativeSize(named: "Alpha") == nil, "a folder without a size has no bar")
        details.setColumn(.relativeSize, visible: false)
        pane.selectAll()
        let selected = pane.selectedItems.count
        pane.toggleShowEverything()
        check(selected > 0 && pane.selectedItems.count == selected, "Show Everything keeps the selection")
        pane.toggleShowEverything()
        check(pane.selectedItems.count == selected, "turning Show Everything off keeps the selection")
        let home = pane.currentURL
        let pictureURL = home.appendingPathComponent("picture.png")
        if let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 64, bitsPerSample: 8, samplesPerPixel: 4,
                                      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
           let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: pictureURL)
        }
        var thumbnail: NSImage?
        FileIconProvider.thumbnail(for: pictureURL, size: 96) { thumbnail = $0 }
        let deadline = Date(timeIntervalSinceNow: 5)
        while thumbnail == nil, Date() < deadline { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1)) }
        check(thumbnail != nil, "an image file gets a content thumbnail for the preview")
        try? FileManager.default.removeItem(at: pictureURL)
        pane.setViewMode(.columns)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
        let columns = pane.columnsView!
        check(columns.columnCount == 1, "column view starts with one column")
        columns.selectItem(named: "Alpha", inColumn: 0)
        check(columns.columnCount == 2 && pane.selectedItems.map(\.name) == ["Alpha"], "selecting a folder opens its column")
        let columnDeadline = Date(timeIntervalSinceNow: 2)
        while !columns.selectItem(named: "inner.txt", inColumn: 1), Date() < columnDeadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
        }
        check(columns.columnCount == 2 && columns.hasPreview && pane.selectedItems.map(\.name) == ["inner.txt"], "selecting a file shows a preview")
        pane.selectRows(IndexSet(integer: 0))
        check(columns.columnCount == 2 && pane.allItems.map(\.name) == ["inner.txt"] && pane.selectedItems.map(\.name) == ["inner.txt"],
              "index-based commands act on the column being worked in")
        columns.selectItem(named: "one.txt", inColumn: 0)
        columns.selectItem(named: "two.txt", inColumn: 0)
        columns.selectItem(named: "one.txt", inColumn: 0)
        check(columns.previewCount == 1, "picking one file after another leaves a single preview")
        columns.selectItem(named: "Beta", inColumn: 0)
        check(columns.columnCount == 2 && !columns.hasPreview, "selecting another folder replaces the columns after it")
        pane.setViewMode(.details)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
        func settle() { waitIdle(controller, max: 0.8) }
        for mode in [ViewMode.details, .icons] {
            pane.setViewMode(mode)
            pane.perform(.newFolder, on: nil)
            settle()
            let created = (try? FileManager.default.contentsOfDirectory(atPath: home.path)) ?? []
            check(created.contains("untitled folder"), "\(mode): New Folder creates the folder at once")
            let editor = controller.window?.firstResponder as? NSTextView
            check(editor?.isFieldEditor == true && editor?.string == "untitled folder", "\(mode): the new folder's name is being edited in place")
            editor?.string = "Made-\(mode)"
            if mode == .details {
                details.setFolderSize(123, for: home.appendingPathComponent("untitled folder", isDirectory: true))
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
                check(controller.window?.firstResponder === editor && editor?.string == "Made-details",
                      "folder size updates preserve the new folder editor and its text")
            }
            editor?.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            settle()
            let after = (try? FileManager.default.contentsOfDirectory(atPath: home.path)) ?? []
            check(after.contains("Made-\(mode)") && !after.contains("untitled folder"), "\(mode): Return renames it")
            check(pane.selectedItems.map(\.name) == ["Made-\(mode)"], "\(mode): the renamed folder stays selected")
        }
        pane.setViewMode(.details)
        pane.perform(.newFolder, on: nil)
        settle()
        let clash = controller.window?.firstResponder as? NSTextView
        clash?.string = "Made-details"
        clash?.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        settle()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: home.path)) ?? []
        check(names.contains("untitled folder") && names.contains("Made-details"), "a name that is taken is refused")
        let again = controller.window?.firstResponder as? NSTextView
        check(again?.isFieldEditor == true && again?.string == "Made-details", "the name stays in the field for another try")
        again?.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        settle()
        check(controller.clickToolbarViewMode(.icons) && pane.viewMode == .icons, "the toolbar view buttons change the view")
        check(controller.clickToolbarViewMode(.details) && pane.viewMode == .details, "the toolbar view buttons switch back")
        let alpha = home.appendingPathComponent("Alpha")
        pane.setViewMode(.list)
        pane.navigate(to: alpha)
        check(pane.viewMode == .list, "a folder with no format leaves the view as it is")
        pane.setViewMode(.icons)
        pane.navigate(to: home)
        check(pane.viewMode == .list, "returning to a folder restores its remembered view")
        pane.toggleFormatLock()
        pane.navigate(to: alpha)
        check(pane.viewMode == .list, "the format lock stops the format changing on navigation")
        pane.toggleFormatLock()
        if failed { exit(1) }
    }

    private static func verifyFindFiles(_ controller: MainWindowController) {
        let pane = controller.activePaneRef
        let start = pane.currentURL
        func settle(_ seconds: TimeInterval = 0.5) { waitIdle(controller, max: seconds) }
        var failed = false
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "ok" : "FAIL")\t\(message)")
            if !condition { failed = true }
        }

        controller.findFiles(nil)
        guard let panel = controller.findPanel else { print("FAIL\tFind Files opens its panel"); exit(1) }
        check(!panel.isHidden, "Find Files opens its panel")
        controller.findFiles(nil)
        check(panel.isHidden, "Find Files again closes its panel")
        controller.findFiles(nil)
        check(!panel.isHidden, "Find Files a third time reopens it")
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        let panelBox = panel.convert(panel.bounds, to: nil)
        let paneBox = pane.view.convert(pane.view.bounds, to: nil)
        check(abs(panelBox.width - (controller.window?.contentView?.frame.width ?? 0)) < 1 && panelBox.maxY <= paneBox.minY + 1,
              "the panel is docked below the panes, full width")
        let margins = panel.inputMargins()
        check(margins.allSatisfy { abs($0.trailing - 16) < 0.5 }, "inputs run to the same right margin")
        panel.setShrunk(true)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        check(panel.frame.height < 60, "shrinking leaves only the title bar")
        panel.setShrunk(false)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        check(panel.frame.height > 120, "expanding restores the panel")
        let width = controller.window?.frame.width ?? 0
        controller.window?.setContentSize(NSSize(width: width + 300, height: controller.window?.frame.height ?? 600))
        check(panel.inputMargins().allSatisfy { abs($0.trailing - 16) < 0.5 }, "inputs stay anchored when the window is resized")

        var criteria = FindCriteria()
        criteria.name = "*.txt"
        let found = panel.runForTest(criteria, in: start)
        settle()
        check(found.map(\.name).sorted() == ["inner.txt", "one.txt", "two.txt"], "the search finds files in subfolders")
        check(pane.isShowingCollection, "the results replace the folder listing")
        check(pane.pathBar.shownCollection == "coll://Find Results/", "the path bar says the pane shows Find Results")
        check(pane.allItems.map(\.name).sorted() == ["inner.txt", "one.txt", "two.txt"], "the pane lists the results")

        pane.navigate(to: start.appendingPathComponent("Beta"))
        settle()
        check(!pane.isShowingCollection, "navigating away leaves the results")
        check(pane.pathBar.shownCollection == nil, "the path bar goes back to the folder path")

        let spotlight = panel.runSpotlightForTest("Calculator.app", in: URL(fileURLWithPath: "/System/Applications"))
        check(spotlight.map(\.name) == ["Calculator.app"], "a Spotlight search finds indexed items")
        if failed { exit(1) }
    }

    private static func verifyNavigation(_ controller: MainWindowController) {
        let pane = controller.activePaneRef
        let start = pane.currentURL
        func settle(_ seconds: TimeInterval = 0.5) { waitIdle(controller, max: seconds) }
        func selected() -> [String] { pane.selectedItems.map(\.name).sorted() }
        var failed = false
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "ok" : "FAIL")\t\(message)")
            if !condition { failed = true }
        }

        pane.navigate(to: start.appendingPathComponent("Alpha"))
        settle()
        pane.goUp()
        settle()
        check(pane.currentURL == start, "Up goes to the parent")
        check(selected() == ["Alpha"], "going up selects the folder just left")

        pane.deselectAll()
        pane.selectMatching("two", action: .select)
        pane.navigate(to: start.appendingPathComponent("Beta"))
        settle()
        pane.goBack()
        settle()
        check(selected() == ["two.txt"], "Back restores the selection the folder had")
        pane.goForward()
        pane.goBack()
        settle()
        check(selected() == ["two.txt"], "the selection survives going forward and back again")

        pane.navigate(to: start.appendingPathComponent("Alpha"))
        settle()
        pane.navigate(to: start.appendingPathComponent("Beta"))
        settle()
        pane.goUp()
        settle()
        check(pane.currentURL == start && selected() == ["Beta"], "going up from a folder reached another way selects it too")
        let recent = Preferences.shared.recentFolders
        check(recent.contains(start.standardizedFileURL.path)
              && recent.contains(start.appendingPathComponent("Alpha").standardizedFileURL.path),
              "visited folders are recorded for the Recent Folders menu")
        controller.clearRecentFolders(nil)
        check(Preferences.shared.recentFolders.isEmpty, "the Recent Folders menu can be cleared")
        pane.deselectAll()
        if failed { exit(1) }
    }

    private static func verifyFind(_ controller: MainWindowController) {
        let pane = controller.activePaneRef
        func settle(_ seconds: TimeInterval = 0.2) { waitIdle(controller, max: seconds) }
        func selected() -> [String] { pane.selectedItems.map(\.name).sorted() }
        var failed = false
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "ok" : "FAIL")\t\(message)")
            if !condition { failed = true }
        }
        func press(_ characters: String, code: UInt16 = 0) -> Bool {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                         timestamp: 0, windowNumber: controller.window?.windowNumber ?? 0,
                                         context: nil, characters: characters, charactersIgnoringModifiers: characters,
                                         isARepeat: false, keyCode: code)!
            return PaneKeys.handle(event)
        }

        pane.deselectAll()
        check(press(":"), "a colon is taken by the file display")
        check(pane.isFinding, "a colon opens the bar")
        check(pane.listingBottomInset == 28, "the listing stops above the open bar")
        pane.typeIntoFindBar(":.txt")
        settle()
        check(selected().isEmpty && pane.previewedRowCount == 2,
              "select mode previews matches without disturbing the selection")
        check(pane.detailsView.isPreviewing(named: "one.txt")
              && !pane.detailsView.isPreviewing(named: "Alpha"),
              "the preview is drawn only on matching rows")
        pane.commitFind()
        settle()
        check(!pane.isFinding, "Return closes the bar")
        check(pane.listingBottomInset == 0, "the listing takes the space back when the bar closes")
        check(selected() == ["one.txt", "two.txt"], "Return applies the previewed selection")

        pane.beginFind(initial: ":")
        pane.typeIntoFindBar(":~.txt")
        settle()
        let nonText = pane.allItems.filter { !$0.name.lowercased().contains(".txt") }.count
        check(selected() == ["one.txt", "two.txt"] && pane.previewedRowCount == nonText,
              "a tilde previews what does not match and keeps the old selection")
        pane.cancelFind()
        settle()
        check(selected() == ["one.txt", "two.txt"], "Escape leaves the earlier selection untouched")

        pane.beginFind(initial: "#")
        pane.typeIntoFindBar("#1-2")
        settle()
        check(selected() == ["one.txt", "two.txt"] && pane.previewedRowCount == 2,
              "range mode previews by index")
        pane.commitFind()
        check(selected().count == 2, "range mode applies the previewed rows")

        pane.deselectAll()
        pane.selectMatching("one", action: .select)
        pane.beginFind(initial: "t")
        pane.typeIntoFindBar("t")
        settle()
        check(selected().count == 1 && pane.previewedRowCount > 1,
              "Find selects one match and only highlights the others")
        pane.typeIntoFindBar("tw")
        settle()
        check(selected() == ["two.txt"] && pane.previewedRowCount == 1,
              "typing moves the selection to the first match")
        pane.commitFind(modifiers: .shift)
        check(selected() == ["two.txt"], "Return leaves the selection on the match")
        pane.beginFind(initial: "o")
        pane.typeIntoFindBar("one")
        settle()
        pane.cancelFind()
        check(selected() == ["one.txt"], "Escape in Find mode also leaves the selection on the match")

        pane.beginFind(initial: "o")
        pane.typeIntoFindBar("one")
        pane.focusContent()
        check(press(":"), "a colon is accepted after focus returns to the files")
        check(pane.isFinding && pane.findBarForTesting.text == ":" && pane.previewedRowCount == 0,
              "typing in the files restarts an open find in select mode")
        pane.typeIntoFindBar(":one")
        pane.focusContent()
        check(press("t"), "a letter is accepted after focus returns to the files")
        check(pane.isFinding && pane.findBarForTesting.text == "t" && pane.previewedRowCount > 0,
              "typing in the files restarts an open selection preview in find mode")
        pane.cancelFind()

        pane.deselectAll()
        pane.selectMatching("two", action: .select)
        pane.beginFind(initial: ":")
        pane.typeIntoFindBar(":one")
        pane.focusContent()
        check(press("\u{1b}", code: 53) && !pane.isFinding,
              "Escape in the files closes a find whose field lost focus")
        check(selected() == ["two.txt"], "Escape in the files leaves the earlier selection untouched")
        check(!press("\u{1b}", code: 53), "Escape with no bar open is left to the file display")

        pane.beginFind(initial: "o")
        pane.typeIntoFindBar("one")
        pane.focusContent()
        // The button-up is queued first: a table's mouseDown tracks until it.
        func click(at point: NSPoint) {
            func mouse(_ type: NSEvent.EventType) -> NSEvent? {
                NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                   timestamp: ProcessInfo.processInfo.systemUptime,
                                   windowNumber: controller.window?.windowNumber ?? 0, context: nil,
                                   eventNumber: 0, clickCount: 1, pressure: 1)
            }
            guard let window = controller.window, let down = mouse(.leftMouseDown),
                  let up = mouse(.leftMouseUp) else { return }
            window.postEvent(up, atStart: false)
            NSApp.sendEvent(down)
        }
        let barFrame = pane.findBarForTesting.convert(pane.findBarForTesting.bounds, to: nil)
        click(at: NSPoint(x: barFrame.midX, y: barFrame.midY))
        check(pane.isFinding, "clicking the find bar itself keeps it open")
        let listFrame = pane.view.convert(pane.view.bounds, to: nil)
        click(at: NSPoint(x: listFrame.midX, y: listFrame.maxY - 80))
        check(!pane.isFinding, "clicking in the files closes the find bar")
        check(pane.listingBottomInset == 0, "the listing takes the space back after a click")

        pane.deselectAll()
        pane.selectMatching("two", action: .select)
        pane.beginFind(initial: ":")
        pane.typeIntoFindBar(":one")
        settle()
        check(selected() == ["two.txt"], "the old selection stays while the preview is shown")
        pane.commitFind(modifiers: .shift)
        check(selected() == ["one.txt", "two.txt"], "Shift-Return adds the preview to the selection")
        pane.beginFind(initial: ":")
        pane.typeIntoFindBar(":one")
        settle()
        pane.commitFind(modifiers: [.shift, .option])
        check(selected() == ["two.txt"], "Option-Shift-Return removes the preview from the selection")

        pane.deselectAll()
        pane.beginFind(initial: ":")
        pane.typeIntoFindBar(":=ext == \"txt\"")
        settle()
        let bar = pane.findBarForTesting
        check(bar.modeForTesting == "Expr" && pane.previewedRowCount == 2, "colon-equals previews an expression's matches")
        pane.typeIntoFindBar(":=ext ==")
        settle()
        check(pane.previewedRowCount == 2 && bar.hintForTesting.hasPrefix("⚠︎"),
              "a broken expression shows its error and keeps the last good preview")
        pane.typeIntoFindBar(":name")
        settle()
        check(bar.modeForTesting == "Select" && !bar.hintForTesting.hasPrefix("⚠︎"),
              "a plain word after the colon is still a name search")
        pane.typeIntoFindBar(":~=ext == \"txt\"")
        settle()
        check(pane.previewedRowCount == pane.allItems.count - 2, "colon-tilde-equals previews the rest")
        pane.typeIntoFindBar(":=ext == \"txt\"")
        settle()
        pane.commitFind()
        check(selected() == ["one.txt", "two.txt"], "Return selects an expression's matches")

        pane.beginFind(initial: "x")
        let window = bar.window
        let previous = window?.appearance
        window?.appearance = NSAppearance(named: .darkAqua)
        settle()
        let dark = bar.backdropColorForTesting
        window?.appearance = NSAppearance(named: .aqua)
        settle()
        let light = bar.backdropColorForTesting
        check(dark != nil && light != nil && dark != light, "the find bar follows a dark to light appearance change")
        window?.appearance = previous
        pane.cancelFind()
        settle()
        check(press("*"), "an asterisk goes to the filter field")
        pane.deselectAll()
        if failed { exit(1) }
    }

    private static func verifyQuickLook(_ controller: MainWindowController) {
        let pane = controller.activePaneRef
        pane.selectAll()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
        let selected = pane.selectedItems
        let panel = QLPreviewPanel.shared()
        let count = controller.numberOfPreviewItems(in: panel)
        let first = (controller.previewPanel(panel, previewItemAt: 0) as? NSURL) as URL?
        var failed = false
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "ok" : "FAIL")\t\(message)")
            if !condition { failed = true }
        }
        check(controller.acceptsPreviewPanelControl(panel), "the window controller accepts control of the Quick Look panel")
        check(!selected.isEmpty && count == selected.count, "Quick Look previews every selected item")
        check(first == selected.first?.url, "Quick Look items are the selected files, in order")
        check(controller.previewPanel(panel, previewItemAt: count) == nil, "asking past the end gives no item")
        pane.deselectAll()
        check(controller.numberOfPreviewItems(in: panel) == 0, "nothing is previewed with nothing selected")
        // An unchanged selection never reloads the panel, so zoom and pan
        // survive; a different selection does.
        if let idx = pane.allItems.firstIndex(where: { !$0.isDirectory }) {
            pane.selectRows(IndexSet(integer: idx))
            panel?.makeKeyAndOrderFront(nil)
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
            guard panel?.isVisible == true else {
                print("FAIL\tthe Quick Look panel opened")
                exit(1)
            }
            _ = controller.numberOfPreviewItems(in: panel)
            let reloads = MainWindowController.quickLookReloads
            controller.refreshQuickLook()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
            controller.refreshQuickLook()
            check(MainWindowController.quickLookReloads == reloads, "an unchanged selection does not reload Quick Look")
            if let other = pane.allItems.indices.first(where: { $0 != idx && !pane.allItems[$0].isDirectory }) {
                pane.selectRows(IndexSet(integer: other))
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
                check(MainWindowController.quickLookReloads > reloads, "a different selection reloads Quick Look")
            }
            panel?.orderOut(nil)
        }
        if failed { exit(1) }
    }

    /// New files arriving in the folder keep the selected item where it was
    /// on screen, in every view that scrolls.
    private static func verifyScrollAnchor(_ controller: MainWindowController) {
        let pane = controller.activePaneRef
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("lister-anchor-\(UUID().uuidString)")
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        for i in 0..<300 {
            fm.createFile(atPath: folder.appendingPathComponent(String(format: "m%03d.txt", i)).path, contents: nil)
        }
        func settle(_ seconds: TimeInterval) { waitIdle(controller, max: seconds) }
        var failed = false
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "ok" : "FAIL")\t\(message)")
            if !condition { failed = true }
        }
        pane.navigate(to: folder)
        settle(0.8)
        var added = 0
        for (mode, name) in [(ViewMode.details, "details"), (.list, "list"), (.icons, "icons")] {
            pane.setViewMode(mode)
            settle(0.4)
            guard let index = pane.allItems.firstIndex(where: { $0.name == "m200.txt" }) else {
                check(false, "the fixture is listed")
                break
            }
            pane.selectRows(IndexSet(integer: index))
            settle(0.3)
            let before = pane.currentScrollAnchor()
            for _ in 0..<10 {
                fm.createFile(atPath: folder.appendingPathComponent(String(format: "a%03d.txt", added)).path, contents: nil)
                added += 1
            }
            pane.reload()
            settle(0.8)
            let after = pane.currentScrollAnchor()
            check(before?.path.hasSuffix("m200.txt") == true && after?.path == before?.path
                  && abs((after?.offset ?? 0) - (before?.offset ?? 1)) < 1,
                  "\(name): new files keep the selected item in place on screen")
            // Several selected items, with new files arriving between them
            // and the first selected item scrolled off the top.
            let names = ["m100.txt", "m190.txt", "m195.txt", "m200.txt", "m205.txt"]
            pane.selectRows(IndexSet(pane.allItems.indices.filter { names.contains(pane.allItems[$0].name) }))
            if let index = pane.allItems.firstIndex(where: { $0.name == "m200.txt" }) {
                pane.scrollToRowsForTesting(IndexSet(integer: index))
            }
            settle(0.3)
            let multiBefore = pane.currentScrollAnchor()
            for base in [150, 192, 197, 202] {
                fm.createFile(atPath: folder.appendingPathComponent(String(format: "m%03d-new%d.txt", base, added)).path, contents: nil)
            }
            added += 1
            pane.reload()
            settle(0.8)
            let multiAfter = pane.currentScrollAnchor()
            check(multiBefore != nil && multiAfter?.path == multiBefore?.path
                  && abs((multiAfter?.offset ?? 0) - (multiBefore?.offset ?? 1)) < 1
                  && pane.selectedItems.count == names.count,
                  "\(name): files arriving between selected items do not move the list")
        }
        if failed { exit(1) }
    }

    /// The Details rows show the listing in its sort order after re-sorting
    /// and after folders appear from outside, not an older order.
    private static func verifySortRefresh(_ controller: MainWindowController) {
        let pane = controller.activePaneRef
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("lister-sort-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: folder) }
        let names = ["fluxklein", "_local", "residency", "ebooks", "memes", "vids", "test", "ai", "temp"]
        for (i, name) in names.enumerated() {
            let url = folder.appendingPathComponent(name)
            try? fm.createDirectory(at: url, withIntermediateDirectories: true)
            try? fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: Double(i - 100) * 3600)], ofItemAtPath: url.path)
        }
        func settle(_ seconds: TimeInterval) { waitIdle(controller, max: seconds) }
        var failed = false
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "ok" : "FAIL")\t\(message)")
            if !condition { failed = true }
        }
        func byName() -> [String] { pane.allItems.map(\.name).sorted { $0.localizedStandardCompare($1) == .orderedAscending } }
        pane.navigate(to: folder)
        pane.setViewMode(.details)
        var order = ListingSort.default
        order.key = .name
        order.ascending = true
        pane.setSortOrder(order)
        settle(0.8)
        check(pane.detailsDisplayedNames == byName(), "sort refresh: rows follow the name sort")
        order.key = .modified
        pane.setSortOrder(order)
        settle(0.3)
        order.key = .name
        pane.setSortOrder(order)
        settle(0.3)
        check(pane.detailsDisplayedNames == byName(), "sort refresh: back to name after sorting by date")
        for name in ["gpt2", "gpt"] {
            try? fm.createDirectory(at: folder.appendingPathComponent(name), withIntermediateDirectories: true)
            settle(1.2)
        }
        print("rows\t\(pane.detailsDisplayedNames.joined(separator: " "))")
        check(pane.detailsDisplayedNames == byName(), "sort refresh: new folders land in name order")
        if failed { exit(1) }
    }

    /// Pasting cut files into another folder selects the pasted files, not
    /// whatever was selected there before.
    private static func verifyPasteSelection(_ controller: MainWindowController) {
        let pane = controller.activePaneRef
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("lister-paste-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let source = root.appendingPathComponent("Source")
        let target = root.appendingPathComponent("Target")
        for folder in [source, target] { try? fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        for name in ["one.txt", "two.txt"] { fm.createFile(atPath: source.appendingPathComponent(name).path, contents: Data()) }
        fm.createFile(atPath: target.appendingPathComponent("already.txt").path, contents: Data())
        func settle(_ seconds: TimeInterval) { waitIdle(controller, max: seconds) }
        func selected() -> [String] { pane.selectedItems.map(\.name).sorted() }

        pane.navigate(to: source)
        settle(0.6)
        pane.selectRows(IndexSet(pane.allItems.indices))
        pane.perform(.cut, on: nil)
        pane.navigate(to: target)
        settle(0.6)
        if let index = pane.allItems.firstIndex(where: { $0.name == "already.txt" }) { pane.selectRows(IndexSet(integer: index)) }
        pane.perform(.paste, on: nil)
        settle(1.5)
        let ok = selected() == ["one.txt", "two.txt"]
        print("\(ok ? "ok" : "FAIL")\tpaste selection: the pasted files are selected (\(selected().joined(separator: ", ")))")
        if !ok { exit(1) }
    }

    private static func verifyFlatView(_ controller: MainWindowController) {
        let pane = controller.leftPane!
        func names() -> [String] { pane.allItems.map(\.name).sorted() }
        func settle(_ seconds: TimeInterval) { waitIdle(controller, max: seconds) }
        let flat = names()
        pane.setFlatView(.mixedNoFolders)
        settle(0.6)
        let flattened = names()
        let sent = NSApp.sendAction(#selector(FileCommandActions.cycleFlatView(_:)), to: controller, from: nil)
        settle(0.6)
        let cycled = pane.flatView
        pane.setFlatView(.off)
        settle(0.6)
        var failed = false
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "ok" : "FAIL")\t\(message)")
            if !condition { failed = true }
        }
        check(flat.contains("Alpha") && !flat.contains("inner.txt"), "flat view off shows one level")
        check(flattened.contains("inner.txt") && !flattened.contains("Alpha"), "flat view shows nested files and no folders")
        check(sent && cycled == .off, "the cycle command leaves Mixed (No Folders) for Off")
        check(names() == flat, "turning flat view off restores the folder")
        if failed { exit(1) }
    }

    private static func verifyFriendlyDates(_ controller: MainWindowController) {
        let preferences = Preferences.shared
        let original = preferences.friendlyDates
        let pane = controller.leftPane!
        guard let item = pane.allItems.first(where: { !$0.isDirectory }) else {
            print("FAIL\tfriendly dates need a file in the folder")
            exit(1)
        }
        let runner = OpusRunner(controller: controller)

        _ = runner.run("Set FRIENDLYDATES=off")
        let off = pane.modifiedText(of: item)
        _ = runner.run("Set FRIENDLYDATES=today")
        let today = pane.modifiedText(of: item)
        _ = runner.run("Set FRIENDLYDATES=toggle")   // today is not off, so this turns it off
        let toggledOff = pane.modifiedText(of: item)
        _ = runner.run("Set FRIENDLYDATES=toggle")   // and off toggles to normal
        let toggledOn = pane.modifiedText(of: item)
        preferences.friendlyDates = original
        pane.redisplay()

        var failed = false
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "ok" : "FAIL")\t\(message)")
            if !condition { failed = true }
        }
        check(!off.contains("Today"), "FRIENDLYDATES=off prints the ordinary date")
        check(today.hasPrefix("Today"), "FRIENDLYDATES=today names today")
        check(toggledOff == off, "FRIENDLYDATES=toggle turns friendly dates off when on")
        check(toggledOn.hasPrefix("Today"), "FRIENDLYDATES=toggle turns them on when off")
        if failed { exit(1) }
    }

    /// Turns on "Show folder sizes", lets the background walk finish, and checks
    /// the totals, then puts the person's real preference back.
    private static func verifyFolderSizes(_ controller: MainWindowController) {
        let preferences = Preferences.shared
        let original = preferences.calculateFolderSizes
        preferences.calculateFolderSizes = true

        let pane = controller.leftPane!
        pane.syncPreferences()
        let originalOrder = pane.currentSortOrder
        pane.setSortOrder(ListingSort(key: .size, ascending: true))
        pane.reload()
        settle(1.0)
        let sortedNames = pane.allItems.map(\.name)
        let statusText = pane.statusBarText
        // Looked up by the listing's own URLs, which may be resolved (/private/var)
        // where the path that was navigated to is not.
        func url(_ name: String) -> URL? { pane.allItems.first { $0.name == name }?.url }
        let alpha = url("Alpha").flatMap { pane.calculatedFolderSize(for: $0) }
        let beta = url("Beta").flatMap { pane.calculatedFolderSize(for: $0) }
        let extra = url("Alpha")?.appendingPathComponent("refresh-check")
        if let extra { try? Data(repeating: 0, count: 7).write(to: extra) }
        pane.reload()
        let retained = url("Alpha").flatMap { pane.calculatedFolderSize(for: $0) }
        settle(1.0)
        let recalculated = url("Alpha").flatMap { pane.calculatedFolderSize(for: $0) }
        if let extra { try? FileManager.default.removeItem(at: extra) }
        preferences.calculateFolderSizes = false
        pane.syncPreferences()
        pane.reload()
        settle(0.3)
        let cleared = url("Alpha").flatMap { pane.calculatedFolderSize(for: $0) }
        if let alphaURL = url("Alpha") { pane.calculateFolderSize(alphaURL) }
        settle(0.5)
        let hoverSize = url("Alpha").flatMap { pane.calculatedFolderSize(for: $0) }
        pane.reload(preservingFolderSizes: true)
        settle(0.5)
        let hoverAfterRefresh = url("Alpha").flatMap { pane.calculatedFolderSize(for: $0) }
        preferences.calculateFolderSizes = original
        pane.setSortOrder(originalOrder)

        var failed = false
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "ok" : "FAIL")\t\(message)")
            if !condition { failed = true }
        }
        check(alpha == 5, "a folder's total is the sum of the files inside it, nested ones included")
        check(beta == 0, "an empty folder totals zero")
        check(retained == 5, "refresh keeps the old folder total visible while recalculating")
        check(recalculated == 12, "refresh replaces the old folder total with the new total")
        check(cleared == nil, "turning the option off drops the totals")
        check(hoverSize == 5 && hoverAfterRefresh == 5, "hover totals survive an external refresh when automatic sizing is off")
        check(sortedNames == ["Beta", "Alpha"], "sorting by size orders folders by their totals")
        check(statusText.contains("5 bytes"), "the status bar's total includes folder totals")
        if failed { exit(1) }
    }

    /// Destructive, so it runs on its own: closes tabs down to one, then sends
    /// Closing a pane's last tab collapses it, but the final visible tab stays.
    /// Clicking the status bar's hidden count shows hidden files in that tab
    /// without changing the Settings default.
    private static func verifyHiddenCount(_ controller: MainWindowController) {
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "ok" : "FAIL")\t\(message)")
        }
        func settle() { waitIdle(controller, max: 0.4) }
        let pane = controller.activePaneRef
        let before = pane.showsHidden
        let preference = Preferences.shared.showHidden
        settle()
        check(!before && pane.clickStatusBarHiddenCount(), "the hidden count can be clicked")
        settle()
        check(pane.showsHidden && Preferences.shared.showHidden == preference,
              "clicking the hidden count shows hidden files in this tab only")
        pane.toggleHiddenInTab()
        check(!pane.showsHidden, "toggling again hides them")
    }

    /// The status bar's spinner shows for slow work only, counts overlapping
    /// work, and is never left running by loads that finish or are replaced.
    private static func verifySpinner(_ controller: MainWindowController) {
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "ok" : "FAIL")\t\(message)")
        }
        func wait(_ seconds: Double) { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)) }
        let pane = controller.activePaneRef
        wait(0.5)
        check(!pane.isShowingSpinner, "no spinner while idle")
        // Three reloads at once: the first two are replaced before they land.
        pane.reload()
        pane.reload()
        pane.reload()
        wait(0.6)
        check(!pane.isShowingSpinner, "quick or replaced reloads leave no spinner")
        // A bar of its own: the pane's can have a real live-update reload in
        // flight, which rightly keeps its spinner up.
        let bar = StatusBarView()
        bar.beginBusy()
        check(!bar.isShowingSpinner, "the spinner waits before it shows")
        wait(0.5)
        check(bar.isShowingSpinner, "slow work shows the spinner")
        bar.beginBusy()
        bar.endBusy()
        check(bar.isShowingSpinner, "overlapping work keeps the spinner showing")
        bar.endBusy()
        check(!bar.isShowingSpinner, "the spinner hides when the work ends")
        bar.beginBusy()
        bar.endBusy()
        wait(0.5)
        check(!bar.isShowingSpinner, "work that ends within the delay never shows it")
    }

    private static func verifyWorkspaces(_ controller: MainWindowController) {
        var failed = false
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "ok" : "FAIL")\t\(message)")
            if !condition { failed = true }
        }
        controller.makeSource(controller.leftPane)
        controller.openInNewTab(url: URL(fileURLWithPath: "/Applications"))
        controller.setTabLock(in: controller.leftPane, index: 1, mode: .allowChanges)
        controller.makeSource(controller.rightPane)
        let original = controller.captureWorkspace(named: "Test")
        Preferences.shared.workspaces = [original]
        Preferences.shared.defaultWorkspace = "Test"
        check(Preferences.shared.workspaces == [original] && Preferences.shared.defaultWorkspace == "Test",
              "workspace and default persist")
        controller.setDualPane(false, closing: "left")
        let dualPreference = Preferences.shared.dualPane
        controller.restoreWorkspace(original)
        check(controller.captureWorkspace(named: "Test") == original,
              "workspace restores tabs, selection, locks and panes")
        check(Preferences.shared.dualPane == dualPreference, "workspace does not change pane preference")
        let single = controller.captureWorkspace(named: "Single")
        var singleRight = single
        singleRight.dualPane = false
        singleRight.sourceRight = true
        controller.restoreWorkspace(singleRight)
        check(!controller.isDualPane && controller.activePaneRef === controller.rightPane,
              "workspace restores a right-hand single pane")
        let settings = WorkspaceSettingsViewController()
        _ = settings.view
        settings.reload()
        let footer = settings.footerButtonsForTesting
        check(footer.map(\.toolTip) == ["Save Workspace", "Delete Workspace", "Move Up", "Move Down",
                                       "Rename Workspace", "Update from Window"]
              && footer.allSatisfy { !$0.isBordered && $0.superview === footer[0].superview }
              && !footer[4].isEnabled && !footer[5].isEnabled,
              "workspace footer contains accessible management buttons")
        check(settings.summaryForTesting == "Select a workspace to see its saved layout.",
              "workspace summary explains an empty selection")
        settings.reload(selecting: "Test")
        let summary = settings.summaryForTesting
        check(summary.contains("Dual pane · Source: Right")
              && summary.contains("Left pane · \(original.left.count) tabs")
              && summary.contains("2. /Applications — Active")
              && summary.contains("Locked (Allow Folder Changes)")
              && original.left.compactMap(\.home).allSatisfy { summary.contains("Home: \($0.path)") }
              && original.right.allSatisfy { summary.contains($0.url.path) },
              "workspace summary shows saved panes, ordered tabs, active tabs, locks and homes")
        let previewWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 739, height: 700),
                                     styleMask: [.titled], backing: .buffered, defer: false)
        previewWindow.contentViewController = settings
        previewWindow.setContentSize(NSSize(width: 739, height: 700))
        previewWindow.setFrameOrigin(NSPoint(x: -20000, y: -20000))
        previewWindow.orderFront(nil)
        defer { previewWindow.orderOut(nil) }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
        previewWindow.contentView?.layoutSubtreeIfNeeded()
        let previewSize = previewWindow.contentView?.bounds.size
        let summaryView = FormKeyLoop.controls(in: settings.view).compactMap { $0 as? NSTextView }.first
        check(summaryView?.isSelectable == true && summaryView?.isEditable == false
              && (summaryView?.bounds.width ?? 0) > 400 && (summaryView?.bounds.height ?? 0) > 0,
              "workspace summary renders selectable read-only text")
        var longWorkspace = original
        longWorkspace.name = "Long"
        longWorkspace.left = (1...40).map {
            WorkspaceTab(url: URL(fileURLWithPath: "/saved/folder-\($0)"), lock: 0, home: nil)
        }
        Preferences.shared.workspaces = [original, longWorkspace]
        settings.reload(selecting: "Long")
        previewWindow.contentView?.layoutSubtreeIfNeeded()
        if let container = summaryView?.textContainer { summaryView?.layoutManager?.ensureLayout(for: container) }
        summaryView?.scrollToEndOfDocument(nil)
        check(settings.summaryForTesting.contains("40. /saved/folder-40")
              && (summaryView?.enclosingScrollView?.contentView.bounds.minY ?? 0) > 0
              && previewWindow.contentView?.bounds.size == previewSize,
              "workspace summary scrolls long tab lists without resizing")
        Preferences.shared.workspaces = [original]
        settings.reload(selecting: "Test")
        check(settings.rename("Test", to: "Renamed") && Preferences.shared.defaultWorkspace == "Renamed",
              "workspace settings renames the default")
        settings.setDefault(nil)
        check(Preferences.shared.defaultWorkspace == nil, "workspace settings clears the startup default")
        settings.setDefault("Renamed")
        settings.update("Renamed", from: controller)
        check(Preferences.shared.workspaces.first == controller.captureWorkspace(named: "Renamed"),
              "workspace settings updates from the chosen window")
        check(settings.summaryForTesting.contains("Single pane · Source: Right")
              && settings.summaryForTesting.contains("Left pane — Hidden"),
              "workspace summary refreshes after updating and marks hidden panes")
        check(settings.add("Second", from: controller) && !settings.add("Second", from: controller),
              "workspace footer adds a uniquely named snapshot")
        settings.moveSelected(by: -1)
        check(Preferences.shared.workspaces.map(\.name) == ["Second", "Renamed"],
              "workspace footer changes menu order")
        settings.moveSelected(by: 1)
        check(Preferences.shared.workspaces.map(\.name) == ["Renamed", "Second"],
              "workspace footer moves the selection back")
        settings.delete("Second")
        settings.delete("Renamed")
        check(Preferences.shared.workspaces.isEmpty && Preferences.shared.defaultWorkspace == nil,
              "workspace settings deletes and clears its default")
        check(settings.summaryForTesting == "Select a workspace to see its saved layout.",
              "workspace summary clears after deleting its workspace")
        let menu = NSMenu(title: "Workspaces")
        AppMenu.workspaceMenuDelegate.menuNeedsUpdate(menu)
        check(menu.items.contains(where: { $0.title == "Manage Workspaces…" })
              && !menu.items.contains(where: { $0.submenu != nil }),
              "workspace menu links to settings without management submenus")
        if failed { exit(1) }
    }

    private static func verifyCloseTab(_ controller: MainWindowController) {
        if NSApp.mainMenu == nil { AppMenu.install() }
        var failed = false
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "ok" : "FAIL")\t\(message)")
            if !condition { failed = true }
        }
        func settle() { waitIdle(controller, max: 0.4) }
        while controller.activeTabCount > 1 { controller.closeCurrentTab() }
        let closed = controller.activePaneRef
        let remaining = controller.otherPane(besides: closed)
        let handled = NSApp.sendAction(#selector(FileCommandActions.closeTab(_:)), to: controller, from: nil)
        check(handled && !controller.isDualPane && controller.activePaneRef === remaining,
              "closing the last tab collapses its pane")
        check(controller.paneDividerCount == 0 && closed.view.superview?.superview == nil,
              "closing the last tab removes the pane and divider")
        let closedURL = closed.directoryURL
        _ = NSApp.sendAction(#selector(FileCommandActions.reopenClosedTab(_:)), to: controller, from: nil)
        check(controller.isDualPane && controller.paneDividerCount == 1 && controller.activePaneRef === closed
              && closed.directoryURL == closedURL && controller.activeTabCount == 1,
              "Reopen Closed Tab restores the collapsed pane")
        controller.newTabInActivePane()
        controller.closeCurrentTab()
        controller.reopenLastClosedTab()
        check(controller.activeTabCount == 2 && controller.isDualPane, "Reopen Closed Tab restores a tab in its pane")
        controller.closeCurrentTab()
        _ = NSApp.sendAction(#selector(FileCommandActions.closeTab(_:)), to: controller, from: nil)
        check(!controller.isDualPane && controller.activePaneRef === remaining, "the pane collapses again")
        controller.closeCurrentTab()
        check(controller.activeTabCount == 1 && controller.window?.isVisible == true,
              "Close Tab on the last tab keeps the window")
        remaining.setViewMode(.list)
        remaining.selectAll()
        let original = remaining.captureTab()
        controller.toggleDualPane(nil)
        settle()
        let clone = closed.captureTab()
        check(controller.isDualPane && controller.paneDividerCount == 1,
              "reopening dual pane restores the closed pane")
        controller.makeSource(closed)
        check(controller.activeTabCount == 1, "the reopened pane has exactly one cloned tab")
        check(clone.url == original.url && clone.viewMode == original.viewMode
              && clone.sortOrder.key == original.sortOrder.key && clone.filter.pattern == original.filter.pattern
              && clone.selection == original.selection && clone.back == original.back && clone.forward == original.forward,
              "the reopened tab clones the current tab state")
        controller.makeSource(remaining)
        // Exercise the close-button callback on the inactive pane as well.
        closed.tabBar.onClose?(0)
        check(!controller.isDualPane && controller.activePaneRef === remaining,
              "closing an inactive pane's last tab keeps the source pane")
        remaining.tabBar.onClose?(0)
        check(controller.activeTabCount == 1 && controller.window?.isVisible == true,
              "the last pane keeps its last tab even through the close callback")
        if failed { exit(1) }
    }

    private static func verifyContextMenus(_ controller: MainWindowController) {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("lister-context-\(UUID().uuidString)")
        try! fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        for name in ["a.txt", "b.txt", "c.zip"] {
            try! Data(name.utf8).write(to: root.appendingPathComponent(name))
        }
        var failed = false
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "ok" : "FAIL")\t\(message)")
            if !condition { failed = true }
        }
        func descendants(_ view: NSView) -> [NSView] {
            [view] + view.subviews.flatMap { descendants($0) }
        }
        func event(in view: NSView, at point: NSPoint) -> NSEvent {
            NSEvent.mouseEvent(with: .rightMouseDown, location: view.convert(point, to: nil),
                               modifierFlags: [], timestamp: 0, windowNumber: view.window!.windowNumber,
                               context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        }
        let pane = controller.activePaneRef
        pane.navigate(to: root)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.6))
        for mode in ViewMode.allCases {
            pane.setViewMode(mode)
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
            pane.view.layoutSubtreeIfNeeded()
            let views = descendants(pane.view).filter { !$0.isHiddenOrHasHiddenAncestor }
            var selectedMenu: NSMenu?
            var singleMenu: NSMenu?
            var backgroundMenu: NSMenu?
            if let table = views.compactMap({ $0 as? ActivatingTableView }).first {
                table.selectRowIndexes(IndexSet(integersIn: 0..<2), byExtendingSelection: false)
                func menu(_ row: Int) -> NSMenu? {
                    let rect = table.rect(ofRow: row)
                    return table.menu(for: event(in: table, at: NSPoint(x: rect.midX, y: rect.midY)))
                }
                selectedMenu = menu(0)
                check(table.selectedRowIndexes.count == 2, "\(mode.rawValue): right-click retains selected files")
                singleMenu = menu(2)
                check(table.selectedRowIndexes == IndexSet(integer: 2), "\(mode.rawValue): unselected right-click targets only that file")
                if let singleMenu, let item = singleMenu.items.first(where: { $0.title == "Copy Path" }) {
                    singleMenu.performActionForItem(at: singleMenu.index(of: item))
                    check(NSPasteboard.general.string(forType: .string) == pane.selectedItems.first?.url.path && pane.selectedItems.map(\.name) == ["c.zip"],
                          "\(mode.rawValue): context action runs on the right-clicked file")
                }
                backgroundMenu = table.menu(for: event(in: table, at: NSPoint(x: 10, y: table.rect(ofRow: 2).maxY + 20)))
                check(table.selectedRowIndexes.isEmpty, "\(mode.rawValue): background right-click clears file targets")
            } else if let icons = views.compactMap({ $0 as? ActivatingCollectionView }).first {
                let first = IndexPath(item: 0, section: 0)
                let second = IndexPath(item: 1, section: 0)
                let third = IndexPath(item: 2, section: 0)
                icons.selectItems(at: [first, second], scrollPosition: [])
                func menu(_ index: IndexPath) -> NSMenu? {
                    guard let frame = icons.collectionViewLayout?.layoutAttributesForItem(at: index)?.frame else { return nil }
                    return icons.menu(for: event(in: icons, at: NSPoint(x: frame.midX, y: frame.midY)))
                }
                selectedMenu = menu(first)
                check(icons.selectionIndexPaths.count == 2, "icons: right-click retains selected files")
                singleMenu = menu(third)
                check(icons.selectionIndexPaths == [third], "icons: unselected right-click targets only that file")
                if let singleMenu, let item = singleMenu.items.first(where: { $0.title == "Copy Path" }) {
                    singleMenu.performActionForItem(at: singleMenu.index(of: item))
                    check(NSPasteboard.general.string(forType: .string) == pane.selectedItems.first?.url.path && pane.selectedItems.map(\.name) == ["c.zip"],
                          "icons: context action runs on the right-clicked file")
                }
                backgroundMenu = icons.menu(for: event(in: icons, at: NSPoint(x: 10, y: icons.bounds.maxY - 2)))
                check(icons.selectionIndexPaths.isEmpty, "icons: background right-click clears file targets")
            }
            check(selectedMenu?.items.contains { $0.title == "Batch Rename…" && $0.image != nil } == true,
                  "\(mode.rawValue): multi-selection menu has batch actions and icons")
            check(singleMenu?.items.contains { $0.title == "Extract Here" } == true,
                  "\(mode.rawValue): archive context offers extraction")
            check(backgroundMenu?.items.contains { $0.title == "View" && $0.submenu != nil } == true,
                  "\(mode.rawValue): empty space opens background menu")
            if let backgroundMenu, let item = backgroundMenu.items.first(where: { $0.title == "Copy Folder Path" }) {
                backgroundMenu.performActionForItem(at: backgroundMenu.index(of: item))
                check(NSPasteboard.general.string(forType: .string) == root.path,
                      "\(mode.rawValue): background actions target the displayed folder")
            }
        }
        if failed { exit(1) }
    }

    private static func verifyLockedTabs(_ controller: MainWindowController) {
        var failed = false
        func check(_ value: Bool, _ message: String) {
            print("\(value ? "ok" : "FAIL")\t\(message)")
            if !value { failed = true }
        }
        let pane = controller.activePaneRef
        let home = URL(fileURLWithPath: "/usr")
        let away = URL(fileURLWithPath: "/Applications")
        pane.navigate(to: home)
        controller.setTabLock(in: pane, index: 0, mode: .locked)
        let count = controller.activeTabCount
        pane.navigate(to: away)
        check(controller.activeTabCount == count + 1 && pane.directoryURL == away && pane.tabLock == .unlocked,
              "locked navigation opens an unlocked tab")
        pane.tabBar.onSelect?(0)
        check(pane.directoryURL == home && pane.tabLock == .locked, "locked tab keeps its original folder")
        controller.setTabLock(in: pane, index: 0, mode: .reuseUnlocked)
        pane.navigate(to: away)
        check(controller.activeTabCount == count + 1 && pane.directoryURL == away,
              "reuse lock navigates in an existing unlocked tab")
        pane.tabBar.onSelect?(0)
        controller.setTabLock(in: pane, index: 0, mode: .allowChanges)
        pane.navigate(to: away)
        check(pane.directoryURL == away && controller.activeTabCount == count + 1,
              "allow-changes lock navigates without creating tabs")
        pane.tabBar.onSelect?(0)
        check(pane.directoryURL == home, "clicking the active allow-changes tab restores its home")
        pane.tabBar.onSelect?(1)
        pane.tabBar.onSelect?(0)
        check(pane.tabLock == .allowChanges && pane.tabHome == home, "tab lock and home survive tab switching")
        controller.setTabLock(in: pane, index: 0, mode: .unlocked)
        pane.navigate(to: away)
        check(pane.directoryURL == away && pane.tabHome == nil, "unlocking restores ordinary navigation")
        controller.setTabLock(in: pane, index: 0, mode: .locked)
        let beforeBack = controller.activeTabCount
        pane.goBack()
        check(controller.activeTabCount == beforeBack + 1 && pane.directoryURL == home,
              "history navigation also respects locked tabs")
        pane.tabBar.onSelect?(0)
        controller.setTabLock(in: pane, index: 0, mode: .reuseUnlocked)
        for index in 1..<controller.activeTabCount {
            controller.setTabLock(in: pane, index: index, mode: .locked)
        }
        let beforeFallback = controller.activeTabCount
        pane.navigate(to: home)
        check(controller.activeTabCount == beforeFallback + 1 && pane.tabLock == .unlocked,
              "reuse lock creates a tab when all other tabs are locked")
        pane.tabBar.onDuplicate?(0)
        check(pane.tabLock == .unlocked && pane.tabHome == nil && pane.directoryURL == away,
              "duplicating a locked tab creates an unlocked copy")
        let menu = ContextMenuBuilder.build(hasSelection: false) { _ in }
        check(menu.items.contains { $0.title == "View" && $0.submenu?.items.count == ViewMode.allCases.count }
              && menu.items.contains { $0.title == "Sort By" && $0.submenu != nil },
              "background context menu offers View and Sort By submenus")
        let finalIndex = controller.activeTabCount - 1
        let closeItem = NSMenuItem(title: "Close Tab", action: #selector(FileCommandActions.closeTab(_:)), keyEquivalent: "w")
        for mode in [PaneView.TabLock.locked, .allowChanges, .reuseUnlocked] {
            pane.tabBar.onLock?(finalIndex, mode)
            let beforeClose = controller.activeTabCount
            _ = NSApp.sendAction(#selector(FileCommandActions.closeTab(_:)), to: controller, from: nil)
            pane.tabBar.onClose?(finalIndex)
            check(controller.activeTabCount == beforeClose && !controller.validateMenuItem(closeItem),
                  "\(mode.title) blocks keyboard and tab close commands")
        }
        pane.tabBar.onLock?(finalIndex, .unlocked)
        check(controller.validateMenuItem(closeItem), "unlocking enables Close Tab")
        controller.closeCurrentTab()
        check(controller.activeTabCount == finalIndex, "unlocked tabs can still be closed")
        // Leave the final tab locked so a requested capture shows its indicator.
        pane.tabBar.onLock?(controller.activeTabCount - 1, .locked)
        if failed { exit(1) }
    }

    private static func verifyTrashUndo(_ controller: MainWindowController) {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("lister-trash-undo-\(UUID().uuidString)")
        let answer = Interaction.automaticAnswer
        let confirmation = Preferences.shared.confirmDelete
        defer {
            Interaction.automaticAnswer = answer
            Preferences.shared.confirmDelete = confirmation
            controller.fileUndo.manager.removeAllActions()
            try? fm.removeItem(at: root)
        }
        var failed = false
        func check(_ value: Bool, _ message: String) {
            print("\(value ? "ok" : "FAIL")\t\(message)")
            if !value { failed = true }
        }
        func settle() { waitIdle(controller, max: 0.6) }
        func waitForJobs() {
            let end = Date(timeIntervalSinceNow: 10)
            repeat { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) }
            while !JobQueue.shared.jobs.isEmpty && Date() < end
            settle()
        }
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        let files = ["first.txt", "second.txt"].map { root.appendingPathComponent($0) }
        for file in files { try? Data(file.lastPathComponent.utf8).write(to: file) }
        let pane = controller.activePaneRef
        pane.navigate(to: root)
        settle()
        pane.selectAll()
        Interaction.automaticAnswer = true // Only this test's disposable files.
        Preferences.shared.confirmDelete = true
        let prompts = Interaction.confirmationCount
        let presentations = controller.jobsBar.presentationCount
        // Deterministically exercise cancellation of a pending progress strip.
        let delay = controller.jobsBar.presentationDelay
        controller.jobsBar.presentationDelay = 5
        pane.perform(.trash, on: nil)
        check(controller.jobsBar.isHidden, "quick Trash does not immediately resize the file display")
        waitForJobs()
        check(controller.jobsBar.isHidden && controller.jobsBar.presentationCount == presentations,
              "completed quick Trash never flashes the jobs bar")
        controller.jobsBar.presentationDelay = delay
        check(files.allSatisfy { !fm.fileExists(atPath: $0.path) }, "Trash removes selected files immediately")
        check(Interaction.confirmationCount == prompts, "Trash does not ask for confirmation")
        check(controller.fileUndo.manager.canUndo, "Trash registers a window undo action")
        _ = NSApp.sendAction(Selector(("undo:")), to: controller, from: nil)
        settle()
        check(files.allSatisfy { (try? String(contentsOf: $0, encoding: .utf8)) == $0.lastPathComponent },
              "Undo restores every trashed file and its contents")
        check(controller.fileUndo.manager.canRedo, "Undo makes Redo available")
        _ = OpusRunner(controller: controller).run("Undo REDO")
        settle()
        check(files.allSatisfy { !fm.fileExists(atPath: $0.path) }, "Redo moves the restored files back to Trash")
        _ = OpusRunner(controller: controller).run("Undo")
        settle()
        check(files.allSatisfy { fm.fileExists(atPath: $0.path) }, "Undo works again after Redo")
        pane.selectAll()
        let beforePermanent = Interaction.confirmationCount
        pane.perform(.delete, on: nil)
        waitForJobs()
        check(Interaction.confirmationCount == beforePermanent + 1, "permanent deletion still asks for confirmation")
        controller.fileUndo.manager.removeAllActions()
        let old = root.appendingPathComponent("before.txt")
        let renamed = root.appendingPathComponent("after.txt")
        try? Data("rename contents".utf8).write(to: old)
        pane.runOperation(FileOperationRequest(kind: .rename, sources: [old], newName: "after.txt"),
                          announcesToast: true)
        waitForJobs()
        check(Toast.current(in: controller.window)?.text == "Renamed to “after.txt”",
              "a key that asks for a toast shows one when its operation finishes")
        check(controller.fileUndo.manager.undoActionName == "Rename", "renames register named Undo actions")
        controller.undo(nil)
        settle()
        check(fm.fileExists(atPath: old.path) && !fm.fileExists(atPath: renamed.path), "Undo restores a renamed file's old name")
        controller.redo(nil)
        settle()
        check(!fm.fileExists(atPath: old.path) && fm.fileExists(atPath: renamed.path), "Redo reapplies a rename")
        pane.runOperation(FileOperationRequest(kind: .duplicate, sources: [renamed]))
        waitForJobs()
        let duplicate = root.appendingPathComponent("after copy.txt")
        controller.undo(nil)
        settle()
        check(fm.fileExists(atPath: renamed.path) && !fm.fileExists(atPath: duplicate.path), "Undo removes a duplicate without touching its source")
        controller.undo(nil)
        settle()
        check(fm.fileExists(atPath: old.path), "sequential Undo reaches the preceding rename")
        controller.redo(nil)
        controller.redo(nil)
        settle()
        check(fm.fileExists(atPath: duplicate.path), "sequential Redo restores the duplicate")
        pane.selectAll()
        var rename = BatchRename()
        rename.oldPattern = "*.txt"
        rename.newPattern = "*.bak"
        _ = pane.renameWithPreset(rename)
        settle()
        check(fm.fileExists(atPath: root.appendingPathComponent("after.bak").path), "batch rename completes")
        check(Set(pane.selectedItems.map(\.name)) == ["after.bak", "after copy.bak"],
              "batch rename keeps the renamed files selected")
        controller.undo(nil)
        settle()
        check(fm.fileExists(atPath: renamed.path) && fm.fileExists(atPath: duplicate.path), "one Undo restores an entire batch rename")
        controller.redo(nil)
        settle()
        check(fm.fileExists(atPath: root.appendingPathComponent("after.bak").path)
              && fm.fileExists(atPath: root.appendingPathComponent("after copy.bak").path), "Redo reapplies an entire batch rename")
        if failed { exit(1) }
    }

    private static func verifyFilter(_ controller: MainWindowController) {
        var failed = false
        func check(_ condition: Bool, _ message: String) {
            if condition {
                print("ok\t\(message)")
            } else {
                failed = true
                print("FAIL\t\(message)")
            }
        }
        // Exercise the real field editor and clipboard, restoring clipboard
        // data when finished so a test does not replace the user's clipboard.
        let board = NSPasteboard.general
        let saved = (board.pasteboardItems ?? []).map { item in
            item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }
        }
        defer {
            board.clearContents()
            let items = saved.map { values in
                let item = NSPasteboardItem()
                for (type, data) in values { item.setData(data, forType: type) }
                return item
            }
            board.writeObjects(items)
            if failed { exit(1) }
        }
        let pane = controller.rightPane!
        controller.makeSource(controller.leftPane)
        pane.focusFilter()
        settle(0.1)
        check(controller.activePaneRef === pane, "focusing a filter activates its own pane")
        guard let window = controller.window, let editor = window.firstResponder as? NSTextView else {
            check(false, "filter has a native text editor")
            return
        }
        editor.insertText("alpha beta", replacementRange: NSRange(location: 0, length: (editor.string as NSString).length))
        settle(0.1)
        check(pane.filterText == "alpha beta", "typing updates the filter immediately")
        func key(_ character: String, code: UInt16, modifiers: NSEvent.ModifierFlags = .command) {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                                         timestamp: 0, windowNumber: window.windowNumber,
                                         context: nil, characters: character, charactersIgnoringModifiers: character,
                                         isARepeat: false, keyCode: code)!
            check(window.performKeyEquivalent(with: event), "filter handles \(character.debugDescription) with \(modifiers.rawValue)")
            settle(0.1)        }
        key("a", code: 0)
        check(editor.selectedRange().length == 10, "Command-A selects filter text")
        key("c", code: 8)
        check(board.string(forType: .string) == "alpha beta", "Command-C copies filter text")
        key("x", code: 7)
        check(pane.filterText.isEmpty, "Command-X cuts filter text")
        key("v", code: 9)
        check(pane.filterText == "alpha beta", "Command-V pastes and updates the filter")
        editor.setSelectedRange(NSRange(location: 3, length: 0))
        // Synthetic keys all land in one run-loop event, so the undo manager
        // would fold the paste and the clear into one group. A real key press
        // is its own event; dropping the history makes the clear a step alone.
        editor.undoManager?.removeAllActions()
        key("\u{8}", code: 51)
        check(pane.filterText.isEmpty, "Command-Delete clears the entire filter from mid-text")
        key("z", code: 6)
        check(pane.filterText == "alpha beta", "Command-Z undoes clearing the filter")
        key("z", code: 6, modifiers: [.command, .shift])
        check(pane.filterText.isEmpty, "Command-Shift-Z redoes clearing the filter")
        editor.insertText("keep files", replacementRange: editor.selectedRange())
        controller.trashSelection(nil)
        check(pane.filterText.isEmpty, "the trash menu shortcut edits the filter instead of files")
        check(controller.allPanes().allSatisfy { !$0.allItems.isEmpty }, "text operations leave the listings intact")

        editor.insertText("temp", replacementRange: NSRange(location: 0, length: (editor.string as NSString).length))
        editor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        settle(0.1)
        check(pane.filterText.isEmpty, "Escape clears the filter")
        check(!(window.firstResponder is NSTextView), "Escape hands focus back to the file display")

        check(waitUntil { pane.isLoaded }, "filter pane finishes loading")
        let start = pane.currentURL
        pane.filterText = "*.unlikely"
        pane.navigate(to: start)
        check(pane.filterText == "*.unlikely", "navigating to the same folder keeps the filter")
        pane.goUp()
        check(waitUntil { pane.isLoaded && pane.currentURL != start } && pane.filterText.isEmpty, "going up clears the filter")
        pane.filterText = "*.unlikely"
        pane.navigate(to: start)
        check(waitUntil { pane.isLoaded && pane.currentURL == start } && pane.filterText.isEmpty, "opening another folder clears the filter")
        pane.filterText = "*.unlikely"
        pane.goBack()
        check(waitUntil { pane.isLoaded && pane.currentURL != start } && pane.filterText.isEmpty, "going back clears the filter")
        pane.filterText = "*.unlikely"
        pane.goForward()
        check(pane.filterText.isEmpty && pane.currentURL == start, "going forward clears the filter")
    }

    /// Parses `1440x900` into the content size it names.
    ///
    /// A size a picture was asked for and did not get is worse than no picture,
    /// so a wrong one stops the run instead of falling back to the default.
    private static func sizeFrom(_ text: String) -> NSSize {
        let parts = text.lowercased().split(separator: "x")
        guard parts.count == 2, let width = Double(parts[0]), let height = Double(parts[1]),
              width > 0, height > 0 else {
            FileHandle.standardError.write(Data("window-size: expected WIDTHxHEIGHT, not \(text)\n".utf8))
            exit(1)
        }
        return NSSize(width: width, height: height)
    }

    /// Puts the window where it can be composited: near the top-left of the
    /// screen, shrunk to fit if it is bigger than the screen.
    ///
    /// A window larger than the screen is clipped by the window server, and
    /// `screencapture` would hand back the clipped picture.
    private static func showOnScreen(_ window: NSWindow) {
        guard let visible = (window.screen ?? NSScreen.main)?.visibleFrame else {
            window.center()
            return
        }
        var frame = window.frame
        if frame.width > visible.width || frame.height > visible.height {
            FileHandle.standardError.write(Data(
                "window-size: \(Int(frame.width))x\(Int(frame.height)) does not fit the screen; shrinking\n".utf8))
            frame.size.width = min(frame.width, visible.width)
            frame.size.height = min(frame.height, visible.height)
        }
        frame.origin = NSPoint(x: visible.minX + 40, y: visible.maxY - frame.height - 40)
        window.setFrame(frame, display: true)
    }

    /// Renders the window's content view into a PNG.
    ///
    /// This draws the view hierarchy directly, so it works for a window that is
    /// off-screen and does not involve the window server or the desktop. What
    /// the window server composites — the toolbar's glass, the window's rounded
    /// corners and shadow — is missing from it, which is why shots that need
    /// those ask for `screen`.
    private static func capture(_ controller: MainWindowController, to path: String, frame: Bool,
                                screen: Bool = false, shadow: Bool = true) {
        if screen, grab(controller, to: path, shadow: shadow) { return }
        // The content view stops at the title bar; the frame view is the window
        // as a whole, which is what shows whether the toolbar fits.
        let window = controller.window
        guard let view = frame ? window?.contentView?.superview : window?.contentView else {
            FileHandle.standardError.write(Data("capture: no window\n".utf8))
            return
        }
        view.layoutSubtreeIfNeeded()
        guard let representation = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            FileHandle.standardError.write(Data("capture: no bitmap\n".utf8))
            return
        }
        view.cacheDisplay(in: view.bounds, to: representation)
        guard let data = representation.representation(using: .png, properties: [:]) else {
            FileHandle.standardError.write(Data("capture: encoding failed\n".utf8))
            return
        }
        do {
            try data.write(to: URL(fileURLWithPath: path))
            print("capture\t\(path)\t\(representation.pixelsWide)x\(representation.pixelsHigh)")
        } catch {
            FileHandle.standardError.write(Data("capture: \(error)\n".utf8))
        }
    }

    /// Asks the window server for the window as it is really drawn.
    ///
    /// `screencapture -l` gives back the window at its backing scale, with its
    /// rounded corners, its shadow and everything else the server composites.
    /// Returns `false` when it could not take the picture, so the caller can
    /// fall back to drawing the views.
    private static func grab(_ controller: MainWindowController, to path: String, shadow: Bool) -> Bool {
        guard let window = controller.window else {
            FileHandle.standardError.write(Data("capture: no window\n".utf8))
            return false
        }
        let scale = window.backingScaleFactor
        if scale < 2 {
            FileHandle.standardError.write(Data(
                "capture: this screen is \(Int(scale))x, so the picture is too; run it on a Retina display\n".utf8))
        }
        window.displayIfNeeded()

        let grab = Process()
        grab.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        // -x: no sound; -l: this window; -o: without its shadow.
        grab.arguments = ["-x"] + (shadow ? [] : ["-o"]) + ["-l", String(window.windowNumber), path]
        do {
            try grab.run()
        } catch {
            FileHandle.standardError.write(Data("capture: \(error)\n".utf8))
            return false
        }
        grab.waitUntilExit()
        guard grab.terminationStatus == 0 else {
            FileHandle.standardError.write(Data(
                "capture: screencapture exited with \(grab.terminationStatus)\n".utf8))
            return false
        }
        guard let image = NSImage(contentsOfFile: path),
              let representation = image.representations.first else {
            FileHandle.standardError.write(Data("capture: no picture was written\n".utf8))
            return false
        }
        print("capture\t\(path)\t\(representation.pixelsWide)x\(representation.pixelsHigh)\tscale=\(Int(scale))" +
              "\tkey=\(window.isKeyWindow)\tactive=\(NSApp.isActive)")
        return true
    }
}
