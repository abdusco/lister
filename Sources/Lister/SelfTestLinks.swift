import AppKit
import ListerCore

extension SelfTest {
    /// File ▸ Make Alias / Make Symbolic Link (here and in the other pane),
    /// Show Original, and Opus's `Copy MAKELINK`.
    static func verifyLinks(_ controller: MainWindowController) {
        var failed = false
        func check(_ value: Bool, _ message: String) {
            print("\(value ? "ok" : "FAIL")\t\(message)")
            if !value { failed = true }
        }
        func settle(_ seconds: TimeInterval = 0.8) {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
        }
        func link(_ url: URL) -> String? {
            (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path))
                .map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path }
        }

        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("lister-links-\(UUID().uuidString)").resolvingSymlinksInPath()
        let left = root.appendingPathComponent("left")
        let right = root.appendingPathComponent("right")
        let source = left.appendingPathComponent("notes.txt")
        do {
            for path in [left, right] { try fm.createDirectory(at: path, withIntermediateDirectories: true) }
            try Data("notes".utf8).write(to: source)
        } catch {
            check(false, "links fixture: \(error.localizedDescription)")
            exit(1)
        }
        defer { try? fm.removeItem(at: root) }
        let sourcePath = source.resolvingSymlinksInPath().path

        controller.setDualPane(true)
        let pane = controller.activePaneRef
        let other = pane === controller.leftPane ? controller.rightPane! : controller.leftPane!
        pane.navigate(to: left)
        other.navigate(to: right)
        settle(0.5)

        func selectNotes() {
            pane.selectMatching("notes.txt", action: .select)
            settle(0.1)
        }

        selectNotes()
        controller.makeAlias(nil)
        settle()
        let alias = left.appendingPathComponent("notes.txt alias")
        check((try? alias.resourceValues(forKeys: [.isAliasFileKey]))?.isAliasFile == true,
              "links: Make Alias puts a Finder alias beside the file")

        selectNotes()
        controller.makeSymbolicLink(nil)
        settle()
        check(link(left.appendingPathComponent("notes link.txt")) == sourcePath,
              "links: Make Symbolic Link puts a link beside the file")

        selectNotes()
        controller.makeAliasInOtherPane(nil)
        settle()
        check(fm.fileExists(atPath: right.appendingPathComponent("notes.txt alias").path),
              "links: Make Alias in Other Pane makes the alias in the destination")

        selectNotes()
        controller.makeSymbolicLinkInOtherPane(nil)
        settle()
        check(link(right.appendingPathComponent("notes.txt")) == sourcePath,
              "links: Make Symbolic Link in Other Pane keeps the original's name")

        controller.undo(nil)
        settle()
        check(link(right.appendingPathComponent("notes.txt")) == nil, "links: Undo removes the last link")

        try? fm.removeItem(at: right.appendingPathComponent("notes.txt alias"))
        selectNotes()
        _ = OpusRunner(controller: controller).run("Copy MAKELINK")
        settle()
        check(link(right.appendingPathComponent("notes.txt")) == sourcePath,
              "links: Copy MAKELINK links into the destination")

        // Show Original from the link in the other pane jumps to the file.
        other.navigate(to: right)
        settle(0.5)
        other.selectMatching("notes.txt", action: .select)
        settle(0.1)
        other.perform(.showOriginal, on: nil)
        settle()
        check(other.currentURL.standardizedFileURL == left.standardizedFileURL,
              "links: Show Original opens the original's folder")
        check(other.selectedItems.map(\.name) == ["notes.txt"], "links: Show Original selects the original")

        if failed { exit(1) }
    }
}
