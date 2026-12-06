import AppKit
import JavaScriptCore
import ListerCore

/// Runs JavaScript against a Lister window.
///
/// The scripting API is the primary way to automate Lister; the Opus command
/// language is reachable from it through `lister.opus(...)`. Swift exposes a
/// small set of native functions on `__native`, and `ScriptPrelude.source`
/// builds the public object model (`lister`, panes, `fs`, `ui`) on top of them,
/// so the shape of the API lives in one readable place.
///
/// Everything runs on the main thread. Work that finishes later — navigation,
/// file operations, waits — returns a promise.
final class ScriptEngine {

    /// What a finished run produced.
    struct Outcome {
        var value: String?
        var error: String?
        var timedOut = false
    }

    /// Longest a script may run without yielding before it is stopped.
    static var executionLimit: TimeInterval = 10

    private let controllerProvider: () -> MainWindowController?
    private var controller: MainWindowController? { controllerProvider() }
    private let context: JSContext
    private var lastException: String?

    var name: String { context.name ?? "" }
    var isInspectable: Bool {
        if #available(macOS 13.3, *) { return context.isInspectable }
        return false
    }

    /// Lines written with `console.log`, for the console view.
    var onLog: ((String) -> Void)?
    /// Called for `lister.commands.register`; scripts outside the library cannot register.
    var onRegister: ((ScriptCommandDefinition) -> Void)?
    /// Called for `lister.columns.add`; like commands, only library scripts can add columns.
    var onAddColumn: ((ScriptColumnDefinition) -> Void)?
    /// Called for `lister.toolbar.on`; toolbar actions also come from library scripts only.
    var onAddToolbar: ((ScriptToolbarDefinition) -> Void)?

    /// The prelude's event dispatcher, `(name, payload) => void`.
    private var dispatcher: JSValue?
    /// Event names with at least one listener; nothing is sent for the rest.
    private var listening: Set<String> = []
    /// Events being delivered, so a listener that causes the same event does not recurse.
    private var emitting: Set<String> = []
    private var selectionChanges: Set<Int> = []
    private var observers: [(center: NotificationCenter, token: NSObjectProtocol)] = []
    /// Open `lister.ui.progress` panels, closed with the engine.
    private var progresses: [Int: ScriptProgress] = [:]
    private var nextProgressID = 0

    deinit {
        observers.forEach { $0.center.removeObserver($0.token) }
        progresses.values.forEach { $0.close() }
    }

    /// Open progress panels, for self-tests.
    var openProgress: [ScriptProgress] { Array(progresses.values) }

    convenience init(controller: MainWindowController, name: String = "Lister") {
        self.init(name: name) { [weak controller] in controller }
    }

    /// `controller` is asked each time a script touches the window, so a
    /// long-lived engine follows whichever window is current. `name` is how
    /// the context is listed in Safari's Develop menu.
    init(name: String = "Lister", controller: @escaping () -> MainWindowController?) {
        controllerProvider = controller
        context = JSContext()
        context.name = name
        context.exceptionHandler = { [weak self] _, exception in
            self?.lastException = Self.describe(exception)
        }
        if Preferences.shared.scriptDebugging {
            // Paused at a breakpoint would count as running, so the watchdog stays off.
            if #available(macOS 13.3, *) { context.isInspectable = true }
        } else {
            Self.applyExecutionLimit(to: context)
        }
        installNative()
        context.evaluateScript(ScriptPrelude.source, withSourceURL: URL(string: "lister://prelude.js"))
        if let error = lastException {
            DebugLog.shared.error("Script", "prelude failed: \(error)")
        }
        observeEvents()
        Self.live.removeAll { $0.engine == nil }
        Self.live.append(WeakEngine(engine: self))
    }

    // MARK: - Events

    private struct WeakEngine { weak var engine: ScriptEngine? }
    private static var live: [WeakEngine] = []

    /// Sends an event to every script that listens for it.
    static func emitToAll(_ name: String, _ payload: [String: Any] = [:]) {
        for engine in live.compactMap(\.engine) { engine.emit(name, payload) }
    }

    /// Lets `beforeFileOperation` listeners cancel or change a file operation
    /// before it is queued. Returns nil when a listener cancelled it.
    static func beforeFileOperation(_ request: FileOperationRequest) -> FileOperationRequest? {
        var request = request
        for engine in live.compactMap(\.engine) where engine.listening.contains("beforeFileOperation") {
            let payload: [String: Any] = [
                "kind": request.kind.rawValue,
                "sources": request.sources.map(Self.text(of:)),
                "destination": request.destination.map(Self.text(of:)) ?? NSNull(),
                "onConflict": request.policy == .stop ? "ask" : request.policy.rawValue,
            ]
            guard let answer = engine.emit("beforeFileOperation", payload), answer.isObject else { continue }
            if answer.objectForKeyedSubscript("cancel")?.toBool() == true { return nil }
            let base = request.sources.first?.deletingLastPathComponent() ?? FileManager.default.homeDirectoryForCurrentUser
            if let sources = answer.objectForKeyedSubscript("sources")?.toArray() as? [String] {
                request.sources = sources.map { resolve($0, relativeTo: base) }
            }
            if let destination = answer.objectForKeyedSubscript("destination"), destination.isString {
                request.destination = resolve(destination.toString(), relativeTo: base)
            }
            if let conflict = answer.objectForKeyedSubscript("onConflict")?.optionalString {
                request.policy = conflict == "ask" ? .stop : (ConflictPolicy(rawValue: conflict) ?? request.policy)
            }
            if request.sources.isEmpty { return nil }
        }
        return request
    }

    private static func text(of url: URL) -> String { url.isFileURL ? url.path : url.absoluteString }

