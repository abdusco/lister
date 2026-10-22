import AppKit
import ListerCore

extension SelfTest {
    static func verifyBatchInlineRename(_ controller: MainWindowController) {
        var failed = false
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "ok" : "FAIL")\t\(message)")
            if !condition { failed = true }
        }
        func settle(_ seconds: TimeInterval = 0.8) {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
        }
        func editor() -> NSTextView? { controller.window?.firstResponder as? NSTextView }
        func accept(_ name: String) {
            let field = editor()
            check(field != nil, "batch rename: the next row has an editor")
            field?.string = name
            field?.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            settle()
        }

        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("batch-inline-\(UUID().uuidString)")
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        for name in ["a.txt", "b.txt"] {
            fm.createFile(atPath: root.appendingPathComponent(name).path, contents: Data(name.utf8))
        }
        defer { try? fm.removeItem(at: root) }

        let pane = controller.activePaneRef
        pane.navigate(to: root)
        settle(0.3)
        pane.selectAll()
        pane.perform(.renameInline, on: nil)
        settle(0.2)
        check(editor()?.string == "a.txt", "batch rename: starts with the first selected item")
        accept("ay.txt")
        check(fm.fileExists(atPath: root.appendingPathComponent("ay.txt").path),
              "batch rename: the first name is committed")
        check(editor()?.string == "b.txt", "batch rename: the editor advances to the next item")
        accept("bee.txt")
        let names = (try? fm.contentsOfDirectory(atPath: root.path))?.sorted() ?? []
        check(names == ["ay.txt", "bee.txt"], "batch rename: every item is renamed in order")
        check(editor() == nil, "batch rename: the run ends after the last item")

        if failed { exit(1) }
    }
}
