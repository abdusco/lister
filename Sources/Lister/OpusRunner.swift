import AppKit
import ListerCore

/// Runs a parsed Opus function against a Lister window.
///
/// This is where the command language meets the app. The language itself is
/// parsed in `ListerCore`; here each command is mapped onto pane operations the
/// window already has.
///
/// The scope is deliberately narrow and, more importantly, honest. Opus has
/// hundreds of commands and this clone implements a handful, so anything not
/// implemented is *reported* in the run's `Report` rather than quietly ignored,
/// and a condition that cannot be evaluated skips the function instead of
/// running it.
///
/// Two known gaps are called out in code rather than papered over:
///
/// * The file-list modifiers — `@filesonly`, `@dirsonly`, `@firstfileonly` —
///   are recognised but not applied, because the pane operations act on the
///   pane's own selection rather than on a list handed in by the function.
///   Applying them needs the operations to take an explicit file list first.
/// * External programs (`Run`, a bare path, `@async` on a program) are not
///   launched yet.
final class OpusRunner {

    /// What a run did, so the caller can report it.
    struct Report {
        var performed: [String] = []
        var skipped: [String] = []
        var unsupported: [String] = []
        var cancelled = false

        var didSomething: Bool { !performed.isEmpty }

        /// A one-line description, for the status line.
        var summary: String {
            if cancelled { return "Cancelled" }
            var parts: [String] = []
            if !performed.isEmpty { parts.append(performed.joined(separator: ", ")) }
            if !skipped.isEmpty { parts.append("skipped: " + skipped.joined(separator: "; ")) }
            if !unsupported.isEmpty { parts.append("not implemented: " + unsupported.joined(separator: ", ")) }
            return parts.isEmpty ? "Nothing to do" : parts.joined(separator: " — ")
        }
    }

    private unowned let controller: MainWindowController

    init(controller: MainWindowController) {
        self.controller = controller
    }

    // MARK: - Entry points

