import AppKit
import JavaScriptCore
import ListerCore

private final class CheckboxActionProbe: NSObject {
    var fired = false
    @objc func fire(_ sender: Any?) { fired = true }
}

extension SelfTest {
    /// Installs a test-only `__test` global into a `ScriptEngine` used by `--script`.
    /// Never registered in normal user scripts or the Run Function console.
    static func installTestBridge(into engine: ScriptEngine, controller: MainWindowController) {
        engine.installGlobal("__test") { _, bridge in
            func define(_ name: String, _ block: Any) {
                bridge.setObject(block, forKeyedSubscript: name as NSString)
            }

            func resolvePane(_ side: String?) -> PaneView {
                let panes = controller.allPanes()
                switch side {
                case "left": return panes.first ?? controller.activePaneRef
                case "right": return panes.count > 1 ? panes[1] : controller.activePaneRef
                default: return controller.activePaneRef
                }
            }

            let waitIdle: @convention(block) (JSValue?) -> Void = { seconds in
                let maxWait = (seconds?.isNumber == true) ? seconds!.toDouble() : 0.3
                SelfTest.waitIdle(controller, max: maxWait)
            }
            define("waitIdle", waitIdle)

            let tempDir: @convention(block) (JSValue?) -> String = { prefixValue in
                let prefix = (prefixValue?.isString == true) ? prefixValue!.toString()! : "lister-test"
                let url = FileManager.default.temporaryDirectory
                    .appendingPathComponent("\(prefix)-\(UUID().uuidString)")
                try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                return PathUtil.normalize(url).path
            }
            define("tempDir", tempDir)

            let removeDir: @convention(block) (String) -> Bool = { path in
                let root = PathUtil.normalize(FileManager.default.temporaryDirectory).path
                let target = PathUtil.normalize(URL(fileURLWithPath: path)).path
                guard target.hasPrefix(root + "/") else { return false }
                do {
                    try FileManager.default.removeItem(atPath: target)
                    return true
                } catch {
                    return false
                }
            }
            define("removeDir", removeDir)

            let click: @convention(block) (String) -> String = { label in
                SelfTest.click(label, in: controller)
            }
            define("click", click)

            let navLock: @convention(block) () -> [String: Any] = {
                [
                    "enabled": controller.isNavigationLockOn,
                    "desynced": controller.navigationLockDesynced,
                ]
            }
            define("navLock", navLock)

            let paneState: @convention(block) (JSValue?) -> [String: Any] = { sideValue in
                let side = sideValue?.isString == true ? sideValue!.toString() : nil
                let pane = resolvePane(side)
                return [
                    "checkboxMode": pane.isShowingCheckboxes,
                    "checkedCount": pane.checkedCount,
                    "hiddenSelectionCount": pane.hiddenSelectionCount,
                    "flatView": pane.flatView.rawValue,
                    "viewMode": pane.viewMode.rawValue,
                ]
            }
            define("paneState", paneState)

            let checkboxCell: @convention(block) (Int, JSValue?) -> [String: Any] = { row, sideValue in
                let side = sideValue?.isString == true ? sideValue!.toString() : nil
                let pane = resolvePane(side)
                switch pane.viewMode {
                case .details:
                    let column = pane.detailsView.tableView.column(
                        withIdentifier: NSUserInterfaceItemIdentifier(DetailsColumn.name.rawValue))
                    let cell = pane.detailsView.tableView.view(atColumn: column, row: row, makeIfNecessary: true) as? FileNameCell
                    return [
                        "visible": cell?.checkboxVisibleForTesting == true,
                        "checked": cell?.checkboxCheckedForTesting == true,
                    ]
                case .list:
                    let cell = pane.listView.tableView.view(atColumn: 0, row: row, makeIfNecessary: true) as? FileNameCell
                    return [
                        "visible": cell?.checkboxVisibleForTesting == true,
                        "checked": cell?.checkboxCheckedForTesting == true,
                    ]
                case .icons, .thumbnails:
                    pane.iconsView.collectionView.layoutSubtreeIfNeeded()
                    let cell = pane.iconsView.collectionView.item(at: IndexPath(item: row, section: 0)) as? IconItem
                    return [
                        "visible": cell?.checkboxVisibleForTesting == true,
                        "checked": cell?.checkboxCheckedForTesting == true,
                    ]
                case .columns:
                    return ["visible": false, "checked": false]
                }
            }
            define("checkboxCell", checkboxCell)

            let selectRows: @convention(block) ([Int], JSValue?) -> Void = { rows, sideValue in
                let side = sideValue?.isString == true ? sideValue!.toString() : nil
                let pane = resolvePane(side)
                pane.selectRows(IndexSet(rows))
            }
            define("selectRows", selectRows)

            let action: @convention(block) (String, JSValue?) -> Bool = { name, sideValue in
                let side = sideValue?.isString == true ? sideValue!.toString() : nil
                let pane = resolvePane(side)
                switch name {
                case "toggleQuickLook":
                    controller.toggleQuickLook(nil)
                case "checkboxesToSelection":
                    pane.checkboxesToSelection()
                case "selectionToCheckboxes":
                    pane.selectionToCheckboxes()
                case "resetNavigationLockSync":
                    controller.resetNavigationLockSync()
                case "filterSelection":
                    NSApp.sendAction(#selector(FileCommandActions.filterSelection(_:)), to: controller, from: nil)
                case "zoomIn":
                    controller.zoomIn(nil)
                case "zoomOut":
                    controller.zoomOut(nil)
                case "zoomReset":
                    controller.zoomReset(nil)
                case "makeAlias":
                    controller.makeAlias(nil)
                case "makeSymbolicLink":
                    controller.makeSymbolicLink(nil)
                case "makeAliasInOtherPane":
                    controller.makeAliasInOtherPane(nil)
                case "makeSymbolicLinkInOtherPane":
                    controller.makeSymbolicLinkInOtherPane(nil)
                case "undo":
                    controller.undo(nil)
                case "showOriginal":
                    pane.perform(.showOriginal, on: nil)
                case "swapPanes":
                    controller.swapPanes()
                case "cycleFlatView":
                    return NSApp.sendAction(#selector(FileCommandActions.cycleFlatView(_:)), to: controller, from: nil)
                default:
                    return false
                }
                return true
            }
            define("action", action)

            let setFlatView: @convention(block) (String, JSValue?) -> Bool = { raw, sideValue in
                guard let mode = FlatView(rawValue: raw) else { return false }
                let side = sideValue?.isString == true ? sideValue!.toString() : nil
                resolvePane(side).setFlatView(mode)
                return true
            }
            define("setFlatView", setFlatView)

            let saveFilter: @convention(block) (String) -> Void = { name in
                controller.activePaneRef.saveFilter(named: name)
            }
            define("saveFilter", saveFilter)

            let removeSavedFilter: @convention(block) (String) -> Void = { name in
                var saved = Preferences.shared.savedFilters
                saved[name] = nil
                Preferences.shared.savedFilters = saved
            }
            define("removeSavedFilter", removeSavedFilter)

            let selectExpression: @convention(block) (String) -> Void = { expr in
                controller.activePaneRef.selectMatching(expression: expr)
            }
            define("selectExpression", selectExpression)

            let getPref: @convention(block) (String) -> Any = { key in
                switch key {
                case "displayZoom": return Preferences.shared.displayZoom
                default: return NSNull()
                }
            }
            define("getPref", getPref)

            let menuKey: @convention(block) (String) -> Any = { selectorName in
                if NSApp.mainMenu == nil { AppMenu.install() }
                let target = NSSelectorFromString(selectorName)
                func search(_ menu: NSMenu) -> NSMenuItem? {
                    for item in menu.items {
                        if item.action == target { return item }
                        if let sub = item.submenu, let found = search(sub) { return found }
                    }
                    return nil
                }
                guard let item = NSApp.mainMenu.flatMap(search) else { return NSNull() }
                let flags = item.keyEquivalentModifierMask
                var mods: [String] = []
                if flags.contains(.control) { mods.append("control") }
                if flags.contains(.option) { mods.append("option") }
                if flags.contains(.shift) { mods.append("shift") }
                if flags.contains(.command) { mods.append("command") }
                return ["key": item.keyEquivalent, "modifiers": mods]
            }
            define("menuKey", menuKey)

            let detailsMetrics: @convention(block) (JSValue?) -> [String: Any] = { nameValue in
                let details = controller.activePaneRef.detailsView!
                let name = nameValue?.isString == true ? nameValue!.toString()! : ""
                let fontSize = name.isEmpty ? 0.0
                    : Double(details.labelAppearance(named: name)?.cell.nameFontForTesting?.pointSize ?? 0)
                return [
                    "rowHeight": Double(details.rowHeightForTesting),
                    "fontSize": fontSize,
                ]
            }
            define("detailsMetrics", detailsMetrics)

            let fileInfo: @convention(block) (String) -> [String: Any] = { path in
                let url = URL(fileURLWithPath: path)
                let isAlias = (try? url.resourceValues(forKeys: [.isAliasFileKey]))?.isAliasFile == true
                let target = (try? FileManager.default.destinationOfSymbolicLink(atPath: path))
                    .map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path }
                return [
                    "isAlias": isAlias,
                    "symlinkTarget": target ?? NSNull(),
                    "realPath": url.resolvingSymlinksInPath().path,
                ]
            }
            define("fileInfo", fileInfo)

            let setPref: @convention(block) (String, JSValue?) -> Bool = { key, value in
                switch key {
                case "checkboxModeExit":
                    guard let raw = value?.toString(),
                          let mode = CheckboxModeExit(rawValue: raw) else { return false }
                    Preferences.shared.checkboxModeExit = mode
                    return true
                default:
                    return false
                }
            }
            define("setPref", setPref)

            let probeCheckboxButton: @convention(block) () -> [String: Any] = {
                let probe = CheckboxActionProbe()
                let button = NSButton(checkboxWithTitle: "", target: probe,
                                      action: #selector(CheckboxActionProbe.fire(_:)))
                button.performClick(nil)
                return ["checked": button.state == .on, "fired": probe.fired]
            }
            define("probeCheckboxButton", probeCheckboxButton)
        }
    }
}
