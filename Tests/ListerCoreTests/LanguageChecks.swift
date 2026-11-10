import Foundation

// Opus command language: Quick Go, parsing, Go destinations, path patterns, selection conditions.
// Moved out of main.swift unchanged; main.swift calls runLanguageChecks().

func runLanguageChecks() {
    // MARK: - Quick Go locations
    if want("Quick Go locations") {
        let locations = [QuickGoLocation(name: "Work", path: "/Users/example/Work", alias: "work")]
        check(QuickGo.validAlias("work-2"), "quick go accepts a simple alias")
        check(!QuickGo.validAlias("work/design"), "quick go rejects path separators in aliases")
        checkEqual(QuickGo.resolveAlias("@WORK/design", locations: locations), "/Users/example/Work/design", "quick go resolves aliases case insensitively")
        checkEqual(QuickGo.resolveAlias("@missing", locations: locations), nil, "quick go rejects unknown aliases")
        let suite = "lister.quickgo.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = Preferences(defaults: defaults)
        check(prefs.quickGoShowsFavourites, "quick go shows favourites by default")
        prefs.quickGoLocations = locations
        prefs.quickGoShowsFavourites = false
        let reloaded = Preferences(defaults: defaults)
        checkEqual(reloaded.quickGoLocations, locations, "quick go locations persist")
        check(!reloaded.quickGoShowsFavourites, "quick go favourites setting persists")
    }

    // MARK: - Commands from the reference toolbars

    // Buttons/Drives.dop
    if want("Commands from the reference toolbars") {
        let function = Opus.parse("Go DRIVEBUTTONS=fixed")
        checkEqual(function.commands.count, 1, "Drives.dop: one command")
        let command = function.commands[0]
        checkEqual(command.name, "Go", "Drives.dop: command name")
        check(command.isNamed("go"), "command names compare case-insensitively")
        checkEqual(command.value(of: "DRIVEBUTTONS"), "fixed", "Drives.dop: switch value")
        check(command.has("DRIVEBUTTONS"), "Drives.dop: switch present")
        check(!command.has("NEWTAB"), "absent switch is not reported present")
        checkEqual(command.positional, [], "Drives.dop: no positional values")

        let other = Opus.parse("Go DRIVEBUTTONS=cdrom,network,removable,hideempty")
        checkEqual(other.commands[0].value(of: "DRIVEBUTTONS"),
                   "cdrom,network,removable,hideempty",
                   "Drives.dop: comma-separated switch value survives intact")
    }

    // Buttons/Applications.dop
    if want("Commands from the reference toolbars") {
        let function = Opus.parse("""
        // A button with several instructions.
        Go /mydocuments
        cd C:\\WINDOWS\\system32
        @async:C:\\Windows\\System32\\notepad.exe %1
        Set LABEL
        """)

        checkEqual(function.commands.count, 3, "Applications.dop: three commands")
        checkEqual(function.modifiers.count, 1, "Applications.dop: one modifier")

        checkEqual(function.commands[0].positional, ["/mydocuments"],
                   "a path beginning with / is positional")
        checkEqual(function.commands[0].name, "Go", "first command name")
        checkEqual(function.commands[1].positional, ["C:\\WINDOWS\\system32"],
                   "cd takes a positional path")

        let modifier = function.modifiers[0]
        checkEqual(modifier.name, "async", "modifier names are lower-cased")
        checkEqual(modifier.argument, "C:\\Windows\\System32\\notepad.exe %1",
                   "modifier argument keeps the rest of the line verbatim")
        check(modifier.isKnown, "@async is a documented modifier")

        check(function.commands[2].has("LABEL"), "Set LABEL: bare keyword argument")
        check(function.commands[2].arguments[0].isFlag, "bare keyword has no value")
        checkEqual(function.commands[2].value(of: "LABEL"), "", "bare keyword value is empty")
    }

    // MARK: - Argument syntax

    if want("Argument syntax") {
        let command = Opus.parse("Copy TO=\"My Folder\" HERE").commands[0]
        checkEqual(command.name, "Copy", "Copy command name")
        checkEqual(command.value(of: "TO"), "My Folder", "quoted switch value keeps its space")
        check(command.has("HERE"), "HERE is a flag argument")
        checkEqual(command.positional, [], "quoted and flag tokens are not positional")
        checkEqual(command.rawArguments, "TO=\"My Folder\" HERE", "raw arguments are preserved")
    }

    if want("Argument syntax") {
        // Quoting is how a caller forces an upper-case token to be a path.
        let unquoted = Opus.parse("Go USERS").commands[0]
        check(unquoted.has("USERS"), "an upper-case token reads as an argument")

        let quoted = Opus.parse("Go \"USERS\"").commands[0]
        checkEqual(quoted.positional, ["USERS"], "a quoted upper-case token is positional")
        check(!quoted.has("USERS"), "a quoted token is never an argument keyword")
    }

    if want("Argument syntax") {
        let command = Opus.parse("Go PATH=C:\\Windows UP").commands[0]
        checkEqual(command.value(of: "PATH"), "C:\\Windows",
                   "backslashes are not escapes")
        check(command.has("UP"), "UP is a flag")
        checkEqual(command.positional, [], "no positional values")
    }

    if want("Argument syntax") {
        // Keyword matching is case-insensitive on lookup, but a keyword must be
        // written in upper case to be recognised at all.
        let command = Opus.parse("Copy TO=\"x\" HERE").commands[0]
        checkEqual(command.value(of: "to"), "x", "lookup is case-insensitive")
        checkEqual(command.value(of: "TO"), "x", "upper-case lookup works too")

        let lower = Opus.parse("Copy to=\"x\"").commands[0]
        checkEqual(lower.positional, ["to=x"],
                   "a lower-case key is a positional value, not an argument")
    }

    // MARK: - Tokenizer

    if want("Tokenizer") {
        checkEqual(Opus.tokenize("a b c"), ["a", "b", "c"], "plain whitespace split")
        checkEqual(Opus.tokenize("  a   b  "), ["a", "b"], "runs of whitespace collapse")
        checkEqual(Opus.tokenize("\"a b\""), ["a b"], "quotes group")
        checkEqual(Opus.tokenize("\"a b\"c"), ["a bc"], "quotes only group")
        checkEqual(Opus.tokenize(""), [], "empty text yields no tokens")
        checkEqual(Opus.tokenize("\"\""), [""], "a bare pair of quotes yields one empty token")
        checkEqual(Opus.tokenize("a\tb"), ["a", "b"], "tabs separate tokens")
        checkEqual(Opus.tokenize("\"unterminated"), ["unterminated"],
                   "an unterminated quote still yields the token")
    }

    // MARK: - Function structure

    if want("Function structure") {
        let function = Opus.parse("""
        // comment

        @disablenosel:files
        @confirm:Really copy these files?
        Copy HERE
        """)

        checkEqual(function.lines.count, 5, "lines are preserved, including blanks")
        checkEqual(function.commands.count, 1, "only real commands are commands")
        checkEqual(function.modifiers.count, 2, "both modifiers are found")

        check(function.hasModifier("disablenosel"), "hasModifier finds a modifier")
        check(function.hasModifier("DISABLENOSEL"), "modifier lookup is case-insensitive")
        checkEqual(function.modifierArgument("confirm"), "Really copy these files?",
                   "modifier argument is retrievable")
        checkEqual(function.modifierArgument("disablenosel"), "files",
                   "modifier with an argument")
        check(function.modifierArgument("noprogress") == nil, "absent modifier has no argument")

        if case .comment(let text) = function.lines[0] {
            checkEqual(text, "// comment", "comments are kept")
        } else {
            check(false, "first line should be a comment")
        }
        if case .blank = function.lines[1] {
            check(true, "second line is blank")
        } else {
            check(false, "second line should be blank")
        }
    }

    if want("Function structure") {
        // Modifiers with no argument, and an unknown one from a newer Opus.
        let function = Opus.parse("@noprogress\n@somethingnew:1\nGo UP")
        checkEqual(function.modifiers[0].argument, nil, "argument-less modifier has nil argument")
        check(function.modifiers[0].isKnown, "@noprogress is documented")
        check(!function.modifiers[1].isKnown, "an undocumented modifier is flagged unknown")
        checkEqual(function.modifiers[1].argument, "1", "unknown modifiers still parse")
    }

    if want("Function structure") {
        // A command name with no arguments at all.
        let command = Opus.parse("Refresh").commands[0]
        checkEqual(command.name, "Refresh", "bare command name")
        checkEqual(command.arguments, [], "bare command has no arguments")
        checkEqual(command.rawArguments, "", "bare command has no raw arguments")
    }

    // MARK: - Modifier reference

    if want("Modifier reference") {
        // Tripwire: the table is copied from the reference language pack. If Opus
        // adds modifiers, this count changes and the table should be regenerated.
        checkEqual(Opus.modifierReference.count, 63, "modifier reference size")
        checkEqual(Opus.modifierReference["set"], 23830, "@set reference id")
        checkEqual(Opus.modifierReference["disablenosel"], 23843, "@disablenosel reference id")
        checkEqual(Opus.modifierReference["skipallerrors"], 30759, "@skipallerrors reference id")
    }

    // MARK: - Go destinations

    if want("Go destinations") {
        func go(_ text: String) -> OpusGoRequest {
            guard let request = OpusGoRequest.decode(Opus.parse(text).commands[0]) else {
                check(false, "\(text) should decode as a Go command")
                return OpusGoRequest()
            }
            return request
        }

        checkEqual(go("Go UP").destination, .up, "Go UP")
        checkEqual(go("Go BACK").destination, .back, "Go BACK")
        checkEqual(go("Go FORWARD").destination, .forward, "Go FORWARD")
        checkEqual(go("Go ROOT").destination, .root, "Go ROOT")

        checkEqual(go("Go /mydocuments").destination, .alias("mydocuments"),
                   "a known alias decodes as an alias")
        checkEqual(go("Go /MyDocuments").destination, .alias("mydocuments"),
                   "alias matching is case-insensitive")
        checkEqual(go("Go /Applications").destination, .alias("applications"),
                   "the macOS applications alias")
        checkEqual(go("Go /Applications/Safari.app").destination,
                   .path("/Applications/Safari.app"),
                   "a path below an alias is a plain path")
        checkEqual(go("Go /usr/local").destination, .path("/usr/local"),
                   "an unknown leading-slash token is a plain path")

        checkEqual(go("Go PATH=\"~/Documents\"").destination, .path("~/Documents"),
                   "PATH= supplies the destination")
        checkEqual(go("Go PATH=~/Documents").destination, .path("~/Documents"),
                   "PATH= does not need quotes when there is no space")

        check(go("Go /mydocuments NEWTAB").opensInNewTab, "NEWTAB flag")
        check(go("Go /mydocuments OPENINDEST").opensInDestinationPane, "OPENINDEST flag")
        check(go("Go /mydocuments NEW").opensInNewLister, "NEW flag")
        check(go("Go UP REFRESH").refreshes, "REFRESH flag")

        checkEqual(go("Go UP").unhandledKeywords, [], "Go UP has nothing unhandled")
        checkEqual(go("Go DRIVEBUTTONS=fixed").destination, nil,
                   "DRIVEBUTTONS is not a destination this clone implements")
        checkEqual(go("Go DRIVEBUTTONS=fixed").unhandledKeywords, ["DRIVEBUTTONS"],
                   "unimplemented arguments are reported, not swallowed")

        check(OpusGoRequest.decode(Opus.parse("Copy HERE").commands[0]) == nil,
              "non-Go commands do not decode as Go")

        checkEqual(go("Go /desktop").resolvedURL()?.lastPathComponent, "Desktop",
                   "/desktop resolves to the Desktop folder")
        checkEqual(go("Go /temp").resolvedURL()?.path,
                   NSHomeDirectory() + "/Library/Caches/TemporaryItems",
                   "/temp resolves under the home folder")
        check(go("Go UP").resolvedURL() == nil,
              "a relative destination has no absolute URL on its own")
    }

    // MARK: - Path patterns

    if want("Path patterns") {
        check(OpusPathPattern.matches("/Applications/Safari.app", anyOf: "/Applications/*"),
              "* matches a run of characters")
        check(!OpusPathPattern.matches("/Applications/Safari.app", anyOf: "/Applications"),
              "patterns are anchored, so a bare folder does not match below itself")
        check(OpusPathPattern.matches("/Users/me/Desktop", anyOf: "!/desktop"),
              "a leading ! negates, so a non-match becomes a match")
        check(!OpusPathPattern.matches("/desktop", anyOf: "!/desktop"),
              "the negated pattern itself does not match")
        check(OpusPathPattern.matches("/tmp/a.jpg", anyOf: "*.jpg,*.png"),
              "a comma separates alternatives")
        check(OpusPathPattern.matches("/tmp/a.png", anyOf: "*.jpg,*.png"),
              "the second alternative matches too")
        check(!OpusPathPattern.matches("/tmp/a.gif", anyOf: "*.jpg,*.png"),
              "an unmatched alternative list does not match")
        check(OpusPathPattern.matches("/tmp/abc", anyOf: "/tmp/a?c"),
              "? matches exactly one character")
        check(!OpusPathPattern.matches("/tmp/abbc", anyOf: "/tmp/a?c"),
              "? does not match two characters")
        check(OpusPathPattern.matches("/TMP/ABC", anyOf: "/tmp/abc"),
              "matching is case-insensitive, as in Opus on Windows")
        check(OpusPathPattern.matches("/a+b/c", anyOf: "/a+b/*"),
              "regex metacharacters in the pattern are literal")
        check(!OpusPathPattern.matches("/anything", anyOf: "["),
              "an unparseable pattern matches nothing rather than everything")
    }

    // MARK: - Selection conditions

    if want("Selection conditions") {
        // FileItem is built from real URL resource values, so the fixture has to be
        // real files rather than synthesised values.
        let scratch = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("lister-core-tests-\(UUID().uuidString)")
        let manager = FileManager.default
        try? manager.createDirectory(at: scratch, withIntermediateDirectories: true)
        let fileURL = scratch.appendingPathComponent("a.txt")
        let folderURL = scratch.appendingPathComponent("Folder")
        manager.createFile(atPath: fileURL.path, contents: Data("x".utf8))
        try? manager.createDirectory(at: folderURL, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: scratch) }

        let keys: Set<URLResourceKey> = [
            .nameKey, .isDirectoryKey, .isPackageKey, .isHiddenKey,
            .isSymbolicLinkKey, .isAliasFileKey, .isApplicationKey,
            .isReadableKey, .isWritableKey, .fileSizeKey,
            .contentModificationDateKey, .creationDateKey, .contentAccessDateKey,
            .localizedTypeDescriptionKey, .contentTypeKey,
        ]
        func makeItem(_ url: URL) -> FileItem {
            let values = (try? url.resourceValues(forKeys: keys)) ?? URLResourceValues()
            return FileItem(url: url, values: values)
        }

        let file = makeItem(fileURL)
        let folder = makeItem(folderURL)
        let mixed = [file, folder]

        check(!file.isBrowsable, "the fixture file is not browsable")
        check(folder.isBrowsable, "the fixture folder is browsable")

        check(OpusSelectionCondition.matches("files", items: mixed), "files is satisfied by a file")
        check(!OpusSelectionCondition.matches("files", items: [folder]),
              "files is not satisfied by only folders")
        check(OpusSelectionCondition.matches("dirs", items: [folder]), "dirs is satisfied by a folder")
        check(!OpusSelectionCondition.matches("dirs", items: [file]),
              "dirs is not satisfied by only files")
        check(OpusSelectionCondition.matches("none", items: []), "none is satisfied by an empty selection")
        check(!OpusSelectionCondition.matches("none", items: mixed),
              "none is not satisfied by a non-empty selection")

        check(OpusSelectionCondition.matches("!dirs", items: [file]),
              "a leading ! negates the condition")
        check(!OpusSelectionCondition.matches("!dirs", items: mixed),
              "negation applies to the whole condition")

        check(OpusSelectionCondition.matches("files,dirs", items: mixed),
              "comma-separated terms are all required")
        check(!OpusSelectionCondition.matches("files,dirs", items: [file]),
              "every term in a comma list must hold")

        check(!OpusSelectionCondition.matches("somethingelse", items: mixed),
              "an unrecognised term fails, so the function is skipped rather than run")
        check(OpusSelectionCondition.matches("FILES", items: mixed),
              "terms are case-insensitive")
    }

    // Cached string folding must produce the exact same ordering as individual
    // comparisons, including natural numbers, Unicode and descending ties.
    if want("Selection conditions") {
        let names = ["file10.txt", "file2.txt", "FILE2.TXT", "café.txt", "cafe.txt",
                     "Ａ.txt", "a.txt", "Ångström", "ångström", "Zebra", ".hidden", "folder20", "folder3"]
        let items = names.enumerated().map { index, name in
            FileItem(url: URL(fileURLWithPath: "/sort/\(name)"), name: name,
                     isDirectory: index > 10, size: Int64(index % 3),
                     modified: index % 2 == 0 ? Date(timeIntervalSince1970: Double(index)) : nil,
                     kind: index % 2 == 0 ? "Téxt" : "Text")
        }
        for key in SortKey.allCases {
            for ascending in [true, false] {
                for caseSensitive in [true, false] {
                    for foldersFirst in [true, false] {
                        let order = ListingSort(key: key, ascending: ascending, foldersFirst: foldersFirst,
                                                caseSensitive: caseSensitive)
                        let expected = items.sorted { FileSorter.areInIncreasingOrder($0, $1, by: order) }
                        checkEqual(FileSorter.sort(items, by: order), expected,
                                   "sort folding: \(key) ascending=\(ascending) case=\(caseSensitive) folders=\(foldersFirst)")
                    }
                }
            }
        }
    }

    // A large direct listing uses parallel metadata reads. Compare it with the
    // sequential Flat View path on a folder without subfolders.
    if want("Selection conditions") {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("lister-parallel-read-\(UUID().uuidString)")
        let fm = FileManager.default
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        for index in 0..<100 {
            try? Data(repeating: UInt8(index), count: index).write(to: root.appendingPathComponent("file-\(index).txt"))
        }
        try? Data().write(to: root.appendingPathComponent(".hidden"))
        let filter = FileFilter()
        let parallel = DirectoryModel.read(url: root, order: .default, filter: filter)
        let sequential = DirectoryModel.read(url: root, order: .default, filter: filter, flat: .mixed)
        checkEqual(parallel.allItems, sequential.allItems, "parallel read: all metadata matches a sequential read")
        checkEqual(parallel.visibleItems, sequential.visibleItems, "parallel read: sorting and hidden filtering match")
        checkEqual(parallel.skipped, 0, "parallel read: no entries lost")
        checkEqual(parallel.allItems.count, 101, "parallel read: all fixture entries read")
    }

    // Basic-only prefetch must still produce complete native metadata on both
    // sides of the parallel-reader threshold, including per-file tags and UTIs.
    if want("Selection conditions") {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("lister-prefetch-\(UUID().uuidString)")
        try! fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        for count in [0, 1, 63, 64, 65, 257] {
            let folder = root.appendingPathComponent("count-\(count)")
            try! fm.createDirectory(at: folder, withIntermediateDirectories: true)
            for index in 0..<count {
                let name = index == 4 ? ".hidden" : index == 5 ? "extensionless" : "file-\(index).\(index % 2 == 0 ? "txt" : "png")"
                let url = folder.appendingPathComponent(name)
                if index == 1 {
                    try! fm.createDirectory(at: url, withIntermediateDirectories: true)
                    try! Data("nested".utf8).write(to: url.appendingPathComponent("not-a-direct-child.txt"))
                } else if index == 2 {
                    try! fm.createDirectory(at: folder.appendingPathComponent("Example.app"), withIntermediateDirectories: true)
                } else if index == 3 {
                    try! fm.createSymbolicLink(atPath: url.path, withDestinationPath: folder.appendingPathComponent("missing").path)
                } else {
                    try! Data(repeating: 42, count: index).write(to: url)
                }
            }
            if count > 0 { _ = FinderTags.set(["Blue"], on: folder.appendingPathComponent("file-0.txt")) }
            let order = ListingSort(key: .kind, ascending: true)
            let filter = FileFilter(pattern: "file-1")
            let listing = DirectoryModel.read(url: folder, order: order, filter: filter)
            let native = try! fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: FileItem.resourceKeys)
                .map { FileItem(url: $0, values: try! $0.resourceValues(forKeys: Set(FileItem.resourceKeys))) }
            let expected = FileSorter.sort(native, by: order)
            checkEqual(listing.allItems.count, count, "basic prefetch \(count): direct children only")
            checkEqual(listing.allItems, expected, "basic prefetch \(count): every native metadata field matches")
            checkEqual(listing.visibleItems, filter.apply(to: expected), "basic prefetch \(count): sorting and filtering match")
            check(listing.error == nil && listing.skipped == 0, "basic prefetch \(count): readable entries including dangling symlinks survive")
        }
    }

    // Kind caching is process-wide, but actual types, tags and special entries
    // remain native per-file metadata. Both parallel and Flat View readers use it.
    if want("Selection conditions") {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("lister-kind-session-\(UUID().uuidString)")
        let first = root.appendingPathComponent("first")
        let second = root.appendingPathComponent("second")
        try! fm.createDirectory(at: first, withIntermediateDirectories: true)
        try! fm.createDirectory(at: second, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        for folder in [first, second] {
            for index in 0..<80 {
                let ext = ["txt", "text", "md", "pdf", "png", "sh", "unknown-lister-type"][index % 7]
                try! Data().write(to: folder.appendingPathComponent("file-\(index).\(ext)"))
            }
            try! Data().write(to: folder.appendingPathComponent("extensionless"))
            try! fm.createDirectory(at: folder.appendingPathComponent("folder.txt"), withIntermediateDirectories: true)
            try! fm.createDirectory(at: folder.appendingPathComponent("Example.app"), withIntermediateDirectories: true)
            try! fm.createSymbolicLink(atPath: folder.appendingPathComponent("link.txt").path,
                                      withDestinationPath: folder.appendingPathComponent("file-0.txt").path)
            let bookmark = try! folder.appendingPathComponent("file-0.txt").bookmarkData(
                options: .suitableForBookmarkFile, includingResourceValuesForKeys: nil, relativeTo: nil)
            try! URL.writeBookmarkData(bookmark, to: folder.appendingPathComponent("alias.txt"))
            try! fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.appendingPathComponent("file-7.txt").path)
        }
        _ = FinderTags.set(["Blue"], on: second.appendingPathComponent("file-0.txt"))
        for folder in [first, second, first] {
            for flat in [FlatView.off, .mixed] {
                let order = ListingSort(key: .kind, ascending: true)
                let listing = DirectoryModel.read(url: folder, order: order, filter: FileFilter(), flat: flat)
                let native = listing.allItems.map { item in
                    FileItem(url: item.url, values: try! URL(fileURLWithPath: item.url.path).resourceValues(forKeys: Set(FileItem.resourceKeys)))
                }
                checkEqual(listing.allItems.count, 85, "Kind session cache: no entries lost")
                checkEqual(listing.allItems, native, "Kind session cache: all fields match native metadata across folders/revisits")
                checkEqual(listing.allItems, FileSorter.sort(native, by: order), "Kind session cache: native Kind sorting")
            }
        }
        let previous = DirectoryModel.read(url: second, order: .default, filter: FileFilter())
        _ = FinderTags.set(["Green"], on: second.appendingPathComponent("file-0.txt"))
        let refreshed = DirectoryModel.refresh(url: second, order: .default, filter: FileFilter(), previous: previous.allItems,
                                             invalidating: [second.appendingPathComponent("file-0.txt").standardizedFileURL.path])
        checkEqual(refreshed.allItems.first { $0.name == "file-0.txt" }?.tags, ["Green"], "Kind session cache: tags remain per-file on refresh")
        try! fm.moveItem(at: second.appendingPathComponent("file-0.txt"), to: second.appendingPathComponent("renamed.pdf"))
        let renamed = DirectoryModel.read(url: second, order: .default, filter: FileFilter()).allItems.first { $0.name == "renamed.pdf" }!
        let renamedNative = try! URL(fileURLWithPath: renamed.url.path).resourceValues(forKeys: Set(FileItem.resourceKeys))
        checkEqual(renamed.kind, renamedNative.localizedTypeDescription, "Kind session cache: renamed types are resolved afresh")
        checkEqual(renamed.contentType, renamedNative.typeIdentifier, "Kind session cache: actual UTI is not cached by extension")

        final class Counter: @unchecked Sendable {
            private let lock = NSLock()
            private var count = 0
            var value: Int { lock.lock(); defer { lock.unlock() }; return count }
            func next() -> String { lock.lock(); defer { lock.unlock() }; count += 1; return "native-\(count)" }
        }
        let counter = Counter()
        let cache = DirectoryKindCache { _ in counter.next() }
        let ordinary = first.appendingPathComponent("file-0.txt")
        let keys = Set(FileItem.resourceKeys.filter { $0 != .localizedTypeDescriptionKey })
        let values = try! ordinary.resourceValues(forKeys: keys)
        DispatchQueue.concurrentPerform(iterations: 100) { _ in
            _ = cache.description(for: ordinary, values: values)
        }
        checkEqual(counter.value, 1, "Kind session cache: concurrent misses resolve once")
        let other = first.appendingPathComponent("file-14.txt")
        checkEqual(cache.description(for: other, values: try! other.resourceValues(forKeys: keys)), "native-1",
                   "Kind session cache: another file reuses the resolved type")
        let crossFolder = second.appendingPathComponent("file-14.txt")
        checkEqual(cache.description(for: crossFolder, values: try! crossFolder.resourceValues(forKeys: keys)), "native-1",
                   "Kind session cache: another folder reuses the resolved type")
        for name in ["extensionless", "folder.txt", "Example.app", "link.txt", "alias.txt"] {
            let url = first.appendingPathComponent(name)
            let special = try! url.resourceValues(forKeys: keys)
            let before = counter.value
            _ = cache.description(for: url, values: special)
            _ = cache.description(for: url, values: special)
            checkEqual(counter.value, before + 2, "Kind session cache: \(name) retains per-file descriptions")
        }
        let misses = Counter()
        let failing = DirectoryKindCache { _ in _ = misses.next(); return nil }
        _ = failing.description(for: ordinary, values: values)
        _ = failing.description(for: ordinary, values: values)
        checkEqual(misses.value, 2, "Kind session cache: failed lookups are not cached")
        let bounded = DirectoryKindCache(capacity: 1) { _ in counter.next() }
        _ = bounded.description(for: ordinary, values: values)
        let pdf = first.appendingPathComponent("file-3.pdf")
        _ = bounded.description(for: pdf, values: try! pdf.resourceValues(forKeys: keys))
        let beforeEviction = counter.value
        _ = bounded.description(for: ordinary, values: values)
        checkEqual(counter.value, beforeEviction + 1, "Kind session cache: capacity bounds retained descriptions")
    }

}