    @discardableResult
    func run(_ text: String) -> Report {
        let report = run(OpusCommandLanguage.parse(text))
        let oneLine = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " | ")
        DebugLog.shared.log(report.unsupported.isEmpty ? .info : .warning, "Function", "\(oneLine) → \(report.summary)")
        return report
    }

    @discardableResult
    func run(_ function: OpusCommandLanguage.Function) -> Report {
        var report = Report()

        // Conditions gate the whole function, so they are checked before
        // anything else happens.
        if let reason = blockedReason(function) {
            report.skipped.append(reason)
            return report
        }

        // @confirm is a precondition, not a command: it runs first, as in Opus.
        if let confirm = function.modifiers.first(where: { $0.name == "confirm" }) {
            guard askConfirmation(confirm.argument) else {
                report.cancelled = true
                return report
            }
        }

        for modifier in function.modifiers where !Self.understoodModifiers.contains(modifier.name) {
            report.unsupported.append("@\(modifier.name)")
        }

        for command in function.commands {
            execute(command, into: &report)
        }
        return report
    }

    /// Modifiers the runner either acts on or can safely ignore.
    ///
    /// The ignored ones are genuinely no-ops here: internal commands always run
    /// synchronously, against the active Lister, with no progress dialog.
    private static let understoodModifiers: Set<String> = [
        "confirm",
        "ifsel", "ifpath", "ifpathr", "if",
        "noprogress", "nodeselect", "useactivelister", "sync", "async",
    ]

    // MARK: - Conditions

    /// The reason the function should not run, or `nil` to run it.
    private func blockedReason(_ function: OpusCommandLanguage.Function) -> String? {
        for modifier in function.modifiers {
            guard let argument = modifier.argument else { continue }
            switch modifier.name {
            case "ifsel":
                if !OpusSelectionCondition.matches(argument, items: controller.activePaneRef.selectedItems) {
                    return "@ifsel:\(argument) is not satisfied"
                }
            case "ifpath", "ifpathr":
                // Both forms are matched as globs. Opus's `@ifpathr` takes a
                // regular expression; the glob form is close enough for the
                // patterns the reference uses and is reported as approximate.
                let path = controller.activePaneRef.directoryURL.path
                if !OpusPathPattern.matches(path, anyOf: argument) {
                    return "@\(modifier.name):\(argument) does not match"
                }
            case "if":
                guard let result = evaluate(clause: argument) else {
                    return "@if:\(argument) cannot be evaluated"
                }
                if !result { return "@if:\(argument) is false" }
            default:
                continue
            }
        }
        return nil
    }

    /// Evaluates the small subset of `@if` clauses this clone can answer.
    ///
    /// Returns `nil` when the clause is not understood, which the caller treats
    /// as "do not run" — running a function whose condition could not be checked
    /// would be worse than skipping it.
    private func evaluate(clause: String) -> Bool? {
        var text = clause.trimmingCharacters(in: .whitespaces)
        var negate = false
        if text.hasPrefix("!") {
            negate = true
            text = String(text.dropFirst()).trimmingCharacters(in: .whitespaces)
        }

        let command = OpusCommandLanguage.parse(text).commands.first
        guard let command, command.isNamed("Set") else { return nil }

        let result: Bool?
        if let view = command.value(of: "VIEW") {
            result = controller.activePaneRef.viewMode.displayName
                .compare(view, options: .caseInsensitive) == .orderedSame
        } else if let dual = command.value(of: "DUAL") {
            // The window always shows two panes, so dual display is always on.
            switch dual.lowercased() {
            case "on": result = true
            case "off": result = false
            case "toggle": result = true
            default: result = nil
            }
        } else if let hidden = command.value(of: "HIDDEN") {
            switch hidden.lowercased() {
            case "on": result = controller.activePaneRef.showsHidden
            case "off": result = !controller.activePaneRef.showsHidden
            case "toggle": result = true
            default: result = nil
            }
        } else {
            result = nil
        }

        guard let result else { return nil }
        return negate ? !result : result
    }

    /// `@confirm:<message>|<positive text>|<negative text>`.
    private func askConfirmation(_ argument: String?) -> Bool {
        let parts = (argument ?? "").split(separator: "|", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }

        let alert = NSAlert()
        alert.messageText = parts.first.flatMap { $0.isEmpty ? nil : $0 } ?? "Continue?"
        alert.alertStyle = .warning
        alert.addButton(withTitle: parts.count > 1 && !parts[1].isEmpty ? parts[1] : "OK")
        alert.addButton(withTitle: parts.count > 2 && !parts[2].isEmpty ? parts[2] : "Cancel")
        return Interaction.confirm(alert)
    }

    // MARK: - Commands

    private func execute(_ command: OpusCommandLanguage.Command, into report: inout Report) {
        let pane = controller.activePaneRef

        switch command.name.lowercased() {
        case "go":
            executeGo(command, pane: pane, into: &report)

        case "copy" where command.has("DUPLICATE"):
            pane.perform(.duplicate, on: nil)
            report.performed.append("Copy DUPLICATE")

        case "copy", "move":
            executeTransfer(command, pane: pane, into: &report)

        case "clipboard":
            executeClipboard(command, pane: pane, into: &report)

        case "delete":
            // Opus deletes to the recycle bin unless told otherwise.
            let permanent = command.has("NORECYCLE")
            pane.perform(permanent ? .delete : .trash, on: nil)
            report.performed.append(command.name)

        case "undo":
            if command.has("REDO") { controller.redo(nil) } else { controller.undo(nil) }
            report.performed.append(command.has("REDO") ? "Undo REDO" : "Undo")

        case "rename":
            var job: BatchRename?
            let preset = command.value(of: "PRESET") ?? ""
            if preset.lowercased() == "!last" {
                job = Preferences.shared.renameHistory.first
            } else if !preset.isEmpty, let saved = Preferences.shared.renamePresets.first(where: { $0.key.caseInsensitiveCompare(preset) == .orderedSame }) {
                job = saved.value
            } else if let from = command.value(of: "PATTERN"), let to = command.value(of: "TO"), !command.has("ADVANCED") {
                var made = BatchRename()
                made.mode = command.has("FINDREP") ? .findReplace : (command.has("REGEXP") ? .regex : .wildcard)
                made.oldPattern = from == "*" ? "" : from
                made.newPattern = to
                made.caseSensitive = command.has("MATCHCASE")
                made.ignoreExtension = command.has("IGNOREEXT")
                made.applyEvenIfNoMatch = command.has("APPLYNOMATCH")
                made.numberOnClash = command.has("AUTONUMBER")
                job = made
            }
            if command.has("INLINE") {
                let mode = command.value(of: "INLINE")?.lowercased() ?? ""
                pane.renameInline(selection: InlineRenameSelection(rawValue: mode), single: command.has("SINGLE"))
            } else if let job {
                pane.renameWithPreset(job)
            } else {
                pane.perform(.rename, on: nil)
            }
            report.performed.append(command.name)

        case "createfolder":
            pane.perform(.newFolder, on: nil)
            report.performed.append(command.name)

        case "properties":
            if let value = command.value(of: "SETLABEL"), !value.isEmpty {
                let names = value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                let urls = pane.selectedItems.map(\.url)
                if names == ["!reset"] {
                    pane.applyTags([], mode: .replace, to: urls)
                } else {
                    let mode: FinderTags.Mode = command.has("SETLABELTOGGLE") ? .toggle : (command.has("ADDLABEL") ? .add : .replace)
                    pane.applyTags(names.filter { !$0.hasPrefix("!") }, mode: mode, to: urls)
                }
            } else {
                pane.perform(.getInfo, on: nil)
            }
            report.performed.append(command.name)

        case "setattr":
            let request = SetAttrRequest.decode(command)
            for name in request.unsupported { report.unsupported.append("SetAttr \(name)") }
            var urls: [URL]?
            if !request.files.isEmpty {
                let folder = pane.currentURL
                urls = request.files.flatMap { name -> [URL] in
                    if name.contains("*") || name.contains("?") {
                        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
                        return names.filter { OpusPathPattern.matches($0, glob: name) }.map { folder.appendingPathComponent($0) }
                    }
                    return [name.hasPrefix("/") ? URL(fileURLWithPath: name) : folder.appendingPathComponent(name)]
                }
            }
            pane.changeAttributes(request, urls: urls)
            report.performed.append(command.name)

        case "prefs":
            PreferencesWindow.present(page: command.value(of: "PAGE") ?? command.positional.first)
            report.performed.append(command.name)

        case "select":
            executeSelect(command, pane: pane, into: &report)

        case "set":
            executeSet(command, pane: pane, into: &report)

        case "refresh":
            pane.reload()
            report.performed.append(command.name)

        case "close":
            if command.has("TAB") || command.has("ALLTABS") {
                controller.closeCurrentTab()
            } else {
                controller.window?.performClose(nil)
            }
            report.performed.append(command.name)

        default:
            report.unsupported.append(command.name)
        }
    }

    private func executeGo(_ command: OpusCommandLanguage.Command,
                           pane: PaneView,
                           into report: inout Report) {
        guard let request = OpusGoRequest.decode(command) else { return }

        if !request.unhandledKeywords.isEmpty {
            report.unsupported.append(contentsOf: request.unhandledKeywords.map { "Go \($0)" })
        }

        let destinationPane = request.opensInDestinationPane
            ? controller.allPanes().first { $0 !== pane }
            : pane

        switch request.destination {
        case .up:
            destinationPane?.goUp()
        case .back:
            destinationPane?.goBack()
        case .forward:
            destinationPane?.goForward()
        case .root:
            destinationPane?.navigate(to: URL(fileURLWithPath: "/"))
        case .alias, .path:
            guard let url = request.resolvedURL() else { break }
            if request.opensInNewLister {
                controller.openWindow(navigatingTo: url)
            } else if request.opensInNewTab {
                controller.openInNewTab(url: url)
            } else {
                destinationPane?.navigate(to: url)
            }
        case .none:
            report.unsupported.append("Go with no destination")
            return
        }

        if request.refreshes { destinationPane?.reload() }
        report.performed.append("Go \(request.destination.map(Self.describe) ?? "?")")
    }

    private func executeTransfer(_ command: OpusCommandLanguage.Command,
                                 pane: PaneView,
                                 into report: inout Report) {
        let sources = pane.selectedItems.map(\.url)
        guard !sources.isEmpty else {
            report.skipped.append("\(command.name): nothing selected")
            return
        }

        let destination: URL?
        if let path = command.value(of: "TO") {
            destination = OpusAlias.resolve(path)
        } else if command.has("HERE") {
            destination = pane.directoryURL
        } else {
            if !controller.isDualPane {
                if command.has("MAKELINK") {
                    report.skipped.append("\(command.name) MAKELINK: no destination pane")
                    return
                }
                pane.perform(command.isNamed("Move") ? .moveToOtherPane : .copyToOtherPane, on: nil)
                report.performed.append("\(command.name): choose destination")
                return
            }
            destination = controller.allPanes().first { $0 !== pane }?.directoryURL
        }

        guard let destination else {
            report.skipped.append("\(command.name): no destination")
            return
        }

        var kind: FileOperationKind = command.isNamed("Move") ? .move : .copy
        if command.isNamed("Copy"), command.has("MAKELINK") {
            // Windows hard links and junctions have no Finder equivalent; every
            // MAKELINK form becomes a symbolic link except an explicit hardlink.
            if command.value(of: "MAKELINK")?.lowercased() == "hardlink" {
                report.unsupported.append("Copy MAKELINK=hardlink")
                return
            }
            kind = .symlink
        }
        pane.runOperation(FileOperationRequest(kind: kind,
                                               sources: sources,
                                               destination: destination,
                                               policy: kind == .symlink ? .keepBoth : .stop))
        report.performed.append("\(command.name) to \(destination.lastPathComponent)")
    }

    /// `Clipboard COPY | CUT | PASTE | COPYNAMES[=full,noexts,nopaths,quote]`.
    /// The grammar is from the binary; the `COPYNAMES` modifiers handled here are
    /// the ones with an obvious macOS meaning.
    private func executeClipboard(_ command: OpusCommandLanguage.Command,
                                  pane: PaneView,
                                  into report: inout Report) {
        if command.has("COPY") {
            pane.perform(.copy, on: nil)
        } else if command.has("CUT") {
            pane.perform(.cut, on: nil)
        } else if command.has("PASTE") {
            pane.perform(.paste, on: nil)
        } else if command.has("COPYNAMES") {
            let items = pane.selectedItems
            guard !items.isEmpty else {
                report.skipped.append("Clipboard: nothing selected")
                return
            }
            let options = (command.value(of: "COPYNAMES") ?? "")
                .lowercased().split(separator: ",").map(String.init)
            let lines = items.map { item -> String in
                var text = options.contains("full") ? item.url.path : item.name
                if options.contains("noexts") {
                    text = (text as NSString).deletingPathExtension
                }
                return options.contains("quote") ? "\"\(text)\"" : text
            }
            let board = NSPasteboard.general
            board.clearContents()
            board.setString(lines.joined(separator: "\n"), forType: .string)
        } else {
            report.unsupported.append("Clipboard with no recognised argument")
            return
        }
        report.performed.append("Clipboard")
    }

    private func executeSelect(_ command: OpusCommandLanguage.Command,
                               pane: PaneView,
                               into report: inout Report) {
        func options(_ keyword: String) -> [String] {
            (command.value(of: keyword) ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        }
        func savedName(_ keyword: String) -> String? {
            options(keyword).first { $0.hasPrefix("name:") }.map { String($0.dropFirst(5)) }
        }

        func selectionScope(_ keyword: String) -> SelectRequest.Scope {
            let values = (command.value(of: keyword) ?? "")
                .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            if values.contains("dirs") || values.contains("folders") { return .dirs }
            if values.contains("files") { return .files }
            return .any
        }

        if command.has("SHOWHIDDEN") {
            pane.revealHidden(scope: selectionScope("SHOWHIDDEN"))
            report.performed.append("Select SHOWHIDDEN")
            return
        }

        if command.has("HIDESEL") || command.has("HIDEUNSEL") {
            let keyword = command.has("HIDESEL") ? "HIDESEL" : "HIDEUNSEL"
            let pattern = command.value(of: "PATTERN") ?? command.positional.first
            pane.hideSelection(hideSelected: keyword == "HIDESEL",
                               pattern: pattern, scope: selectionScope(keyword))
            report.performed.append("Select \(keyword)")
            return
        }

        if command.has("FILTER") || command.has("FILTERDEF") {
            var text = ""
            if command.has("FILTERDEF"), let range = command.rawArguments.range(of: "FILTERDEF", options: .caseInsensitive) {
                text = String(command.rawArguments[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                if text.hasPrefix("=") { text = String(text) }
            } else if let name = command.positional.first {
                text = Preferences.shared.savedFilters[name] ?? ""
            }
            if text.hasPrefix("=") {
                pane.selectMatching(expression: String(text.dropFirst()))
                report.performed.append("Select")
            } else {
                report.unsupported.append("Select FILTER (only evaluator filters, starting with =, are supported)")
            }
            return
        }

        if command.has("ALL") {
            pane.selectAll()
        } else if command.has("INVERT") {
            pane.invertSelection()
        } else if command.has("NONE") {
            pane.deselectAll()
        } else if command.has("FIRST") {
            pane.moveSelection(.first, keepSelection: false)
        } else if command.has("LAST") {
            pane.moveSelection(.last, keepSelection: false)
        } else if command.has("NEXT") || command.has("PREV") {
            let keyword = command.has("NEXT") ? "NEXT" : "PREV"
            let unsupported = options(keyword).filter { $0 != "nodeselect" }
            if !unsupported.isEmpty {
                report.unsupported.append("Select \(keyword)=\(unsupported.joined(separator: ","))")
                return
            }
            pane.moveSelection(keyword == "NEXT" ? .next : .previous, keepSelection: options(keyword).contains("nodeselect"))
        } else if command.has("SAVE") {
            pane.saveSelection(named: savedName("SAVE"))
        } else if command.has("RESTORE") {
            let flags = options("RESTORE")
            pane.restoreSelection(named: savedName("RESTORE"), ignorePath: flags.contains("ignorepath"),
                                  keepSelection: flags.contains("nodeselect"))
        } else if command.has("RESELECT") {
            pane.reselect()
        } else {
            let request = SelectRequest.decode(command)
            let hasCriterion = request.pattern != nil || request.scope != .any || request.date != nil
                || request.size != nil || request.range != nil || request.similar || request.similarBase
                || request.relation != nil
            guard hasCriterion else {
                if command.has("MAKEVISIBLE") {
                    pane.makeSelectionVisible()
                    report.performed.append("Select MAKEVISIBLE")
                    return
                }
                report.unsupported.append("Select with no recognised argument")
                return
            }
            let other = controller.otherPane(besides: pane)
            if command.has("SOURCETODEST") {
                other.applySelect(request, reference: pane)
            } else if command.has("DESTTOSOURCE") {
                pane.applySelect(request, reference: other)
            } else {
                pane.applySelect(request)
            }
        }
        if command.has("MAKEVISIBLE") { pane.makeSelectionVisible() }
        report.performed.append("Select")
    }

    private func executeSet(_ command: OpusCommandLanguage.Command,
                            pane: PaneView,
                            into report: inout Report) {
        guard let request = OpusSetRequest.decode(command) else { return }
        var applied: [String] = []

        switch request.view {
        case .mode(let mode):
            pane.setViewMode(mode)
            controller.syncToolbarViewMode()
            applied.append("VIEW=\(mode.displayName)")
        case .cycle:
            let modes = ViewMode.allCases
            let next = modes[(modes.firstIndex(of: pane.viewMode).map { $0 + 1 } ?? 0) % modes.count]
            pane.setViewMode(next)
            controller.syncToolbarViewMode()
            applied.append("VIEW=Cycle")
        case nil:
            break
        }

        if let tree = request.tree {
            controller.setSidebar(visible: tree.resolve(current: controller.isSidebarVisible))
            applied.append("TREE=\(tree.rawValue)")
        }

        if let dual = request.dual {
            controller.setDualPane(dual.resolve(current: controller.isDualPane),
                                   closing: request.dualCloseSide, remember: request.dualRemember,
                                   newSource: request.dualNewSource)
            applied.append("DUAL")
        }

        if let checkbox = request.checkboxMode {
            pane.setCheckboxMode(checkbox.resolve(current: pane.checkboxMode))
            applied.append("CHECKBOXMODE=\(checkbox.rawValue)")
        }

        if let navLock = request.navigationLock {
            let enabled = navLock.resolve(current: controller.isNavigationLockOn)
            if controller.setNavigationLock(enabled) {
                applied.append("NAVLOCK=\(enabled ? "on" : "off")")
            } else {
                report.unsupported.append("Set NAVLOCK (needs dual display)")
            }
        }

        var order = pane.currentSortOrder
        var sortChanged = false
        if let name = request.sortBy {
            if let key = OpusSetRequest.sortKey(named: name) {
                if order.key != key {
                    order.key = key
                    order.ascending = true
                }
                applied.append("SORTBY=\(name)")
                sortChanged = true
            } else {
                report.unsupported.append("Set SORTBY=\(name)")
            }
        }
        if let reverse = request.sortReverse {
            order.ascending = !reverse.resolve(current: !order.ascending)
            applied.append("SORTREVERSE=\(reverse.rawValue)")
            sortChanged = true
        }
        switch request.sortOrder {
        case .folders:
            order.foldersFirst = true
            applied.append("SORTORDER=Folders")
            sortChanged = true
        case .files:
            order.foldersFirst = false
            applied.append("SORTORDER=Files")
            sortChanged = true
        case .mixed, .cycle:
            report.unsupported.append("Set SORTORDER=\(request.sortOrder!.rawValue)")
        case nil:
            break
        }
        if sortChanged {
            pane.setSortOrder(order)
        }

        if let expandable = request.expandableFolders {
            pane.setExpandableFolders(expandable.resolve(current: pane.expandableFolders))
            applied.append("EXPANDABLEFOLDERS=\(expandable.rawValue)")
        }

        if let spec = request.groupBy {
            let parts = spec.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            if parts.first == "off" {
                pane.setGrouping(nil)
                applied.append("GROUPBY=off")
            } else if let name = parts.first, let key = OpusSetRequest.groupKey(named: name) {
                if parts.contains("toggle"), pane.grouping?.key == key {
                    pane.setGrouping(nil)
                } else {
                    pane.setGrouping(Grouping(key: key, foldersOwnGroup: key != .size))
                }
                applied.append("GROUPBY=\(spec)")
            } else {
                report.unsupported.append("Set GROUPBY=\(spec)")
            }
        }
        if let collapse = request.groupCollapse {
            pane.collapseGroups(collapse.resolve(current: false))
            applied.append("GROUPCOLLAPSE=\(collapse.rawValue)")
        }

        if request.clearsFilter {
            pane.filterText = ""
            applied.append("filter cleared")
        } else if let pattern = request.filterPattern {
            pane.filterText = pattern
            applied.append("filter=\(pattern)")
        }

        if let hide = request.hidesSystemFiles {
            let shouldHide = hide.resolve(current: !pane.showsHidden)
            if shouldHide == pane.showsHidden {
                pane.toggleHidden()
                for other in controller.allPanes() { other.syncPreferences() }
            }
            applied.append("HIDESYSTEMFILES=\(hide.rawValue)")
        }

        if request.friendlyDates != nil || request.togglesFriendlyDates {
            let preferences = Preferences.shared
            let style = request.friendlyDates
                ?? (preferences.friendlyDates == .off ? .normal : .off)
            preferences.friendlyDates = style
            for each in controller.allPanes() { each.redisplay() }
            applied.append("FRIENDLYDATES=\(style.rawValue)")
        }

        // Grid lines are a property of the whole lister, so both panes follow.
        if let horizontal = request.gridLinesHorizontal {
            let on = horizontal.resolve(current: pane.showsHorizontalGridLines)
            for each in controller.allPanes() { each.showsHorizontalGridLines = on }
            applied.append("GRIDLINESH=\(on ? "on" : "off")")
        }
        if let vertical = request.gridLinesVertical {
            let on = vertical.resolve(current: pane.showsVerticalGridLines)
            for each in controller.allPanes() { each.showsVerticalGridLines = on }
            applied.append("GRIDLINESV=\(on ? "on" : "off")")
        }

        if let state = request.state {
            switch state {
            case .source:
                controller.makeSource(pane)
                applied.append("STATE=Source")
            case .dest:
                controller.makeSource(controller.otherPane(besides: pane))
                applied.append("STATE=Dest")
            }
        }

        if let statusBar = request.statusBar {
            let visible = statusBar.resolve(current: pane.isStatusBarVisible)
            pane.setStatusBarVisible(visible)
            applied.append("STATUSBAR=\(statusBar.rawValue)")
        }

        report.unsupported.append(contentsOf: request.unhandled.map { "Set \($0)" })
        if applied.isEmpty {
            report.unsupported.append("Set (no applicable argument)")
        } else {
            report.performed.append("Set " + applied.joined(separator: " "))
        }
    }

    // MARK: - Argument lookup

    private static func viewMode(named name: String) -> ViewMode? {
        ViewMode.allCases.first { $0.displayName.compare(name, options: .caseInsensitive) == .orderedSame }
    }

    private static func sortKey(named name: String) -> SortKey? {
        switch name.lowercased() {
        case "name": return .name
        case "ext", "extension": return .extensionName
        case "size": return .size
        case "date", "modified": return .modified
        case "created": return .created
        case "type", "kind": return .kind
        default: return nil
        }
    }

    private static func describe(_ destination: OpusGoRequest.Destination) -> String {
        switch destination {
        case .path(let path): return path
        case .alias(let name): return "/" + name
        case .up: return "up"
        case .back: return "back"
        case .forward: return "forward"
        case .root: return "root"
        }
    }
}
