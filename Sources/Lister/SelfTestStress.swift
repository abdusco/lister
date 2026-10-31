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
        bench("load", loadStart, "\(pane.allItems.count) items")

        // Isolate main-thread table application from directory reads and pane
        // selection/status work. Include layout/display; these are CPU-side
        // off-screen timings, not window-server presentation or frame times.
        let table = pane.detailsView!
        let items = direct.visibleItems
        // Independent URL/resource-value objects, as in a real disk refresh;
        // alternate snapshots so unchanged trials aren't just pointer equality.
        let reread = DirectoryModel.read(url: root, order: .default,
                                        filter: FileFilter(pattern: ""), flat: .off).visibleItems
        if let first = items.first {
            let extra = FileItem(ghostOf: first, at: root.appendingPathComponent("zz-benchmark-extra.txt"))
            table.onUpdatePhaseForTesting = { name, elapsed in
                print(String(format: "render-phase\t%@\t%.2f ms", name, elapsed))
            }
            for trial in 1...5 {
                let current = trial.isMultiple(of: 2) ? reread : items
                for (name, snapshot) in [("unchanged", current), ("insert", current + [extra]), ("remove", current)] {
                    let start = ProcessInfo.processInfo.systemUptime
                    table.update(items: snapshot, baseURL: root, sortOrder: .default)
                    table.layoutSubtreeIfNeeded()
                    table.displayIfNeeded()
                    print(String(format: "render\t%@\ttrial %d\t%.2f ms\t%d items", name, trial,
                                 (ProcessInfo.processInfo.systemUptime - start) * 1000, snapshot.count))
                }
            }
            table.onUpdatePhaseForTesting = nil
            // Use entries beyond the initial viewport to exercise cold paths.
            let sample = Array(items.suffix(200))
            for pass in ["cold", "warm"] {
                let start = ProcessInfo.processInfo.systemUptime
                for item in sample { _ = FileIconProvider.icon(for: item, size: 16) }
                print(String(format: "render\ticons-%@\t%.2f ms\t%d icons", pass,
                             (ProcessInfo.processInfo.systemUptime - start) * 1000, sample.count))
            }
        }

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
