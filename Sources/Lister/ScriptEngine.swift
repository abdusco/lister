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

    /// Lines written with `console.log`, for the console view.
    var onLog: ((String) -> Void)?
    /// Called for `lister.commands.register`; scripts outside the library cannot register.
    var onRegister: ((ScriptCommandDefinition) -> Void)?

    convenience init(controller: MainWindowController) {
        self.init { [weak controller] in controller }
    }

    /// `controller` is asked each time a script touches the window, so a
    /// long-lived engine follows whichever window is current.
    init(controller: @escaping () -> MainWindowController?) {
        controllerProvider = controller
        context = JSContext()
        context.name = "Lister"
        context.exceptionHandler = { [weak self] _, exception in
            self?.lastException = Self.describe(exception)
        }
        Self.applyExecutionLimit(to: context)
        installNative()
        context.evaluateScript(ScriptPrelude.source, withSourceURL: URL(string: "lister://prelude.js"))
        if let error = lastException {
            DebugLog.shared.error("Script", "prelude failed: \(error)")
        }
    }

    // MARK: - Running

    /// Runs source as the body of an async function, so top-level `await`
    /// works, and spins the run loop until it settles or `timeout` passes.
    func runToCompletion(_ source: String, name: String, timeout: TimeInterval = 120) -> Outcome {
        lastException = nil
        let wrapped = "(async () => {\n\(source)\n})()"
        guard let promise = context.evaluateScript(wrapped, withSourceURL: URL(string: "lister://\(name)")),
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

    /// Calls a registered command. A returned promise is not waited for; its
    /// outcome arrives in `finished`, as does a synchronous result or error.
    func invoke(_ function: JSValue, finished: @escaping (String?) -> Void) {
        lastException = nil
        let result = function.call(withArguments: [])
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
            guard let pane = self?.pane(index) else { return }
            let wanted = Set(paths.map { URL(fileURLWithPath: $0).standardizedFileURL.path })
            pane.selectRows(IndexSet(pane.allItems.indices.filter { wanted.contains(pane.allItems[$0].url.standardizedFileURL.path) }))
        } as @convention(block) (Int, [String]) -> Void)

        define("selection", { [weak self] (index: Int, action: String) in
            guard let pane = self?.pane(index) else { return }
            switch action {
            case "all": pane.selectAll()
            case "none": pane.deselectAll()
            case "invert": pane.invertSelection()
            default: break
            }
        } as @convention(block) (Int, String) -> Void)

        define("go", { [weak self] (index: Int, path: String, newTab: Bool) in
            guard let self, let controller = self.controller, let pane = self.pane(index) else { return }
            let url = Self.resolve(path, relativeTo: pane.directoryURL)
            if newTab {
                controller.makeSource(pane)
                controller.openInNewTab(url: url)
            } else {
                pane.navigate(to: url)
            }
        } as @convention(block) (Int, String, Bool) -> Void)

        define("step", { [weak self] (index: Int, action: String) in
            guard let pane = self?.pane(index) else { return }
            switch action {
            case "up": pane.goUp()
            case "back": pane.goBack()
            case "forward": pane.goForward()
            case "refresh": pane.reload()
            case "activate": self?.controller?.makeSource(pane)
            default: break
            }
        } as @convention(block) (Int, String) -> Void)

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
            guard let self, let pane = self.pane(index) else { return "" }
            if let mode = mode?.optionalString, let wanted = ViewMode(rawValue: mode.lowercased()) {
                pane.setViewMode(wanted)
                self.controller?.syncToolbarViewMode()
            }
            return pane.viewMode.rawValue
        } as @convention(block) (Int, JSValue?) -> String)

        define("filter", { [weak self] (index: Int, text: JSValue?) -> String in
            guard let pane = self?.pane(index) else { return "" }
            if let text = text?.optionalString { pane.filterText = text }
            return pane.filterText
        } as @convention(block) (Int, JSValue?) -> String)

        define("operate", { [weak self] (kind: String, paths: [String], destination: String, conflict: String) -> JSValue? in
            guard let self else { return nil }
            return self.promise { resolve, reject in
                guard let pane = self.controller?.activePaneRef,
                      let kind = FileOperationKind(rawValue: kind) else {
                    reject("Lister has no window to run this in")
                    return
                }
                let sources = paths.map { Self.resolve($0, relativeTo: pane.directoryURL) }
                guard !sources.isEmpty else {
                    resolve(Self.describe(report: FileOperationReport(kind: kind)))
                    return
                }
                let target = destination.isEmpty ? nil : Self.resolve(destination, relativeTo: pane.directoryURL)
                let policy: ConflictPolicy = conflict == "ask" ? .stop : (ConflictPolicy(rawValue: conflict) ?? .stop)
                // The script receives the report, so failures are not also shown in an alert.
                let request = FileOperationRequest(kind: kind, sources: sources, destination: target, policy: policy)
                pane.runOperation(request, presentsFailures: false) { report in
                    var result = report.map(Self.describe(report:)) ?? ["succeeded": [String](), "failed": [Any]()]
                    if report == nil { result["cancelled"] = true }
                    resolve(result)
                }
            }
        } as @convention(block) (String, [String], String, String) -> JSValue?)

        define("alert", { (message: String, detail: JSValue?) in
            let alert = NSAlert()
            alert.messageText = message
            alert.informativeText = detail?.optionalString ?? ""
            if Interaction.automaticAnswer == nil { alert.runModal() }
        } as @convention(block) (String, JSValue?) -> Void)

        define("confirm", { (message: String, detail: JSValue?) -> Bool in
            let alert = NSAlert()
            alert.messageText = message
            alert.informativeText = detail?.optionalString ?? ""
            alert.addButton(withTitle: "OK")
            alert.addButton(withTitle: "Cancel")
            return Interaction.confirm(alert)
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

        define("clipboard", { (text: JSValue?) -> String in
            let board = NSPasteboard.general
            if let text = text?.optionalString {
                board.clearContents()
                board.setString(text, forType: .string)
            }
            return board.string(forType: .string) ?? ""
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

        define("log", { [weak self] (line: String) in
            if let onLog = self?.onLog {
                onLog(line)
            } else {
                print(line)
                fflush(stdout)
            }
        } as @convention(block) (String) -> Void)

        define("register", { [weak self] (id: String, title: String, run: JSValue) -> Bool in
            guard let self, let onRegister = self.onRegister else { return false }
            onRegister(ScriptCommandDefinition(id: id, title: title, run: run))
            return true
        } as @convention(block) (String, String, JSValue) -> Bool)

        native.setObject(ProcessInfo.processInfo.environment, forKeyedSubscript: "env" as NSString)
        context.setObject(native, forKeyedSubscript: "__native" as NSString)
    }

    private func pane(_ index: Int) -> PaneView? {
        guard let panes = controller?.allPanes(), panes.indices.contains(index) else { return nil }
        return panes[index]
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

    static func resolve(_ path: String, relativeTo base: URL) -> URL {
        let expanded = (path as NSString).expandingTildeInPath
        if let url = URL(string: expanded), let scheme = url.scheme, scheme != "file", scheme.count > 1 {
            return url
        }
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
