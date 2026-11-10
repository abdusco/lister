import Foundation

// Listings: status bar, folder sizes, renaming, dates, sorting, compare, duplicates, filters, flat view.
// Moved out of main.swift unchanged; main.swift calls runListingChecks().

func runListingChecks() {
    // MARK: - Status bar definitions
    //
    // The definitions are Opus's own, taken from the language pack, so these double
    // as a check that the engine reads the reference program's syntax.

    if want("Status bar definitions") {
        // The status bar is evaluated against a real listing, so the test builds a
        // real folder rather than synthesised items: hidden-ness and sizes then come
        // from the same code path the app uses.
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("lister-statusbar-\(UUID().uuidString)")
        let manager = FileManager.default
        try? manager.createDirectory(at: root.appendingPathComponent("Alpha"), withIntermediateDirectories: true)
        try? manager.createDirectory(at: root.appendingPathComponent("Beta"), withIntermediateDirectories: true)
        try? Data(count: 1_000).write(to: root.appendingPathComponent("one.txt"))
        try? Data(count: 2_000).write(to: root.appendingPathComponent("two.txt"))
        try? Data(count: 3_000).write(to: root.appendingPathComponent("three.pdf"))
        try? Data(count: 10).write(to: root.appendingPathComponent(".hidden"))
        defer { try? manager.removeItem(at: root) }

        let listing = DirectoryModel.read(url: root, order: .default,
                                          filter: FileFilter(pattern: "", showHidden: false))
        let files = listing.visibleItems.filter { !$0.isDirectory }
        let folders = listing.visibleItems.filter(\.isDirectory)
        checkEqual(folders.count, 2, "status bar fixture: two folders")
        checkEqual(files.count, 3, "status bar fixture: three files")
        checkEqual(listing.allItems.count, 6, "status bar fixture: the hidden file is listed")

        let volume = VolumeInfo(name: "Macintosh HD", fileSystem: "APFS",
                                total: 1_000_000_000_000, free: 400_000_000_000)

        func context(selected: [FileItem] = [],
                     source: Bool = true,
                     disk: VolumeInfo? = volume) -> StatusBarContext {
            StatusBarContext(allItems: listing.allItems,
                             visibleItems: listing.visibleItems,
                             selectedItems: selected,
                             viewMode: .details,
                             isSource: source,
                             volume: disk)
        }

        // Counts, the core of every shipped definition.
        checkEqual(StatusBarDefinition("{sd}/{td} folders, {sf}/{tf} files").text(context()),
                   "0/2 folders, 0/3 files",
                   "status bar: selected/total folder and file counts")
        checkEqual(StatusBarDefinition("{sd}/{td} folders").text(context(selected: [files[0], folders[0]])),
                   "1/2 folders",
                   "status bar: a selection is counted")

        // {h!} hides its block when a value inside is zero. {hi} counts hidden
        // items whether or not they are being displayed, so a context with nothing
        // hidden is built from the visible listing alone.
        let hidden = StatusBarDefinition("{h!} ({hi} hidden) {h!}")
        let nothingHidden = StatusBarContext(allItems: listing.visibleItems,
                                             visibleItems: listing.visibleItems,
                                             volume: nil)
        checkEqual(hidden.text(nothingHidden), "",
                   "status bar: {h!} drops a block whose value is zero")
        checkEqual(hidden.text(context()), "(1 hidden)",
                   "status bar: {h!} keeps the block once the value is non-zero")

        // {h?} hides its block when every value inside is zero.
        let selection = StatusBarDefinition("{h?{si}} {si} selected {h!}")
        checkEqual(selection.text(context()), "", "status bar: {h?} drops a block with no selection")
        checkEqual(selection.text(context(selected: files)), "3 selected",
                   "status bar: {h?} keeps the block once something is selected")

        // {h!{code}} tests one named code rather than the block's contents.
        let disk = StatusBarDefinition("{h!{dt}} {df} free {h!}")
        check(disk.text(context()).contains("free"), "status bar: {h!{dt}} shows when there is a volume")
        checkEqual(disk.text(context(disk: nil)), "",
                   "status bar: {h!{dt}} drops when the folder has no volume behind it")

        // Folder totals: files are 6,000 bytes. Without totals folders add nothing;
        // with them, the folder codes and the combined codes pick them up.
        let sized = StatusBarContext(allItems: listing.allItems,
                                     visibleItems: listing.visibleItems,
                                     selectedItems: [folders[0]],
                                     volume: nil,
                                     folderSizes: [folders[0].url: 400, folders[1].url: 100])
        let totals = StatusBarDefinition("{tbf}|{tbd}|{tb}|{sbf}|{sbd}|{sb}")
        checkEqual(totals.text(context()),
                   [6_000, 0, 6_000, 0, 0, 0].map { Format.bytes(Int64($0)) }.joined(separator: "|"),
                   "status bar: folders add no bytes until their totals are known")
        checkEqual(totals.text(sized),
                   [6_000, 500, 6_500, 0, 400, 400].map { Format.bytes(Int64($0)) }.joined(separator: "|"),
                   "status bar: known folder totals count in the folder and combined byte codes")

        // A definition with a leading empty value must not leave a stray separator.
        checkEqual(StatusBarDefinition("{fl}{||}{ls}").text(context()), "Source",
                   "status bar: an empty value does not leave a leading separator")
        checkEqual(StatusBarDefinition("{ls}{||}{fl}").text(context()), "Source",
                   "status bar: an empty value does not leave a trailing separator")

        // The source/destination distinction is what makes a dual display readable.
        checkEqual(StatusBarDefinition("{ls}").text(context(source: false)), "Dest",
                   "status bar: {ls} reports the destination pane")

        // Layout: {rpad} survives as a gap, {i:dir} as an icon.
        let layout = StatusBarDefinition("{i:dir} {td} {rpad} {df}").resolve(context())
        check(layout.contains { if case .icon("dir") = $0.kind { return true }; return false },
              "status bar: {i:dir} resolves to a folder icon")
        check(layout.contains { if case .gap(let gap) = $0.kind { return gap.kind == .rightPad }; return false },
              "status bar: {rpad} resolves to a right-padding gap")

        // The space between an icon and its value is layout, not an empty value.
        check(layout.contains { element in
            guard case .text(let value) = element.kind else { return false }
            return !value.isEmpty && value.trimmingCharacters(in: .whitespaces).isEmpty
        }, "status bar: the space between an icon and its value survives")

        // {pad30} carries its percentage.
        let padded = StatusBarDefinition("{ls}{pad30}{df}").resolve(context())
        check(padded.contains { if case .gap(let gap) = $0.kind { return gap.kind == .pad && gap.value == 30 }; return false },
              "status bar: {pad30} resolves to a 30% pad")

        // The dual-display definitions suffix codes with L and R.
        checkEqual(StatusBarDefinition("{tdL}/{tdR}").text(context()), "2/2",
                   "status bar: the L and R suffixes are accepted")

        // {bg} is a bar graph, not text.
        let graph = StatusBarDefinition("{bg+w=50,f=2,c1=#68f040,c2=#f06840}").resolve(context())
        check(graph.contains { if case .barGraph(let bar) = $0.kind { return bar.width == 50 }; return false },
              "status bar: {bg+w=50} resolves to a 50pt bar graph")
        check(graph.contains { if case .barGraph(let bar) = $0.kind { return bar.filledColour == "#68f040" }; return false },
              "status bar: {bg} carries its colours")

        // Bytes and volume codes.
        checkEqual(StatusBarDefinition("{ti}").text(context()), "5", "status bar: {ti} is the total item count")
        check(StatusBarDefinition("{df}").text(context()).contains("GB"),
              "status bar: {df} reports free space")
        check(StatusBarDefinition("{tba}").text(context()).contains("KB"),
              "status bar: {tba} reports the total size")
        checkEqual(StatusBarDefinition("{pu}").text(context()), "60",
                   "status bar: {pu} is the percentage of the volume used")
        checkEqual(StatusBarDefinition("{pf}").text(context()), "40",
                   "status bar: {pf} is the percentage free")

        // The shipped default must parse and produce something sensible, with its
        // unimplemented parts (media duration) quietly dropping out.
        let standard = StatusBarDefinition(StatusBarPresets.standard)
        let standardText = standard.text(context(selected: [files[0]]))
        check(standardText.contains("0 / 2"), "status bar: the default definition shows folder counts")
        check(standardText.contains("1 / 3"), "status bar: the default definition shows file counts")
        check(standardText.contains("Source"), "status bar: the default definition shows the lister state")
        check(!standardText.contains("smp3") && !standardText.contains("//"),
              "status bar: comments and unimplemented codes do not leak into the output")

        // Every shipped preset must at least parse without producing stray braces.
        for (name, definition) in StatusBarPresets.all {
            let text = StatusBarDefinition(definition).text(context())
            check(!text.contains("{") && !text.contains("}"),
                  "status bar: preset \"\(name)\" resolves without leaving braces")
        }
    }

    // MARK: - Folder sizes

    if want("Folder sizes") {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lister-foldersize-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        try? fm.createDirectory(at: root.appendingPathComponent("a/b"), withIntermediateDirectories: true)
        try? fm.createDirectory(at: root.appendingPathComponent("empty"), withIntermediateDirectories: true)
        try? Data(count: 10).write(to: root.appendingPathComponent("one"))
        try? Data(count: 100).write(to: root.appendingPathComponent("a/two"))
        try? Data(count: 1000).write(to: root.appendingPathComponent("a/b/three"))
        // A link back to the root must not be followed.
        try? fm.createSymbolicLink(at: root.appendingPathComponent("a/loop"), withDestinationURL: root)

        let result = FolderSize.compute(root)
        check(result != nil, "folder size: completes on a tree containing a symlink loop")
        checkEqual(result?.folders, 3, "folder size: counts nested folders, not the link")
        checkEqual(result?.files, 4, "folder size: counts files and the link itself")
        check((result?.bytes ?? 0) >= 1110 && (result?.bytes ?? 0) < 1110 + 4096,
              "folder size: sums the files beneath, ignoring what the link points at")
        checkEqual(FolderSize.compute(root.appendingPathComponent("empty")),
                   FolderSize.Result(bytes: 0, files: 0, folders: 0), "folder size: empty folder is zero")
        check(FolderSize.compute(root, isCancelled: { true }) == nil, "folder size: cancellation yields no partial total")
    }

    // MARK: - Batch rename

    if want("Batch rename") {
        func rename(_ names: [String], _ configure: (inout BatchRename) -> Void) -> [String] {
            var job = BatchRename()
            configure(&job)
            return job.plan(for: names).map(\.newName)
        }
        func wildcard(_ spec: String) -> (inout BatchRename) -> Void {
            { job in (job.oldPattern, job.newPattern) = BatchRename.parse(spec: spec) }
        }

        // reference: the language pack's prompt, "*.bak/*.doc"
        let parsed = BatchRename.parse(spec: "*.bak/*.doc")
        checkEqual(parsed.old, "*.bak", "rename: old pattern is the text before the slash")
        checkEqual(parsed.new, "*.doc", "rename: new pattern is the text after the slash")
        checkEqual(BatchRename.parse(spec: "Holiday *").old, "", "rename: no slash means the old pattern matches everything")

        checkEqual(rename(["a.bak", "b.txt", "c.BAK"], wildcard("*.bak/*.doc")),
                   ["a.doc", "b.txt", "c.doc"], "rename: wildcard keeps captures, skips non-matches, ignores case")
        checkEqual(rename(["a.bak", "c.BAK"]) { wildcard("*.bak/*.doc")(&$0); $0.caseSensitive = true },
                   ["a.doc", "c.BAK"], "rename: case sensitive wildcard leaves c.BAK alone")
        checkEqual(rename(["IMG_1234.jpg"], wildcard("IMG_????.jpg/Photo_?-?-?-?.jpg")),
                   ["Photo_1-2-3-4.jpg"], "rename: ? captures fill ? in order")
        checkEqual(rename(["a.jpg"], wildcard("Holiday *")), ["Holiday a.jpg"], "rename: new name only applies to the whole name")
        checkEqual(rename(["a.txt"]) { wildcard("*/*_old")(&$0); $0.ignoreExtension = true },
                   ["a_old.txt"], "rename: ignore extension edits the base name only")
        checkEqual(rename([".bashrc"]) { wildcard("*/*2")(&$0); $0.ignoreExtension = true },
                   [".bashrc2"], "rename: a leading dot is not an extension")

        checkEqual(rename(["a foo.txt", "A FOO.txt", "none.txt"]) { $0.mode = .findReplace; $0.oldPattern = "foo"; $0.newPattern = "bar" },
                   ["a bar.txt", "A bar.txt", "none.txt"], "rename: find and replace, ignoring case by default")
        checkEqual(rename(["12-ab.txt"]) { $0.mode = .regex; $0.oldPattern = "(\\d+)-(\\w+)"; $0.newPattern = "$2-$1" },
                   ["ab-12.txt"], "rename: regular expression with capture templates")
        checkEqual(rename(["keep.txt"]) { $0.mode = .regex; $0.oldPattern = "(unclosed"; $0.newPattern = "x" },
                   ["keep.txt"], "rename: an invalid regular expression changes nothing")

        func capitalized(_ name: String, _ mode: BatchRename.Capitalization, ignoreExtension: Bool = true) -> String {
            rename([name]) { $0.newPattern = "*"; $0.capitalization = mode; $0.ignoreExtension = ignoreExtension }[0]
        }
        checkEqual(capitalized("hello big world.txt", .allWords), "Hello Big World.txt", "rename: capitalize all words")
        checkEqual(capitalized("hELLO wORLD.txt", .firstWord), "Hello world.txt", "rename: capitalize first word only")
        checkEqual(capitalized("a b.txt", .upper, ignoreExtension: false), "A B.TXT", "rename: upper-case covers the extension when not ignored")
        checkEqual(capitalized("a b.txt", .upper), "A B.txt", "rename: upper-case leaves the extension when ignored")
        checkEqual(capitalized("Ab.Txt", .lowerExtension), "Ab.txt", "rename: lower-case extension only")
        checkEqual(capitalized("ab.txt", .upperExtension), "ab.TXT", "rename: upper-case extension only")

        checkEqual(rename(["x.jpg", "y.jpg"]) { wildcard("Photo [#]")(&$0); $0.ignoreExtension = true
                                                $0.numberingStart = 100; $0.numberingStep = 5; $0.numberingWidth = 4 },
                   ["Photo 0100.jpg", "Photo 0105.jpg"], "rename: [#] marks the number, padded to the start value's width")
        checkEqual(rename(["x.jpg", "y.jpg"]) { wildcard("Photo")(&$0); $0.ignoreExtension = true
                                                $0.numberingStart = 1 },
                   ["Photo1.jpg", "Photo2.jpg"], "rename: without [#] the number goes at the end, before the extension")
        checkEqual(rename(["x.jpg"]) { wildcard("Photo.jpg")(&$0); $0.numberingStart = 7 },
                   ["Photo7.jpg"], "rename: the number stays before the extension even when it is not ignored")

        checkEqual(rename(["abc"]) { wildcard("x*/y*")(&$0); $0.capitalization = .upper },
                   ["abc"], "rename: an unmatched name is left alone")
        checkEqual(rename(["abc"]) { wildcard("x*/y*")(&$0); $0.capitalization = .upper; $0.applyEvenIfNoMatch = true },
                   ["ABC"], "rename: actions apply to an unmatched name when asked")

        // Clashes.
        var clashing = BatchRename()
        (clashing.oldPattern, clashing.newPattern) = BatchRename.parse(spec: "*.txt/same.txt")
        let clashed = clashing.plan(for: ["a.txt", "b.txt"])
        checkEqual(clashed.map(\.problem), [.duplicate, .duplicate], "rename: names that collide are both flagged")
        clashing.numberOnClash = true
        checkEqual(clashing.plan(for: ["a.txt", "b.txt", "c.txt"]).map(\.newName),
                   ["same.txt", "same 2.txt", "same 3.txt"], "rename: numbering on clash keeps the first and numbers the rest")
        checkEqual(clashing.plan(for: ["a.txt", "b.txt"], others: ["same.txt"]).map(\.newName),
                   ["same 2.txt", "same 3.txt"], "rename: numbering on clash avoids names already in the folder")

        var onto = BatchRename()
        (onto.oldPattern, onto.newPattern) = BatchRename.parse(spec: "a.txt/b.txt")
        checkEqual(onto.plan(for: ["a.txt"], others: ["B.TXT"]).map(\.problem), [.exists],
                   "rename: renaming onto an existing file is flagged, ignoring case")
        checkEqual(BatchRename().plan(for: ["a.txt"]).map(\.problem), [.invalid], "rename: an empty result is invalid")
        checkEqual(onto.plan(for: ["z.txt"]).map(\.isChange), [false], "rename: an unmatched name is not a change")
    }

    // MARK: - Batch rename on disk

    if want("Batch rename on disk") {
        let fm = FileManager.default
        func scratch() -> URL {
            let url = fm.temporaryDirectory.appendingPathComponent("lister-rename-\(UUID().uuidString)")
            try? fm.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        }
        func contents(_ folder: URL) -> [String: String] {
            var result: [String: String] = [:]
            for name in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] {
                result[name] = try? String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
            }
            return result
        }
        func write(_ text: String, _ name: String, in folder: URL) {
            try? text.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }

        // A swap needs a temporary name, and must not lose either file.
        let swap = scratch(); defer { try? fm.removeItem(at: swap) }
        write("A", "a.txt", in: swap); write("B", "b.txt", in: swap)
        let swapPlan = [BatchRename.Entry(oldName: "a.txt", newName: "b.txt", problem: nil),
                        BatchRename.Entry(oldName: "b.txt", newName: "a.txt", problem: nil)]
        let swapReport = FileOperations().applyRenames(swapPlan, in: swap)
        checkEqual(contents(swap), ["a.txt": "B", "b.txt": "A"], "rename on disk: a swap exchanges both files")
        checkEqual(swapReport.failures.count, 0, "rename on disk: a swap reports no failures")
        let undoneSwap = FileOperations().applyUndo(swapReport.undoSteps)
        checkEqual(contents(swap), ["a.txt": "A", "b.txt": "B"], "batch Undo handles cyclic renames")
        _ = FileOperations().applyUndo(undoneSwap.undoSteps)
        checkEqual(contents(swap), ["a.txt": "B", "b.txt": "A"], "batch Redo handles cyclic renames")
        checkEqual(swapReport.succeeded.map(\.lastPathComponent).sorted(), ["a.txt", "b.txt"],
                   "rename on disk: the report lists final names, not temporary ones")

        // A shuffle a→b, b→c, with c free.
        let chain = scratch(); defer { try? fm.removeItem(at: chain) }
        write("A", "a.txt", in: chain); write("B", "b.txt", in: chain)
        _ = FileOperations().applyRenames([BatchRename.Entry(oldName: "a.txt", newName: "b.txt", problem: nil),
                                           BatchRename.Entry(oldName: "b.txt", newName: "c.txt", problem: nil)], in: chain)
        checkEqual(contents(chain), ["b.txt": "A", "c.txt": "B"], "rename on disk: a shuffle keeps every file")

        // A case-only change works on a case-insensitive volume.
        let caseOnly = scratch(); defer { try? fm.removeItem(at: caseOnly) }
        write("X", "photo.jpg", in: caseOnly)
        _ = FileOperations().applyRenames([BatchRename.Entry(oldName: "photo.jpg", newName: "Photo.jpg", problem: nil)], in: caseOnly)
        checkEqual(Array(contents(caseOnly).keys), ["Photo.jpg"], "rename on disk: a case-only change takes effect")

        // Entries with a problem are never executed.
        let guarded = scratch(); defer { try? fm.removeItem(at: guarded) }
        write("A", "a.txt", in: guarded); write("B", "b.txt", in: guarded)
        _ = FileOperations().applyRenames([BatchRename.Entry(oldName: "a.txt", newName: "b.txt", problem: .exists)], in: guarded)
        checkEqual(contents(guarded), ["a.txt": "A", "b.txt": "B"], "rename on disk: a flagged entry is not run")

        // End to end from a spec.
        let whole = scratch(); defer { try? fm.removeItem(at: whole) }
        for name in ["one.bak", "two.bak", "keep.txt"] { write(name, name, in: whole) }
        var job = BatchRename()
        (job.oldPattern, job.newPattern) = BatchRename.parse(spec: "*.bak/*.doc")
        let names = ["one.bak", "two.bak", "keep.txt"]
        _ = FileOperations().applyRenames(job.plan(for: names), in: whole)
        checkEqual(Set(contents(whole).keys), ["one.doc", "two.doc", "keep.txt"], "rename on disk: *.bak/*.doc renames the matches only")

        // Step ordering: temporaries first, finals last.
        let ordered = BatchRename.steps(for: swapPlan, temporaryName: { ".rename-" + $0 })
        checkEqual(ordered.map { "\($0.from)>\($0.to)" },
                   ["a.txt>.rename-a.txt", "b.txt>.rename-b.txt", ".rename-a.txt>b.txt", ".rename-b.txt>a.txt"],
                   "rename steps: items are moved aside before they are put at their final names")
    }

    // MARK: - Friendly dates

    if want("Friendly dates") {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 10, day: 21, hour: 15, minute: 0))!
        let earlierToday = calendar.date(from: DateComponents(year: 2026, month: 10, day: 21, hour: 9, minute: 30))!
        let yesterday = calendar.date(from: DateComponents(year: 2026, month: 10, day: 20, hour: 23, minute: 59))!
        let lastWeek = calendar.date(from: DateComponents(year: 2026, month: 10, day: 12, hour: 12))!

        func text(_ date: Date, _ style: FriendlyDates) -> String {
            Format.date(date, friendly: style, now: now, calendar: calendar)
        }
        check(text(earlierToday, .normal).hasPrefix("Today, "), "friendly dates: normal names today")
        check(text(earlierToday, .today).hasPrefix("Today, "), "friendly dates: today names today")
        check(text(yesterday, .normal).hasPrefix("Yesterday, "), "friendly dates: normal names yesterday")
        check(!text(yesterday, .today).hasPrefix("Yesterday"), "friendly dates: today leaves yesterday alone")
        checkEqual(text(lastWeek, .normal), text(lastWeek, .off), "friendly dates: older dates stay ordinary")
        check(!text(earlierToday, .off).contains("Today"), "friendly dates: off never names a day")
        checkEqual(Format.date(nil, friendly: .normal), "—", "friendly dates: no date is a dash")
        checkEqual(Format.relativeDate(now, now: now), "just now", "relative dates: now is just now")
        checkEqual(Format.relativeDate(now.addingTimeInterval(-4.9), now: now), "just now", "relative dates: recent past is just now")
        checkEqual(Format.relativeDate(now.addingTimeInterval(4.9), now: now), "just now", "relative dates: near future is just now")
        checkEqual(Format.relativeDate(now.addingTimeInterval(5), now: now), "in 5 seconds", "relative dates: future beyond threshold is counted")
        checkEqual(Format.relativeDate(nil, now: now), nil, "relative dates: no date stays nil")
        checkEqual(Format.aspectRatio(width: 1920, height: 1080), "16:9", "aspect ratio: reduces to whole terms")
        checkEqual(Format.aspectRatio(width: 3000, height: 4000), "3:4", "aspect ratio: portrait")
        checkEqual(Format.aspectRatio(width: 512, height: 512), "1:1", "aspect ratio: square")
        checkEqual(Format.aspectRatio(width: 1998, height: 1080), "1.85:1", "aspect ratio: large terms become decimal")
        checkEqual(Format.aspectRatio(width: 1001, height: 999), "1.00:1", "aspect ratio: awkward terms become decimal")
        checkEqual(Format.aspectRatio(width: 0, height: 10), "", "aspect ratio: no size is blank")

        func decode(_ text: String) -> OpusSetRequest? { OpusSetRequest.decode(Opus.parse(text).commands[0]) }
        checkEqual(decode("Set DUAL=off")?.dual, .off, "Set DUAL=off decodes")
        checkEqual(decode("Set DUAL=toggle")?.dual, .toggle, "Set DUAL=toggle is a real toggle")
        checkEqual(decode("Set DUAL=off,right")?.dualCloseSide, "right", "Set DUAL closing side decodes")
        checkEqual(decode("Set DUAL=toggle,remember")?.dualRemember, true, "Set DUAL remember decodes")
        checkEqual(decode("Set DUAL=on,source")?.dualNewSource, true, "Set DUAL source decodes")
        checkEqual(decode("Set DUAL=bogus")?.unhandled, ["DUAL=bogus"], "Set DUAL rejects unsupported values")
        checkEqual(decode("Set NAVLOCK=on")?.navigationLock, .on, "Set NAVLOCK=on decodes")
        checkEqual(decode("Set NAVLOCK=toggle")?.navigationLock, .toggle, "Set NAVLOCK=toggle decodes")
        checkEqual(decode("Set NAVLOCK=bogus")?.unhandled, ["NAVLOCK=bogus"], "Set NAVLOCK rejects unsupported values")
        checkEqual(decode("Set CHECKBOXMODE=on")?.checkboxMode, .on, "Set CHECKBOXMODE=on decodes")
        checkEqual(decode("Set CHECKBOXMODE=toggle")?.checkboxMode, .toggle, "Set CHECKBOXMODE=toggle decodes")
        checkEqual(decode("Set FRIENDLYDATES=today")?.friendlyDates, .today, "Set FRIENDLYDATES=today decodes")
        checkEqual(decode("Set FRIENDLYDATES=toggle")?.togglesFriendlyDates, true, "Set FRIENDLYDATES=toggle decodes")
        checkEqual(decode("Set FRIENDLYDATES=bogus")?.unhandled, ["FRIENDLYDATES=bogus"], "Set FRIENDLYDATES rejects unknown styles")
    }

    // MARK: - Sorting by size with folder totals

    if want("Sorting by size with folder totals") {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("lister-sortsize-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        for name in ["small", "big"] {
            try? fm.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        try? Data(count: 100).write(to: root.appendingPathComponent("medium.bin"))

        func item(_ name: String) -> FileItem {
            let url = root.appendingPathComponent(name)
            let values = try! url.resourceValues(forKeys: Set(FileItem.resourceKeys))
            return FileItem(url: url, values: values)
        }
        let items = ["big", "medium.bin", "small"].map(item)
        var order = ListingSort(key: .size, ascending: true, foldersFirst: false, caseSensitive: false)
        let sizes: [URL: Int64] = [item("small").url: 10, item("big").url: 100_000]

        checkEqual(FileSorter.sort(items, by: order, folderSizes: sizes).map(\.name),
                   ["small", "medium.bin", "big"], "sort by size: folders are ordered by their totals")
        order.ascending = false
        checkEqual(FileSorter.sort(items, by: order, folderSizes: sizes).map(\.name),
                   ["big", "medium.bin", "small"], "sort by size: descending reverses folder totals")
        order.ascending = true
        checkEqual(FileSorter.sort(items, by: order).map(\.name).first(where: { $0 == "medium.bin" }) != nil, true,
                   "sort by size: still works with no totals")
        checkEqual(FileSorter.compare(item("big"), item("small"), key: .size, caseSensitive: false),
                   .orderedSame, "sort by size: folders without totals tie, as before")
    }

    // MARK: - Selection patterns

    if want("Selection patterns") {
        let names = ["Report.pdf", "report-final.PDF", "notes.txt", "Photos"]
        checkEqual(Array(SelectionPattern.matches(names, pattern: "*.pdf")), [0, 1], "selection pattern: globs ignore case")
        checkEqual(Array(SelectionPattern.matches(names, pattern: "report")), [0, 1], "selection pattern: plain text means contains")
        checkEqual(Array(SelectionPattern.matches(names, pattern: "*.txt, photos")), [2, 3], "selection pattern: a list with a wildcard matches whole names")
        checkEqual(Array(SelectionPattern.matches(names, pattern: "")), [], "selection pattern: empty selects nothing")
        let current = IndexSet([1, 2])
        checkEqual(Array(SelectionPattern.apply(.add, matched: [0], to: current)), [0, 1, 2], "selection pattern: add keeps the selection")
        checkEqual(Array(SelectionPattern.apply(.remove, matched: [1], to: current)), [2], "selection pattern: remove drops matches")
        checkEqual(Array(SelectionPattern.apply(.select, matched: [3], to: current)), [3], "selection pattern: select replaces")
    }

    // MARK: - Folder compare

    if want("Folder compare") {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("compare-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        func make(_ dir: String, _ name: String, bytes: Int, age: TimeInterval) -> FileItem {
            let folder = root.appendingPathComponent(dir)
            try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent(name)
            try! Data(count: bytes).write(to: url)
            try! FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -age)], ofItemAtPath: url.path)
            let values = try! url.resourceValues(forKeys: Set(FileItem.resourceKeys))
            return FileItem(url: url, values: values)
        }
        let left = [make("l", "same.txt", bytes: 5, age: 100), make("l", "new.txt", bytes: 5, age: 10),
                    make("l", "only.txt", bytes: 1, age: 10), make("l", "Size.txt", bytes: 9, age: 100)]
        let right = [make("r", "SAME.txt", bytes: 5, age: 100), make("r", "new.txt", bytes: 5, age: 500),
                     make("r", "size.txt", bytes: 3, age: 100)]
        checkEqual(Array(FolderCompare.select(.unmatched, in: left, against: right)), [2], "compare: unmatched finds names the other side lacks")
        checkEqual(Array(FolderCompare.select(.newer, in: left, against: right)), [1, 2], "compare: newer includes items the other side lacks")
        checkEqual(Array(FolderCompare.select(.different, in: left, against: right)), [1, 3], "compare: different finds size or date changes, names ignoring case")
    }

    // MARK: - Duplicates

    if want("Duplicates") {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("dupes-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        func make(_ name: String, _ text: String) -> FileItem {
            let url = root.appendingPathComponent(name)
            try! text.write(to: url, atomically: true, encoding: .utf8)
            return FileItem(url: url, values: try! url.resourceValues(forKeys: Set(FileItem.resourceKeys)))
        }
        let items = [make("a.txt", "hello"), make("b.txt", "world"), make("c.txt", "hello"),
                     make("d.txt", "hello"), make("e.txt", "hullo"), make("empty1", ""), make("empty2", "")]
        checkEqual(Duplicates.groups(in: items).map { $0.map(\.name) }, [["a.txt", "c.txt", "d.txt"]],
                   "duplicates: same contents group together, same size alone does not")
        checkEqual(Duplicates.extraCopies(in: items).map(\.name), ["c.txt", "d.txt"],
                   "duplicates: extra copies leave one of each")
    }

    // MARK: - Filter bar

    if want("Filter bar") {
        func names(_ filter: FileFilter, _ list: [String]) -> [String] {
            list.filter { name in filter.matcher()?(name) ?? true }
        }
        let list = ["Quintuplet notes.txt", "quint.png", "Résumé 2024.pdf", "holiday photo.jpg", "photo-old.jpg"]
        var f = FileFilter(pattern: "resume")
        checkEqual(names(f, list), ["Résumé 2024.pdf"], "filter: diacritics are ignored by default")
        f.ignoreDiacritics = false
        checkEqual(names(f, list), [], "filter: diacritics matter when the option is off")

        f = FileFilter(pattern: "photo jpg")
        f.matchAnyWord = true
        checkEqual(names(f, list), ["holiday photo.jpg", "photo-old.jpg"],
                   "filter: any word matches whole words")
        f.pattern = "+photo -old"
        checkEqual(names(f, list), ["holiday photo.jpg"], "filter: + must be present, - must be absent")
        f.pattern = "quint"
        checkEqual(names(f, list), ["quint.png"], "filter: any-word matching is by whole word")
        f.partialMatching = true
        checkEqual(names(f, list), ["Quintuplet notes.txt", "quint.png"], "filter: partial matching matches inside words")
        f.pattern = ":+x"
        checkEqual(names(f, list), [], "filter: a leading colon makes the word literal")

        f = FileFilter(pattern: "^[hp].*jpg$")
        f.useRegex = true
        checkEqual(names(f, list), ["holiday photo.jpg", "photo-old.jpg"], "filter: regular expressions")
        f.pattern = "("
        checkEqual(f.hasInvalidPattern, true, "filter: a broken regular expression is reported")
        checkEqual(names(f, list), list, "filter: a broken regular expression hides nothing")

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("filterbar-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: root.appendingPathComponent("Folder"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["a.png", "b.png", "c.txt", "d.pdf"] { try! Data(count: 1).write(to: root.appendingPathComponent(name)) }
        let items = DirectoryModel.read(url: root, order: .default, filter: FileFilter()).visibleItems
        var g = FileFilter()
        g.hideFiles = true
        checkEqual(g.apply(to: items).map(\.name), ["Folder"], "filter: hide files leaves the folders")
        g = FileFilter(); g.hideFolders = true
        checkEqual(g.apply(to: items).count, 4, "filter: hide folders leaves the files")
        g = FileFilter(); g.types = [FileTypes.groupToken("Images")]
        checkEqual(g.apply(to: items).map(\.name).sorted(), ["Folder", "a.png", "b.png"], "filter: a type filter narrows files and leaves folders to navigate")
        g.types = [FileTypes.extensionToken("txt"), FileTypes.extensionToken("pdf")]
        checkEqual(g.apply(to: items).map(\.name).sorted(), ["Folder", "c.txt", "d.pdf"], "filter: several extensions at once")
        let entries = FileTypes.entries(in: items)
        checkEqual(entries.extensions.map { $0.title }, [".pdf", ".png", ".txt"], "filter: the type menu lists the extensions present")
        checkEqual(entries.groups.first(where: { $0.title == "Images" })?.count, 2, "filter: the type menu counts each group")
    }

    // MARK: - Flat view

    if want("Flat view") {
        let tree = TestTree("top.txt", "a/mid.txt", "a/b/deep.txt", "a/.hidden/secret.txt")
        let root = tree.root
        func names(_ flat: FlatView) -> [String] {
            DirectoryModel.read(url: root, order: .default, filter: FileFilter(), flat: flat).visibleItems.map(\.name).sorted()
        }
        checkEqual(names(.off), ["a", "top.txt"], "flat view off lists one level")
        checkEqual(names(.mixed), ["a", "b", "deep.txt", "mid.txt", "top.txt"], "mixed flat view shows every level, skipping hidden folders")
        checkEqual(names(.mixedNoFolders), ["deep.txt", "mid.txt", "top.txt"], "mixed (no folders) leaves out the folders")
        let shown = DirectoryModel.read(url: root, order: .default, filter: FileFilter(showHidden: true), flat: .mixedNoFolders)
        checkEqual(shown.visibleItems.map(\.name).contains("secret.txt"), true, "flat view enters hidden folders when hidden items are shown")
        let deep = DirectoryModel.read(url: root, order: .default, filter: FileFilter(), flat: .mixed).visibleItems.first { $0.name == "deep.txt" }!
        checkEqual(deep.location(relativeTo: root), "a/b", "location is the folder relative to the base")
        checkEqual(FlatView.off.next.next.next, FlatView.off, "the flat view button cycles through three modes")
        var narrowed = FileFilter(pattern: "*.txt")
        let flatItems = DirectoryModel.read(url: root, order: .default, filter: FileFilter(), flat: .mixed).visibleItems
        checkEqual(narrowed.apply(to: flatItems, flat: true).map(\.name).sorted(), ["a", "b", "deep.txt", "mid.txt", "top.txt"],
                   "flat view filter leaves folders alone by default")
        narrowed.filterFoldersInFlatView = true
        checkEqual(narrowed.apply(to: flatItems, flat: true).map(\.name).sorted(), ["deep.txt", "mid.txt", "top.txt"],
                   "flat view filter can apply to folders too")
        narrowed.hideFolders = true
        narrowed.showEverything = true
        checkEqual(narrowed.apply(to: flatItems, flat: true).count, flatItems.count, "Show Everything ignores every filter without clearing them")
        narrowed.showEverything = false
        checkEqual(narrowed.hideFolders && narrowed.pattern == "*.txt", true, "turning Show Everything off restores the filters")
        checkEqual(tree.snapshot(), ["a/", "a/.hidden/", "a/.hidden/secret.txt", "a/b/", "a/b/deep.txt", "a/mid.txt", "top.txt"],
                   "flat view reads change nothing in the folder")
    }

    // MARK: - TestTree

    if want("TestTree") {
        let tree = TestTree("a/", "a/b.txt", "link -> a", "out -> /tmp", "x/._meta")
        checkEqual(tree.snapshot(), ["a/", "a/b.txt", "link -> a", "out -> /tmp", "x/", "x/._meta"],
                   "test tree: lists folders, files, links as links and dot-underscore files")
        checkEqual(try? String(contentsOf: tree.url("a/b.txt"), encoding: .utf8), "a/b.txt", "test tree: a file holds its own path")
        tree.add(["c.txt"])
        check(tree.snapshot().contains("c.txt"), "test tree: add extends the tree")
        let root = tree.root
        var other: TestTree? = TestTree("gone.txt")
        let otherRoot = other!.root
        other = nil
        check(FileManager.default.fileExists(atPath: root.path), "test tree: a live tree keeps its folder")
        check(!FileManager.default.fileExists(atPath: otherRoot.path), "test tree: a freed tree removes its folder")
    }

}
