import AppKit
import ListerCore

extension SelfTest {
    /// A Settings checkbox must apply at once, even with a big folder open.
    static func verifySettingsSpeed(_ controller: MainWindowController) {
        var failed = false
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "ok" : "FAIL")\t\(message)")
            if !condition { failed = true }
        }
        func settle(_ seconds: TimeInterval = 0.4) { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)) }
        func seconds(_ work: () -> Void) -> TimeInterval {
            let start = Date()
            work()
            return Date().timeIntervalSince(start)
        }

        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("settings-speed-\(UUID().uuidString)")
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        for number in 0..<4000 {
            fm.createFile(atPath: root.appendingPathComponent("file-\(number).txt").path, contents: nil)
        }
        defer { try? fm.removeItem(at: root) }
        controller.activePaneRef.navigate(to: root)
        settle(1.5)

        PreferencesWindow.present()
        settle()
        guard let general = PreferencesWindow.current?.viewController(for: "general") as? GeneralSettingsViewController else { exit(1) }

        let unrelated = seconds { general.click("confirm") }
        print("info\tunrelated checkbox: \(Int(unrelated * 1000)) ms")
        check(unrelated < 0.05, "a setting that does not concern the listing applies at once")
        general.click("confirm")
        // A listing setting refreshes the cells on screen instead of building
        // new ones; the redraw that follows the click is counted too.
        var slowest: TimeInterval = 0
        for name in ["hidden", "foldersFirst", "caseSensitive", "folderSizes", "expandable"] {
            let time = seconds {
                general.click(name)
                controller.window?.displayIfNeeded()
            }
            print("info\t\(name) checkbox with redraw: \(Int(time * 1000)) ms")
            slowest = max(slowest, time)
            general.click(name)
            settle(0.3)
        }
        check(slowest < 0.2, "a listing setting applies promptly")
        PreferencesWindow.current?.window?.close()
        if failed { exit(1) }
    }
}
