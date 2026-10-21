import AppKit
import ListerCore

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate

// A self-test run never activates, so it cannot take focus from whatever the
// person is doing. A normal launch behaves like any other app.
app.setActivationPolicy(SelfTest.options(from: CommandLine.arguments) == nil ? .regular : .prohibited)
app.run()
