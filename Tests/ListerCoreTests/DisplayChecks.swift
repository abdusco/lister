import Foundation

func runDisplayChecks() {
    if want("Display paths") {
        let pending = URL(fileURLWithPath: "/private/var/lister/./pending name", isDirectory: false)
        let destination = URL(fileURLWithPath: "/var/lister/pending name", isDirectory: false)
        checkEqual(PathUtil.pathKey(pending), PathUtil.pathKey(destination),
                   "display paths: an unwritten destination has the same key through both macOS paths")
        let sibling = URL(fileURLWithPath: "/private/variable/lister", isDirectory: true)
        checkEqual(PathUtil.pathKey(sibling), "/private/variable/lister",
                   "display paths: an alias must match a whole path component")
    }

    // MARK: - Evaluator

    if want("Evaluator") {
        func eval(_ text: String, _ vars: [String: EvalValue] = [:]) -> EvalValue? {
            try? Evaluator(variables: vars).evaluate(text)
        }
        checkEqual(eval("1 + 2 * 3"), .number(7), "eval: precedence")
        checkEqual(eval("(1 + 2) * 3"), .number(9), "eval: parentheses")
        checkEqual(eval("10 mod 3"), .number(1), "eval: mod")
        checkEqual(eval("\"a\" + \"b\""), .string("ab"), "eval: string concatenation")
        checkEqual(eval("x = 5; x += 2; return x;"), .number(7), "eval: assignment and compound assignment")
        checkEqual(eval("5 > 3 and 2 < 1"), .bool(false), "eval: logic")
        checkEqual(eval("not (1 == 2)"), .bool(true), "eval: not")
        checkEqual(eval("true ? \"yes\" : \"no\""), .string("yes"), "eval: ternary")
        checkEqual(eval("(1 > 2) ? \"a\" : (2 > 1) ? \"b\" : \"c\""), .string("b"), "eval: chained ternary")
        checkEqual(eval("if (x == 5) return \"five\"; elseif (x == 6) return \"six\"; else return \"other\";", ["x": .number(6)]), .string("six"), "eval: elseif")
        checkEqual(eval("if (x > 1) { y = 2; return y * 10; } return 0;", ["x": .number(3)]), .number(20), "eval: scoped if")
        checkEqual(eval("\"directory opus\" ~< \"dir\""), .bool(true), "eval: starts with")
        checkEqual(eval("\"directory opus\" ~> \"pus\""), .bool(true), "eval: ends with")
        checkEqual(eval("\"directory opus\" ~~ \"tory\""), .bool(true), "eval: contains")
        checkEqual(eval("\"directory opus\" ~! \"explorer\""), .bool(true), "eval: does not contain")
        checkEqual(eval("\"the quick brown fox\" $= \"quick fox\""), .bool(true), "eval: word equals")
        checkEqual(eval("\"directory opus\" $~ \"dir* op?s\""), .bool(true), "eval: wildcard match")
        checkEqual(eval("\"literal \"\"quoted\"\" string\""), .string("literal \"quoted\" string"), "eval: doubled quotes")
        checkEqual(eval("a ?? \"fallback\""), .string("fallback"), "eval: null coalescing")
        checkEqual(eval("// comment\n1 + 1"), .number(2), "eval: comments")
        checkEqual(eval("Left(\"Job-19230\", 3) + Right(\"abc\", 1)"), .string("Jobc"), "eval: Left and Right")
        checkEqual(eval("Mid(\"20230605\", 4, 2)"), .string("06"), "eval: Mid")
        checkEqual(eval("Replace(\"a-b-c\", \"-\", \"+\")"), .string("a+b+c"), "eval: Replace")
        checkEqual(eval("RegEx(name, \"Job-(.+)-(.+)-(..).xlsx\", \"\\2\")", ["name": .string("Job-19230-20230605-XE.xlsx")]), .string("20230605"), "eval: RegEx from the manual's example")
        checkEqual(eval("Len(\"héllo\")"), .number(5), "eval: Len")
        checkEqual(eval("FileExt(\"/a/b.TXT\")"), .string(".TXT"), "eval: FileExt")
        checkEqual(eval("Round(2.456, 2)"), .number(2.46), "eval: Round")
        checkEqual(eval("\"2023-08-20\" as date").map { if case .date = $0 { return true } else { return false } }, true, "eval: as date")
        checkEqual(eval("size > 1000 && ext == \"txt\"", ["size": .number(2000), "ext": .string("TXT")]), .bool(true), "eval: variables are case-insensitive values")
        check(eval("1 / 0") == nil, "eval: division by zero is an error")
        check(eval("Nonsense(1)") == nil, "eval: unknown functions are errors")
    }

    // MARK: - Toolbar buttons

    if want("Toolbar buttons") {
        check(ToolbarButton.isValidID("backup") && ToolbarButton.isValidID("backup.disk_1"),
              "toolbar: ids allow letters, digits, '.', '_' and '-'")
        check(!ToolbarButton.isValidID("") && !ToolbarButton.isValidID("back up") && !ToolbarButton.isValidID("back/up"),
              "toolbar: ids reject spaces, slashes and empty names")
        let button = ToolbarButton(id: "backup", title: "Back Up", tooltip: "Copy to the backup disk",
                                   symbol: "externaldrive", visible: true)
        checkEqual(button.displayTitle, "Back Up", "toolbar: the title is the display title")
        checkEqual(ToolbarButton(id: "backup", title: "").displayTitle, "backup", "toolbar: an empty title falls back to the id")
        let data = try? JSONEncoder().encode(button)
        checkEqual(data.flatMap { try? JSONDecoder().decode(ToolbarButton.self, from: $0) }, button,
                   "toolbar: a button survives JSON")
        let legacy = Data(#"{"id":"backup"}"#.utf8)
        let decoded = try? JSONDecoder().decode(ToolbarButton.self, from: legacy)
        checkEqual(decoded?.title, "backup", "toolbar: older definitions load with a title")
        checkEqual(decoded?.visible, false, "toolbar: older definitions start hidden")

        let suite = "toolbar-buttons-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = Preferences(defaults: defaults)
        preferences.toolbarButtons = [button]
        checkEqual(preferences.toolbarButtons, [button], "toolbar: buttons are stored in preferences")
    }

    // MARK: - Hotkeys

    if want("Hotkeys") {
        checkEqual(KeyChord("N", command: true, shift: true).display, "⇧⌘N", "hotkey: modifiers read ⌃⌥⇧⌘ then the key")
        checkEqual(KeyChord("f5").display, "F5", "hotkey: function keys")
        checkEqual(KeyChord("delete", command: true).display, "⌘⌫", "hotkey: special keys use their glyphs")
        checkEqual(KeyChord.parse("cmd+shift+n"), KeyChord("n", command: true, shift: true), "hotkey: parse")
        checkEqual(KeyChord.parse(KeyChord("left", option: true, control: true).spelled), KeyChord("left", option: true, control: true), "hotkey: spelled text parses back")
        check(KeyChord.parse("cmd+nonsense") == nil, "hotkey: an unknown key is rejected")
        checkEqual(KeyChord.keyName(forCode: 96), "f5", "hotkey: key code to name")
        checkEqual(KeyChord.keyName(forCode: 76), "return", "hotkey: keypad Enter is Return")
        checkEqual(KeyChord("a").keyCode, 0, "hotkey: name to key code")
        check(!KeyChord("f5").hasMenuModifier && !KeyChord("a", shift: true).hasMenuModifier && KeyChord("a", command: true).hasMenuModifier, "hotkey: bare keys are not menu keys")
        check(KeyChord.knownKeys.allSatisfy { KeyChord($0).keyCode != nil }, "hotkey: every key name has a code")

        let commands = [
            HotkeyCommandInfo(id: "copy", title: "Copy", category: "Go", defaults: [KeyChord("f5"), KeyChord("5", command: true)]),
            HotkeyCommandInfo(id: "move", title: "Move", category: "Go", defaults: [KeyChord("f6")]),
            HotkeyCommandInfo(id: "none", title: "Unbound", category: "Go", defaults: []),
        ]
        var map = HotkeyMap()
        check(map.conflicts(in: commands).isEmpty, "hotkey: defaults do not conflict")
        checkEqual(map.bindings(for: "copy", defaults: commands[0].defaults).count, 2, "hotkey: an unchanged command has its defaults")
        map.set([HotkeyBinding(KeyChord("f6"))], for: "copy", defaults: commands[0].defaults)
        checkEqual(map.conflicts(in: commands)[KeyChord("f6")]?.sorted(), ["copy", "move"], "hotkey: two commands on one key conflict")
        map.set([HotkeyBinding(KeyChord("f6"), enabled: false)], for: "copy", defaults: commands[0].defaults)
        check(map.conflicts(in: commands).isEmpty, "hotkey: a disabled key does not conflict")
        map.set(commands[1].defaults.map { HotkeyBinding($0) }, for: "move", defaults: commands[1].defaults)
        check(!map.isCustomized("move"), "hotkey: setting the defaults again is not an override")
        map.set([], for: "move", defaults: commands[1].defaults)
        checkEqual(map.bindings(for: "move", defaults: commands[1].defaults).count, 0, "hotkey: every key can be removed")
        check(map.usage(of: commands)[KeyChord("f6")] == nil, "hotkey: a removed key is free")

        let data = map.exportedJSON()
        check(data != nil && HotkeyMap.imported(from: data!) == map, "hotkey: the list round-trips through JSON")
        check(HotkeyMap.imported(from: Data("nope".utf8)) == nil, "hotkey: a bad file is not imported")
        var toastMap = HotkeyMap()
        toastMap.set([HotkeyBinding(KeyChord("f6"), toast: true)], for: "copy", defaults: commands[0].defaults)
        check(toastMap.bindings(for: "copy", defaults: commands[0].defaults).first?.toast == true,
              "hotkey: a key remembers its toast")
        let toastData = toastMap.exportedJSON()
        check(toastData.flatMap { HotkeyMap.imported(from: $0) } == toastMap, "hotkey: the toast survives a JSON round-trip")
        let legacy = Data(#"{"chord":{"key":"f6","command":false,"option":false,"control":false,"shift":false},"enabled":true}"#.utf8)
        let legacyBinding = try? JSONDecoder().decode(HotkeyBinding.self, from: legacy)
        check(legacyBinding?.toast == false && legacyBinding?.enabled == true,
              "hotkey: old keys load with their toast off")
        map.reset("copy")
        check(!map.isCustomized("copy"), "hotkey: reset restores the defaults")
        map.resetAll()
        check(map.isEmpty, "hotkey: reset all")

        let rows = HotkeyExport.rows(for: commands, map: HotkeyMap())
        checkEqual(rows.count, 4, "hotkey export: a row per key, and one for a command with none")
        check(HotkeyExport.csv(rows).hasPrefix("Category,Command,Key,Enabled\n\"Go\",\"Copy\",\"F5\",yes"), "hotkey export: CSV")
        check(HotkeyExport.text(rows).contains("(none)"), "hotkey export: text marks unbound commands")
    }

    // MARK: - Evaluator filters

    if want("Evaluator filters") {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("evalf-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        func item(_ name: String, size: Int) -> FileItem {
            let url = root.appendingPathComponent(name)
            try? Data(count: size).write(to: url)
            return FileItem(url: url, values: try! url.resourceValues(forKeys: Set(FileItem.resourceKeys)))
        }
        let items = [item("big.txt", size: 5000), item("small.txt", size: 10), item("big.md", size: 9000)]
        var filter = FileFilter(pattern: "=size > 1000 and ext == \"txt\"")
        checkEqual(filter.apply(to: items).map(\.name), ["big.txt"], "filter: an = pattern is an evaluator expression")
        filter.pattern = "=Right(name, 3) == \".md\""
        checkEqual(filter.apply(to: items).map(\.name), ["big.md"], "filter: expressions can use functions")
        filter.pattern = "=nonsense("
        checkEqual(filter.apply(to: items).count, 0, "filter: a broken expression matches nothing")
        check(ItemEvaluation.problem(in: "size >") != nil, "filter: a bad expression reports a problem")
        check(ItemEvaluation.problem(in: "size > 1") == nil, "filter: a good expression reports none")
        checkEqual(Set(ItemEvaluation.reference.flatMap(\.names)),
                   Set(ItemEvaluation.variables(for: ItemEvaluation.probe).keys),
                   "filter: the expression reference documents exactly the evaluator's values")
    }

    // MARK: - Display zoom

    if want("Display zoom") {
        checkEqual(DisplayZoom.larger(than: 1), 1.125, "zoom: larger steps up")
        checkEqual(DisplayZoom.smaller(than: 1), 0.875, "zoom: smaller steps down")
        checkEqual(DisplayZoom.larger(than: 2), 2, "zoom: larger stops at the top")
        checkEqual(DisplayZoom.smaller(than: 0.75), 0.75, "zoom: smaller stops at the bottom")
        checkEqual(DisplayZoom.clamp(1.3), 1.25, "zoom: odd values snap to the nearest step")
        checkEqual(DisplayZoom.larger(than: 1.3), 1.5, "zoom: stepping from an odd value moves one step")
    }

    if want("Display zoom") {
        checkEqual(ThumbnailSize.larger(than: 128), 160, "thumbnails: larger steps up")
        checkEqual(ThumbnailSize.smaller(than: 128), 96, "thumbnails: smaller steps down")
        checkEqual(ThumbnailSize.larger(than: 256), 256, "thumbnails: larger stops at the top")
        checkEqual(ThumbnailSize.smaller(than: 64), 64, "thumbnails: smaller stops at the bottom")
        checkEqual(ThumbnailSize.clamp(1000), 256, "thumbnails: odd sizes snap to a step")
        checkEqual(ViewMode(rawValue: "thumbnails")?.displayName, "Thumbnails", "thumbnails: a view mode of its own")
    }

    // MARK: - Finder tags

    if want("Finder tags") {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent("tags-\(UUID().uuidString)")
        try? manager.createDirectory(at: root, withIntermediateDirectories: true)
        let a = root.appendingPathComponent("a.txt"), b = root.appendingPathComponent("b.txt")
        try? "a".write(to: a, atomically: true, encoding: .utf8)
        try? "b".write(to: b, atomically: true, encoding: .utf8)
        check(FinderTags.apply(["Red"], mode: .replace, to: [a]).isEmpty, "tags: setting a tag works")
        checkEqual(FinderTags.tags(of: a), ["Red"], "tags: the tag reads back")
        _ = FinderTags.apply(["green"], mode: .add, to: [a])
        checkEqual(FinderTags.tags(of: a), ["Red", "Green"], "tags: add keeps the existing ones and fixes the case of standard names")
        _ = FinderTags.apply(["Red"], mode: .toggle, to: [a, b])
        checkEqual(FinderTags.tags(of: b), ["Red"], "tags: toggling adds a tag the files don't all have")
        checkEqual(FinderTags.tags(of: a), ["Red", "Green"], "tags: and leaves those that already had it")
        _ = FinderTags.apply(["Red"], mode: .toggle, to: [a, b])
        check(!FinderTags.tags(of: a).contains("Red") && FinderTags.tags(of: b).isEmpty, "tags: toggling removes a tag every file has")
        _ = FinderTags.apply(["Project"], mode: .replace, to: [b])
        checkEqual(FinderTags.tags(of: b), ["Project"], "tags: custom tags work too")
        _ = FinderTags.clear([a, b])
        check(FinderTags.tags(of: a).isEmpty && FinderTags.tags(of: b).isEmpty, "tags: clear removes all of them")
        checkEqual(FinderTags.colorIndex(of: "blue"), 4, "tags: standard colours")
        try? manager.removeItem(at: root)
    }

    // MARK: - SetAttr

    if want("SetAttr") {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent("attr-\(UUID().uuidString)")
        try? manager.createDirectory(at: root.appendingPathComponent("dir"), withIntermediateDirectories: true)
        let file = root.appendingPathComponent("f.txt")
        let inner = root.appendingPathComponent("dir/g.txt")
        try? "x".write(to: file, atomically: true, encoding: .utf8)
        try? "y".write(to: inner, atomically: true, encoding: .utf8)
        func run(_ text: String, on urls: [URL]) -> AttributeEngine.Report {
            let command = Opus.parse(text).commands[0]
            return AttributeEngine.apply(SetAttrRequest.decode(command), to: urls)
        }

        let hide = SetAttrRequest.decode(Opus.parse("SetAttr SETATTR h").commands[0])
        checkEqual(hide.turnOn, "h", "SetAttr: SETATTR takes the following word")
        checkEqual(SetAttrRequest.decode(Opus.parse("SetAttr ATTR rca").commands[0]).setExactly, "rca", "SetAttr: ATTR takes the following word")
        checkEqual(SetAttrRequest.decode(Opus.parse("SetAttr *.xls DESCRIPTION \"Annual\" SETATTR r").commands[0]).files, ["*.xls"], "SetAttr: files are the positional words")
        check(SetAttrRequest.decode(Opus.parse("SetAttr CLEARATTR hs RECURSE").commands[0]).recurse, "SetAttr: RECURSE")
        check(!SetAttrRequest.decode(Opus.parse("SetAttr").commands[0]).changesAnything, "SetAttr: no arguments change nothing (the dialog opens)")

        _ = run("SetAttr SETATTR h", on: [file])
        check(AttributeEngine.isHidden(file), "SetAttr: H hides the file")
        _ = run("SetAttr TOGGLEATTR h", on: [file])
        check(!AttributeEngine.isHidden(file), "SetAttr: TOGGLEATTR flips it back")
        _ = run("SetAttr SETATTR r", on: [file])
        check(AttributeEngine.isLocked(file), "SetAttr: R locks the file")
        let timed = run("SetAttr MODIFIED 20080110", on: [file])
        check(timed.failures.isEmpty, "SetAttr: a locked file's time can still be set (\(timed.failures))")
        check(AttributeEngine.isLocked(file), "SetAttr: and it stays locked")
        _ = run("SetAttr CLEARATTR r", on: [file])
        check(!AttributeEngine.isLocked(file), "SetAttr: CLEARATTR unlocks")
        _ = run("SetAttr ATTR h", on: [file])
        check(AttributeEngine.isHidden(file) && !AttributeEngine.isLocked(file), "SetAttr: ATTR sets exactly those")
        _ = run("SetAttr ATTR n", on: [file])
        check(!AttributeEngine.isHidden(file), "SetAttr: N clears the attributes")

        let unsupported = run("SetAttr SETATTR c", on: [file])
        check(unsupported.unsupported.contains("attribute C"), "SetAttr: Windows-only attributes are reported")

        var calendar = Calendar.current
        calendar.timeZone = .current
        let modified = (try? manager.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
        checkEqual(modified.map { calendar.dateComponents([.year, .month, .day], from: $0) }, DateComponents(year: 2008, month: 1, day: 10), "SetAttr: MODIFIED sets the date")
        _ = run("SetAttr MODIFIED \"2010-05-06 13:14:15\"", on: [file])
        let full = (try? manager.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
        checkEqual(full.map { calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: $0) }, DateComponents(year: 2010, month: 5, day: 6, hour: 13, minute: 14, second: 15), "SetAttr: a date and time")
        _ = run("SetAttr MODIFIED 07:00:00", on: [file])
        let timeOnly = (try? manager.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
        checkEqual(timeOnly.map { calendar.dateComponents([.month, .day, .hour], from: $0) }, DateComponents(month: 5, day: 6, hour: 7), "SetAttr: a time alone keeps the date")
        _ = run("SetAttr CREATED=modified", on: [file])
        let created = (try? manager.attributesOfItem(atPath: file.path))?[.creationDate] as? Date
        checkEqual(created, timeOnly, "SetAttr: CREATED=modified copies the modified time")
        _ = run("SetAttr MODIFIED=now", on: [file])
        let nowDate = (try? manager.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
        check(abs(nowDate?.timeIntervalSinceNow ?? 1e9) < 5, "SetAttr: MODIFIED=now")

        _ = run("SetAttr DESCRIPTION \"Annual results\"", on: [file])
        checkEqual(AttributeEngine.finderComment(of: file), "Annual results", "SetAttr: DESCRIPTION sets the Finder comment")
        _ = run("SetAttr SETDESCRIPTION", on: [file])
        check(AttributeEngine.finderComment(of: file) == nil, "SetAttr: SETDESCRIPTION alone clears it")

        _ = run("SetAttr SETATTR h RECURSE", on: [root.appendingPathComponent("dir")])
        check(AttributeEngine.isHidden(inner), "SetAttr: RECURSE reaches files inside folders")
        try? manager.removeItem(at: root)
    }

    // MARK: - Synchronize

    if want("Synchronize") {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent("sync-\(UUID().uuidString)")
        let left = root.appendingPathComponent("L"), right = root.appendingPathComponent("R")
        try? manager.createDirectory(at: left.appendingPathComponent("sub"), withIntermediateDirectories: true)
        try? manager.createDirectory(at: right, withIntermediateDirectories: true)
        func put(_ url: URL, _ text: String, age: TimeInterval = 0) {
            try? manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? text.write(to: url, atomically: true, encoding: .utf8)
            try? manager.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -age)], ofItemAtPath: url.path)
        }
        put(left.appendingPathComponent("new.txt"), "new")
        put(left.appendingPathComponent("sub/deep.txt"), "deep")
        put(left.appendingPathComponent("newer.txt"), "fresh", age: 10)
        put(right.appendingPathComponent("newer.txt"), "stale", age: 1000)
        put(left.appendingPathComponent("same.txt"), "same", age: 500)
        put(right.appendingPathComponent("same.txt"), "same", age: 500)
        put(right.appendingPathComponent("extra.txt"), "extra")

        var options = Synchronizer.Options()
        func actions(_ plan: [Synchronizer.Entry]) -> [String: Synchronizer.Action] {
            Dictionary(uniqueKeysWithValues: plan.map { ($0.path, $0.action) })
        }
        var plan = actions(Synchronizer.compare(left: left, right: right, options: options))
        checkEqual(plan["new.txt"], .copyToRight, "sync: a file missing on the right is copied")
        checkEqual(plan["sub/deep.txt"], .copyToRight, "sync: sub-folder files are included")
        checkEqual(plan["newer.txt"], .copyToRight, "sync: a newer source replaces an older file")
        checkEqual(plan["same.txt"], .same, "sync: identical files are left alone")
        checkEqual(plan["extra.txt"], .same, "sync: extras stay without the delete option")

        options.deleteExtras = true
        plan = actions(Synchronizer.compare(left: left, right: right, options: options))
        checkEqual(plan["extra.txt"], .deleteFromRight, "sync: extras are deleted when asked")

        options.deleteExtras = false
        options.subfolders = false
        plan = actions(Synchronizer.compare(left: left, right: right, options: options))
        check(plan["sub/deep.txt"] == nil, "sync: sub-folder contents are skipped when off")
        options.subfolders = true

        options.onlyExisting = true
        plan = actions(Synchronizer.compare(left: left, right: right, options: options))
        checkEqual(plan["new.txt"], Synchronizer.Action.same, "sync: only-existing ignores files missing on the right")
        options.onlyExisting = false

        options.method = .filenameOnly
        plan = actions(Synchronizer.compare(left: left, right: right, options: options))
        checkEqual(plan["newer.txt"], .same, "sync: filename-only does not replace modified files")
        options.method = .dateNewerOrSize

        options.filter = "*.md"
        plan = actions(Synchronizer.compare(left: left, right: right, options: options))
        check(plan.filter { !$0.key.hasSuffix("sub") }.isEmpty, "sync: the filter limits what is synchronized")
        options.filter = ""

        options.excludes = ["sub"]
        plan = actions(Synchronizer.compare(left: left, right: right, options: options))
        check(plan["sub"] == nil && plan["sub/deep.txt"] == nil, "sync: excluded folders are skipped")
        options.excludes = []

        options.twoWay = true
        plan = actions(Synchronizer.compare(left: left, right: right, options: options))
        checkEqual(plan["extra.txt"], .copyToLeft, "sync: two-way copies right-only files to the left")
        put(right.appendingPathComponent("same.txt"), "edited", age: 1)
        plan = actions(Synchronizer.compare(left: left, right: right, options: options))
        checkEqual(plan["same.txt"], .copyToLeft, "sync: two-way copies the newer side over")
        options.twoWay = false

        let before = Synchronizer.compare(left: left, right: right, options: options)
        let report = Synchronizer.run(before, left: left, right: right, options: options)
        check(report.failures.isEmpty, "sync: running reports no failures")
        check((try? String(contentsOf: right.appendingPathComponent("sub/deep.txt"), encoding: .utf8)) == "deep", "sync: files were copied")
        check((try? String(contentsOf: right.appendingPathComponent("newer.txt"), encoding: .utf8)) == "fresh", "sync: the newer file replaced the stale one")
        let after = Synchronizer.compare(left: left, right: right, options: options).filter { $0.action != .same }
        check(after.allSatisfy { $0.action == .copyToRight }, "sync: nothing else needs doing in the sync direction")

        var timing = Synchronizer.Options()
        timing.ignoreOneHour = true
        check(Synchronizer.timeDelta(Date(timeIntervalSince1970: 7200), Date(timeIntervalSince1970: 3600), timing) == 0, "sync: one hour differences are ignored")
        timing.ignoreOneHour = false
        check(Synchronizer.timeDelta(Date(timeIntervalSince1970: 7200), Date(timeIntervalSince1970: 3600), timing) == 1, "sync: one hour counts as newer otherwise")
        timing.ignoreSeconds = true
        check(Synchronizer.timeDelta(Date(timeIntervalSince1970: 3612), Date(timeIntervalSince1970: 3638), timing) == 0, "sync: seconds are ignored when asked")
        try? manager.removeItem(at: root)
    }

}