    private func observeEvents() {
        func observe(_ name: Notification.Name, in center: NotificationCenter = .default,
                     _ handler: @escaping (ScriptEngine, Notification) -> Void) {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    handler(self, note)
                }
            }
            observers.append((center, token))
        }
        observe(.paneDidShowFolder) { engine, note in
            guard let pane = note.object as? PaneView, let index = engine.index(of: pane) else { return }
            engine.emit("navigate", ["pane": index, "path": pane.directoryURL.path])
        }
        observe(.paneDidActivate) { engine, note in
            guard let pane = note.object as? PaneView, let index = engine.index(of: pane) else { return }
            engine.emit("activate", ["pane": index])
        }
        observe(.paneSelectionChanged) { engine, note in
            guard engine.listening.contains("selectionChange") else { return }
            guard let view = note.object as? NSView,
                  let index = engine.actions?.panes.firstIndex(where: { view.isDescendant(of: $0.view) }) else { return }
            // A table posts once per row while a selection is built; send one event.
            let first = engine.selectionChanges.isEmpty
            engine.selectionChanges.insert(index)
            guard first else { return }
            DispatchQueue.main.async { [weak engine] in
                guard let engine else { return }
                let changed = engine.selectionChanges.sorted()
                engine.selectionChanges = []
                for index in changed { engine.emit("selectionChange", ["pane": index]) }
            }
        }
        observe(.fileOperationFinished) { engine, note in
            guard let report = note.userInfo?[JobQueue.reportKey] as? FileOperationReport else { return }
            var payload = Self.describe(report: report)
            payload["kind"] = report.kind.rawValue
            engine.emit("fileOperation", payload)
        }
        observe(NSWorkspace.didMountNotification, in: NSWorkspace.shared.notificationCenter) { engine, note in
            guard engine.listening.contains("volumeMount"),
                  let url = note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL else { return }
            engine.emit("volumeMount", Self.describe(volume: url))
        }
        observe(NSWorkspace.didUnmountNotification, in: NSWorkspace.shared.notificationCenter) { engine, note in
            guard engine.listening.contains("volumeUnmount"),
                  let url = note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL else { return }
            // The volume's resource values are gone by now; its path and last
            // component still identify it.
            engine.emit("volumeUnmount", ["path": url.path, "name": url.lastPathComponent])
        }
        for (name, event) in [(Notification.Name.paneTabOpened, "tabOpen"), (.paneTabClosed, "tabClose")] {
            observe(name) { engine, note in
                guard let pane = note.object as? PaneView, let index = engine.index(of: pane) else { return }
                let url = note.userInfo?["url"] as? URL
                engine.emit(event, ["pane": index, "index": note.userInfo?["index"] as? Int ?? 0,
                                    "path": url.map(Self.text(of:)) ?? ""])
            }
        }
        for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification,
                     NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            observe(name) { engine, _ in
                guard engine.listening.contains("focusChange") else { return }
                // Key changes arrive in pairs; report the settled state once.
                DispatchQueue.main.async { [weak engine] in
                    guard let engine else { return }
                    let focused = NSApp.isActive && NSApp.keyWindow?.windowController is MainWindowController
                    guard focused != engine.lastFocused else { return }
                    engine.lastFocused = focused
                    engine.emit("focusChange", ["focused": focused])
                }
            }
        }
    }

    private var lastFocused: Bool?

    private func index(of pane: PaneView) -> Int? {
        actions?.panes.firstIndex { $0 === pane }
    }

    @discardableResult
    private func emit(_ name: String, _ payload: [String: Any]) -> JSValue? {
        guard listening.contains(name), !emitting.contains(name), let dispatcher else { return nil }
        emitting.insert(name)
        defer { emitting.remove(name) }
        return dispatcher.call(withArguments: [name, payload])
    }

    // MARK: - Running

    /// Runs source as the body of an async function, so top-level `await`
    /// works, and spins the run loop until it settles or `timeout` passes.
    /// A `sourceURL` (the script's file) is what Safari's inspector shows.
    func runToCompletion(_ source: String, name: String, sourceURL: URL? = nil, timeout: TimeInterval = 120) -> Outcome {
        lastException = nil
        // The wrapper shares the first line, so line numbers match the file.
        let wrapped = "(async () => {\(source)\n})()"
        guard let promise = context.evaluateScript(wrapped, withSourceURL: sourceURL ?? URL(string: "lister://\(name)")),
              lastException == nil else {
            return Outcome(error: lastException ?? "the script could not be started")
        }
        return settle(promise, timeout: timeout)
    }

    /// Runs a line typed into the console. The value of the last expression is
    /// shown, a promise is awaited, and code using `await` runs as an async body.
    func runInConsole(_ source: String, timeout: TimeInterval = 60) -> Outcome {
        lastException = nil
        let value = context.evaluateScript(source, withSourceURL: URL(string: "lister://console"))
        if let error = lastException {
            if error.hasPrefix("SyntaxError"), source.contains("await") { return runAsyncInConsole(source, timeout: timeout) }
            return Outcome(error: error)
        }
        guard let value else { return Outcome() }
        if value.isObject, value.objectForKeyedSubscript("then")?.isObject == true {
            return settle(value, timeout: timeout)
        }
        return Outcome(value: Self.display(value))
    }

    /// Code with `await` runs as an async body, which has no completion value,
    /// so the last statement is returned when it parses as an expression. A
    /// syntax error is raised before anything runs, so retrying is safe.
    private func runAsyncInConsole(_ source: String, timeout: TimeInterval) -> Outcome {
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ";")))
        let split = trimmed.lastIndex { $0 == ";" || $0 == "\n" } ?? trimmed.startIndex
        let head = trimmed[..<split]
        let tail = trimmed[split...].drop { $0 == ";" || $0 == "\n" }
        if !tail.isEmpty {
            let outcome = runToCompletion("\(head);\nreturn (\(tail))", name: "console", timeout: timeout)
            if !(outcome.error?.hasPrefix("SyntaxError") ?? false) { return outcome }
        }
        return runToCompletion(source, name: "console", timeout: timeout)
    }

    /// Calls a registered command or toolbar handler. A returned promise is not
    /// waited for; its outcome arrives in `finished`, as does a synchronous
    /// result or error.
    func invoke(_ function: JSValue, arguments: [Any] = [], finished: @escaping (String?) -> Void) {
        lastException = nil
        let result = function.call(withArguments: arguments)
        if let error = lastException {
            finished(error)
            return
        }
        guard let result, result.isObject, result.objectForKeyedSubscript("then")?.isObject == true else {
            finished(nil)
            return
        }
        let fulfilled: @convention(block) (JSValue?) -> Void = { _ in finished(nil) }
        let rejected: @convention(block) (JSValue?) -> Void = { reason in finished(reason.map(Self.describe) ?? "rejected") }
        result.invokeMethod("then", withArguments: [JSValue(object: fulfilled, in: context)!,
                                                    JSValue(object: rejected, in: context)!])
    }

    /// Asks a script column's value function about `item`. Returns the text
    /// when the function answers at once; a promise's answer goes to `later`.
    /// Failures are logged and show as an empty cell.
    func columnText(_ function: JSValue, for item: FileItem, later: @escaping (String) -> Void) -> String? {
        lastException = nil
        let result = function.call(withArguments: [Self.describe(item: item)])
        if let error = lastException {
            onLog?("column failed for \(item.name): \(error)")
            return ""
        }
        guard let result, result.isObject, result.objectForKeyedSubscript("then")?.isObject == true else {
            return result.flatMap { $0.isUndefined || $0.isNull ? nil : $0.toString() } ?? ""
        }
        let fulfilled: @convention(block) (JSValue?) -> Void = { value in
            later(value.flatMap { $0.isUndefined || $0.isNull ? nil : $0.toString() } ?? "")
        }
        let rejected: @convention(block) (JSValue?) -> Void = { [weak self] reason in
            self?.onLog?("column failed for \(item.name): \(reason.map(Self.describe) ?? "rejected")")
            later("")
        }
        result.invokeMethod("then", withArguments: [JSValue(object: fulfilled, in: context)!,
                                                    JSValue(object: rejected, in: context)!])
        return nil
    }

    private func settle(_ promise: JSValue, timeout: TimeInterval) -> Outcome {
        var outcome: Outcome?
        let fulfilled: @convention(block) (JSValue?) -> Void = { value in
            outcome = Outcome(value: value.flatMap(Self.display))
        }
        let rejected: @convention(block) (JSValue?) -> Void = { reason in
            outcome = Outcome(error: reason.map(Self.describe) ?? "rejected")
        }
        promise.invokeMethod("then", withArguments: [JSValue(object: fulfilled, in: context)!,
                                                     JSValue(object: rejected, in: context)!])
        let deadline = Date(timeIntervalSinceNow: timeout)
        while outcome == nil && Date() < deadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
        }
        return outcome ?? Outcome(error: "the script did not finish within \(Int(timeout)) seconds", timedOut: true)
    }

    // MARK: - Native functions

    private func installNative() {
        let native = JSValue(newObjectIn: context)!
        func define(_ name: String, _ block: Any) {
            native.setObject(block, forKeyedSubscript: name as NSString)
        }
        installPaneNatives(define)
        installInteractionNatives(define)
        installFileNatives(define)
        installRegistrationNatives(define)
        native.setObject(ProcessInfo.processInfo.environment, forKeyedSubscript: "env" as NSString)
        context.setObject(native, forKeyedSubscript: "__native" as NSString)
    }

    /// Exposes an extra global object to this context only (used by self-tests for `__test`).
    func installGlobal(_ name: String, configure: (JSContext, JSValue) -> Void) {
        let object = JSValue(newObjectIn: context)!
        configure(context, object)
        context.setObject(object, forKeyedSubscript: name as NSString)
    }

    /// Panes, tabs, selection, sorting and the file operations a script runs on them.
    private func installPaneNatives(_ define: (String, Any) -> Void) {
        define("activeIndex", { [weak self] () -> Int in
            guard let controller = self?.controller else { return 0 }
            return controller.allPanes().firstIndex { $0 === controller.activePaneRef } ?? 0
        } as @convention(block) () -> Int)

        define("isDual", { [weak self] () -> Bool in
            self?.controller?.isDualPane ?? false
        } as @convention(block) () -> Bool)

        define("path", { [weak self] (index: Int) -> String in
            self?.pane(index)?.directoryURL.path ?? ""
        } as @convention(block) (Int) -> String)

        define("items", { [weak self] (index: Int, selectedOnly: Bool) -> [[String: Any]] in
            guard let pane = self?.pane(index) else { return [] }
            return (selectedOnly ? pane.selectedItems : pane.allItems).map(Self.describe(item:))
        } as @convention(block) (Int, Bool) -> [[String: Any]])

        define("select", { [weak self] (index: Int, paths: [String]) in
            guard let actions = self?.actions, let pane = actions.pane(index) else { return }
            actions.select(pane, urls: paths.map { URL(fileURLWithPath: $0) })
        } as @convention(block) (Int, [String]) -> Void)

        define("selection", { [weak self] (index: Int, action: String) in
            guard let actions = self?.actions, let pane = actions.pane(index),
                  let selection = ListerActions.Selection(rawValue: action) else { return }
            actions.select(pane, selection)
        } as @convention(block) (Int, String) -> Void)

        define("go", { [weak self] (index: Int, path: String, placement: String) in
            guard let actions = self?.actions, let pane = actions.pane(index) else { return }
            let where_: ListerActions.Placement = placement == "tab" ? .newTab : (placement == "window" ? .newWindow : .pane)
            actions.go(pane, to: Self.resolve(path, relativeTo: pane.directoryURL), placement: where_)
        } as @convention(block) (Int, String, String) -> Void)

        define("tabs", { [weak self] (index: Int) -> [String: Any] in
            guard let actions = self?.actions, let pane = actions.pane(index) else { return ["paths": [String](), "selected": 0] }
            let tabs = actions.tabs(pane)
            return ["paths": tabs.urls.map { Self.text(of: $0) }, "selected": tabs.selected]
        } as @convention(block) (Int) -> [String: Any])

        define("activateTab", { [weak self] (index: Int, tab: Int) -> Bool in
            guard let actions = self?.actions, let pane = actions.pane(index) else { return false }
            return actions.activateTab(pane, index: tab)
        } as @convention(block) (Int, Int) -> Bool)

        define("closeTab", { [weak self] (index: Int, tab: Int) -> Bool in
            guard let actions = self?.actions, let pane = actions.pane(index) else { return false }
            return actions.closeTab(pane, index: tab)
        } as @convention(block) (Int, Int) -> Bool)

        define("step", { [weak self] (index: Int, action: String) in
            guard let actions = self?.actions, let pane = actions.pane(index) else { return }
            if action == "activate" {
                actions.activate(pane)
            } else if let step = ListerActions.Step(rawValue: action) {
                actions.step(pane, step)
            }
        } as @convention(block) (Int, String) -> Void)

        define("sort", { [weak self] (index: Int, key: JSValue?, ascending: JSValue?, foldersFirst: JSValue?) -> [String: Any] in
            guard let actions = self?.actions, let pane = actions.pane(index) else { return [:] }
            let flag = { (value: JSValue?) -> Bool? in value.flatMap { $0.isBoolean ? $0.toBool() : nil } }
            let named = key?.optionalString
            let sortKey = named.flatMap { SortKey(rawValue: $0) ?? OpusSetRequest.sortKey(named: $0) }
            if let named, sortKey == nil {
                self?.throwError("unknown sort key \(named)")
                return [:]
            }
            if sortKey != nil || flag(ascending) != nil || flag(foldersFirst) != nil {
                actions.setSort(pane, key: sortKey,
                                ascending: flag(ascending), foldersFirst: flag(foldersFirst))
            }
            let order = pane.currentSortOrder
            return ["key": order.key.rawValue, "ascending": order.ascending, "foldersFirst": order.foldersFirst]
        } as @convention(block) (Int, JSValue?, JSValue?, JSValue?) -> [String: Any])

        define("windowState", { [weak self] (name: String, value: JSValue?) -> Bool in
            guard let actions = self?.actions else { return false }
            let wanted = value.flatMap { $0.isBoolean ? $0.toBool() : nil }
            switch name {
            case "dual":
                if let wanted { actions.setDual(wanted) }
                return actions.controller.isDualPane
            case "tree":
                if let wanted { actions.setTree(wanted) }
                return actions.controller.isSidebarVisible
            case "hidden":
                if let wanted { actions.setShowsHidden(wanted) }
                return actions.activePane.showsHidden
            default:
                return false
            }
        } as @convention(block) (String, JSValue?) -> Bool)

        define("selectPattern", { [weak self] (index: Int, pattern: String, options: [String: Any]) in
            guard let actions = self?.actions, let pane = actions.pane(index) else { return }
            var request = SelectRequest()
            request.pattern = pattern
            request.regexp = options["regexp"] as? Bool ?? false
            request.caseSensitive = options["caseSensitive"] as? Bool ?? false
            request.deselect = options["deselect"] as? Bool ?? false
            switch options["only"] as? String {
            case "files": request.scope = .files
            case "folders", "dirs": request.scope = .dirs
            default: break
            }
            actions.select(pane, matching: request)
        } as @convention(block) (Int, String, [String: Any]) -> Void)

        define("group", { [weak self] (index: Int, set: Bool, key: JSValue?, ascending: Bool, foldersOwnGroup: JSValue?) -> [String: Any]? in
            guard let actions = self?.actions, let pane = actions.pane(index) else { return nil }
            if set {
                if let name = key?.optionalString {
                    guard let groupKey = GroupKey(rawValue: name) ?? OpusSetRequest.groupKey(named: name) else {
                        self?.throwError("unknown group key \(name)")
                        return nil
                    }
                    let folders = foldersOwnGroup.flatMap { $0.isBoolean ? $0.toBool() : nil } ?? (groupKey != .size)
                    actions.setGrouping(pane, Grouping(key: groupKey, ascending: ascending, foldersOwnGroup: folders))
                } else {
                    actions.setGrouping(pane, nil)
                }
            }
            guard let grouping = pane.grouping else { return nil }
            return ["key": grouping.key.rawValue, "ascending": grouping.ascending, "foldersOwnGroup": grouping.foldersOwnGroup]
        } as @convention(block) (Int, Bool, JSValue?, Bool, JSValue?) -> [String: Any]?)

        define("collapseGroups", { [weak self] (index: Int, collapse: Bool) in
            guard let actions = self?.actions, let pane = actions.pane(index) else { return }
            actions.collapseGroups(pane, collapse)
        } as @convention(block) (Int, Bool) -> Void)

        define("rename", { [weak self] (paths: [String], options: [String: Any]) -> JSValue? in
            guard let self else { return nil }
            return self.promise { resolve, reject in
                guard let actions = self.actions else { return reject("Lister has no window to run this in") }
                let pane = actions.activePane
                let wanted = Set(paths.map { Self.resolve($0, relativeTo: pane.directoryURL).path })
                let items = pane.allItems.filter { wanted.contains($0.url.standardizedFileURL.path) }
                guard items.count == wanted.count else {
                    return reject("rename works on files shown in the active pane")
                }
                var job = BatchRename()
                switch options["mode"] as? String ?? "wildcard" {
                case "wildcard": job.mode = .wildcard
                case "replace", "findReplace": job.mode = .findReplace
                case "regex", "regexp": job.mode = .regex
                case let other: return reject("unknown rename mode \(other)")
                }
                job.oldPattern = options["from"] as? String ?? ""
                job.newPattern = options["to"] as? String ?? (job.mode == .wildcard ? "*" : "")
                job.caseSensitive = options["caseSensitive"] as? Bool ?? false
                job.ignoreExtension = options["ignoreExtension"] as? Bool ?? false
                job.applyEvenIfNoMatch = options["applyIfNoMatch"] as? Bool ?? false
                job.numberOnClash = options["numberOnClash"] as? Bool ?? false
                if let name = options["case"] as? String {
                    guard let capitalization = BatchRename.Capitalization(rawValue: name) else {
                        return reject("unknown case \(name)")
                    }
                    job.capitalization = capitalization
                }
                if let start = options["number"] as? NSNumber {
                    job.numberingStart = start.intValue
                    job.numberingStep = (options["step"] as? NSNumber)?.intValue ?? 1
                    job.numberingWidth = (options["width"] as? NSNumber)?.intValue ?? 0
                }
                actions.rename(pane, job, items: items) { report in
                    resolve(report.map(Self.describe(report:)) ?? ["succeeded": [String](), "skipped": [String](),
                                                                    "failed": [Any](), "cancelled": false])
                }
            }
        } as @convention(block) ([String], [String: Any]) -> JSValue?)

        define("setAttributes", { [weak self] (paths: [String], options: [String: Any]) -> JSValue? in
            guard let self else { return nil }
            return self.promise { resolve, reject in
                guard let actions = self.actions else { return reject("Lister has no window to run this in") }
                let pane = actions.activePane
                var request = SetAttrRequest()
                for (key, letter) in [("hidden", "H"), ("locked", "R")] {
                    guard let value = options[key] as? Bool else { continue }
                    if value { request.turnOn += letter } else { request.turnOff += letter }
                }
                let calendar = Calendar.current
                func time(_ key: String) -> SetAttrRequest.TimeSource? {
                    guard let date = options[key] as? Date else { return nil }
                    return .absolute(date: calendar.dateComponents([.year, .month, .day], from: date),
                                     time: calendar.dateComponents([.hour, .minute, .second], from: date))
                }
                request.modified = time("modified")
                request.created = time("created")
                request.description = options["comment"] as? String
                let urls = paths.map { Self.resolve($0, relativeTo: pane.directoryURL) }
                guard request.changesAnything else { return reject("setAttributes needs hidden, locked, modified, created or comment") }
                actions.setAttributes(pane, request, urls: urls) { failures in
                    resolve(["failed": failures])
                }
            }
        } as @convention(block) ([String], [String: Any]) -> JSValue?)

        define("tag", { [weak self] (paths: [String], names: [String], mode: String) -> [String] in
            guard let self, let actions = self.actions else { return paths }
            let pane = actions.activePane
            let tagMode: FinderTags.Mode = mode == "add" ? .add : (mode == "toggle" ? .toggle : .replace)
            let urls = paths.map { Self.resolve($0, relativeTo: pane.directoryURL) }
            return actions.tag(pane, names, mode: tagMode, urls: urls, presentsFailures: false).map(\.path)
        } as @convention(block) ([String], [String], String) -> [String])

        define("columns", { [weak self] (index: Int, ids: JSValue?) -> [String] in
            guard let actions = self?.actions, let pane = actions.pane(index) else { return [] }
            if let ids, ids.isArray, let list = ids.toArray() as? [String] {
                let unknown = actions.setColumns(pane, list)
                if !unknown.isEmpty { self?.throwError("unknown column \(unknown.joined(separator: ", "))") }
            }
            return actions.columns(pane)
        } as @convention(block) (Int, JSValue?) -> [String])

        define("statusBar", { [weak self] (index: Int, value: JSValue?) -> Bool in
            guard let actions = self?.actions, let pane = actions.pane(index) else { return false }
            if let value, value.isBoolean { actions.setStatusBar(pane, visible: value.toBool()) }
            return pane.isStatusBarVisible
        } as @convention(block) (Int, JSValue?) -> Bool)

        define("whenLoaded", { [weak self] (index: Int) -> JSValue? in
            guard let self else { return nil }
            return self.promise { resolve, _ in
                let deadline = Date(timeIntervalSinceNow: 15)
                func poll() {
                    // Navigation may move to a new tab, so look the pane up afresh.
                    if self.pane(index)?.isLoaded ?? true || Date() > deadline {
                        resolve(nil)
                    } else {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02, execute: poll)
                    }
                }
                // Let a navigation that was just requested start first.
                DispatchQueue.main.async(execute: poll)
            }
        } as @convention(block) (Int) -> JSValue?)

        define("view", { [weak self] (index: Int, mode: JSValue?) -> String in
            guard let actions = self?.actions, let pane = actions.pane(index) else { return "" }
            if let mode = mode?.optionalString {
                guard let wanted = ViewMode(rawValue: mode.lowercased()) else {
                    self?.throwError("unknown view \(mode)")
                    return pane.viewMode.rawValue
                }
                actions.setView(pane, wanted)
            }
            return pane.viewMode.rawValue
        } as @convention(block) (Int, JSValue?) -> String)

        define("filter", { [weak self] (index: Int, text: JSValue?) -> String in
            guard let actions = self?.actions, let pane = actions.pane(index) else { return "" }
            if let text = text?.optionalString { actions.setFilter(pane, text) }
            return pane.filterText
        } as @convention(block) (Int, JSValue?) -> String)

        define("operate", { [weak self] (kind: String, paths: [String], destination: String, conflict: String) -> JSValue? in
            guard let self else { return nil }
            return self.promise { resolve, reject in
                guard let actions = self.actions,
                      let kind = FileOperationKind(rawValue: kind) else {
                    reject("Lister has no window to run this in")
                    return
                }
                let pane = actions.activePane
                let sources = paths.map { Self.resolve($0, relativeTo: pane.directoryURL) }
                guard !sources.isEmpty else {
                    resolve(Self.describe(report: FileOperationReport(kind: kind)))
                    return
                }
                let target = destination.isEmpty ? nil : Self.resolve(destination, relativeTo: pane.directoryURL)
                let policy: ConflictPolicy = conflict == "ask" ? .stop : (ConflictPolicy(rawValue: conflict) ?? .stop)
                // The script receives the report, so failures are not also shown in an alert.
                let request = FileOperationRequest(kind: kind, sources: sources, destination: target, policy: policy)
                actions.operate(request, from: pane, presentsFailures: false) { report in
                    var result = report.map(Self.describe(report:)) ?? ["succeeded": [String](), "failed": [Any]()]
                    if report == nil { result["cancelled"] = true }
                    resolve(result)
                }
            }
        } as @convention(block) (String, [String], String, String) -> JSValue?)

    }

    /// Dialogs, toasts, progress, the clipboard and running other programs.
    private func installInteractionNatives(_ define: (String, Any) -> Void) {
        define("alert", { (message: String, detail: JSValue?) in
            guard Interaction.automaticAnswer == nil else { return }
            let alert = NSAlert()
            alert.messageText = message
            alert.informativeText = detail?.optionalString ?? ""
            alert.addButton(withTitle: "OK")
            Interaction.fitAlert(alert, selectableText: true)
            alert.runModal()
        } as @convention(block) (String, JSValue?) -> Void)

        define("confirm", { (message: String, detail: JSValue?) -> Bool in
            let alert = NSAlert()
            alert.messageText = message
            alert.informativeText = detail?.optionalString ?? ""
            alert.addButton(withTitle: "OK")
            alert.addButton(withTitle: "Cancel")
            return Interaction.confirm(alert, selectableText: true)
        } as @convention(block) (String, JSValue?) -> Bool)

        define("prompt", { (message: String, initial: JSValue?) -> String? in
            let alert = NSAlert()
            alert.messageText = message
            alert.addButton(withTitle: "OK")
            alert.addButton(withTitle: "Cancel")
            let field = NSTextField(string: initial?.optionalString ?? "")
            field.frame = NSRect(x: 0, y: 0, width: 280, height: 24)
            alert.accessoryView = field
            guard Interaction.confirm(alert) else { return nil }
            return field.stringValue
        } as @convention(block) (String, JSValue?) -> String?)

        define("events", { [weak self] (dispatch: JSValue, names: [String]) in
            self?.dispatcher = dispatch
            self?.listening = Set(names)
        } as @convention(block) (JSValue, [String]) -> Void)

        define("toast", { [weak self] (text: String, milliseconds: Double) -> Bool in
            guard let window = self?.controller?.window else { return false }
            let seconds = milliseconds > 0 ? milliseconds / 1000 : Toast.defaultDuration
            return Toast.show(text, in: window, duration: seconds) != nil
        } as @convention(block) (String, Double) -> Bool)

        define("clipboard", { (text: JSValue?) -> String in
            if let text = text?.optionalString { ListerActions.setClipboardText(text) }
            return ListerActions.clipboardText
        } as @convention(block) (JSValue?) -> String)

        define("opus", { [weak self] (text: String) -> String in
            guard let controller = self?.controller else { return "No window" }
            return OpusRunner(controller: controller).run(text).summary
        } as @convention(block) (String) -> String)

        define("wait", { [weak self] (milliseconds: Double) -> JSValue? in
            self?.promise { resolve, _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + max(0, milliseconds) / 1000) { resolve(nil) }
            }
        } as @convention(block) (Double) -> JSValue?)

        define("exec", { [weak self] (arguments: [String], options: [String: Any], sync: Bool) -> JSValue? in
            guard let self, let context = JSContext.current() else { return nil }
            guard Preferences.shared.scriptsRunPrograms else {
                let message = "running programs is turned off in Settings → Scripts"
                if sync { self.throwError(message); return nil }
                return self.promise { _, reject in reject(message) }
            }
            var settings = ScriptProcess.Options(timeout: sync ? 10 : 24 * 3600)
            if let ms = options["timeout"] as? Double, ms > 0 {
                settings.timeout = min(ms / 1000, sync ? 60 : 24 * 3600)
            }
            let pane = self.controller?.activePaneRef.directoryURL
            let base = pane?.isFileURL == true ? pane! : FileManager.default.homeDirectoryForCurrentUser
            settings.cwd = (options["cwd"] as? String).map { Self.resolve($0, relativeTo: base) } ?? base
            settings.env = (options["env"] as? [String: Any])?.mapValues { "\($0)" } ?? [:]
            settings.input = options["input"] as? String
            if sync {
                do {
                    return JSValue(object: try ScriptProcess.run(arguments, options: settings).dictionary, in: context)
                } catch {
                    self.throwError("\(error)")
                    return nil
                }
            }
            return self.promise { resolve, reject in
                do {
                    try ScriptProcess.start(arguments, options: settings) { resolve($0.dictionary) }
                } catch {
                    reject("\(error)")
                }
            }
        } as @convention(block) ([String], [String: Any], Bool) -> JSValue?)

        define("choose", { (choices: [[String]], title: String, placeholder: String) -> JSValue? in
            let list = choices.map { ScriptDialogs.Choice(title: $0.first ?? "", detail: $0.count > 1 ? $0[1] : "") }
            let index = ScriptDialogs.choose(list, title: title, placeholder: placeholder)
            return JSValue(object: index.map { $0 as Any } ?? NSNull(), in: JSContext.current())
        } as @convention(block) ([[String]], String, String) -> JSValue?)

        define("form", { [weak self] (fields: [[String: Any]], title: String, message: String) -> JSValue? in
            var list: [ScriptDialogs.Field] = []
            for field in fields {
                let kindName = field["type"] as? String ?? "text"
                guard let kind = ScriptDialogs.Field.Kind(rawValue: kindName) else {
                    self?.throwError("unknown field type \(kindName); use text, password, number, checkbox or select")
                    return nil
                }
                list.append(ScriptDialogs.Field(id: field["id"] as? String ?? "", label: field["label"] as? String ?? "",
                                                kind: kind, value: field["value"].flatMap { $0 is NSNull ? nil : $0 },
                                                options: (field["options"] as? [Any])?.map { "\($0)" } ?? [],
                                                placeholder: field["placeholder"] as? String ?? ""))
            }
            let values = ScriptDialogs.form(list, title: title, message: message)
            return JSValue(object: values ?? NSNull(), in: JSContext.current())
        } as @convention(block) ([[String: Any]], String, String) -> JSValue?)

        define("progressOpen", { [weak self] (title: String, cancellable: Bool) -> Int in
            guard let self else { return 0 }
            self.nextProgressID += 1
            self.progresses[self.nextProgressID] = ScriptProgress(title: title, cancellable: cancellable,
                                                                  over: self.controller?.window)
            return self.nextProgressID
        } as @convention(block) (String, Bool) -> Int)

        define("progressUpdate", { [weak self] (id: Int, state: [String: Any]) -> Bool in
            guard let progress = self?.progresses[id] else { return false }
            progress.update(title: state["title"] as? String, status: state["status"] as? String,
                            value: state["value"] as? Double, total: state["total"] as? Double)
            return progress.isCancelled
        } as @convention(block) (Int, [String: Any]) -> Bool)

        define("progressClose", { [weak self] (id: Int) in
            self?.progresses.removeValue(forKey: id)?.close()
        } as @convention(block) (Int) -> Void)

    }

    /// Files, bytes, hashes, folder walks and HTTP.
    private func installFileNatives(_ define: (String, Any) -> Void) {
        define("file", { [weak self] (op: String, path: String, options: [String: Any]) -> JSValue? in
            guard let self, let context = JSContext.current() else { return nil }
            let url = Self.resolve(path, relativeTo: self.localBase)
            guard url.isFileURL else {
                self.throwError("\(op) works only with files on this Mac: \(path)")
                return nil
            }
            do {
                return JSValue(object: try Self.fileOperation(op, url, options), in: context)
            } catch {
                self.throwError("\(op) \(url.path): \(Self.reason(error))")
                return nil
            }
        } as @convention(block) (String, String, [String: Any]) -> JSValue?)

        // The same operations as `file`, on a background queue, for slow disks and big folders.
        define("fileAsync", { [weak self] (op: String, path: String, options: [String: Any]) -> JSValue? in
            guard let self else { return nil }
            let url = Self.resolve(path, relativeTo: self.localBase)
            guard url.isFileURL else {
                return self.promise { _, reject in reject("\(op) works only with files on this Mac: \(path)") }
            }
            return self.background(op, url) { try Self.fileOperation(op, url, options) }
        } as @convention(block) (String, String, [String: Any]) -> JSValue?)

        define("readBytesAsync", { [weak self] (path: String, offset: Double, length: Double) -> JSValue? in
            guard let self else { return nil }
            let url = Self.resolve(path, relativeTo: self.localBase)
            return self.background("readBytes", url) { try Self.read(url, offset: offset, length: length) }
        } as @convention(block) (String, Double, Double) -> JSValue?)

        define("writeBytesAsync", { [weak self] (path: String, bytes: JSValue, overwrite: Bool, append: Bool) -> JSValue? in
            guard let self else { return nil }
            let url = Self.resolve(path, relativeTo: self.localBase)
            // Copied now, so the script can reuse its array while the write runs.
            guard let data = self.data(of: bytes) else {
                return self.promise { _, reject in
                    reject("writeBytes needs a Uint8Array, another typed array or an ArrayBuffer")
                }
            }
            return self.background("writeBytes", url) {
                try Self.write(data, to: url, overwrite: overwrite, append: append)
            }
        } as @convention(block) (String, JSValue, Bool, Bool) -> JSValue?)

        define("readBytes", { [weak self] (path: String, offset: Double, length: Double) -> JSValue? in
            guard let self else { return nil }
            let url = Self.resolve(path, relativeTo: self.localBase)
            do {
                return self.makeBytes(try Self.read(url, offset: offset, length: length))
            } catch {
                self.throwError("readBytes \(url.path): \(Self.reason(error))")
                return nil
            }
        } as @convention(block) (String, Double, Double) -> JSValue?)

        define("writeBytes", { [weak self] (path: String, bytes: JSValue, overwrite: Bool, append: Bool) -> JSValue? in
            guard let self else { return nil }
            let url = Self.resolve(path, relativeTo: self.localBase)
            guard let data = self.data(of: bytes) else {
                self.throwError("writeBytes needs a Uint8Array, another typed array or an ArrayBuffer")
                return nil
            }
            do {
                return JSValue(object: try Self.write(data, to: url, overwrite: overwrite, append: append),
                               in: JSContext.current())
            } catch {
                self.throwError("writeBytes \(url.path): \(Self.reason(error))")
                return nil
            }
        } as @convention(block) (String, JSValue, Bool, Bool) -> JSValue?)

        define("utf8", { [weak self] (bytes: JSValue) -> String in
            self?.data(of: bytes).map { String(decoding: $0, as: UTF8.self) } ?? ""
        } as @convention(block) (JSValue) -> String)

        define("encodeUtf8", { [weak self] (text: String) -> JSValue? in
            self?.makeBytes(Data(text.utf8))
        } as @convention(block) (String) -> JSValue?)

        define("resolvePath", { [weak self] (path: String, base: JSValue?) -> String in
            guard let self else { return path }
            let relativeTo = base?.optionalString.map { Self.resolve($0, relativeTo: self.localBase) } ?? self.localBase
            return Self.resolve(path, relativeTo: relativeTo).path
        } as @convention(block) (String, JSValue?) -> String)

        define("hash", { [weak self] (source: JSValue, algorithm: String) -> JSValue? in
            guard let self else { return nil }
            // A path reads the file in chunks; an ArrayBuffer or typed array
            // hashes bytes the script already holds.
            if source.isString {
                let url = Self.resolve(source.toString(), relativeTo: self.localBase)
                return self.promise { resolve, reject in
                    DispatchQueue.global(qos: .userInitiated).async {
                        let result = Result { try ScriptFiles.hash(url, algorithm: algorithm) }
                        DispatchQueue.main.async {
                            switch result {
                            case .success(let digest): resolve(digest)
                            case .failure(let error): reject("hash \(url.path): \(Self.reason(error))")
                            }
                        }
                    }
                }
            }
            guard let data = self.data(of: source) else {
                self.throwError("hash needs a path, a Uint8Array or an ArrayBuffer")
                return nil
            }
            return self.promise { resolve, reject in
                DispatchQueue.global(qos: .userInitiated).async {
                    let result = Result { try ScriptFiles.hash(data, algorithm: algorithm) }
                    DispatchQueue.main.async {
                        switch result {
                        case .success(let digest): resolve(digest)
                        case .failure(let error): reject("hash: \(Self.reason(error))")
                        }
                    }
                }
            }
        } as @convention(block) (JSValue, String) -> JSValue?)

        define("walk", { [weak self] (path: String, options: [String: Any]) -> JSValue? in
            guard let self else { return nil }
            let url = Self.resolve(path, relativeTo: self.localBase)
            let walk = ScriptFiles.Walk(maxDepth: (options["maxDepth"] as? Double).map { Int($0) } ?? Int.max,
                                        hidden: options["hidden"] as? Bool ?? false,
                                        limit: (options["limit"] as? Double).map { Int($0) } ?? 100_000)
            return self.promise { resolve, reject in
                DispatchQueue.global(qos: .userInitiated).async {
                    let result = Result { try walk.run(url).map { entry -> [String: Any] in
                        var info = Self.describe(item: entry.item)
                        info["relativePath"] = entry.relativePath
                        info["depth"] = entry.depth
                        return info
                    } }
                    DispatchQueue.main.async {
                        switch result {
                        case .success(let items): resolve(items)
                        case .failure(let error): reject("walk \(url.path): \(Self.reason(error))")
                        }
                    }
                }
            }
        } as @convention(block) (String, [String: Any]) -> JSValue?)

        define("http", { [weak self] (address: String, options: [String: Any], body: JSValue?) -> JSValue? in
            guard let self else { return nil }
            guard Preferences.shared.scriptsAllowNetwork else {
                return self.promise { _, reject in reject("network access is turned off in Settings → Scripts") }
            }
            guard let url = URL(string: address), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
                return self.promise { _, reject in reject("http needs an http or https URL: \(address)") }
            }
            var request = URLRequest(url: url)
            request.httpMethod = (options["method"] as? String)?.uppercased() ?? "GET"
            request.timeoutInterval = min(max((options["timeout"] as? Double ?? 30_000) / 1000, 1), 300)
            for (name, value) in options["headers"] as? [String: Any] ?? [:] {
                request.setValue("\(value)", forHTTPHeaderField: name)
            }
            if let body, !body.isUndefined, !body.isNull {
                request.httpBody = body.isString ? Data(body.toString().utf8) : self.data(of: body)
            }
            return self.promise { [weak self] resolve, reject in
                URLSession.shared.dataTask(with: request) { data, response, error in
                    DispatchQueue.main.async {
                        guard let self else { return }
                        guard let response = response as? HTTPURLResponse else {
                            reject("http \(address): \(error.map(Self.reason) ?? "no response")")
                            return
                        }
                        var headers: [String: String] = [:]
                        for (name, value) in response.allHeaderFields {
                            headers["\(name)".lowercased()] = "\(value)"
                        }
                        let result = JSValue(newObjectIn: self.context)!
                        result.setObject(response.statusCode, forKeyedSubscript: "status" as NSString)
                        result.setObject(response.url?.absoluteString ?? address, forKeyedSubscript: "url" as NSString)
                        result.setObject(headers, forKeyedSubscript: "headers" as NSString)
                        result.setObject(self.makeBytes(data ?? Data()), forKeyedSubscript: "body" as NSString)
                        resolve(result)
                    }
                }.resume()
            }
        } as @convention(block) (String, [String: Any], JSValue?) -> JSValue?)

    }

    /// Logging, and what a script registers: columns, commands and toolbar buttons.
    private func installRegistrationNatives(_ define: (String, Any) -> Void) {
        define("log", { [weak self] (line: String) in
            if let onLog = self?.onLog {
                onLog(line)
            } else {
                print(line)
                fflush(stdout)
            }
        } as @convention(block) (String) -> Void)

        define("addColumn", { [weak self] (id: String, title: String, width: Double, align: String, value: JSValue) -> Bool in
            guard let self, let onAddColumn = self.onAddColumn else { return false }
            let alignment: NSTextAlignment = align == "right" ? .right : (align == "center" ? .center : .left)
            onAddColumn(ScriptColumnDefinition(id: id, title: title, width: CGFloat(min(max(width, 30), 600)),
                                               alignment: alignment, value: value))
            return true
        } as @convention(block) (String, String, Double, String, JSValue) -> Bool)

        define("register", { [weak self] (id: String, title: String, run: JSValue) -> Bool in
            guard let self, let onRegister = self.onRegister else { return false }
            onRegister(ScriptCommandDefinition(id: id, title: title, run: run))
            return true
        } as @convention(block) (String, String, JSValue) -> Bool)

        define("toolbarDefined", { (id: String) -> Bool in
            ToolbarRegistry.shared.definition(for: id) != nil
        } as @convention(block) (String) -> Bool)

        define("toolbarOn", { [weak self] (id: String, run: JSValue) -> Bool in
            guard let self, let onAddToolbar = self.onAddToolbar else { return false }
            onAddToolbar(ScriptToolbarDefinition(id: id, run: run))
            return true
        } as @convention(block) (String, JSValue) -> Bool)

        define("toolbarOff", { [weak self] (id: String) -> Bool in
            guard let self else { return false }
            return ToolbarRegistry.shared.unbind(id, engine: self)
        } as @convention(block) (String) -> Bool)

        define("toolbarShow", { (id: String) -> Bool in
            ToolbarRegistry.shared.show(id)
        } as @convention(block) (String) -> Bool)
        define("toolbarHide", { (id: String) -> Bool in
            ToolbarRegistry.shared.hide(id)
        } as @convention(block) (String) -> Bool)
        define("toolbarVisible", { (id: String) -> Bool in
            ToolbarRegistry.shared.isVisible(id)
        } as @convention(block) (String) -> Bool)
    }

    private func pane(_ index: Int) -> PaneView? {
        actions?.pane(index)
    }

    private var actions: ListerActions? { controller.map(ListerActions.init(controller:)) }

    /// Raises a JavaScript exception from inside a native function.
    private func throwError(_ message: String) {
        context.exception = JSValue(newErrorFromMessage: message, in: context)
    }

    /// Runs `work` on a background queue and settles a promise on the main
    /// thread. `work` must not touch the JavaScript context; `Data` comes back
    /// as a Uint8Array and anything else is converted as it is.
    private func background(_ op: String, _ url: URL, _ work: @escaping () throws -> Any) -> JSValue? {
        promise { [weak self] resolve, reject in
            DispatchQueue.global(qos: .userInitiated).async {
                let result = Result { try work() }
                DispatchQueue.main.async {
                    switch result {
                    case .success(let value as Data): resolve(self?.makeBytes(value))
                    case .success(let value): resolve(value)
                    case .failure(let error): reject("\(op) \(url.path): \(Self.reason(error))")
                    }
                }
            }
        }
    }

    /// Makes a promise whose executor gets Swift closures for its outcome.
    private func promise(_ body: @escaping (_ resolve: @escaping (Any?) -> Void,
                                            _ reject: @escaping (String) -> Void) -> Void) -> JSValue? {
        JSValue(newPromiseIn: context) { resolve, reject in
            body({ value in resolve?.call(withArguments: value.map { [$0] } ?? []) },
                 { message in reject?.call(withArguments: [message]) })
        }
    }

    // MARK: - Conversions

    /// Synchronous file access for `lister.fs`. Nothing here removes a file;
    /// writing replaces a file's contents only when asked to.
    private static func fileOperation(_ op: String, _ url: URL, _ options: [String: Any]) throws -> Any {
        let manager = FileManager.default
        switch op {
        case "exists":
            return manager.fileExists(atPath: url.path)
        case "stat":
            let values = try url.resourceValues(forKeys: Set(FileItem.resourceKeys))
            return describe(item: FileItem(url: url, values: values))
        case "readText":
            return try String(contentsOf: url, encoding: .utf8)
        case "list":
            let keys = FileItem.resourceKeys
            let skipHidden = options["hidden"] as? Bool != true
            let urls = try manager.contentsOfDirectory(at: url, includingPropertiesForKeys: keys,
                                                       options: skipHidden ? [.skipsHiddenFiles] : [])
            return try urls.map { child in
                describe(item: FileItem(url: child, values: try child.resourceValues(forKeys: Set(keys))))
            }.sorted { ($0["name"] as? String ?? "").localizedStandardCompare($1["name"] as? String ?? "") == .orderedAscending }
        case "mkdir":
            var isDir: ObjCBool = false
            if manager.fileExists(atPath: url.path, isDirectory: &isDir) {
                if isDir.boolValue { return url.path }
                throw CocoaError(.fileWriteFileExists)
            }
            try manager.createDirectory(at: url, withIntermediateDirectories: options["recursive"] as? Bool != false)
            return url.path
        case "writeText":
            return try write(Data((options["text"] as? String ?? "").utf8), to: url,
                             overwrite: options["overwrite"] as? Bool == true, append: options["append"] as? Bool == true)
        default:
            throw CocoaError(.featureUnsupported)
        }
    }

    /// Reads a whole file, or `length` bytes from `offset` (a negative length means to the end).
    private static func read(_ url: URL, offset: Double, length: Double) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        try handle.seek(toOffset: UInt64(max(0, offset)))
        return (length >= 0 ? try handle.read(upToCount: Int(length)) : try handle.readToEnd()) ?? Data()
    }

    /// Writes a file for `lister.fs`, refusing to replace one unless asked.
    private static func write(_ data: Data, to url: URL, overwrite: Bool, append: Bool) throws -> String {
        guard url.isFileURL else { throw CocoaError(.fileWriteUnsupportedScheme) }
        let exists = FileManager.default.fileExists(atPath: url.path)
        if append, exists {
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: data)
        } else {
            if exists, !overwrite, !append { throw CocoaError(.fileWriteFileExists) }
            try data.write(to: url, options: .atomic)
        }
        return url.path
    }

    private static func reason(_ error: Error) -> String {
        (error as NSError).localizedFailureReason ?? error.localizedDescription
    }

    /// Where relative paths in `lister.fs` start: the active pane's folder,
    /// or home when the pane isn't on this Mac.
    private var localBase: URL {
        let pane = controller?.activePaneRef.directoryURL
        return pane?.isFileURL == true ? pane! : FileManager.default.homeDirectoryForCurrentUser
    }

    /// A Uint8Array holding a copy of `data`.
    private func makeBytes(_ data: Data) -> JSValue? {
        let ctx = context.jsGlobalContextRef
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: max(data.count, 1), alignment: 1)
        data.copyBytes(to: buffer.assumingMemoryBound(to: UInt8.self), count: data.count)
        let array = JSObjectMakeTypedArrayWithBytesNoCopy(ctx, kJSTypedArrayTypeUint8Array, buffer, data.count,
                                                          { bytes, _ in bytes?.deallocate() }, nil, nil)
        return array.map { JSValue(jsValueRef: $0, in: context) }
    }

    /// The bytes of a typed array or ArrayBuffer, or nil for anything else.
    private func data(of value: JSValue) -> Data? {
        let ctx = context.jsGlobalContextRef
        let ref = value.jsValueRef
        guard value.isObject, let object = JSValueToObject(ctx, ref, nil) else { return nil }
        switch JSValueGetTypedArrayType(ctx, ref, nil) {
        case kJSTypedArrayTypeNone:
            return nil
        case kJSTypedArrayTypeArrayBuffer:
            let count = JSObjectGetArrayBufferByteLength(ctx, object, nil)
            guard let bytes = JSObjectGetArrayBufferBytesPtr(ctx, object, nil) else { return Data() }
            return Data(bytes: bytes, count: count)
        default:
            let count = JSObjectGetTypedArrayByteLength(ctx, object, nil)
            // The pointer is to the start of the underlying buffer, not the view.
            let offset = JSObjectGetTypedArrayByteOffset(ctx, object, nil)
            guard let bytes = JSObjectGetTypedArrayBytesPtr(ctx, object, nil) else { return Data() }
            return Data(bytes: bytes + offset, count: count)
        }
    }

    static func resolve(_ path: String, relativeTo base: URL) -> URL {
        // A server address is a URL already. Treating it as a path first would
        // squash its `//`, and `dav://host/files` would lose its host.
        if path.contains("://"), let url = URL(string: path), let scheme = url.scheme, scheme != "file", scheme.count > 1 {
            return PathUtil.normalize(path: path)
        }
        let expanded = (path as NSString).expandingTildeInPath
        if expanded.hasPrefix("/") { return URL(fileURLWithPath: expanded).standardizedFileURL }
        return base.appendingPathComponent(expanded).standardizedFileURL
    }

    private static func describe(item: FileItem) -> [String: Any] {
        var info: [String: Any] = [
            "name": item.name,
            "path": item.url.path,
            "ext": item.extensionName,
            "isDir": item.isDirectory,
            "isPackage": item.isPackage,
            "isLink": item.isSymlink,
            "isHidden": item.isHidden,
            "size": item.size,
            "kind": item.kind,
            "tags": item.tags,
        ]
        if let modified = item.modified { info["modified"] = modified }
        if let created = item.created { info["created"] = created }
        if let web = RemotePath.webURL(for: item.url) { info["webUrl"] = web.absoluteString }
        return info
    }

    private static func describe(report: FileOperationReport) -> [String: Any] {
        [
            "succeeded": report.succeeded.map(\.path),
            "skipped": report.skipped.map(\.path),
            "failed": report.failures.map { ["path": $0.url.path, "message": $0.message] },
            "cancelled": report.cancelled,
        ]
    }

    /// A mounted volume as `volumeMount` reports it. Capacity is in bytes;
    /// `free` uses the figure the system reports for important usage, the same
    /// one the status bar shows.
    private static func describe(volume url: URL) -> [String: Any] {
        let keys: Set<URLResourceKey> = [
            .volumeNameKey, .volumeIsEjectableKey, .volumeIsRemovableKey, .volumeIsInternalKey,
            .volumeIsLocalKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey, .volumeLocalizedFormatDescriptionKey,
        ]
        let values = try? url.resourceValues(forKeys: keys)
        let total = Int(values?.volumeTotalCapacity ?? 0)
        let reported = values?.volumeAvailableCapacityForImportantUsage
            ?? Int64(values?.volumeAvailableCapacity ?? 0)
        return [
            "path": url.path,
            "name": values?.volumeName ?? url.lastPathComponent,
            "ejectable": values?.volumeIsEjectable ?? false,
            "removable": values?.volumeIsRemovable ?? false,
            "internal": values?.volumeIsInternal ?? false,
            "local": values?.volumeIsLocal ?? false,
            "fileSystem": values?.volumeLocalizedFormatDescription ?? NSNull(),
            "total": total,
            "free": min(max(Int(reported), 0), total),
        ]
    }

    private static func display(_ value: JSValue) -> String? {
        if value.isUndefined { return nil }
        if value.isString { return value.toString() }
        if let json = value.context.objectForKeyedSubscript("JSON")?
            .invokeMethod("stringify", withArguments: [value]), json.isString {
            return json.toString()
        }
        return value.toString()
    }

    private static func describe(_ exception: JSValue?) -> String {
        guard let exception else { return "unknown error" }
        var text = exception.toString() ?? "error"
        if let line = exception.objectForKeyedSubscript("line"), line.isNumber {
            text += " (line \(line.toInt32()))"
        }
        return text
    }

    // MARK: - Watchdog

    private typealias ShouldTerminate = @convention(c) (JSContextRef?, UnsafeMutableRawPointer?) -> Bool
    private typealias SetTimeLimit = @convention(c) (JSContextGroupRef?, Double, ShouldTerminate?, UnsafeMutableRawPointer?) -> Void

    /// Stops a script that runs without yielding for too long. The function is
    /// exported by JavaScriptCore but only declared in a private header, so it
    /// is looked up at run time; if it is ever missing, scripts just run unbounded.
    private static func applyExecutionLimit(to context: JSContext) {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "JSContextGroupSetExecutionTimeLimit") else { return }
        let setLimit = unsafeBitCast(symbol, to: SetTimeLimit.self)
        setLimit(JSContextGetGroup(context.jsGlobalContextRef), executionLimit, nil, nil)
    }
}

private extension JSValue {
    /// The value as a string, or nil for `null` and `undefined` (which a plain
    /// `String` parameter would receive as the text "null").
    var optionalString: String? { isNull || isUndefined ? nil : toString() }
}
