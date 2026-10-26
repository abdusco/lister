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
        let engine = ScriptEngine(controller: controller)
        let outcome = engine.runToCompletion(source, name: (path as NSString).lastPathComponent)
        if let error = outcome.error {
            print("FAIL\tscript \((path as NSString).lastPathComponent): \(error)")
            exit(1)
        }
        print("script\t\((path as NSString).lastPathComponent)\t\(outcome.value ?? "done")")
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
        if failed { exit(1) }
    }
}
