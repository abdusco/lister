import AppKit
import ListerCore

extension SelfTest {
    static func verifyInlineRenameKeys(_ controller: MainWindowController) {
        var failed = false
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "ok" : "FAIL")\t\(message)")
            if !condition { failed = true }
        }
        func settle(_ seconds: TimeInterval = 0.8) {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
        }
        func editor() -> NSTextView? { controller.window?.firstResponder as? NSTextView }
        func press(_ keyCode: UInt16, _ flags: NSEvent.ModifierFlags = []) {
            guard let window = controller.window,
                  let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                               windowNumber: window.windowNumber, context: nil, characters: "",
                                               charactersIgnoringModifiers: "", isARepeat: false, keyCode: keyCode)
            else { return }
            _ = InlineRenamer.active?.simulate(event)
        }
        let f2: UInt16 = 120, up: UInt16 = 126, down: UInt16 = 125, home: UInt16 = 115
        let keyU: UInt16 = 32, keyL: UInt16 = 37, keyE: UInt16 = 14, keyDot: UInt16 = 47

        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("inline-keys-\(UUID().uuidString)")
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        for name in ["a.txt", "b.txt", "c.txt"] {
            fm.createFile(atPath: root.appendingPathComponent(name).path, contents: Data(name.utf8))
        }
        defer { try? fm.removeItem(at: root) }

        let pane = controller.activePaneRef
        pane.navigate(to: root)
        settle(0.3)
        guard let first = pane.allItems.first(where: { $0.name == "a.txt" }) else {
            check(false, "inline keys: fixture is listed")
            exit(1)
        }
        pane.beginInlineRename(first)
        settle(0.2)
        check(editor()?.selectedRange == NSRange(location: 0, length: 1), "inline keys: the stem is selected first")
        press(f2)
        check(editor()?.selectedRange == NSRange(location: 2, length: 3), "inline keys: F2 selects the extension")
        press(f2)
        check(editor()?.selectedRange == NSRange(location: 0, length: 5), "inline keys: F2 again selects the whole name")
        press(f2)
        check(editor()?.selectedRange == NSRange(location: 0, length: 1), "inline keys: F2 wraps back to the stem")
        press(keyE, .control)
        check(editor()?.selectedRange == NSRange(location: 2, length: 3), "inline keys: Control-E selects the extension")
        press(keyU, .control)
        check(editor()?.string == "A.TXT", "inline keys: Control-U upper-cases")
        press(keyL, .control)
        check(editor()?.string == "a.txt", "inline keys: Control-L lower-cases")
        editor()?.string = "x_y.z.txt"
        editor()?.selectedRange = NSRange(location: 0, length: 5)
        press(keyDot, .control)
        check(editor()?.string == "x y z.txt", "inline keys: Control-. turns separators into spaces")
        editor()?.string = "x.txt"

        press(down)
        check(editor()?.string == "b.txt", "inline keys: Down moves the editor to the next file at once")
        settle()
        check(fm.fileExists(atPath: root.appendingPathComponent("x.txt").path), "inline keys: Down commits the name")
        check(editor()?.string == "b.txt", "inline keys: the editor survives the rename's reload")

        press(up, [.control, .shift])
        check(editor()?.string == "x.txt", "inline keys: Control-Shift-Up copies the previous file's new name")
        press(down, [.control, .shift])
        press(down, [.control, .shift])
        check(editor()?.string == "c.txt", "inline keys: Control-Shift-Down copies the next file's name")
        press(home, [.control, .shift])
        check(editor()?.string == "b.txt", "inline keys: Control-Shift-Home restores the original name")
        press(up, .control)
        check(editor()?.string == "x.txt", "inline keys: Control-Up recalls the last typed name")
        press(down, .control)
        check(editor()?.string == "b.txt", "inline keys: Control-Down returns to the draft")

        editor()?.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        settle(0.3)
        check(editor() == nil, "inline keys: Escape leaves rename mode")
        let names = (try? fm.contentsOfDirectory(atPath: root.path))?.sorted() ?? []
        check(names == ["b.txt", "c.txt", "x.txt"], "inline keys: Escape leaves the other names alone")

        pane.selectAll()
        InlineRenamer.nextSelection = .ext
        pane.renameInline(selection: .ext, single: false)
        settle(0.2)
        check(editor()?.selectedRange == NSRange(location: 2, length: 3), "inline keys: Rename INLINE=ext selects the extension")
        editor()?.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        settle(0.2)

        if failed { exit(1) }
    }
}
