import Foundation

// Finding and selecting: find as you type, Find Files, Select, refresh, folder formats, grouping.
// Moved out of main.swift unchanged; main.swift calls runFindingChecks().

func runFindingChecks() {
    // MARK: - Find as you type

    if want("Find as you type") {
        let names = ["Alpha.jpg", "beta.JPG", "Gamma.txt", "Delta.jpg.bak", "Épsilon"]
        checkEqual(FindAsYouType.parse(":jpg").mode == .select, true, "fayt: a colon starts select mode")
        checkEqual(FindAsYouType.parse("#5").body, "5", "fayt: the mode key is not part of the text")
        checkEqual(FindAsYouType.parse("abc").mode == .find, true, "fayt: other keys find")
        checkEqual(Array(FindAsYouType.select(names, body: "*.jpg")), [0, 1], "fayt select: a wildcard matches whole names")
        checkEqual(Array(FindAsYouType.select(names, body: ".jpg")), [0, 1, 3], "fayt select: plain text is a partial match")
        checkEqual(Array(FindAsYouType.select(names, body: "~.jpg")), [2, 4], "fayt select: a tilde inverts")
        checkEqual(Array(FindAsYouType.select(names, body: "")), [], "fayt select: nothing typed selects nothing")
        checkEqual(Array(FindAsYouType.select(names, body: "~")), [], "fayt select: a lone tilde selects nothing")

        let files = names.map { FileItem(url: URL(fileURLWithPath: "/x/\($0)"), values: URLResourceValues()) }
        checkEqual(FindAsYouType.parse(":=ext == \"txt\"").mode == .expression, true, "fayt: colon-equals starts expression mode")
        checkEqual(FindAsYouType.parse(":~=is_dir").mode == .expression, true, "fayt: colon-tilde-equals is an inverted expression")
        checkEqual(FindAsYouType.parse(":name").mode == .select, true, "fayt: a variable's name alone is still a name search")
        checkEqual(FindAsYouType.parse(":\\=x").mode == .select, true, "fayt: a backslash keeps a literal equals sign")
        checkEqual(FindAsYouType.selectExpression(files, body: "=ext == \"txt\"").map(Array.init), [2], "fayt expression: selects matches")
        checkEqual(FindAsYouType.selectExpression(files, body: "~=ext == \"txt\"").map(Array.init), [0, 1, 3, 4], "fayt expression: a tilde inverts")
        checkEqual(FindAsYouType.selectExpression(files, body: "=contains(name, \"a.j\")").map(Array.init), [0, 1, 3], "fayt expression: functions work")
        checkEqual(FindAsYouType.selectExpression(files, body: "=size >") == nil, true, "fayt expression: a broken expression reports nil")
        checkEqual(FindAsYouType.selectExpression(files, body: "=").map(Array.init), [], "fayt expression: an empty expression selects nothing")
        checkEqual(Array(FindAsYouType.select(["=a", "b"], body: "\\=a")), [0], "fayt select: an escaped equals matches literally")

        let rows = 20
        checkEqual(Array(FindAsYouType.range("5-7", count: rows, focus: 0)), [4, 5, 6], "fayt range: a span, counting from 1")
        checkEqual(Array(FindAsYouType.range("5", count: rows, focus: 0)), [4], "fayt range: one row")
        checkEqual(Array(FindAsYouType.range("12,14,16-18", count: rows, focus: 0)), [11, 13, 15, 16, 17], "fayt range: commas combine")
        checkEqual(Array(FindAsYouType.range("+3", count: rows, focus: 4)), [5, 6, 7], "fayt range: + counts forward from the focus")
        checkEqual(Array(FindAsYouType.range("-3", count: rows, focus: 4)), [1, 2, 3], "fayt range: - counts back from the focus")
        checkEqual(Array(FindAsYouType.range("-2+2", count: rows, focus: 4)), [2, 3, 4, 5, 6], "fayt range: both sides include the focus")
        checkEqual(Array(FindAsYouType.range("18-40", count: rows, focus: 0)), [17, 18, 19], "fayt range: clipped to the list")
        checkEqual(Array(FindAsYouType.range("+5", count: rows, focus: 18)), [19], "fayt range: relative ranges clip too")
        checkEqual(Array(FindAsYouType.range("x", count: rows, focus: 0)), [], "fayt range: nonsense selects nothing")

        checkEqual(FindAsYouType.find(names, text: "jpg"), [0, 1, 3], "fayt find: anywhere, ignoring case")
        checkEqual(FindAsYouType.find(names, text: "epsilon"), [4], "fayt find: ignoring accents")
        checkEqual(FindAsYouType.find(names, text: "jpg", atStartOnly: true), [], "fayt find: start-only option")
        checkEqual(FindAsYouType.step([0, 1, 3], from: nil, forward: true), 0, "fayt find: first match to begin with")
        checkEqual(FindAsYouType.step([0, 1, 3], from: 1, forward: true), 3, "fayt find: F3 moves on")
        checkEqual(FindAsYouType.step([0, 1, 3], from: 3, forward: true), 0, "fayt find: F3 wraps")
        checkEqual(FindAsYouType.step([0, 1, 3], from: 0, forward: false), 3, "fayt find: Shift-F3 wraps back")
        checkEqual(FindAsYouType.step([], from: 0, forward: true), nil, "fayt find: no matches, nowhere to go")
        checkEqual(FindAsYouType.firstMatch(["a two", "two", "tw"], matches: [0, 1, 2], text: "tw"), 1, "fayt find: a name starting with the text comes first")
        checkEqual(FindAsYouType.firstMatch(["a two", "b two"], matches: [0, 1], text: "tw"), 0, "fayt find: otherwise the first containing it")
    }

    // MARK: - Find Files

    if want("Find Files") {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("find-\(UUID().uuidString)")
        try? fm.createDirectory(at: root.appendingPathComponent("sub/deep"), withIntermediateDirectories: true)
        try? fm.createDirectory(at: root.appendingPathComponent("node_modules"), withIntermediateDirectories: true)
        func make(_ path: String, _ body: String) { try? body.write(to: root.appendingPathComponent(path), atomically: true, encoding: .utf8) }
        make("Directory Listing.txt", "hello world")
        make("Directory Opus.txt", "needle inside")
        make("Magnum Opus.txt", "nothing")
        make("sub/photo.jpg", String(repeating: "x", count: 5000))
        make("sub/deep/notes.md", "Needle again")
        make("node_modules/skip.txt", "needle")
        defer { try? fm.removeItem(at: root) }
        func names(_ c: FindCriteria) -> [String] { FileFinder.search(roots: [root], criteria: c).map(\.name).sorted() }

        var c = FindCriteria(); c.name = "*.txt"
        checkEqual(names(c), ["Directory Listing.txt", "Directory Opus.txt", "Magnum Opus.txt", "skip.txt"], "find: wildcard recurses")
        c.searchSubfolders = false
        checkEqual(names(c).count, 3, "find: search subfolders off stays in the top folder")
        c = FindCriteria(); c.name = "opus"; c.partialMatch = true
        checkEqual(names(c), ["Directory Opus.txt", "Magnum Opus.txt"], "find: partial match is case-insensitive")
        c = FindCriteria(); c.name = "opus"; c.partialMatch = true; c.nameCaseSensitive = true
        checkEqual(names(c), [], "find: case sensitive")
        c = FindCriteria(); c.name = "^Dir.*Opus"; c.nameMode = .regex
        checkEqual(names(c), ["Directory Opus.txt"], "find: regular expression")
        c = FindCriteria(); c.name = "+directory -opus"; c.nameMode = .anyWord; c.partialMatch = true
        checkEqual(names(c), ["Directory Listing.txt"], "find: any word, + must and - must not")
        c = FindCriteria(); c.name = ".jp"; c.nameMode = .anyWord
        checkEqual(names(c), ["photo.jpg"], "find: any word partial extension")
        c = FindCriteria(); c.text = "needle"
        checkEqual(names(c), ["Directory Opus.txt", "notes.md", "skip.txt"], "find: text search is case-insensitive")
        c.textCaseSensitive = true
        checkEqual(names(c), ["Directory Opus.txt", "skip.txt"], "find: text case sensitive")
        c.exclude = ["node_modules"]
        checkEqual(names(c), ["Directory Opus.txt"], "find: exclude by folder name")
        c = FindCriteria(); c.kind = .folders
        checkEqual(names(c), ["deep", "node_modules", "sub"], "find: folders only")
        c = FindCriteria(); c.sizeTest = .greaterThan; c.size1 = 4
        checkEqual(names(c), ["photo.jpg"], "find: size greater than, in KB")
        c = FindCriteria(); c.dateTest = .withinDays; c.withinDays = 1; c.kind = .files
        checkEqual(names(c).count, 6, "find: modified within a day")
        c.dateTest = .before; c.date1 = Date(timeIntervalSinceNow: -86400 * 3)
        checkEqual(names(c), [], "find: modified before")

        // Pin the clock: files modified exactly 1 and 2 days before `pinned`.
        let pinned = Date(timeIntervalSince1970: 1_800_000_000)
        let aged = TestTree("fresh.txt", "stale.txt")
        try? fm.setAttributes([.modificationDate: pinned.addingTimeInterval(-3600)], ofItemAtPath: aged.url("fresh.txt").path)
        try? fm.setAttributes([.modificationDate: pinned.addingTimeInterval(-86400 * 2)], ofItemAtPath: aged.url("stale.txt").path)
        var pinnedCriteria = FindCriteria(); pinnedCriteria.kind = .files
        pinnedCriteria.dateTest = .withinDays; pinnedCriteria.withinDays = 1; pinnedCriteria.referenceDate = pinned
        checkEqual(FileFinder.search(roots: [aged.root], criteria: pinnedCriteria).map(\.name), ["fresh.txt"],
                   "find: within days counts back from the reference date")
        pinnedCriteria.withinDays = 3
        checkEqual(FileFinder.search(roots: [aged.root], criteria: pinnedCriteria).map(\.name).sorted(), ["fresh.txt", "stale.txt"],
                   "find: a longer window includes older files")
        pinnedCriteria.referenceDate = pinned.addingTimeInterval(86400 * 10)
        checkEqual(FileFinder.search(roots: [aged.root], criteria: pinnedCriteria).map(\.name), [],
                   "find: moving the reference date forward ages everything out")

        var first = FindCriteria(); first.name = "Directory"; first.partialMatch = true
        let hits = FileFinder.search(roots: [root], criteria: first)
        var second = FindCriteria(); second.name = "Opus"; second.partialMatch = true
        checkEqual(FileFinder.refine(hits, criteria: second).map(\.name), ["Directory Opus.txt"], "find: refine narrows the previous results")

        let all = ["Directory Listing.txt", "Directory Opus.txt", "Magnum Opus.txt", "sub/photo.jpg",
                   "sub/deep/notes.md", "node_modules/skip.txt", ".hidden/x.txt"].map { root.appendingPathComponent($0).path }
            + ["/elsewhere/Opus.txt"]
        func spot(_ c: FindCriteria) -> [String] { FileFinder.spotlightFilter(paths: all, root: root, criteria: c).map(\.name).sorted() }
        c = FindCriteria(); c.name = "opus"; c.partialMatch = true
        checkEqual(spot(c), ["Directory Opus.txt", "Magnum Opus.txt"], "spotlight: rechecks names and stays under the root")
        c = FindCriteria(); c.name = "*.txt"; c.exclude = ["node_modules"]; c.searchSubfolders = true
        checkEqual(spot(c), ["Directory Listing.txt", "Directory Opus.txt", "Magnum Opus.txt"], "spotlight: exclude and hidden")
        c = FindCriteria(); c.text = "anything"; c.kind = .files; c.searchSubfolders = false
        checkEqual(spot(c).count, 3, "spotlight: text left to Spotlight, subfolders off")
        c = FindCriteria(); c.name = "a*, b"; c.partialMatch = true; c.text = "x"
        checkEqual(FileFinder.spotlightPredicate(for: c).predicateFormat,
                   "(kMDItemFSName LIKE[c] \"a*\" OR kMDItemFSName LIKE[c] \"*b*\") AND kMDItemTextContent CONTAINS[c] \"x\"",
                   "spotlight: predicate")
        c = FindCriteria(); c.name = "Calculator.app"
        check(!(FileFinder.spotlightPredicate(for: c) is NSCompoundPredicate),
              "spotlight: a single condition is not wrapped (NSMetadataQuery rejects one-item groups)")
    }

    // MARK: - Select command

    if want("Select command") {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("select-\(UUID().uuidString)")
        try? fm.createDirectory(at: root.appendingPathComponent("Docs"), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        func day(_ s: String) -> Date {
            let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm"; f.locale = Locale(identifier: "en_US_POSIX")
            return f.date(from: s)!
        }
        func make(_ name: String, bytes: Int, modified: String) {
            let url = root.appendingPathComponent(name)
            try? Data(count: bytes).write(to: url)
            try? fm.setAttributes([.modificationDate: day(modified)], ofItemAtPath: url.path)
        }
        make("a.jpg", bytes: 100, modified: "2012-06-15 10:30")
        make("b.JPG", bytes: 3_000_000, modified: "2012-03-01 09:00")
        make("c.png", bytes: 2000, modified: "2013-01-05 12:00")
        make("a.txt", bytes: 10, modified: "2012-06-15 11:00")
        try? fm.setAttributes([.modificationDate: day("2012-01-01 08:00")], ofItemAtPath: root.appendingPathComponent("Docs").path)
        let items = ["Docs", "a.jpg", "a.txt", "b.JPG", "c.png"].map { name -> FileItem in
            let url = root.appendingPathComponent(name)
            return FileItem(url: url, values: try! url.resourceValues(forKeys: Set(FileItem.resourceKeys)))
        }
        func run(_ text: String, selected: [Int] = [], reference: ([String], [String]) = ([], [])) -> [Int] {
            let command = Opus.parse(text).commands[0]
            var context = SelectContext(items: items, selection: IndexSet(selected))
            context.referenceNames = reference.0
            context.referenceSelectedNames = reference.1
            return Array(SelectEngine.apply(SelectRequest.decode(command), to: context))
        }

        checkEqual(run("Select *.jpg"), [1, 3], "select: a pattern selects matches, case-insensitively")
        checkEqual(run("Select *.jpg", selected: [4]), [1, 3, 4], "select: items that do not match are left alone")
        checkEqual(run("Select *.jpg CASE"), [1], "select: CASE")
        checkEqual(run("Select *.jpg DESELECT", selected: [1, 2, 3]), [2], "select: DESELECT")
        checkEqual(run("Select *.jpg DESELECTNOMATCH", selected: [2, 4]), [1, 3], "select: DESELECTNOMATCH")
        checkEqual(run("Select ALLDIRS"), [0], "select: ALLDIRS")
        checkEqual(run("Select ALLFILES"), [1, 2, 3, 4], "select: ALLFILES")
        checkEqual(run("Select ALLFILES DESELECTOTHERTYPE", selected: [0]), [1, 2, 3, 4], "select: DESELECTOTHERTYPE")
        checkEqual(run("Select * TYPE=dirs"), [0], "select: TYPE=dirs")
        checkEqual(run("Select \"a.txt\" EXACT"), [2], "select: EXACT")
        checkEqual(run("Select .*\\.(jpg|png) REGEXP"), [1, 3, 4], "select: REGEXP")
        checkEqual(run("Select RANGE 2-3"), [1, 2], "select: RANGE is by position")
        checkEqual(run("Select SIZE >1mb"), [3], "select: SIZE > with units")
        checkEqual(run("Select SIZE <50"), [2], "select: SIZE <")
        checkEqual(run("Select SIZE 500..5000"), [4], "select: SIZE range")
        checkEqual(run("Select SIZE=largest"), [3], "select: SIZE=largest")
        checkEqual(run("Select *.jpg SIZE=smallest"), [1], "select: SIZE=smallest combines with a pattern")
        checkEqual(run("Select DATE 2012-06-15"), [1, 2], "select: DATE on a day")
        checkEqual(run("Select DATE \">2012-06-15\""), [4], "select: DATE > is after the day")
        checkEqual(run("Select DATE \"<2012-06-15\""), [0, 3], "select: DATE < is before the day")
        checkEqual(run("Select DATE 2012-03-01..2012-06-15"), [1, 2, 3], "select: DATE range includes the end day")
        checkEqual(run("Select DATE \"2012-06-15 10:30\""), [1], "select: DATE with a time")
        checkEqual(run("Select DATE=newest"), [4], "select: DATE=newest")
        checkEqual(run("Select DATE=oldest"), [0], "select: DATE=oldest")
        checkEqual(run("Select DATE=next,oldest", selected: [0]), [0, 3], "select: DATE=next,oldest moves on")
        checkEqual(run("Select DATE \">5 days\""), [0, 1, 2, 3, 4], "select: DATE \">5 days\" is older than five days")
        checkEqual(run("Select DATE \"<5 days\""), [], "select: DATE \"<5 days\" is newer than five days")
        checkEqual(run("Select SIMILAR", selected: [1]), [1, 3], "select: SIMILAR picks the same extension, ignoring case")
        checkEqual(run("Select SIMILARBASE", selected: [1]), [1, 2], "select: SIMILARBASE picks the same base name")
        let names = ["a.jpg", "c.png", "zzz"]
        checkEqual(run("Select SOURCETODEST=in", reference: (names, [])), [1, 4], "select: SOURCETODEST=in")
        checkEqual(run("Select SOURCETODEST=notin", reference: (names, [])), [0, 2, 3], "select: SOURCETODEST=notin")
        checkEqual(run("Select SOURCETODEST", reference: (names, ["c.png"])), [4], "select: SOURCETODEST uses the other pane's selection")
        checkEqual(run("Select SOURCETODEST=noext", reference: (["a.wav"], ["a.wav"])), [1, 2], "select: noext ignores extensions")

        checkEqual(Array(SelectEngine.move(.first, in: 5, selection: [3])), [0], "select: FIRST")
        checkEqual(Array(SelectEngine.move(.last, in: 5, selection: [3])), [4], "select: LAST")
        checkEqual(Array(SelectEngine.move(.next, in: 5, selection: [1, 3])), [2], "select: NEXT follows the first selected")
        checkEqual(Array(SelectEngine.move(.previous, in: 5, selection: [1, 3])), [2], "select: PREV precedes the last selected")
        checkEqual(Array(SelectEngine.move(.next, in: 5, selection: [1], keepSelection: true)), [1, 2], "select: NEXT=nodeselect")
    }

    // MARK: - Recent folders

    if want("Recent folders") {
        let suite = "recent-folders-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = Preferences(defaults: defaults)
        let a = URL(fileURLWithPath: "/tmp/a")
        let b = URL(fileURLWithPath: "/tmp/b")
        preferences.recordRecentFolder(a)
        preferences.recordRecentFolder(b)
        preferences.recordRecentFolder(a)
        checkEqual(preferences.recentFolders, ["/tmp/a", "/tmp/b"], "recent folders are newest first without duplicates")
        preferences.removeRecentFolder("/tmp/a")
        checkEqual(preferences.recentFolders, ["/tmp/b"], "a missing recent folder can be removed")
        for index in 0..<25 { preferences.recordRecentFolder(URL(fileURLWithPath: "/tmp/\(index)")) }
        checkEqual(preferences.recentFolders.count, 20, "the recent folder list is capped")
        preferences.clearRecentFolders()
        checkEqual(preferences.recentFolders, [], "the recent folder list can be cleared")
    }

    // MARK: - Refreshing a folder

    if want("Refreshing a folder") {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("refresh-\(UUID().uuidString)")
        try! fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        func write(_ name: String, _ text: String) {
            try? Data(text.utf8).write(to: root.appendingPathComponent(name))
        }
        write("alpha", "one")
        write("beta", "two")
        write("gamma", "three")

        let order = ListingSort.default
        let filter = FileFilter()
        let first = DirectoryModel.read(url: root, order: order, filter: filter)
        checkEqual(first.allItems.map(\.name), ["alpha", "beta", "gamma"], "refresh: a listing sorts by name")

        // Nothing changed: every entry is reused as it was.
        let second = DirectoryModel.refresh(url: root, order: order, filter: filter, previous: first.allItems)
        checkEqual(second.allItems, first.allItems, "refresh: an unchanged folder keeps its items")

        let alphaURL = root.appendingPathComponent("alpha")
        var fast = try! alphaURL.resourceValues(forKeys: Set(FileItem.fastKeys))
        let alpha = first.allItems.first!
        fast.contentAccessDate = (alpha.accessed ?? Date()).addingTimeInterval(60)
        check(!alpha.matchesFastRead(fast), "refresh: access date changes invalidate the item")
        if #available(macOS 26.0, *) {
            var stale = try! alphaURL.resourceValues(forKeys: Set(FileItem.resourceKeys))
            stale.tagNames = ["stale tag"]
            var staleItems = first.allItems
            staleItems[0] = FileItem(url: alphaURL, values: stale)
            let invalidated = DirectoryModel.refresh(url: root, order: order, filter: filter,
                                                     previous: staleItems, invalidating: [alphaURL.standardizedFileURL.path])
            checkEqual(invalidated.allItems.first?.tags, alpha.tags, "refresh: metadata events force a full item read")
        }

        // An addition goes into its sorted place, and the rest keep theirs.
        write("delta", "four")
        let third = DirectoryModel.refresh(url: root, order: order, filter: filter, previous: second.allItems)
        checkEqual(third.allItems.map(\.name), ["alpha", "beta", "delta", "gamma"],
                   "refresh: a new file lands in sorted order")

        // A removal and a rewrite are both picked up.
        try? fm.removeItem(at: root.appendingPathComponent("beta"))
        write("alpha", "one, but longer")
        let fourth = DirectoryModel.refresh(url: root, order: order, filter: filter, previous: third.allItems)
        checkEqual(fourth.allItems.map(\.name), ["alpha", "delta", "gamma"], "refresh: a removed file is gone")
        checkEqual(fourth.allItems.first?.size, Int64("one, but longer".utf8.count), "refresh: a rewritten file is reread")

        // Descending order keeps its direction when an entry is slotted in.
        let descending = ListingSort(key: .name, ascending: false)
        let down = DirectoryModel.read(url: root, order: descending, filter: filter)
        write("aardvark", "five")
        let downAgain = DirectoryModel.refresh(url: root, order: descending, filter: filter, previous: down.allItems)
        checkEqual(downAgain.allItems.map(\.name), ["gamma", "delta", "alpha", "aardvark"],
                   "refresh: a new file lands in place in a descending listing")

        // Sorting by date puts a new file at the top of a newest-first listing.
        let newestFirst = ListingSort(key: .modified, ascending: false)
        let byDate = DirectoryModel.read(url: root, order: newestFirst, filter: filter)
        let newest = root.appendingPathComponent("newest")
        write("newest", "six")
        try? fm.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: newest.path)
        let byDateAgain = DirectoryModel.refresh(url: root, order: newestFirst, filter: filter, previous: byDate.allItems)
        checkEqual(byDateAgain.allItems.first?.name, "newest", "refresh: a newer file goes to the top of a newest-first listing")

        // The filter still runs on the merged listing.
        var filtered = FileFilter()
        filtered.pattern = "a"
        let matching = DirectoryModel.refresh(url: root, order: order, filter: filtered, previous: fourth.allItems)
        checkEqual(matching.visibleItems.map(\.name), ["aardvark", "alpha", "delta", "gamma"],
                   "refresh: the filter applies to what the refresh found")
    }

    // MARK: - Activation

    if want("Activation") {
        let suite = "activation-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = Preferences(defaults: defaults)
        checkEqual(preferences.newWindowWhenActivatedWithoutActiveSpace, false,
                   "activation: a new Lister for an empty Space is off until asked for")
        preferences.newWindowWhenActivatedWithoutActiveSpace = true
        checkEqual(Preferences(defaults: defaults).newWindowWhenActivatedWithoutActiveSpace, true,
                   "activation: the Space setting is stored")
    }

    // MARK: - Auto folder formats

    if want("Auto folder formats") {
        var formats = AutoFolderFormats(limit: 2)
        let a = URL(fileURLWithPath: "/a"), b = URL(fileURLWithPath: "/b"), c = URL(fileURLWithPath: "/c")
        let list = FolderFormat(viewMode: .list, sort: ListingSort(key: .size, ascending: false))
        formats.remember(list, for: a)
        checkEqual(formats.format(for: URL(fileURLWithPath: "/a/")), list, "a remembered format is found by path")
        checkEqual(formats.format(for: b) == nil, true, "unvisited folders have no format")
        formats.remember(list, for: b)
        formats.remember(list, for: a)
        formats.remember(list, for: c)
        checkEqual(formats.format(for: b) == nil && formats.format(for: a) != nil, true, "the least recently used format is dropped past the limit")
        let decoded = try? JSONDecoder().decode(AutoFolderFormats.self, from: JSONEncoder().encode(formats))
        checkEqual(decoded == formats, true, "formats survive being saved")
        let suite = "session-formats-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = Preferences(defaults: defaults)
        preferences.autoFormats = formats
        preferences.savedFormats.save(list, for: a)
        preferences.defaultFormat = list
        let restarted = Preferences(defaults: defaults)
        checkEqual(restarted.autoFormats.count, 0, "automatic formats reset for a new session")
        checkEqual(restarted.savedFormats.entry(forPath: a.path)?.format, list, "saved formats survive a new session")
        checkEqual(restarted.defaultFormat, list, "the default format survives a new session")
        let legacy = Data(#"{"viewMode":"list","sort":{"key":"name","ascending":true,"foldersFirst":true,"caseSensitive":false}}"#.utf8)
        checkEqual((try? JSONDecoder().decode(FolderFormat.self, from: legacy))?.columns == nil, true, "formats saved before columns still load")
        let withThumbnails = FolderFormat(viewMode: .list, sort: .default, thumbnails: false)
        let roundTrip = try? JSONDecoder().decode(FolderFormat.self, from: JSONEncoder().encode(withThumbnails))
        checkEqual(roundTrip?.thumbnails, false, "a thumbnails choice survives being saved")
        checkEqual((try? JSONDecoder().decode(FolderFormat.self, from: legacy))?.thumbnails == nil, true, "formats saved before thumbnails follow Settings")
    }

    // MARK: - Saved folder formats

    if want("Saved folder formats") {
        var saved = SavedFolderFormats()
        let icons = FolderFormat(viewMode: .icons, sort: .default,
                                 columns: [FormatColumn(id: "name", width: 300), FormatColumn(id: "size", width: 80)])
        let list = FolderFormat(viewMode: .list, sort: ListingSort(key: .modified, ascending: false))
        saved.save(icons, for: URL(fileURLWithPath: "/w/photos"), includeSubfolders: true)
        saved.save(list, for: URL(fileURLWithPath: "/w/docs"))
        checkEqual(saved.match(for: URL(fileURLWithPath: "/w/photos/2024/june"))?.path, "/w/photos", "a format saved for sub-folders covers them")
        checkEqual(saved.match(for: URL(fileURLWithPath: "/w/docs/old")) == nil, true, "a folder-only format does not reach sub-folders")
        checkEqual(saved.match(for: URL(fileURLWithPath: "/w/docs/"))?.entry.format, list, "a saved format is found by path")
        let decoded = try? JSONDecoder().decode(SavedFolderFormats.self, from: JSONEncoder().encode(saved))
        checkEqual(decoded == saved, true, "saved formats survive being saved")

        var remembered = AutoFolderFormats()
        let docs = URL(fileURLWithPath: "/w/docs")
        let fallback = FolderFormat(viewMode: .columns, sort: .default)
        checkEqual(FolderFormatResolver.resolve(for: docs, remembered: remembered, saved: saved, userDefault: fallback)?.source,
                   .saved(path: "/w/docs", inherited: false), "a saved format beats the default")
        checkEqual(FolderFormatResolver.resolve(for: URL(fileURLWithPath: "/w/photos/x"), remembered: remembered, saved: saved, userDefault: nil)?.source,
                   .saved(path: "/w/photos", inherited: true), "an inherited format reports where it came from")
        remembered.remember(icons, for: docs)
        checkEqual(FolderFormatResolver.resolve(for: docs, remembered: remembered, saved: saved, userDefault: fallback)?.source,
                   .remembered, "a remembered change beats a saved format")
        checkEqual(FolderFormatResolver.resolve(for: URL(fileURLWithPath: "/elsewhere"), remembered: remembered, saved: saved, userDefault: fallback)?.format,
                   fallback, "the default applies where nothing else does")
        checkEqual(FolderFormatResolver.resolve(for: URL(fileURLWithPath: "/elsewhere"), remembered: remembered, saved: saved, userDefault: nil) == nil,
                   true, "with no default the display is left alone")
    }

    // MARK: - Grouping

    if want("Grouping") {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent("grp-\(UUID().uuidString)")
        try? manager.createDirectory(at: root.appendingPathComponent("Docs"), withIntermediateDirectories: true)
        for (name, bytes) in [("apple.txt", 0), ("avocado.txt", 10), ("banana.jpg", 20_000), ("2024.txt", 5)] {
            manager.createFile(atPath: root.appendingPathComponent(name).path, contents: Data(count: bytes))
        }
        defer { try? manager.removeItem(at: root) }
        let items = DirectoryModel.read(url: root, order: .default, filter: FileFilter(), flat: .off).visibleItems
        let byName = FileGrouper.arrange(items, by: Grouping(key: .name))
        checkEqual(byName.groups.map(\.title), ["#", "A", "B", "D"], "grouping by name uses the first letter, digits under #")
        checkEqual(byName.groups.first { $0.title == "A" }?.range.count, 2, "a group holds all of its items")
        let own = FileGrouper.arrange(items, by: Grouping(key: .size, foldersOwnGroup: true))
        checkEqual(own.groups.first?.title, "Folders", "folders get their own group first")
        checkEqual(own.groups.map(\.title), ["Folders", "Empty", "Tiny", "Small"], "size groups run from small to large")
        let descending = FileGrouper.arrange(items, by: Grouping(key: .extensionName, ascending: false))
        checkEqual(descending.groups.map(\.title).first, "txt", "descending reverses the group order")
        checkEqual(byName.items.count, items.count, "arranging keeps every item")
        let recent = FileGrouper.arrange(items, by: Grouping(key: .modified))
        checkEqual(recent.groups.map(\.title), ["Today"], "files changed today are grouped as Today")
    }

}
