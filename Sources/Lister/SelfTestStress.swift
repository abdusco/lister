import AppKit
import ListerCore

extension SelfTest {
    /// Diagnostic, not a pass/fail check: creates a large folder, measures the
    /// listing path and prints tab-separated timings. Run it manually with
    /// `--stress-files 10000`.
    static func stressFiles(_ controller: MainWindowController, count: Int) {
        let fm = FileManager.default
        let supplied = ProcessInfo.processInfo.environment["LISTER_STRESS_DIR"]
        let root = supplied.map { URL(fileURLWithPath: $0) }
            ?? fm.temporaryDirectory.appendingPathComponent("lister-stress-\(count)-\(UUID().uuidString)")
        let createdHere = supplied == nil
        if createdHere { try? fm.createDirectory(at: root, withIntermediateDirectories: true) }
        defer { if createdHere { try? fm.removeItem(at: root) } }

        func milliseconds(_ start: Date) -> Int { Int(Date().timeIntervalSince(start) * 1000) }
        func bench(_ name: String, _ start: Date, _ detail: String = "") {
            print("bench\t\(name)\t\(milliseconds(start))ms\t\(detail)")
        }

        let createStart = Date()
        if createdHere {
            for index in 0..<count {
                let name = String(format: "file-%06d.txt", index)
                fm.createFile(atPath: root.appendingPathComponent(name).path, contents: Data())
            }
        }
        let expected = (try? fm.contentsOfDirectory(atPath: root.path).count) ?? count
        bench("create", createStart, "\(expected) files")

        let coreStart = Date()
        let direct = DirectoryModel.read(url: root, order: .default,
                                         filter: FileFilter(pattern: ""), flat: .off)
        bench("core-load", coreStart, "\(direct.allItems.count) items")

        let pane = controller.activePaneRef
        pane.setViewMode(.details)
        let loadStart = Date()
        pane.navigate(to: root)
        let deadline = Date().addingTimeInterval(60)
        while pane.allItems.count != expected && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        pane.view.layoutSubtreeIfNeeded()
        pane.view.displayIfNeeded()
        bench("load", loadStart, "\(pane.allItems.count) items")
        while !pane.isLoaded && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.002))
        }
        bench("metadata-complete", loadStart, pane.isLoaded ? "complete" : "timed out")

        // Alternate actual navigation, including first layout/display, against
        // the complete-reader baseline. Leave the folder between trials so an
        // in-place table update cannot masquerade as a faster first display.
        for trial in 0..<4 {
            for staged in (trial % 2 == 0 ? [false, true] : [true, false]) {
                pane.navigate(to: root.deletingLastPathComponent())
                let awayDeadline = Date().addingTimeInterval(60)
                while !pane.isLoaded && Date() < awayDeadline {
                    RunLoop.main.run(until: Date().addingTimeInterval(0.002))
                }
                pane.forceCompleteMetadataForTesting = !staged
                var first = false
                pane.onEssentialListingForTesting = { first = true }
                let start = Date()
                pane.navigate(to: root)
                let deadline = Date().addingTimeInterval(60)
                while !first && !pane.isLoaded && Date() < deadline {
                    RunLoop.main.run(until: Date().addingTimeInterval(0.001))
                }
                pane.view.layoutSubtreeIfNeeded()
                pane.view.displayIfNeeded()
                let mode = staged ? "staged" : "complete"
                bench("\(mode)-first", start, "trial \(trial + 1)")
                while !pane.isLoaded && Date() < deadline {
                    RunLoop.main.run(until: Date().addingTimeInterval(0.002))
                }
                bench("\(mode)-settled", start, "trial \(trial + 1)")
                pane.onEssentialListingForTesting = nil
            }
        }
        pane.forceCompleteMetadataForTesting = false

        let selectStart = Date()
        pane.selectRows(IndexSet(integersIn: 0..<pane.allItems.count))
        bench("select-all", selectStart, "\(pane.selectionCount) selected")

        _ = OpusRunner(controller: controller).run("Set CHECKBOXMODE=on")
        let checkStart = Date()
        controller.toggleQuickLook(nil)
        bench("check-all", checkStart, "\(pane.checkedCount) checked")

        let filterStart = Date()
        pane.filterText = "0001"
        bench("filter", filterStart, "\(pane.allItems.count) shown")
        let clearStart = Date()
        pane.filterText = ""
        bench("filter-clear", clearStart, "\(pane.allItems.count) shown")

        for mode in [ViewMode.list, .icons, .columns, .details] {
            let start = Date()
            pane.setViewMode(mode)
            bench("view-\(mode.rawValue)", start)
        }

        let palette = CommandPalette(controller: controller)
        _ = palette.view
        let paletteStart = Date()
        for index in 0..<200 {
            palette.setQueryForTesting(index % 2 == 0 ? "re" : "file")
        }
        bench("palette-search", paletteStart, "200 searches")
    }
}
