import AppKit
import ListerCore

extension SelfTest {
    /// `--script <file>`: runs a JavaScript file against the window. A failed
    /// script prints a `FAIL` line and ends the run, like a failed check.
    static func runScript(_ path: String, controller: MainWindowController) {
        guard let source = try? String(contentsOfFile: path, encoding: .utf8) else {
            print("FAIL\tscript \(path) could not be read")
            exit(1)
        }
        runScript(source: source, name: (path as NSString).lastPathComponent, controller: controller)
    }

    static func runScript(source: String, name: String, controller: MainWindowController) {
        let engine = ScriptEngine(controller: controller)
        installTestBridge(into: engine, controller: controller)
        let outcome = engine.runToCompletion(source, name: name)
        if let error = outcome.error {
            print("FAIL\tscript \(name): \(error)")
            exit(1)
        }
        print("script\t\(name)\t\(outcome.value ?? "done")")
    }

    static func verifyScriptDialogs(_ controller: MainWindowController) {
        var failed = false
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "ok" : "FAIL")\tscript dialogs: \(message)")
            if !condition { failed = true }
        }
        func descendants(of view: NSView) -> [NSView] {
            [view] + view.subviews.flatMap { descendants(of: $0) }
        }

        let savedAnswer = Interaction.automaticAnswer
        Interaction.automaticAnswer = nil
        defer { Interaction.automaticAnswer = savedAnswer }

        let engine = ScriptEngine(controller: controller)
        func verify(_ name: String, source: String, response: String, result: String?, overflows: Bool,
                    buttonCount: Int = 2, textSuffix: String? = nil) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                guard let window = NSApp.modalWindow, let content = window.contentView,
                      let visible = (window.screen ?? NSScreen.main)?.visibleFrame else {
                    check(false, "\(name) opens a modal on the display")
                    NSApp.stopModal(withCode: .abort)
                    return
                }
                let views = descendants(of: content)
                let buttons = views.compactMap { $0 as? NSButton }.filter { ["OK", "Cancel"].contains($0.title) }
                check(visible.contains(window.frame) && buttons.count == buttonCount && buttons.allSatisfy {
                    $0.enclosingScrollView == nil && content.bounds.contains($0.convert($0.bounds, to: content))
                }, "\(name) keeps its buttons on-screen")
                let scroll = views.compactMap { $0 as? NSScrollView }.first
                if overflows, let scroll, let document = scroll.documentView {
                    let start = scroll.documentVisibleRect.minY
                    scroll.contentView.scroll(to: NSPoint(x: 0, y: document.bounds.height))
                    check(scroll.hasVerticalScroller && scroll.autohidesScrollers
                          && scroll.scrollerStyle == NSScroller.preferredScrollerStyle
                          && scroll.documentVisibleRect.minY > start,
                          "\(name) can scroll to the end of its content")
                    if visible.height > 700 {
                        check(window.frame.height > 540, "\(name) grows to use available screen height")
                    }
                    if let textSuffix {
                        let text = document as? NSTextView
                        check(text?.string.hasSuffix(textSuffix) == true && text?.isSelectable == true
                              && text?.textLayoutManager != nil,
                              "\(name) preserves the full selectable text")
                    }
                } else {
                    check(!overflows && scroll == nil, "\(name) uses the expected layout")
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak window] in
                    if let window, NSApp.modalWindow === window {
                        check(false, "\(name) closes when \(response) is clicked")
                        NSApp.stopModal(withCode: .abort)
                    }
                }
                buttons.first { $0.title == response }?.performClick(nil)
            }
            let outcome = engine.runInConsole(source)
            check(outcome.error == nil && outcome.value == result,
                  "\(name) returns the expected answer (\(outcome.error ?? outcome.value ?? "no value"))")
        }

        verify("short confirmation", source: "lister.ui.confirm('Continue?', 'One line of detail.')",
               response: "OK", result: "true", overflows: false)
        verify("long detail", source: #"lister.ui.confirm('Copy these files?', 'A file to copy\n'.repeat(250) + 'Last file')"#,
               response: "Cancel", result: "false", overflows: true, textSuffix: "Last file")
        verify("long title", source: "lister.ui.confirm('LongFilenameWithoutSpaces'.repeat(250))",
               response: "OK", result: "true", overflows: true, textSuffix: "LongFilenameWithoutSpaces")
        verify("long alert", source: #"lister.ui.alert('Notice', 'A line of text\n'.repeat(250))"#,
               response: "OK", result: nil, overflows: true, buttonCount: 1)
        verify("long prompt", source: #"lister.ui.prompt('A line of text\n'.repeat(250), 'Initial value')"#,
               response: "OK", result: "Initial value", overflows: true)
        verify("large form", source: """
            lister.ui.form(Array.from({ length: 60 }, (_, i) => ({ id: `field${i}`, label: `Field ${i}` }))) === null
            """, response: "Cancel", result: "true", overflows: true)

        if failed { exit(1) }
    }

    /// `--verify-script-console`: the Run Function sheet runs JavaScript, keeps
    /// variables between runs, awaits promises and reports errors.
    static func verifyScriptConsole(_ controller: MainWindowController) {
        var failed = false
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "ok" : "FAIL")\tconsole: \(message)")
            if !condition { failed = true }
        }
        Preferences.shared.runFunctionUsesOpus = false
        let sheet = RunFunctionSheet(controller: controller)
        _ = sheet.view

        check(sheet.run("const answer = 6 * 7").succeeded, "a declaration runs")
        check(sheet.run("answer").summary == "→ 42", "variables persist between runs")
        check(sheet.run("console.log('hello'); lister.activePane.side").summary == "hello\n→ left",
              "console.log lines are shown before the result")
        check(sheet.run("await lister.wait(20); 'later'").summary == "→ later", "top-level await works")
        check(sheet.run("lister.wait(20).then(() => [1, 2])").summary == "→ [1,2]", "a returned promise is awaited")
        let error = sheet.run("nope()")
        check(!error.succeeded && error.summary.hasPrefix("Error: ReferenceError"), "errors are reported")

        Preferences.shared.runFunctionUsesOpus = true
        let opus = RunFunctionSheet(controller: controller)
        _ = opus.view
        check(opus.run("Select ALL").summary.hasPrefix("Select"), "the Opus mode still runs Opus commands")

        Preferences.shared.scriptDebugging = true
        let debuggable = ScriptEngine(controller: controller, name: "Lister — check.js")
        check(debuggable.isInspectable && debuggable.name == "Lister — check.js",
              "with debugging allowed, scripts are inspectable under their name")
        Preferences.shared.scriptDebugging = false
        check(!ScriptEngine(controller: controller).isInspectable, "scripts are not inspectable by default")
        let located = ScriptEngine(controller: controller).runToCompletion("\n\nnope()", name: "lines.js")
        check(located.error?.contains("line 3") == true, "errors give the line in the script (\(located.error ?? ""))")

        Preferences.shared.runFunctionUsesOpus = false
        _ = sheet.run("lister.ui.toast('Copied 3 files', 600)")
        check(Toast.current(in: controller.window)?.text == "Copied 3 files", "a toast shows its text")
        let faded = Date(timeIntervalSinceNow: 1.2)
        while Date() < faded { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) }
        check(Toast.current(in: controller.window) == nil, "a toast disappears after its timeout")
        _ = sheet.run("lister.ui.toast('long', 60000)")
        let capped = Date(timeIntervalSinceNow: 10.8)
        while Date() < capped { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) }
        check(Toast.current(in: controller.window) == nil, "a toast's timeout is capped")

        let volumeEngine = ScriptEngine(controller: controller)
        _ = volumeEngine.runToCompletion("""
        globalThis.mounts = [];
        globalThis.unmounts = [];
        lister.on("volumeMount", e => mounts.push(`${e.type}|${e.name}|${e.path}|${e.ejectable}`));
        lister.on("volumeUnmount", e => unmounts.push(`${e.type}|${e.name}|${e.path}`));
        """, name: "volume.js")
        let volumePath = FileManager.default.temporaryDirectory
        NSWorkspace.shared.notificationCenter.post(
            name: NSWorkspace.didMountNotification, object: NSWorkspace.shared,
            userInfo: [NSWorkspace.volumeURLUserInfoKey: volumePath])
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        let mount = volumeEngine.runToCompletion("return mounts[0] ?? ''", name: "volume.js")
        check(mount.value?.hasPrefix("volumeMount|") == true && mount.value?.contains(volumePath.path) == true,
              "volumeMount reports a mounted volume")
        NSWorkspace.shared.notificationCenter.post(
            name: NSWorkspace.didUnmountNotification, object: NSWorkspace.shared,
            userInfo: [NSWorkspace.volumeURLUserInfoKey: volumePath])
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        let unmount = volumeEngine.runToCompletion("return unmounts[0] ?? ''", name: "volume.js")
        check(unmount.value?.hasPrefix("volumeUnmount|") == true && unmount.value?.contains(volumePath.path) == true,
              "volumeUnmount reports an unmounted volume")

        Preferences.shared.runFunctionUsesOpus = false
        RunFunctionSheet.present(for: controller)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
        if let window = controller.window?.attachedSheet, let shown = window.contentViewController as? RunFunctionSheet {
            check(window.styleMask.contains(.resizable), "the sheet can be resized")
            let before = window.frame.size
            shown.submit("'x'.repeat(100000)")
            shown.submit("lister")
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
            check(window.frame.size == before && before.width <= 800,
                  "long results scroll instead of growing the sheet (\(Int(window.frame.width))×\(Int(window.frame.height)))")
            check(shown.transcript.contains("more characters") && shown.transcript.contains("> lister"),
                  "the transcript keeps each run and cuts huge results")
            check(shown.transcript.contains("\"activePane\"") && !shown.transcript.contains("\"PATH\""),
                  "printing lister shows a summary, not the environment")
            check(shown.submitWithCommandReturn("'cmd' + 'return'") && shown.transcript.contains("cmdreturn"),
                  "Cmd-Return runs the input")
            check(shown.pressReturnInserts("let a = 1"), "Return adds a line instead of running")
            window.setContentSize(NSSize(width: 900, height: 600))
            check(window.frame.width > before.width, "a larger size sticks")
            controller.window?.endSheet(window)
        } else {
            check(false, "the sheet opens")
        }
        if failed { exit(1) }
    }

    /// `--verify-script-commands`: scripts in the Scripts folder register
    /// commands that reach the menu, the palette and Settings → Hotkeys, and
    /// only run once allowed.
    static func verifyScriptCommands(_ controller: MainWindowController) {
        var failed = false
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "ok" : "FAIL")\tscript commands: \(message)")
            if !condition { failed = true }
        }
        func settle() { waitIdle(controller, max: 0.6) }
        if NSApp.mainMenu == nil { AppMenu.install() }

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lister-scripts-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        ScriptLibrary.folder = folder
        Preferences.shared.scriptsReloadAutomatically = false

        let good = folder.appendingPathComponent("text.js")
        let source = """
        lister.commands.register({ id: "select-text", title: "Select Text Files",
          run: () => lister.activePane.select(lister.activePane.items.filter(f => f.ext === "txt")) })
        lister.commands.register({ id: "fails", title: "Always Fails", run: async () => { await lister.wait(10); throw new Error("on purpose") } })
        lister.toolbar.on("backup", () => lister.ui.toast("backup clicked"))
        lister.columns.add({ id: "shout", title: "Shout", value: f => f.name.toUpperCase() })
        lister.columns.add({ id: "later", title: "Later", align: "right", value: async f => { await lister.wait(20); return f.size + 1 } })
        lister.columns.add({ id: "boom", title: "Boom", value: f => { throw new Error("column on purpose") } })
        """
        try? source.write(to: good, atomically: true, encoding: .utf8)
        try? "lister.commands.register({ id: 'nope', title: 'Broken', run: 1 })".write(
            to: folder.appendingPathComponent("broken.js"), atomically: true, encoding: .utf8)

        let originalToolbar = Preferences.shared.toolbarButtons
        defer { ToolbarRegistry.shared.setDefinitions(originalToolbar) }
        ToolbarRegistry.shared.setDefinitions([
            ToolbarButton(id: "backup", title: "Back Up", tooltip: "Copy to the backup disk",
                          symbol: "externaldrive", visible: false),
        ])

        let library = ScriptLibrary.shared
        let confirmations = Interaction.confirmationCount
        library.load()
        check(library.commands.isEmpty && Interaction.confirmationCount == confirmations + 2,
              "scripts that were not allowed do not run, and each is asked about")
        library.load()
        check(Interaction.confirmationCount == confirmations + 2, "a declined script is not asked about again this session")

        for file in [good, folder.appendingPathComponent("broken.js")] {
            let data = (try? Data(contentsOf: file)) ?? Data()
            Preferences.shared.trustedScripts[file.standardizedFileURL.path] = ScriptLibrary.hash(data)
        }
        library.load()
        check(library.commands.map(\.id).sorted() == ["fails", "select-text"], "allowed scripts register their commands")
        check(ToolbarRegistry.shared.hasHandler("backup"), "scripts can handle toolbar buttons")
        ToolbarRegistry.shared.show("backup")
        let toolbarID = ToolbarRegistry.shared.itemIdentifier(for: "backup")
        let customItem = controller.window?.toolbar?.items.first { $0.itemIdentifier == toolbarID }
        check(customItem != nil && customItem?.isEnabled == true, "showing a toolbar button adds it enabled")
        if let customItem, let action = customItem.action {
            _ = NSApp.sendAction(action, to: customItem.target, from: customItem)
        }
        settle()
        check(Toast.current(in: controller.window)?.text == "backup clicked", "clicking a toolbar button runs its script")
        ToolbarRegistry.shared.hide("backup")
        check(controller.window?.toolbar?.items.contains { $0.itemIdentifier == toolbarID } == false,
              "hiding a toolbar button removes it")
        ToolbarRegistry.shared.show("backup")
        check(FileManager.default.fileExists(atPath: folder.appendingPathComponent(ScriptTypes.fileName).path)
              && FileManager.default.fileExists(atPath: folder.appendingPathComponent(ScriptTypes.configName).path)
              && FileManager.default.fileExists(atPath: folder.appendingPathComponent(ScriptTypes.agentsName).path),
              "the Scripts folder gets type definitions and an agent guide for editors")
        let config = folder.appendingPathComponent(ScriptTypes.configName)
        try? "{}".write(to: config, atomically: true, encoding: .utf8)
        ScriptLibrary.writeTypes()
        check((try? String(contentsOf: config, encoding: .utf8)) == "{}", "an existing jsconfig.json is left alone")
        check(library.problems.contains { $0.hasPrefix("broken.js") && $0.contains("run function") }, "a broken script is reported")

        let menu = ScriptLibrary.scriptsMenu()
        check(NSApp.mainMenu?.items.contains { $0.submenu?.title == ScriptLibrary.menuTitle } == false,
              "Scripts is a submenu of Tools, not a top-level menu")
        check(menu?.items.map(\.title).prefix(2) == ["Always Fails", "Select Text Files"], "the Scripts menu lists the commands")
        check(menu?.items.contains { $0.title == "Reload Scripts" } == true, "the Scripts menu can reload scripts")
        check(HotkeyRegistry.shared.commands.contains { $0.id == "script.select-text" }, "script commands can be given hotkeys")

        let pane = controller.activePaneRef
        let files = folder.appendingPathComponent("files")
        try? FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        for name in ["a.txt", "b.txt", "c.png"] { FileManager.default.createFile(atPath: files.appendingPathComponent(name).path, contents: Data()) }
        pane.navigate(to: files)
        settle()
        pane.deselectAll()
        let entry = CommandCatalog.build(for: controller).first { $0.title == "Select Text Files" }
        check(entry != nil, "the command palette finds script commands")
        _ = entry?.run(controller)
        settle()
        check(pane.selectedItems.map(\.name).sorted() == ["a.txt", "b.txt"],
              "running the command acts on the window")

        check(ScriptColumns.shared.columns.map(\.identifier) == ["script.shout", "script.later", "script.boom"],
              "scripts add columns")
        let details = pane.detailsView!
        pane.setViewMode(.details)
        ListerActions(controller: controller).setColumns(pane, ["name", "script.shout", "script.later", "script.boom", "size"])
        settle()
        check(ListerActions(controller: controller).columns(pane) == ["name", "script.shout", "script.later", "script.boom", "size"],
              "a script column can be shown and placed")
        check(details.displayedText(column: "script.shout", named: "a.txt") == "A.TXT", "a script column shows its value")
        _ = details.displayedText(column: "script.later", named: "c.png")
        settle()
        check(details.displayedText(column: "script.later", named: "c.png") == "1", "a promised value fills in later")
        check(details.displayedText(column: "script.boom", named: "a.txt") == "", "a failing column shows nothing")
        let menuForColumns = NSMenu()
        details.menuNeedsUpdate(menuForColumns)
        check(menuForColumns.items.contains { $0.title == "Shout" && $0.state == .on }, "the column header menu lists script columns")

        DebugLog.shared.clear()
        _ = CommandCatalog.build(for: controller).first { $0.title == "Always Fails" }?.run(controller)
        settle()
        check(DebugLog.shared.entries.contains { $0.level == .error && $0.message.contains("on purpose") },
              "a failing command is logged")

        try? (source + "\n// edited").write(to: good, atomically: true, encoding: .utf8)
        library.load()
        check(!library.commands.contains { $0.id == "select-text" }, "a changed script must be allowed again")
        check(!ToolbarRegistry.shared.hasHandler("backup")
              && controller.window?.toolbar?.items.first(where: { $0.itemIdentifier == toolbarID })?.isEnabled == false,
              "toolbar buttons disable when their script stops")
        ToolbarRegistry.shared.hide("backup")
        check(ScriptColumns.shared.columns.isEmpty && !ListerActions(controller: controller).columns(pane).contains("script.shout"),
              "columns go away with their script")

        // Automatic reloading picks up a new script; startup and program settings.
        Preferences.shared.trustedScripts[folder.appendingPathComponent("added.js").standardizedFileURL.path] =
            ScriptLibrary.hash(Data("lister.commands.register({ id: 'added', run: () => {} })".utf8))
        Preferences.shared.scriptsReloadAutomatically = true
        library.updateWatcher()
        try? "lister.commands.register({ id: 'added', run: () => {} })".write(
            to: folder.appendingPathComponent("added.js"), atomically: true, encoding: .utf8)
        let deadline = Date(timeIntervalSinceNow: 4)
        while !library.commands.contains(where: { $0.id == "added" }) && Date() < deadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        }
        check(library.commands.contains { $0.id == "added" }, "a saved script reloads automatically")
        Preferences.shared.scriptsReloadAutomatically = false
        library.updateWatcher()

        Preferences.shared.scriptsRunPrograms = false
        let blocked = ScriptEngine(controller: controller)
            .runToCompletion("try { lister.execSync(['true']); return 'ran' } catch (e) { return e.message }", name: "exec")
        check(blocked.value?.contains("turned off") == true, "running programs can be turned off (\(blocked.value ?? blocked.error ?? ""))")
        Preferences.shared.scriptsRunPrograms = true

        Preferences.shared.scriptsAllowNetwork = false
        let offline = ScriptEngine(controller: controller)
            .runToCompletion("try { await lister.http('https://example.com'); return 'sent' } catch (e) { return e.message }", name: "http")
        check(offline.value?.contains("turned off") == true, "network access can be turned off (\(offline.value ?? offline.error ?? ""))")
        Preferences.shared.scriptsAllowNetwork = true

        let progressEngine = ScriptEngine(controller: controller)
        _ = progressEngine.runToCompletion("""
            globalThis.p = lister.ui.progress({ title: "Copying", total: 4 });
            p.advance("one.txt"); p.advance("two.txt");
            """, name: "progress")
        let shown = progressEngine.openProgress.first
        check(shown?.isVisible == true && shown?.title == "Copying" && shown?.status == "two.txt" && shown?.fraction == 0.5,
              "a progress panel shows title, status and fraction")
        _ = progressEngine.runToCompletion("p.close()", name: "progress")
        check(progressEngine.openProgress.isEmpty && shown?.isVisible == false, "a progress panel closes")
        _ = progressEngine.runToCompletion(
            "try { await lister.ui.withProgress('Busy', async () => { throw new Error('x') }) } catch (_) {}", name: "progress")
        check(progressEngine.openProgress.isEmpty, "withProgress closes its panel when the work throws")
        let settings = ScriptSettingsViewController()
        _ = settings.view
        settings.setFolder(folder.path)
        check(Preferences.shared.scriptsFolder == folder.path && settings.folderPath.url?.standardizedFileURL == folder.standardizedFileURL,
              "Settings shows the Scripts folder")
        settings.loadAtStartup.state = .off
        settings.apply()
        check(!Preferences.shared.scriptsLoadAtStartup, "loading scripts at startup can be turned off")
        if failed { exit(1) }
    }
}
