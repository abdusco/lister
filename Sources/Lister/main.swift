import AppKit
import ListerCore

let app = NSApplication.shared

// `--write-script-types DIR` writes the editor files scripts get and exits,
// so scripts/check-script-types.sh can type-check them.
if let flag = CommandLine.arguments.firstIndex(of: "--write-script-types"), flag + 1 < CommandLine.arguments.count {
    ScriptLibrary.folder = URL(fileURLWithPath: CommandLine.arguments[flag + 1], isDirectory: true)
    try? FileManager.default.createDirectory(at: ScriptLibrary.folder, withIntermediateDirectories: true)
    ScriptLibrary.writeTypes()
    exit(0)
}

let delegate = AppDelegate()
app.delegate = delegate

// A self-test run never activates, so it cannot take focus from whatever the
// person is doing. A normal launch behaves like any other app. A screenshot run
// is the exception: its window has to be the active one for the picture to show
// the active look, and an app that launched as an accessory cannot claim it.
let selftest = SelfTest.options(from: CommandLine.arguments)
app.setActivationPolicy(selftest == nil || selftest?.screenCapture == true ? .regular : .prohibited)
app.run()
