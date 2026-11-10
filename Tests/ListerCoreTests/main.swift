// Tests for ListerCore.
//
// The project builds with `swiftc` alone, so there is no XCTest here: this is a
// small harness that reports failures and exits non-zero. Run it with
// `scripts/run-tests.sh`.
//
// Cases marked "reference" are taken from the real Directory Opus 13.25
// installation — the sample toolbars in `Buttons/` and the modifier reference
// in the language pack — so they double as a check that the parser agrees with
// the program it is imitating.

import Foundation

var failures = 0
var checks = 0

func check(_ condition: Bool, _ message: String) {
    checks += 1
    if !condition {
        failures += 1
        print("FAIL: \(message)")
    }
}

func checkEqual<T: Equatable>(_ actual: T, _ expected: T, _ message: String) {
    checks += 1
    if actual != expected {
        failures += 1
        print("FAIL: \(message)\n      expected: \(expected)\n      actual:   \(actual)")
    }
}

typealias Opus = OpusCommandLanguage

/// `--only <text>` (any number of times) runs just the sections whose name
/// contains the text, ignoring case. With no `--only`, every section runs.
/// Sections without a guard always run.
let sectionFilters: [String] = {
    let arguments = CommandLine.arguments
    return arguments.indices.dropLast().filter { arguments[$0] == "--only" }.map { arguments[$0 + 1].lowercased() }
}()

func want(_ section: String) -> Bool {
    sectionFilters.isEmpty || sectionFilters.contains { section.lowercased().contains($0) }
}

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

// MARK: - Cancelling operations

if want("Cancelling operations") {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("cancel-\(UUID().uuidString)")
    let target = root.appendingPathComponent("to")
    try? FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
    var sources: [URL] = []
    for name in ["a", "b", "c"] {
        let url = root.appendingPathComponent(name)
        try? name.write(to: url, atomically: true, encoding: .utf8)
        sources.append(url)
    }
    let request = FileOperationRequest(kind: .copy, sources: sources, destination: target, policy: .keepBoth)
    let all = FileOperations().perform(request, isCancelled: nil)
    check(!all.cancelled && all.succeeded.count == 3, "an uncancelled copy finishes")
    for name in ["a", "b", "c"] { try? FileManager.default.removeItem(at: target.appendingPathComponent(name)) }
    let none = FileOperations().perform(request, isCancelled: { true })
    check(none.cancelled && none.succeeded.isEmpty, "a cancelled copy stops before copying")
    try? FileManager.default.removeItem(at: root)
}

// MARK: - Copy progress, pause and ghosts

if want("Copy progress, pause and ghosts") {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("progress-\(UUID().uuidString)")
    let target = root.appendingPathComponent("to")
    let folder = root.appendingPathComponent("folder")
    try? fm.createDirectory(at: folder.appendingPathComponent("inner"), withIntermediateDirectories: true)
    try? fm.createDirectory(at: target, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let big = root.appendingPathComponent("big.bin")
    try? Data(count: 8 << 20).write(to: big)
    try? Data(count: 1000).write(to: folder.appendingPathComponent("inner/a"))
    try? Data(count: 24).write(to: folder.appendingPathComponent("b"))

    let request = FileOperationRequest(kind: .copy, sources: [big, folder], destination: target)
    checkEqual(request.plannedTargets.map(\.target.lastPathComponent), ["big.bin", "folder"], "ghosts: planned targets")
    var updates: [FileOperationProgress] = []
    let report = FileOperations().perform(request) { updates.append($0) }
    check(report.succeeded.count == 2 && report.failures.isEmpty, "copy progress: copies a file and a folder")
    checkEqual(fm.contents(atPath: target.appendingPathComponent("folder/inner/a").path)?.count, 1000, "copy progress: folder contents arrive")
    let totals = updates.filter { $0.bytesTotal > 0 }
    checkEqual(totals.first?.bytesTotal, Int64(8 << 20) + 1024, "copy progress: total bytes counted up front")
    checkEqual(totals.last?.bytesCompleted, Int64(8 << 20) + 1024, "copy progress: every byte is counted")
    check(totals.contains { $0.currentTarget?.lastPathComponent == "folder" }, "copy progress: reports the item being written")
    checkEqual(totals.compactMap(\.itemOutcome).filter { $0 == .completed }.count, 2,
               "copy progress: reports each completed item")
    var meterUpdates: [FileOperationProgress] = []
    let meter = ByteMeter(total: 100, count: 1) { meterUpdates.append($0) }
    meter.begin(index: 0, name: "test", target: target, size: 100)
    meter.add(20)
    meter.credit(30)
    meter.finishItem()
    checkEqual(meterUpdates.last?.bytesCompleted, 100, "copy progress: credited bytes advance progress")
    checkEqual(meterUpdates.last?.bytesTransferred, 20, "copy progress: credited bytes do not count as transferred")
    var outcomes: [FileOperationItemOutcome] = []
    let missing = root.appendingPathComponent("missing")
    _ = FileOperations().perform(FileOperationRequest(kind: .copy, sources: [big, missing], destination: target, policy: .skip), progress: { update in
        if let outcome = update.itemOutcome { outcomes.append(outcome) }
    })
    check(outcomes.count == 2 && outcomes[0] == .skipped && outcomes[1] == .failed,
          "copy progress: item outcomes distinguish skipped and failed files")
    checkEqual(request.plannedTargets.count, 0, "ghosts: nothing planned once the names are taken")

    let gate = PauseGate()
    gate.pause()
    let start = Date()
    DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { gate.resume() }
    try? fm.removeItem(at: target.appendingPathComponent("big.bin"))
    let paused = FileOperations().perform(FileOperationRequest(kind: .copy, sources: [big], destination: target), pause: gate)
    check(Date().timeIntervalSince(start) >= 0.25 && paused.succeeded.count == 1, "pause: a paused copy waits, then finishes")

    try? fm.removeItem(at: target.appendingPathComponent("big.bin"))
    try? fm.removeItem(at: target.appendingPathComponent("folder"))
    let flag = CancelBox()
    let cancelled = FileOperations().perform(FileOperationRequest(kind: .copy, sources: [folder, big], destination: target),
                                             isCancelled: { flag.value }) { update in
        if update.bytesCompleted > 0 { flag.value = true }
    }
    check(cancelled.cancelled && !fm.fileExists(atPath: target.appendingPathComponent("big.bin").path),
          "cancel: a copy stops partway and leaves nothing half-written")

    let values = try? big.resourceValues(forKeys: Set(FileItem.resourceKeys))
    let ghost = FileItem(ghostOf: FileItem(url: big, values: values!), at: target.appendingPathComponent("big 2.bin"))
    check(ghost.name == "big 2.bin" && ghost.size == Int64(8 << 20), "ghosts: a placeholder takes the new name and the source's size")
}

final class CancelBox: @unchecked Sendable { var value = false }

// MARK: - Archives

if want("Archives") {
    check(ArchiveSupport.isArchive(URL(fileURLWithPath: "/x/a.zip")), "zip is an archive")
    check(ArchiveSupport.isArchive(URL(fileURLWithPath: "/x/a.TAR.GZ")), "tar.gz is an archive")
    check(ArchiveSupport.isArchive(URL(fileURLWithPath: "/x/a.7z")), "7z is an archive")
    check(!ArchiveSupport.isArchive(URL(fileURLWithPath: "/x/a.txt")), "text is not an archive")
    check(!ArchiveSupport.isArchive(URL(fileURLWithPath: "/x/a.gz")), "a bare gz is not browsed")
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("arch-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: root.appendingPathComponent("in/sub"), withIntermediateDirectories: true)
    try? "x".write(to: root.appendingPathComponent("in/sub/f.txt"), atomically: true, encoding: .utf8)
    let tar = Process()
    tar.executableURL = URL(fileURLWithPath: "/usr/bin/bsdtar")
    tar.arguments = ["-cf", root.appendingPathComponent("a.tar").path, "-C", root.appendingPathComponent("in").path, "sub"]
    try? tar.run(); tar.waitUntilExit()
    let archive = root.appendingPathComponent("a.tar")
    let contents = try? ArchiveSupport.unpack(archive)
    check(contents != nil && FileManager.default.fileExists(atPath: contents!.appendingPathComponent("sub/f.txt").path), "unpacking creates the contents")
    check(ArchiveSupport.isUnpacked(archive), "an unpacked archive is cached")
    if let contents {
        checkEqual(ArchiveSupport.displayURL(for: contents.appendingPathComponent("sub")).path, archive.standardizedFileURL.appendingPathComponent("sub").path, "contents show under the archive's path")
        checkEqual(ArchiveSupport.parentOutOfArchive(of: contents)?.path, root.standardizedFileURL.path, "the archive's top sits in its folder")
    }
    checkEqual(ArchiveSupport.split(archive.appendingPathComponent("sub"))?.relative, "sub", "a path through an archive is split")
    for format in ArchiveSupport.Format.allCases {
        let out = ArchiveSupport.newArchiveURL(named: "made", format: format, in: root)
        try? ArchiveSupport.create([root.appendingPathComponent("in/sub")], at: out, format: format)
        let into = root.appendingPathComponent("out-\(format.rawValue)")
        try? ArchiveSupport.extract(out, into: into)
        check(FileManager.default.fileExists(atPath: into.appendingPathComponent("sub/f.txt").path), "\(format.displayName) archive round-trips")
    }
    checkEqual(ArchiveSupport.baseName(of: URL(fileURLWithPath: "/x/a.tar.gz")), "a", "base name drops a compound extension")
    checkEqual(ArchiveSupport.newArchiveURL(named: "a.tar", format: .tarGzip, in: root).lastPathComponent, "a.tar.tar.gz", "new archive name")
    try? FileManager.default.removeItem(at: root)
}

// MARK: - Restoring from Trash

if want("Restoring from Trash") {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("lister-restore-\(UUID().uuidString)")
    try! fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let stored = root.appendingPathComponent("trashed.txt")
    let original = root.appendingPathComponent("original.txt")
    try! Data("trashed contents".utf8).write(to: stored)
    let item = TrashedItem(originalURL: original, trashURL: stored)
    let engine = FileOperations()
    try! Data("replacement".utf8).write(to: original)
    let conflict = engine.restoreFromTrash([item])
    checkEqual(conflict.failures.count, 1, "Trash undo refuses an occupied original path")
    checkEqual(try? String(contentsOf: original, encoding: .utf8), "replacement", "Trash undo never overwrites a replacement")
    check(fm.fileExists(atPath: stored.path), "conflicted restore leaves the item in Trash")
    try! fm.removeItem(at: original)
    let restored = engine.restoreFromTrash([item])
    checkEqual(restored.succeeded, [original], "Trash undo restores the original name")
    checkEqual(try? String(contentsOf: original, encoding: .utf8), "trashed contents", "Trash undo restores the original contents")
    checkEqual(engine.restoreFromTrash([item]).failures.count, 1, "an emptied Trash item is reported as unrestorable")
}

// MARK: - Per-item conflict choices

if want("Per-item conflict choices") {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("lister-conflicts-\(UUID().uuidString)")
    let from = root.appendingPathComponent("from")
    let to = root.appendingPathComponent("to")
    try! fm.createDirectory(at: from, withIntermediateDirectories: true)
    try! fm.createDirectory(at: to, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    func write(_ text: String, _ url: URL, age: TimeInterval) {
        try! Data(text.utf8).write(to: url)
        try! fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -age)], ofItemAtPath: url.path)
    }
    func read(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }
    let names = ["old.txt", "newer.txt", "typed.txt", "free.txt"]
    for name in names {
        write("incoming \(name)", from.appendingPathComponent(name), age: name == "newer.txt" ? 10 : 1000)
        if name != "free.txt" { write("existing \(name)", to.appendingPathComponent(name), age: 100) }
    }
    var request = FileOperationRequest(kind: .copy, sources: names.map { from.appendingPathComponent($0) },
                                       destination: to, policy: .stop)
    checkEqual(request.conflicts.map(\.source.lastPathComponent), ["old.txt", "newer.txt", "typed.txt"],
               "conflicts lists only the clashing sources")
    func key(_ name: String) -> String { from.appendingPathComponent(name).standardizedFileURL.path }
    request.choices = [key("old.txt"): ConflictChoice(policy: .keepNewer),
                       key("newer.txt"): ConflictChoice(policy: .keepNewer),
                       key("typed.txt"): ConflictChoice(policy: .replace, newName: "typed copy.txt")]
    let report = FileOperations().perform(request)
    checkEqual(report.failures.count, 0, "per-item choices resolve every conflict")
    checkEqual(read(to.appendingPathComponent("old.txt")), "existing old.txt", "Keep Newer skips an older incoming file")
    checkEqual(read(to.appendingPathComponent("newer.txt")), "incoming newer.txt", "Keep Newer replaces with a newer incoming file")
    checkEqual(read(to.appendingPathComponent("typed.txt")), "existing typed.txt", "a typed name leaves the existing file alone")
    checkEqual(read(to.appendingPathComponent("typed copy.txt")), "incoming typed.txt", "a typed name copies under that name")
    checkEqual(read(to.appendingPathComponent("free.txt")), "incoming free.txt", "items without a conflict are copied")
    for step in report.undoSteps {
        if case .restore(let item) = step { try? fm.removeItem(at: item.trashURL) }
    }

    let renameOld = FileOperations().perform(FileOperationRequest(
        kind: .copy, sources: [from.appendingPathComponent("old.txt")], destination: to, policy: .renameOld))
    checkEqual(read(to.appendingPathComponent("old.txt")), "incoming old.txt", "Rename Old puts the incoming file under its own name")
    checkEqual(read(to.appendingPathComponent("old 2.txt")), "existing old.txt", "Rename Old keeps the existing file under a free name")
    _ = FileOperations().applyUndo(renameOld.undoSteps)
    checkEqual(read(to.appendingPathComponent("old.txt")), "existing old.txt", "undoing Rename Old restores the existing file")
    check(!fm.fileExists(atPath: to.appendingPathComponent("old 2.txt").path), "undoing Rename Old removes the free name")
}

// MARK: - File operation inverse journals

if want("File operation inverse journals") {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("lister-file-undo-\(UUID().uuidString)")
    try! fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let source = root.appendingPathComponent("source.txt")
    let destination = root.appendingPathComponent("destination")
    try! fm.createDirectory(at: destination, withIntermediateDirectories: true)
    try! Data("original data".utf8).write(to: source)
    let engine = FileOperations()
    let replacedURL = destination.appendingPathComponent(source.lastPathComponent)
    try! Data("old destination".utf8).write(to: replacedURL)
    let replacement = engine.perform(FileOperationRequest(kind: .copy, sources: [source], destination: destination, policy: .replace))
    let restoredReplacement = engine.applyUndo(replacement.undoSteps)
    checkEqual(try? String(contentsOf: replacedURL, encoding: .utf8), "old destination", "Undo replacement restores the old destination")
    let redoneReplacement = engine.applyUndo(restoredReplacement.undoSteps)
    checkEqual(try? String(contentsOf: replacedURL, encoding: .utf8), "original data", "Redo replacement restores the new destination")
    // Remove only Trash entries produced from this unique test fixture.
    for report in [replacement, restoredReplacement, redoneReplacement] {
        for step in report.undoSteps {
            if case .restore(let item) = step { try? fm.removeItem(at: item.trashURL) }
        }
    }
    try! fm.removeItem(at: replacedURL)
    for kind in [FileOperationKind.copy, .newFolder, .move] {
        let request = FileOperationRequest(kind: kind, sources: kind == .newFolder ? [] : [source],
                                           destination: destination, newName: "created")
        let report = engine.perform(request)
        check(!report.undoSteps.isEmpty && report.failures.isEmpty, "\(kind): records inverse steps")
        let target = report.succeeded[0]
        let undo = engine.applyUndo(report.undoSteps)
        check(undo.failures.isEmpty && !fm.fileExists(atPath: target.path), "\(kind): Undo removes the result")
        check(fm.fileExists(atPath: source.path), "\(kind): Undo preserves or restores the source")
        let redo = engine.applyUndo(undo.undoSteps)
        check(redo.failures.isEmpty && fm.fileExists(atPath: target.path), "\(kind): Redo recreates the result")
        // Only these generated fixtures; leave no test items in the real Trash.
        if kind == .copy { try! fm.removeItem(at: target) }
    }
}

// MARK: - Finder aliases

if want("Finder aliases") {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("lister-alias-\(UUID().uuidString)")
    let destination = root.appendingPathComponent("destination")
    try! fm.createDirectory(at: destination, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let source = root.appendingPathComponent("original.txt")
    try! Data("alias target".utf8).write(to: source)
    let engine = FileOperations()
    let made = engine.perform(FileOperationRequest(kind: .alias, sources: [source], destination: destination, policy: .keepBoth))
    let alias = destination.appendingPathComponent("original.txt alias")
    check(made.failures.isEmpty && made.succeeded == [alias] && fm.fileExists(atPath: alias.path),
          "alias: dropping with Command-Option creates a Finder alias file")
    let resolved = try? URL(resolvingAliasFileAt: alias, options: [])
    let isAlias = (try? alias.resourceValues(forKeys: [.isAliasFileKey]))?.isAliasFile == true
    check(isAlias && resolved?.standardizedFileURL == source.standardizedFileURL,
          "alias: Finder recognizes the alias and it resolves to the dragged file")
    let undo = engine.applyUndo(made.undoSteps)
    check(undo.failures.isEmpty && !fm.fileExists(atPath: alias.path), "alias: Undo removes the alias")
    let again = engine.applyUndo(undo.undoSteps)
    check(again.failures.isEmpty && fm.fileExists(atPath: alias.path), "alias: Redo restores the alias")
    try? fm.removeItem(at: alias)

    let here = engine.perform(FileOperationRequest(kind: .alias, sources: [source], policy: .keepBoth))
    let besideAlias = root.appendingPathComponent("original.txt alias")
    check(here.succeeded == [besideAlias] && fm.fileExists(atPath: besideAlias.path),
          "alias: with no destination the alias goes beside its original")
}

// MARK: - Symbolic links

if want("Symbolic links") {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("lister-symlink-\(UUID().uuidString)")
    let other = root.appendingPathComponent("other")
    try! fm.createDirectory(at: other, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let source = root.appendingPathComponent("notes.txt")
    try! Data("link target".utf8).write(to: source)
    let engine = FileOperations()

    let beside = engine.perform(FileOperationRequest(kind: .symlink, sources: [source], policy: .keepBoth))
    let link = root.appendingPathComponent("notes link.txt")
    check(beside.failures.isEmpty && beside.succeeded == [link], "symlink: one made beside its original is named \"… link\"")
    check((try? fm.destinationOfSymbolicLink(atPath: link.path)) == source.path, "symlink: it points at the original's full path")
    let again = engine.perform(FileOperationRequest(kind: .symlink, sources: [source], policy: .keepBoth))
    check(again.succeeded.count == 1 && again.succeeded[0] != link, "symlink: a second link gets a free name")

    let elsewhere = engine.perform(FileOperationRequest(kind: .symlink, sources: [source], destination: other, policy: .keepBoth))
    let linked = other.appendingPathComponent("notes.txt")
    check(elsewhere.succeeded == [linked] && (try? String(contentsOf: linked, encoding: .utf8)) == "link target",
          "symlink: in another folder it keeps the original's name and reads through")
    let undo = engine.applyUndo(elsewhere.undoSteps)
    check(undo.failures.isEmpty && (try? fm.destinationOfSymbolicLink(atPath: linked.path)) == nil
          && fm.fileExists(atPath: source.path), "symlink: Undo removes the link and leaves the original")

    try! fm.removeItem(at: source)
    let dangling = engine.perform(FileOperationRequest(kind: .symlink, sources: [source], destination: root, policy: .skip))
    check(dangling.skipped == [source], "symlink: an existing dangling link still counts as taken")
}

// MARK: - Command palette search

if want("Command palette search") {
    let commands = [
        CommandSearchItem(id: "newFolder", title: "New Folder", detail: "File", keywords: "create directory"),
        CommandSearchItem(id: "findFiles", title: "Find Files", detail: "Tools"),
        CommandSearchItem(id: "refresh", title: "Refresh", detail: "View"),
        CommandSearchItem(id: "reverse", title: "Reverse Sort Order", detail: "View ▸ Sort"),
        CommandSearchItem(id: "selectAll", title: "Select All", detail: "Edit"),
        CommandSearchItem(id: "icons", title: "Icons", detail: "View"),
        CommandSearchItem(id: "checkbox", title: "Checkbox Mode", detail: "View"),
    ]

    let initials = CommandSearch.rank(commands, query: "nf")
    checkEqual(initials.first?.item.id, "newFolder", "palette: initials find New Folder")
    check(initials.first?.item.title == "New Folder", "palette: a fuzzy match keeps the command's title")

    let path = CommandSearch.rank(commands, query: "view icons")
    checkEqual(path.first?.item.id, "icons", "palette: words can match title and menu path")

    let sort = CommandSearch.rank(commands, query: "reverse sort")
    checkEqual(sort.first?.item.id, "reverse", "palette: every word must match somewhere")

    let mixed = CommandSearch.rank(commands, query: "chk mode")
    checkEqual(mixed.first?.item.id, "checkbox", "palette: skipped characters and words both match")

    check(CommandSearch.rank(commands, query: "zzzz").isEmpty, "palette: no match returns nothing")

    let now = Date(timeIntervalSince1970: 1_000_000)
    var usage = CommandUsageBook()
    for _ in 0..<6 { usage.record("refresh", at: now) }
    let frequent = CommandSearch.rank(commands, query: "re", usage: usage)
    checkEqual(frequent.first?.item.id, "refresh", "palette: frequency breaks a fuzzy-score tie")

    let empty = CommandSearch.rank(commands, query: "", usage: usage)
    checkEqual(empty.first?.item.id, "refresh", "palette: the empty query starts with the most-used command")
    checkEqual(empty.count, commands.count, "palette: the empty query lists every command")

    usage.reset()
    checkEqual(usage.usage(for: "refresh").count, 0, "palette usage can be cleared")
}

// MARK: - Favourites
    checkEqual(FavouritesModel.displayName(of: "/a/b/", names: [:]), "b", "favourites: the folder name is shown by default")
    checkEqual(FavouritesModel.displayName(of: "/a/b", names: ["/a/b": "Bee"]), "Bee", "favourites: a given name wins")
    checkEqual(FavouritesModel.sorted(["/z", "/a", "/m"], names: ["/z": "Bee"]), ["/a", "/z", "/m"],
               "favourites: sorting uses the shown names")

do {
    let paths = ["/a", "/b", "/c"]
    checkEqual(FavouritesModel.adding(["/d"], to: paths), ["/a", "/b", "/c", "/d"],
               "favourites: a dropped folder is appended")
    checkEqual(FavouritesModel.adding(["/d"], to: paths, at: 1), ["/a", "/d", "/b", "/c"],
               "favourites: a dropped folder can be inserted at a position")
    checkEqual(FavouritesModel.adding(["/b", "/b/", "/a/"], to: paths), paths,
               "favourites: duplicates are ignored after normalization")
    checkEqual(FavouritesModel.adding(["/d", "/e"], to: paths, at: 99), ["/a", "/b", "/c", "/d", "/e"],
               "favourites: an out-of-range insertion point appends")

    checkEqual(FavouritesModel.removing("/b", from: paths), ["/a", "/c"],
               "favourites: removing a folder keeps the rest")
    checkEqual(FavouritesModel.removing("/b/", from: paths), ["/a", "/c"],
               "favourites: removal compares normalized paths")

    checkEqual(FavouritesModel.moving("/a", to: 2, in: paths), ["/b", "/c", "/a"],
               "favourites: dragging a row down reorders it")
    checkEqual(FavouritesModel.moving("/c", to: 0, in: paths), ["/c", "/a", "/b"],
               "favourites: dragging a row up reorders it")
    checkEqual(FavouritesModel.moving("/z", to: 0, in: paths), paths,
               "favourites: moving an unknown path changes nothing")
    checkEqual(FavouritesModel.moving("/b", to: 99, in: paths), ["/a", "/c", "/b"],
               "favourites: a move clamps to the end")

    checkEqual(FavouritesModel.index(of: "/b/", in: paths), 1,
               "favourites: an index lookup ignores a trailing slash")
    check(!FavouritesModel.contains("/z", in: paths), "favourites: containment is by normalized path")
}

// MARK: - Inline rename text

if want("Inline rename text") {
    typealias T = InlineRenameText
    checkEqual(T.range(.name, in: "report.final.txt"), NSRange(location: 0, length: 12), "inline rename: stem stops at the last dot")
    checkEqual(T.range(.ext, in: "report.txt"), NSRange(location: 7, length: 3), "inline rename: extension follows the dot")
    checkEqual(T.range(.name, in: ".profile"), NSRange(location: 0, length: 8), "inline rename: a leading dot is not an extension")
    checkEqual(T.range(.name, in: "Folder.d", isDirectory: true), NSRange(location: 0, length: 8), "inline rename: folders select the whole name")
    checkEqual(T.range(.ext, in: "README"), NSRange(location: 0, length: 6), "inline rename: no extension selects everything")
    checkEqual(T.range(.endstem, in: "a.txt"), NSRange(location: 1, length: 0), "inline rename: endstem is a cursor before the extension")
    checkEqual(T.range(.home, in: "a.txt"), NSRange(location: 0, length: 0), "inline rename: home is a cursor at the start")

    let stem = T.range(.name, in: "a.txt")
    let ext = T.cycled(from: stem, in: "a.txt")
    checkEqual(ext, NSRange(location: 2, length: 3), "inline rename: F2 moves from stem to extension")
    checkEqual(T.cycled(from: ext, in: "a.txt"), NSRange(location: 0, length: 5), "inline rename: F2 then selects all")
    checkEqual(T.cycled(from: NSRange(location: 0, length: 5), in: "a.txt"), stem, "inline rename: F2 wraps to the stem")
    checkEqual(T.cycled(from: NSRange(location: 1, length: 0), in: "a.txt"), stem, "inline rename: F2 from a cursor starts at the stem")

    checkEqual(T.changeCase("My FILE.Txt", .lower), "my file.txt", "inline rename: lower case")
    checkEqual(T.changeCase("My file.txt", .upper), "MY FILE.TXT", "inline rename: upper case")
    checkEqual(T.changeCase("hELLO wORLD-x.txt", .capitalizeWords), "Hello World-X.Txt", "inline rename: capitalize words")
    checkEqual(T.changeCase("hELLO wORLD.txt", .capitalizeFirst), "Hello world.txt", "inline rename: capitalize first word only")
    checkEqual(T.changeCase("2024 NOTES", .capitalizeFirst), "2024 Notes", "inline rename: capitalize skips leading digits")

    checkEqual(T.borrowing("photo.png", into: "draft.txt", includeExtension: false), "photo.txt", "inline rename: copying keeps the extension")
    checkEqual(T.borrowing("photo.png", into: "draft.txt", includeExtension: true), "photo.png", "inline rename: Option copies the extension too")
    checkEqual(T.borrowing("photo.png", into: "draft", includeExtension: false), "photo", "inline rename: copying into an extensionless name")
}

// MARK: - Opening from other apps
if want("Opening from other apps") {
    let folders: Set<String> = ["/a", "/b"]
    let request = ExternalOpenRequest(urls: [URL(fileURLWithPath: "/a"),
                                             URL(fileURLWithPath: "/b/one.txt"),
                                             URL(fileURLWithPath: "/b/two.txt"),
                                             URL(fileURLWithPath: "/b/one.txt"),
                                             URL(string: "https://example.com")!],
                                      isDirectory: { folders.contains($0.path) })
    checkEqual(request.destinations.map(\.folder.path), ["/a", "/b"], "external open: one destination per folder, in order")
    checkEqual(request.destinations[0].selection, [], "external open: a folder opens with nothing selected")
    checkEqual(request.destinations[1].selection.map(\.lastPathComponent), ["one.txt", "two.txt"], "external open: files are selected in their parent")

    func path(_ link: String) -> String? { ExternalOpenRequest.fileURL(from: URL(string: link)!)?.path }
    checkEqual(path("lister:///Users/me/Documents"), "/Users/me/Documents", "lister link: path form")
    checkEqual(path("lister://open?path=/tmp/x%20y"), "/tmp/x y", "lister link: open with a path query")
    checkEqual(path("lister://reveal/tmp/file.txt"), "/tmp/file.txt", "lister link: reveal with a path")
    checkEqual(path("lister://open?path=~"), FileManager.default.homeDirectoryForCurrentUser.path.replacingOccurrences(of: "/$", with: "", options: .regularExpression), "lister link: tilde expands")
    checkEqual(path("lister://open"), nil, "lister link: no path is ignored")
    checkEqual(path("mailto:x@y"), nil, "lister link: other schemes are ignored")
}

// MARK: - Label filters

if want("Label filters") {
    let manager = FileManager.default
    let root = manager.temporaryDirectory.appendingPathComponent("labels-\(UUID().uuidString)")
    let sub = root.appendingPathComponent("sub")
    try? manager.createDirectory(at: sub, withIntermediateDirectories: true)
    func make(_ url: URL, age: TimeInterval) -> FileItem {
        try? "data".write(to: url, atomically: true, encoding: .utf8)
        try? manager.setAttributes([.modificationDate: Date().addingTimeInterval(-age)], ofItemAtPath: url.path)
        return FileItem(url: url, values: try! url.resourceValues(forKeys: Set(FileItem.resourceKeys)))
    }
    let fresh = make(root.appendingPathComponent("fresh.txt"), age: 600)
    let stale = make(root.appendingPathComponent("stale.txt"), age: 86400 * 3)
    let nested = make(sub.appendingPathComponent("photo.jpg"), age: 60)
    let folder = FileItem(url: sub, values: try! sub.resourceValues(forKeys: Set(FileItem.resourceKeys)))

    var book = LabelBook.standard
    checkEqual(book.style(for: fresh), nil, "labels: the standard Recent assignment starts switched off")
    book.assignments[0].enabled = true
    let style = book.style(for: fresh)
    checkEqual(style?.labels, ["Recent"], "labels: modified within a day matches a fresh file")
    check(style?.bold == true && style?.textColor == LabelColor(hex: "#2F7FEF"), "labels: the definition's look is applied")
    checkEqual(book.style(for: stale), nil, "labels: an older file is not labelled")
    checkEqual(book.style(for: folder), nil, "labels: a files-only filter skips folders")

    book.assignments.append(LabelAssignment(name: "Pictures", label: "Highlight",
                                            filter: LabelFilter(namePattern: "*.jpg,*.png")))
    let stacked = book.style(for: nested)
    checkEqual(stacked?.labels, ["Recent", "Highlight"], "labels: matching assignments stack")
    check(stacked?.backgroundColor == LabelColor(hex: "#FFE066") && stacked?.textColor == LabelColor(hex: "#2F7FEF"),
          "labels: a later label fills in what earlier ones left unset")
    book.assignments[0].stopOnMatch = true
    checkEqual(book.style(for: nested)?.labels, ["Recent"], "labels: stop on match skips later assignments")

    book.assignments[0].stopOnMatch = false
    book.assignments[0].folders = [sub.path]
    checkEqual(book.style(for: fresh), nil, "labels: in specific folders skips other folders")
    checkEqual(book.style(for: nested)?.labels.first, "Recent", "labels: in specific folders matches inside them")
    book.assignments[0].folders = [root.path]
    book.assignments[0].includeSubfolders = false
    checkEqual(book.style(for: nested)?.labels, ["Highlight"], "labels: subfolders can be left out")

    let expression = LabelBook(definitions: [LabelDefinition(name: "Red", textColor: LabelColor(hex: "#FF0000"))],
                               assignments: [LabelAssignment(name: "txt", label: "Red",
                                                             filter: LabelFilter(expression: "ext == \"txt\""))])
    checkEqual(expression.style(for: stale)?.labels, ["Red"], "labels: an evaluator expression can assign a label")
    checkEqual(expression.style(for: nested), nil, "labels: an expression that is false assigns nothing")

    let data = try! JSONEncoder().encode(book)
    checkEqual(try? JSONDecoder().decode(LabelBook.self, from: data), book, "labels: a label book round-trips through JSON")
    checkEqual(LabelColor(hex: "#12AbEF")?.hex, "#12ABEF", "labels: colours read and write hex")
    checkEqual(LabelFilter(within: .init(seconds: 86400)).summary, "modified within 1 day", "labels: filters describe themselves")
    try? manager.removeItem(at: root)
}

// MARK: - Remote locations

if want("Remote locations") {
    let url = URL(string: "sftp://me@example.com:2222/home/me/../me/docs/")!
    let endpoint = RemoteEndpoint(url: url)
    checkEqual(endpoint?.host, "example.com", "remote: the host comes from the URL")
    checkEqual(endpoint?.port, 2222, "remote: a non-default port is kept")
    checkEqual(RemoteEndpoint(url: URL(string: "sftp://h:22/")!)?.port, nil, "remote: the default port is dropped")
    checkEqual(PathUtil.normalize(url).absoluteString, "sftp://me@example.com:2222/home/me/docs", "remote: paths normalize")
    checkEqual(PathUtil.parent(of: PathUtil.normalize(url))?.absoluteString, "sftp://me@example.com:2222/home/me", "remote: parent folder")
    checkEqual(PathUtil.parent(of: URL(string: "sftp://h/")!), nil, "remote: the root has no parent")
    checkEqual(PathUtil.breadcrumbs(for: PathUtil.normalize(url)).map(\.title), ["me@example.com", "home", "me", "docs"],
               "remote: breadcrumbs start at the server")
    checkEqual(PathUtil.normalize(path: "ftp://h/pub/").absoluteString, "ftp://h/pub", "remote: typed server URLs are kept")
    let savedDav = URL(string: "davs://ann@dav.example.com/files/_raw/prt")!
    checkEqual(PathUtil.normalize(path: PathUtil.identity(savedDav)), savedDav, "remote: a saved server folder restores to the same address")
    check(!RemotePath.isRemote(URL(fileURLWithPath: "/tmp")), "remote: local paths are not remote")
    let item = FileItem(remote: RemoteEntry(name: ".notes.txt", isDirectory: false, size: 12, permissions: 0o100444),
                        url: URL(string: "sftp://h/.notes.txt")!)
    check(item.isHidden && !item.isWritable && item.size == 12 && item.extensionName == "txt", "remote: entries become items")

    let mlsd = "type=cdir;modify=20240101000000; .\r\ntype=dir;modify=20240102030405;unix.mode=0755; pub\r\ntype=file;size=42;modify=20240101120000; read me.txt\r\n"
    let parsed = FTPClient.parseMachineListing(mlsd)
    checkEqual(parsed.map(\.name), ["pub", "read me.txt"], "ftp: MLSD names, with spaces")
    check(parsed[0].isDirectory && parsed[1].size == 42 && parsed[0].permissions == 0o755, "ftp: MLSD facts")
    let list = """
    drwxr-xr-x    2 ftp      ftp          4096 Mar 05  2023 old dir
    -rw-r--r--    1 ftp      ftp           120 Jan 10 09:30 file.txt
    lrwxrwxrwx    1 ftp      ftp             7 Jan 10 09:30 link -> file.txt
    01-31-24  09:15PM       <DIR>          Windows Folder
    01-31-24  09:15PM                  999 win.txt
    """
    let rows = FTPClient.parseList(list, now: ISO8601DateFormatter().date(from: "2024-06-01T00:00:00Z")!)
    checkEqual(rows.map(\.name), ["old dir", "file.txt", "link", "Windows Folder", "win.txt"], "ftp: LIST names")
    check(rows[0].isDirectory && rows[1].size == 120 && rows[2].isSymlink && rows[3].isDirectory && rows[4].size == 999,
          "ftp: LIST types and sizes")
    checkEqual(rows[1].modified.map { Calendar(identifier: .gregorian).component(.year, from: $0) }, 2024, "ftp: LIST times get this year")
}

// MARK: - WebDAV listings

if want("WebDAV listings") {
    checkEqual(RemoteEndpoint(url: URL(string: "davs://me@example.com/files/")!)?.scheme, .davs, "webdav: davs:// is a remote server")
    checkEqual(RemoteEndpoint(url: URL(string: "davs://example.com:443/")!)?.port, nil, "webdav: the https port is the default")
    checkEqual(RemoteEndpoint(url: URL(string: "dav://example.com:8080/")!)?.port, 8080, "webdav: another port is kept")
    check(RemoteEndpoint(url: URL(string: "https://example.com/")!) == nil, "webdav: https:// is left to the system mount")

    checkEqual(RemotePath.webURL(for: URL(string: "davs://me:secret@example.com:8443/my%20files/a%20b.mp4")!)?.absoluteString,
               "https://me@example.com:8443/my%20files/a%20b.mp4", "webdav: the web address is https, keeps the user and drops the password")
    checkEqual(RemotePath.webURL(for: URL(string: "dav://example.com/a.mp4")!)?.absoluteString, "http://example.com/a.mp4",
               "webdav: dav:// gives an http address")
    check(RemotePath.webURL(for: URL(string: "sftp://example.com/a.mp4")!) == nil
          && RemotePath.webURL(for: URL(fileURLWithPath: "/tmp/a.mp4")) == nil, "webdav: only WebDAV items have a web address")

    // Prefixes differ between servers; one 404 propstat must not leak its values.
    let body = """
    <?xml version="1.0" encoding="utf-8"?>
    <D:multistatus xmlns:D="DAV:">
      <D:response>
        <D:href>/files/my%20docs/</D:href>
        <D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat>
      </D:response>
      <D:response>
        <D:href>https://example.com/files/my%20docs/read%20me.txt</D:href>
        <D:propstat>
          <D:prop><D:resourcetype/><D:getcontentlength>42</D:getcontentlength>
            <D:getlastmodified>Sun, 06 Nov 1994 08:49:37 GMT</D:getlastmodified></D:prop>
          <D:status>HTTP/1.1 200 OK</D:status>
        </D:propstat>
        <D:propstat><D:prop><D:creationdate/></D:prop><D:status>HTTP/1.1 404 Not Found</D:status></D:propstat>
      </D:response>
      <D:response>
        <D:href>/files/my%20docs/sub/</D:href>
        <D:propstat>
          <D:prop><D:resourcetype><D:collection/></D:resourcetype><D:getlastmodified>2024-03-05T10:20:30Z</D:getlastmodified></D:prop>
          <D:status>HTTP/1.1 200 OK</D:status>
        </D:propstat>
      </D:response>
    </D:multistatus>
    """
    let resources = WebDAVClient.parseMultiStatus(Data(body.utf8))
    checkEqual(resources?.map(\.path), ["/files/my docs/", "/files/my docs/read me.txt", "/files/my docs/sub/"],
               "webdav: hrefs are decoded, absolute URLs reduced to paths")
    check(resources?[0].isDirectory == true && resources?[1].isDirectory == false && resources?[2].isDirectory == true,
          "webdav: collections are folders")
    checkEqual(resources?[1].size, 42, "webdav: the content length is the size")
    checkEqual(resources?[1].modified, Date(timeIntervalSince1970: 784111777), "webdav: HTTP dates are read")
    checkEqual(resources?[2].modified, ISO8601DateFormatter().date(from: "2024-03-05T10:20:30Z"), "webdav: ISO dates are read too")

    // A different prefix and no namespace declaration on the root.
    let other = "<multistatus xmlns=\"DAV:\"><response><href>/a</href><propstat><prop><getcontentlength>7</getcontentlength></prop><status>HTTP/1.1 200 OK</status></propstat></response></multistatus>"
    checkEqual(WebDAVClient.parseMultiStatus(Data(other.utf8))?.first?.size, 7, "webdav: a default namespace reads the same")
    check(WebDAVClient.parseMultiStatus(Data("<html><body>nope".utf8)) == nil, "webdav: a non-XML answer is rejected")
    checkEqual(WebDAVClient.parseMultiStatus(Data("<multistatus xmlns=\"DAV:\"/>".utf8))?.count, 0, "webdav: an empty answer lists nothing")
}

// MARK: - WebDAV against a private server

/// A small WebDAV server over a folder, one request per connection. Enough of
/// the protocol for the client's calls, and it counts what it was asked.
final class TestDAVServer {
    let root: URL
    private(set) var port = 0
    /// "user:password" required as Basic credentials, or nil for an open server.
    var requiredLogin: String?
    /// Whether COPY is understood; some servers answer 501.
    var allowsCopy = true
    private var listener: Int32 = -1
    private let lock = NSLock()
    private var log: [String] = []

    init(root: URL) {
        self.root = root
        signal(SIGPIPE, SIG_IGN)
        listener = socket(AF_INET, SOCK_STREAM, 0)
        var yes: Int32 = 1
        setsockopt(listener, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { _ = bind(listener, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        var bound = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        withUnsafeMutablePointer(to: &bound) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { _ = getsockname(listener, $0, &length) }
        }
        port = Int(UInt16(bigEndian: bound.sin_port))
        _ = listen(listener, 16)
        Thread.detachNewThread { [self] in
            while true {
                let connection = accept(listener, nil, nil)
                if connection < 0 { break }
                Thread.detachNewThread { self.handle(connection) }
            }
        }
    }

    func stop() {
        shutdown(listener, SHUT_RDWR)
        close(listener)
    }

    /// "METHOD /path" for every request so far.
    var requests: [String] {
        lock.lock(); defer { lock.unlock() }
        return log
    }

    func count(_ method: String) -> Int { requests.filter { $0.hasPrefix(method + " ") }.count }

    private struct Request {
        var method: String
        var path: String
        var headers: [String: String]
        var body: Data
    }

    private func readRequest(_ connection: Int32) -> Request? {
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 65536)
        var headerEnd: Range<Data.Index>?
        while headerEnd == nil {
            let count = read(connection, &chunk, chunk.count)
            if count <= 0 { return nil }
            buffer.append(chunk, count: count)
            headerEnd = buffer.range(of: Data("\r\n\r\n".utf8))
        }
        guard let end = headerEnd else { return nil }
        var lines = String(decoding: buffer[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let first = lines.removeFirst().split(separator: " ")
        guard first.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        var body = Data(buffer[end.upperBound...])
        let wanted = Int(headers["content-length"] ?? "0") ?? 0
        while body.count < wanted {
            let count = read(connection, &chunk, chunk.count)
            if count <= 0 { return nil }
            body.append(chunk, count: count)
        }
        return Request(method: String(first[0]), path: String(first[1]), headers: headers, body: body)
    }

    private func send(_ connection: Int32, _ status: Int, _ reason: String, headers: [String: String] = [:], body: Data = Data()) {
        var head = "HTTP/1.1 \(status) \(reason)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n"
        for (name, value) in headers { head += "\(name): \(value)\r\n" }
        var out = Data((head + "\r\n").utf8)
        out.append(body)
        out.withUnsafeBytes { raw in
            var sent = 0
            while sent < raw.count {
                let count = write(connection, raw.baseAddress! + sent, raw.count - sent)
                if count <= 0 { break }
                sent += count
            }
        }
        close(connection)
    }

    private static let httpDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        return formatter
    }()

    private func xml(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
    }

    private func response(href: String, url: URL) -> String {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey])
        let isDirectory = values?.isDirectory == true
        let modified = values?.contentModificationDate.map { Self.httpDate.string(from: $0) } ?? ""
        return """
        <D:response><D:href>\(xml(href))</D:href><D:propstat><D:prop>
        <D:resourcetype>\(isDirectory ? "<D:collection/>" : "")</D:resourcetype>
        \(isDirectory ? "" : "<D:getcontentlength>\(values?.fileSize ?? 0)</D:getcontentlength>")
        <D:getlastmodified>\(modified)</D:getlastmodified>
        </D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response>
        """
    }

    private func handle(_ connection: Int32) {
        guard let request = readRequest(connection) else {
            close(connection)
            return
        }
        lock.lock(); log.append(request.method + " " + request.path); lock.unlock()
        if let login = requiredLogin, request.headers["authorization"] != "Basic " + Data(login.utf8).base64EncodedString() {
            return send(connection, 401, "Unauthorized", headers: ["WWW-Authenticate": "Basic realm=\"test\""])
        }
        let fm = FileManager.default
        let path = request.path.removingPercentEncoding ?? request.path
        let url = URL(fileURLWithPath: root.path + path)
        var isDirectory: ObjCBool = false
        let exists = fm.fileExists(atPath: url.path, isDirectory: &isDirectory)
        switch request.method {
        case "PROPFIND":
            guard exists else { return send(connection, 404, "Not Found") }
            var parts = [response(href: request.path, url: url)]
            if isDirectory.boolValue, request.headers["depth"] != "0" {
                let base = request.path.hasSuffix("/") ? request.path : request.path + "/"
                for name in (try? fm.contentsOfDirectory(atPath: url.path)) ?? [] {
                    let child = url.appendingPathComponent(name)
                    let encoded = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name
                    let childIsDirectory = (try? child.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
                    parts.append(response(href: base + encoded + (childIsDirectory ? "/" : ""), url: child))
                }
            }
            let body = "<?xml version=\"1.0\" encoding=\"utf-8\"?><D:multistatus xmlns:D=\"DAV:\">" + parts.joined() + "</D:multistatus>"
            send(connection, 207, "Multi-Status", headers: ["Content-Type": "application/xml"], body: Data(body.utf8))
        case "GET":
            guard exists, !isDirectory.boolValue, let data = fm.contents(atPath: url.path) else {
                return send(connection, exists ? 405 : 404, exists ? "Method Not Allowed" : "Not Found")
            }
            send(connection, 200, "OK", body: data)
        case "PUT":
            guard fm.fileExists(atPath: url.deletingLastPathComponent().path) else { return send(connection, 409, "Conflict") }
            fm.createFile(atPath: url.path, contents: request.body)
            send(connection, exists ? 204 : 201, exists ? "No Content" : "Created")
        case "MKCOL":
            guard !exists else { return send(connection, 405, "Method Not Allowed") }
            guard fm.fileExists(atPath: url.deletingLastPathComponent().path) else { return send(connection, 409, "Conflict") }
            try? fm.createDirectory(at: url, withIntermediateDirectories: false)
            send(connection, 201, "Created")
        case "DELETE":
            guard exists else { return send(connection, 404, "Not Found") }
            try? fm.removeItem(at: url)
            send(connection, 204, "No Content")
        case "MOVE", "COPY":
            guard request.method == "MOVE" || allowsCopy else { return send(connection, 501, "Not Implemented") }
            guard exists else { return send(connection, 404, "Not Found") }
            guard let header = request.headers["destination"], let target = URL(string: header) else {
                return send(connection, 400, "Bad Request")
            }
            let to = URL(fileURLWithPath: root.path + target.path)
            let toExists = fm.fileExists(atPath: to.path)
            if toExists, request.headers["overwrite"] == "F" { return send(connection, 412, "Precondition Failed") }
            guard fm.fileExists(atPath: to.deletingLastPathComponent().path) else { return send(connection, 409, "Conflict") }
            if toExists { try? fm.removeItem(at: to) }
            if request.method == "MOVE" { try? fm.moveItem(at: url, to: to) } else { try? fm.copyItem(at: url, to: to) }
            send(connection, toExists ? 204 : 201, toExists ? "No Content" : "Created")
        default:
            send(connection, 501, "Not Implemented")
        }
    }
}

if want("WebDAV against a private server") {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("dav-\(UUID().uuidString)")
    try? fm.createDirectory(at: root.appendingPathComponent("my docs/sub"), withIntermediateDirectories: true)
    try? Data("hello".utf8).write(to: root.appendingPathComponent("a.txt"))
    try? Data("notes".utf8).write(to: root.appendingPathComponent("my docs/read me.txt"))
    let server = TestDAVServer(root: root)
    let endpoint = RemoteEndpoint(scheme: .dav, user: nil, host: "127.0.0.1", port: server.port)
    let client = WebDAVClient(endpoint: endpoint, credentials: RemoteCredentials(auth: .password))

    let top = (try? client.list("/")) ?? []
    checkEqual(top.map(\.name).sorted(), ["a.txt", "my docs"], "webdav: the server's top folder lists")
    check(top.first { $0.name == "my docs" }?.isDirectory == true && top.first { $0.name == "a.txt" }?.size == 5,
          "webdav: listed types and sizes")
    check(top.first { $0.name == "a.txt" }?.modified.map { abs($0.timeIntervalSinceNow) < 60 } == true, "webdav: listed times")
    checkEqual(((try? client.list("/my docs")) ?? []).map(\.name).sorted(), ["read me.txt", "sub"], "webdav: a folder with a space lists")
    check((try? client.stat("/a.txt"))??.size == 5, "webdav: stat gives the size")
    check((try? client.stat("/my docs"))??.isDirectory == true, "webdav: stat knows a folder")
    check((try? client.stat("/nope")) == .some(nil), "webdav: stat of a missing item is nil")
    do { _ = try client.list("/nope"); check(false, "webdav: listing a missing folder fails") } catch {
        checkEqual(error as? RemoteError, .noSuchFile("/nope"), "webdav: listing a missing folder says so")
    }

    // The point of the client: a big folder costs one request, however many files it holds.
    let big = root.appendingPathComponent("big")
    try? fm.createDirectory(at: big, withIntermediateDirectories: true)
    for index in 0..<2000 { fm.createFile(atPath: big.appendingPathComponent("file \(index).dat").path, contents: Data([1])) }
    let before = server.count("PROPFIND")
    checkEqual(((try? client.list("/big")) ?? []).count, 2000, "webdav: a folder of 2000 files lists")
    checkEqual(server.count("PROPFIND") - before, 1, "webdav: listing 2000 files takes one request")

    let payload = Data((0..<300_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
    let source = fm.temporaryDirectory.appendingPathComponent("dav-src-\(UUID().uuidString).bin")
    try? payload.write(to: source)
    var sent: Int64 = 0
    do { try client.upload(source, to: "/up.bin") { sent += $0; return true } } catch { check(false, "webdav: upload failed: \(error)") }
    checkEqual(fm.contents(atPath: root.path + "/up.bin"), payload, "webdav: an upload arrives intact")
    checkEqual(sent, Int64(payload.count), "webdav: upload reports every byte")
    do { try client.upload(source, to: "/up.bin") { _ in true } } catch { check(false, "webdav: overwriting failed: \(error)") }
    do { try client.upload(source, to: "/missing/up.bin") { _ in true }; check(false, "webdav: upload into a missing folder fails") } catch {
        checkEqual(error as? RemoteError, .noSuchFile("/missing"), "webdav: upload into a missing folder names the folder")
    }
    do { try client.upload(source, to: "/stopped.bin") { _ in false }; check(false, "webdav: a stopped upload fails") } catch {
        checkEqual(error as? RemoteError, .cancelled, "webdav: a stopped upload is cancelled")
    }

    let back = fm.temporaryDirectory.appendingPathComponent("dav-back-\(UUID().uuidString).bin")
    var received: Int64 = 0
    do { try client.download("/up.bin", to: back) { received += $0; return true } } catch { check(false, "webdav: download failed: \(error)") }
    checkEqual(fm.contents(atPath: back.path), payload, "webdav: a download arrives intact")
    checkEqual(received, Int64(payload.count), "webdav: download reports every byte")
    let stopped = fm.temporaryDirectory.appendingPathComponent("dav-stop-\(UUID().uuidString).bin")
    do { try client.download("/up.bin", to: stopped) { _ in false }; check(false, "webdav: a stopped download fails") } catch {
        checkEqual(error as? RemoteError, .cancelled, "webdav: a stopped download is cancelled")
    }
    check(!fm.fileExists(atPath: stopped.path), "webdav: a stopped download leaves nothing behind")
    let absent = fm.temporaryDirectory.appendingPathComponent("dav-absent-\(UUID().uuidString).bin")
    do { try client.download("/nope.bin", to: absent) { _ in true }; check(false, "webdav: downloading a missing file fails") } catch {
        checkEqual(error as? RemoteError, .noSuchFile("/nope.bin"), "webdav: downloading a missing file says so")
    }
    check(!fm.fileExists(atPath: absent.path), "webdav: a failed download leaves nothing behind")

    // Changing things on the server.
    do {
        try client.makeDirectory("/new dir")
        var made: ObjCBool = false
        check(fm.fileExists(atPath: root.path + "/new dir", isDirectory: &made) && made.boolValue, "webdav: a folder is created")
        do { try client.makeDirectory("/new dir"); check(false, "webdav: creating a folder that exists fails") } catch {
            check(error as? RemoteError != .noSuchFile("/new dir") && error is RemoteError, "webdav: creating a folder that exists fails")
        }
        do { try client.makeDirectory("/missing/inner"); check(false, "webdav: a folder in a missing folder fails") } catch {
            checkEqual(error as? RemoteError, .noSuchFile("/missing"), "webdav: a folder in a missing folder names the parent")
        }

        try client.rename("/up.bin", to: "/renamed.bin")
        check(!fm.fileExists(atPath: root.path + "/up.bin") && fm.contents(atPath: root.path + "/renamed.bin") == payload,
              "webdav: a rename moves the file")
        try client.rename("/my docs/read me.txt", to: "/my docs/read renamed.txt")
        check(fm.fileExists(atPath: root.path + "/my docs/read renamed.txt"), "webdav: names with spaces rename")
        do { try client.rename("/renamed.bin", to: "/a.txt"); check(false, "webdav: a rename never replaces a file") } catch {
            check(error is RemoteError, "webdav: a rename never replaces a file")
        }
        check(fm.contents(atPath: root.path + "/a.txt") == Data("hello".utf8), "webdav: the refused rename left the target alone")

        check(try client.copyOnServer("/renamed.bin", to: "/copy.bin"), "webdav: a file is copied on the server")
        check(fm.contents(atPath: root.path + "/copy.bin") == payload && fm.fileExists(atPath: root.path + "/renamed.bin"),
              "webdav: a server-side copy keeps the original")
        check(try client.copyOnServer("/my docs", to: "/docs copy"), "webdav: a folder is copied on the server")
        check(fm.fileExists(atPath: root.path + "/docs copy/read renamed.txt"), "webdav: a server-side folder copy has everything")
        do { _ = try client.copyOnServer("/copy.bin", to: "/a.txt"); check(false, "webdav: a copy never replaces a file") } catch {
            check(error is RemoteError, "webdav: a copy never replaces a file")
        }
        server.allowsCopy = false
        check(try !client.copyOnServer("/copy.bin", to: "/copy 2.bin"), "webdav: a server without COPY says so")
        check(!fm.fileExists(atPath: root.path + "/copy 2.bin"), "webdav: nothing was copied without COPY")
        server.allowsCopy = true

        try client.removeFile("/copy.bin")
        check(!fm.fileExists(atPath: root.path + "/copy.bin"), "webdav: a file is deleted")
        do { try client.removeFile("/copy.bin"); check(false, "webdav: deleting a missing file fails") } catch {
            checkEqual(error as? RemoteError, .noSuchFile("/copy.bin"), "webdav: deleting a missing file says so")
        }
        let deletes = server.count("DELETE")
        try client.removeItem("/docs copy")
        check(!fm.fileExists(atPath: root.path + "/docs copy"), "webdav: a folder is deleted with its contents")
        checkEqual(server.count("DELETE") - deletes, 1, "webdav: a folder is deleted in one request")

        // Through the pane model and the file operations, the way the app uses it.
        let names = DirectoryModel.read(url: endpoint.url(path: "/my docs"), order: .default,
                                        filter: FileFilter(pattern: "", showHidden: true)).allItems.map(\.name).sorted()
        checkEqual(names, ["read renamed.txt", "sub"], "webdav: a remote folder lists in the pane model")
        // A live update of a server folder (a file changed elsewhere reloads the pane
        // in place) must list it again, not fail on the local file APIs.
        let docs = endpoint.url(path: "/my docs")
        let anyFile = FileFilter(pattern: "", showHidden: true)
        let shown = DirectoryModel.read(url: docs, order: .default, filter: anyFile)
        let refreshed = DirectoryModel.refresh(url: docs, order: .default, filter: anyFile, previous: shown.allItems)
        checkEqual(refreshed.error, nil, "webdav: refreshing a server folder in place does not fail")
        checkEqual(refreshed.allItems.map(\.name), shown.allItems.map(\.name), "webdav: refreshing a server folder in place lists it")
        let ops = FileOperations()
        let toServer = ops.perform(FileOperationRequest(kind: .copy, sources: [source], destination: endpoint.url(path: "/new dir")))
        check(toServer.failures.isEmpty && fm.contents(atPath: root.path + "/new dir/" + source.lastPathComponent) == payload,
              "webdav: copying to the server")
        let downloads = fm.temporaryDirectory.appendingPathComponent("dav-down-\(UUID().uuidString)")
        try fm.createDirectory(at: downloads, withIntermediateDirectories: true)
        let fromServer = ops.perform(FileOperationRequest(kind: .copy, sources: [endpoint.url(path: "/my docs")], destination: downloads))
        check(fromServer.failures.isEmpty && fm.fileExists(atPath: downloads.path + "/my docs/read renamed.txt"), "webdav: copying a folder from the server")
        let renamed = ops.perform(FileOperationRequest(kind: .rename, sources: [endpoint.url(path: "/new dir")], newName: "newer dir"))
        check(renamed.failures.isEmpty && fm.fileExists(atPath: root.path + "/newer dir"), "webdav: rename on the server")
        let trashed = ops.perform(FileOperationRequest(kind: .trash, sources: [endpoint.url(path: "/newer dir")]))
        check(trashed.failures.isEmpty && !fm.fileExists(atPath: root.path + "/newer dir"), "webdav: deleting on the server")
        try? fm.removeItem(at: downloads)
    } catch {
        check(false, "webdav: \(error.localizedDescription)")
    }
    client.close()

    // Sign-in: Basic, answered on challenge, never retried with the same wrong password.
    server.requiredLogin = "me:secret"
    func open(user: String?, password: String?) -> WebDAVClient {
        WebDAVClient(endpoint: RemoteEndpoint(scheme: .dav, user: user, host: "127.0.0.1", port: server.port),
                     credentials: RemoteCredentials(auth: .password, password: password))
    }
    let good = open(user: "me", password: "secret")
    checkEqual(((try? good.list("/")) ?? []).count, 5, "webdav: the right password signs in")
    checkEqual(try? good.home(), "/", "webdav: a server opens at its root")
    good.close()
    let wrong = open(user: "me", password: "wrong")
    do { _ = try wrong.home(); check(false, "webdav: connecting with a wrong password fails") } catch {
        checkEqual(error as? RemoteError, .connection("The server did not accept the user name and password."),
                   "webdav: connecting with a wrong password says so")
    }
    do { _ = try wrong.list("/"); check(false, "webdav: a wrong password fails") } catch {
        checkEqual(error as? RemoteError, .permissionDenied("/"), "webdav: a wrong password is refused")
    }
    wrong.close()
    let anonymous = open(user: nil, password: nil)
    do { _ = try anonymous.list("/"); check(false, "webdav: no password fails") } catch {
        checkEqual(error as? RemoteError, .permissionDenied("/"), "webdav: no password is refused")
    }
    anonymous.close()

    server.stop()
    try? fm.removeItem(at: root)
    for file in [source, back] { try? fm.removeItem(at: file) }
}

// MARK: - SFTP against a private sshd

if want("SFTP against a private sshd") {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("sftp-\(UUID().uuidString)")
    try? fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    func run(_ tool: String, _ arguments: [String]) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
        process.waitUntilExit()
    }
    let key = { (name: String) in root.appendingPathComponent(name).path }
    run("/usr/bin/ssh-keygen", ["-q", "-t", "ed25519", "-N", "", "-f", key("host")])
    run("/usr/bin/ssh-keygen", ["-q", "-t", "ed25519", "-N", "", "-f", key("client")])
    run("/usr/bin/ssh-keygen", ["-q", "-t", "ed25519", "-N", "open sesame", "-f", key("locked")])
    run("/usr/bin/ssh-keygen", ["-q", "-t", "ed25519", "-N", "", "-f", key("stranger")])
    run("/usr/bin/ssh-keygen", ["-q", "-t", "ed25519", "-N", "", "-f", key("sftponly")])
    let authorized = [key("client"), key("locked")].compactMap { try? String(contentsOfFile: $0 + ".pub", encoding: .utf8) }.joined()
        + ((try? String(contentsOfFile: key("sftponly") + ".pub", encoding: .utf8)).map { "restrict,command=\"internal-sftp\" " + $0 } ?? "")
    try? authorized.write(toFile: key("authorized_keys"), atomically: true, encoding: .utf8)
    let port = 22000 + Int.random(in: 0..<2000)
    let config = """
    Port \(port)
    ListenAddress 127.0.0.1
    HostKey \(key("host"))
    AuthorizedKeysFile \(key("authorized_keys"))
    UsePAM no
    StrictModes no
    PasswordAuthentication no
    PidFile \(key("pid"))
    Subsystem sftp /usr/libexec/sftp-server
    """
    try? config.write(toFile: key("sshd_config"), atomically: true, encoding: .utf8)
    let server = Process()
    server.executableURL = URL(fileURLWithPath: "/usr/sbin/sshd")
    server.arguments = ["-D", "-e", "-f", key("sshd_config")]
    server.standardError = FileHandle.nullDevice
    try? server.run()
    defer { server.terminate() }
    Thread.sleep(forTimeInterval: 0.7)

    let quiet = ["-o", "UserKnownHostsFile=/dev/null", "-o", "StrictHostKeyChecking=no"]
    let endpoint = RemoteEndpoint(scheme: .sftp, user: NSUserName(), host: "127.0.0.1", port: port)
    let sessions = RemoteSessions.shared
    sessions.sshOptions = quiet
    sessions.setCredentials(RemoteCredentials(auth: .publicKey, identityFile: key("client")), for: endpoint)

    if server.isRunning {
        do {
            let client = try sessions.makeConnection(endpoint)
            defer { client.close() }
            checkEqual(try client.home(), NSHomeDirectory(), "sftp: the session starts in the home folder")
            let base = root.appendingPathComponent("remote").path
            try client.makeDirectory(base)
            let payload = Data((0..<(1 << 20) + 777).map { UInt8($0 % 251) })
            let local = root.appendingPathComponent("payload.bin")
            try payload.write(to: local)
            var sent: Int64 = 0
            try client.upload(local, to: base + "/up.bin") { sent += $0; return true }
            checkEqual(sent, Int64(payload.count), "sftp: upload reports every byte")
            checkEqual(fm.contents(atPath: base + "/up.bin"), payload, "sftp: an upload arrives intact")
            let back = root.appendingPathComponent("back.bin")
            try client.download(base + "/up.bin", to: back) { _ in true }
            checkEqual(fm.contents(atPath: back.path), payload, "sftp: a download arrives intact")
            let stopped = root.appendingPathComponent("stopped.bin")
            check((try? client.download(base + "/up.bin", to: stopped) { _ in false }) == nil && !fm.fileExists(atPath: stopped.path),
                  "sftp: a stopped download leaves nothing behind")
            try client.rename(base + "/up.bin", to: base + "/renamed.bin")
            let names = try client.list(base).map(\.name)
            checkEqual(names, ["renamed.bin"], "sftp: listing after a rename")
            checkEqual(try client.stat(base + "/renamed.bin")?.size, Int64(payload.count), "sftp: stat gives the size")
            checkEqual(try client.stat(base + "/missing"), nil, "sftp: stat of a missing item is nil")
            check((try? client.removeDirectory(base + "/nope")) == nil, "sftp: errors are reported")

            let tree = root.appendingPathComponent("tree")
            try fm.createDirectory(at: tree.appendingPathComponent("inner"), withIntermediateDirectories: true)
            try Data("deep".utf8).write(to: tree.appendingPathComponent("inner/deep.txt"))
            try client.uploadItem(tree, to: base + "/tree") { _ in true }
            check(fm.fileExists(atPath: base + "/tree/inner/deep.txt"), "sftp: folders upload with their contents")
            try client.downloadItem(base + "/tree", isDirectory: true, to: root.appendingPathComponent("tree-back")) { _ in true }
            check(fm.fileExists(atPath: root.appendingPathComponent("tree-back/inner/deep.txt").path), "sftp: folders download with their contents")
            try client.removeItem(base + "/tree")
            check(!fm.fileExists(atPath: base + "/tree"), "sftp: folders are deleted with their contents")

            let remoteBase = endpoint.url(path: base)
            let listing = DirectoryModel.read(url: remoteBase, order: .default, filter: FileFilter(pattern: "", showHidden: true))
            checkEqual(listing.allItems.map(\.name), ["renamed.bin"], "sftp: a remote folder lists in the pane model")
            checkEqual(listing.allItems.first?.url, endpoint.url(path: base + "/renamed.bin"), "sftp: listed items have remote URLs")

            let ops = FileOperations()
            var updates: [FileOperationProgress] = []
            let copyUp = ops.perform(FileOperationRequest(kind: .copy, sources: [local, tree], destination: remoteBase)) { updates.append($0) }
            check(copyUp.failures.isEmpty && fm.fileExists(atPath: base + "/payload.bin") && fm.fileExists(atPath: base + "/tree/inner/deep.txt"),
                  "sftp: copying to the server")
            check(updates.contains { $0.bytesCompleted >= Int64(payload.count) }, "sftp: copies report bytes")
            let conflict = FileOperationRequest(kind: .copy, sources: [local], destination: remoteBase)
            checkEqual(conflict.conflicts.map(\.existing.lastPathComponent), ["payload.bin"], "sftp: clashing names are found on the server")
            let keepBoth = ops.perform(FileOperationRequest(kind: .copy, sources: [local], destination: remoteBase, policy: .keepBoth))
            checkEqual(keepBoth.succeeded.map(\.lastPathComponent), ["payload 2.bin"], "sftp: keep both picks a free name")
            let downloads = root.appendingPathComponent("downloads")
            try fm.createDirectory(at: downloads, withIntermediateDirectories: true)
            let copyDown = ops.perform(FileOperationRequest(kind: .copy, sources: [remoteBase.appendingPathComponent("tree")], destination: downloads))
            check(copyDown.failures.isEmpty && fm.fileExists(atPath: downloads.appendingPathComponent("tree/inner/deep.txt").path),
                  "sftp: copying from the server")
            let move = ops.perform(FileOperationRequest(kind: .move, sources: [remoteBase.appendingPathComponent("payload 2.bin")],
                                                        destination: remoteBase.appendingPathComponent("tree")))
            check(move.failures.isEmpty && fm.fileExists(atPath: base + "/tree/payload 2.bin"), "sftp: moving on the server renames")
            let folder = ops.perform(FileOperationRequest(kind: .newFolder, sources: [], destination: remoteBase, newName: "made"))
            check(folder.failures.isEmpty && fm.fileExists(atPath: base + "/made"), "sftp: new folder on the server")
            let rename = ops.perform(FileOperationRequest(kind: .rename, sources: [remoteBase.appendingPathComponent("made")], newName: "renamed"))
            check(rename.failures.isEmpty && fm.fileExists(atPath: base + "/renamed"), "sftp: rename on the server")
            let delete = ops.perform(FileOperationRequest(kind: .trash, sources: [remoteBase.appendingPathComponent("tree"),
                                                                                  remoteBase.appendingPathComponent("renamed")]))
            check(delete.failures.isEmpty && !fm.fileExists(atPath: base + "/tree"), "sftp: deleting on the server")

            checkEqual(SFTPClient.shellQuote("it's"), "'it'\\''s'", "sftp: paths are quoted for the shell")
            let savedPreferences = Preferences.shared
            let suite = "lister-tests-\(UUID().uuidString)"
            Preferences.shared = Preferences(defaults: UserDefaults(suiteName: suite)!)
            defer { Preferences.shared = savedPreferences; UserDefaults().removePersistentDomain(forName: suite) }
            let odd = base + "/it's a $dir"
            try client.uploadItem(tree, to: odd) { _ in true }
            check(!Preferences.shared.serverCommands, "sftp: server commands are off by default")
            check(try !client.removeTreeOnServer(odd) && fm.fileExists(atPath: odd),
                  "sftp: with server commands off, nothing runs on the server")
            check(try !client.copyOnServer(odd, to: base + "/copied") && !fm.fileExists(atPath: base + "/copied"),
                  "sftp: with server commands off, nothing is copied on the server")
            Preferences.shared.serverCommands = true
            check(try client.copyOnServer(odd, to: base + "/copied"), "sftp: folders are copied on the server")
            check(fm.fileExists(atPath: base + "/copied/inner/deep.txt"), "sftp: a server-side copy has everything")
            let sameServer = ops.perform(FileOperationRequest(kind: .copy, sources: [endpoint.url(path: odd)],
                                                              destination: remoteBase.appendingPathComponent("copied")))
            check(sameServer.failures.isEmpty && fm.fileExists(atPath: base + "/copied/it's a $dir/inner/deep.txt"),
                  "sftp: copying within a server works")
            check(try client.removeTreeOnServer(odd), "sftp: folders are deleted on the server in one step")
            check(!fm.fileExists(atPath: odd), "sftp: a server-side delete removes everything")

            sessions.setCredentials(RemoteCredentials(auth: .publicKey, identityFile: key("sftponly")), for: endpoint)
            let limited = try sessions.makeConnection(endpoint)
            defer { limited.close() }
            check(try !limited.removeTreeOnServer(base + "/copied"), "sftp: an SFTP-only account can't run commands")
            try limited.removeItem(base + "/copied")
            check(!fm.fileExists(atPath: base + "/copied"), "sftp: without commands, folders are deleted item by item")
            sessions.setCredentials(RemoteCredentials(auth: .publicKey, identityFile: key("client")), for: endpoint)
        } catch {
            check(false, "sftp: \(error.localizedDescription)")
        }

        sessions.setCredentials(RemoteCredentials(auth: .publicKey, password: "open sesame", identityFile: key("locked")), for: endpoint)
        check((try? sessions.makeConnection(endpoint).home()) != nil, "sftp: a key passphrase is given through askpass")
        sessions.setCredentials(RemoteCredentials(auth: .publicKey, identityFile: key("stranger")), for: endpoint)
        do {
            _ = try sessions.makeConnection(endpoint)
            check(false, "sftp: an unknown key is refused")
        } catch {
            check(error.localizedDescription.contains("Permission denied"), "sftp: an unknown key is refused with ssh's reason")
        }
    } else {
        print("skipped: sshd could not start")
    }
    sessions.sshOptions = []
}

// MARK: - Debug log
if want("Debug log") {
    let log = DebugLog(capacity: 3)
    let start = Date(timeIntervalSince1970: 0)
    for index in 1...4 {
        log.log(index == 4 ? .error : .info, "Remote", "event \(index)", date: start)
    }
    checkEqual(log.entries.map(\.message), ["event 2", "event 3", "event 4"], "debug log: keeps only the newest entries")
    checkEqual(log.entries.map(\.id), [2, 3, 4], "debug log: ids keep counting past dropped entries")
    let entry = log.log(.warning, "Function", "Go nowhere", detail: "  line one\nline two\n")
    checkEqual(entry.detail, "line one\nline two", "debug log: detail is trimmed")
    check(entry.text.hasSuffix("[Warning] Function: Go nowhere\n    line one\n    line two"), "debug log: copied text indents detail")
    check(entry.matches(minimum: .warning), "debug log: a warning passes a warning filter")
    check(!entry.matches(minimum: .error), "debug log: a warning fails an error filter")
    check(entry.matches(minimum: .debug, search: "LINE TWO"), "debug log: search looks in detail, ignoring case")
    check(!entry.matches(minimum: .debug, category: "Remote"), "debug log: category filter")
    check(log.log(.info, "X", "y", detail: "  ").detail == nil, "debug log: blank detail is dropped")
    log.clear()
    check(log.entries.isEmpty, "debug log: clear empties it")

    let sessions = RemoteSessions()
    sessions.connector = { _, _ in throw RemoteError.connection("Connection refused") }
    let endpoint = RemoteEndpoint(scheme: .ftp, user: "me", host: "debuglog.invalid", port: nil)
    _ = try? sessions.withConnection(endpoint) { _ in true }
    let logged = DebugLog.shared.entries.last
    checkEqual(logged?.level, .error, "debug log: a failed connection is logged as an error")
    check(logged?.message.contains("me@debuglog.invalid") == true && logged?.message.contains("Connection refused") == true,
          "debug log: the failed connection names the server and reason")
}

// MARK: - Script files
if want("Script files") {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("lister-scriptfiles-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: root.appendingPathComponent("b/c"), withIntermediateDirectories: true)
    try? Data("hello".utf8).write(to: root.appendingPathComponent("a.txt"))
    try? Data().write(to: root.appendingPathComponent("b/c/d.txt"))
    try? Data().write(to: root.appendingPathComponent(".hidden"))
    defer { try? FileManager.default.removeItem(at: root) }

    checkEqual(try? ScriptFiles.hash(root.appendingPathComponent("a.txt"), algorithm: "SHA-256"),
               "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824", "script files: sha256 of a file")
    check((try? ScriptFiles.hash(root.appendingPathComponent("a.txt"), algorithm: "crc")) == nil, "script files: unknown hash throws")
    let all = (try? ScriptFiles.Walk().run(root)) ?? []
    checkEqual(all.map(\.relativePath), ["a.txt", "b", "b/c", "b/c/d.txt"], "script files: walk is depth first in name order")
    checkEqual(all.map(\.depth), [1, 1, 2, 3], "script files: walk records depth")
    checkEqual(((try? ScriptFiles.Walk(maxDepth: 2).run(root)) ?? []).count, 3, "script files: walk stops at maxDepth")
    check(((try? ScriptFiles.Walk(hidden: true).run(root)) ?? []).contains { $0.relativePath == ".hidden" },
          "script files: walk includes hidden files when asked")
    check((try? ScriptFiles.Walk(limit: 3).run(root)) == nil, "script files: walk throws past its limit")
}

// MARK: - Text sniffing
if want("Text sniffing") {
    func sniff(_ bytes: [UInt8]) -> String? { TextSniffer.decode(prefix: Data(bytes)) }
    func sniff(_ text: String) -> String? { sniff(Array(text.utf8)) }

    checkEqual(sniff([]), "", "sniff: an empty file is text")
    checkEqual(sniff("package main\n\nfunc main() {}\n"), "package main\n\nfunc main() {}\n", "sniff: source code is text")
    checkEqual(sniff("naïve – 日本語 🙂\n"), "naïve – 日本語 🙂\n", "sniff: multi-byte UTF-8 is text")
    checkEqual(sniff("tab\tand\u{1B}[0m escape\r\n"), "tab\tand\u{1B}[0m escape\r\n", "sniff: tabs, CRLF and escapes are allowed")
    // A prefix cuts a file anywhere, including inside a character.
    let cut = Array("日本".utf8).dropLast(1)
    checkEqual(sniff(Array("ok ".utf8) + cut), "ok 日", "sniff: a character cut at the end is forgiven")
    check(sniff([0x6F, 0x6B, 0x80, 0x6F]) == nil, "sniff: invalid UTF-8 in the middle is binary")
    check(sniff([0x61, 0x00, 0x62]) == nil, "sniff: a NUL byte is binary")
    check(sniff([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) == nil, "sniff: a PNG header is binary")
    check(sniff(Array(repeating: 0x01, count: 20) + Array("text".utf8)) == nil, "sniff: mostly control bytes are binary")
    checkEqual(sniff([0xEF, 0xBB, 0xBF] + Array("hi".utf8)), "hi", "sniff: a UTF-8 BOM is dropped")
    checkEqual(sniff([0xFF, 0xFE, 0x68, 0x00, 0x69, 0x00]), "hi", "sniff: UTF-16 with a BOM is text")
    checkEqual(sniff([0xFF, 0xFE, 0x68, 0x00, 0x69]), "h", "sniff: a UTF-16 prefix cut mid-unit is text")

    func route(_ name: String) -> FileTypes.PreviewRoute {
        FileTypes.previewRoute(of: FileItem(url: URL(fileURLWithPath: "/r/\(name)"), name: name, isDirectory: false, kind: "File"))
    }
    checkEqual(route("main.swift"), .text, "route: Swift source is shown as text")
    checkEqual(route("photo.png"), .quickLook, "route: images go to Quick Look")
    checkEqual(route("doc.pdf"), .quickLook, "route: PDFs go to Quick Look")
    checkEqual(route("config.yaml"), .text, "route: YAML is shown as text")
    checkEqual(route("data.json"), .text, "route: JSON is shown as text")
    checkEqual(route("go.mod"), .sniff, "route: go.mod (a tracker-music extension) is sniffed")
    checkEqual(route("app.ts"), .sniff, "route: app.ts (a video extension) is sniffed")
    checkEqual(route("clip.mp4"), .sniff, "route: video is sniffed, then goes to Quick Look")
    checkEqual(route("logo.svg"), .quickLook, "route: SVG is drawn by Quick Look")
    checkEqual(route("notes.txt"), .quickLook, "route: plain text stays with Quick Look")
    func textRoute(_ name: String) -> FileTypes.PreviewRoute {
        FileTypes.previewRoute(of: FileItem(url: URL(fileURLWithPath: "/r/\(name)"), name: name, isDirectory: false, kind: "File"),
                               plainTextAsText: true)
    }
    checkEqual(textRoute("notes.txt"), .text, "route: plain text goes to the text view when asked")
    checkEqual(textRoute("server.log"), .text, "route: a log goes to the text view when asked")
    checkEqual(textRoute("doc.rtf"), .quickLook, "route: RTF still goes to Quick Look when plain text is asked for")
    checkEqual(textRoute("photo.png"), .quickLook, "route: images are unaffected by the plain text option")
    checkEqual(route("doc.rtf"), .quickLook, "route: RTF stays with Quick Look")
    checkEqual(route("page.html"), .quickLook, "route: HTML stays with Quick Look")
    checkEqual(route("Makefile"), .sniff, "route: a file with no extension is sniffed")
    checkEqual(route("file.lister-no-such-type"), .sniff, "route: an unknown extension is sniffed")
}

// MARK: - File info line
if want("File info line") {
    func item(kind: String, size: Int64, modified: Date?) -> FileItem {
        FileItem(url: URL(fileURLWithPath: "/r/a.png"), name: "a.png", isDirectory: false,
                 size: size, modified: modified, kind: kind)
    }
    let when = Date(timeIntervalSince1970: 1_700_000_000)
    let full = FileInfoLine.details(for: item(kind: "PNG image", size: 2048, modified: when), pixels: (640, 480))
    check(full.hasPrefix("PNG image · "), "info line: starts with the kind")
    check(full.contains("640 × 480"), "info line: shows the pixel size")
    check(full.hasSuffix(Format.date(when)), "info line: ends with the modified date")
    let bare = FileInfoLine.details(for: item(kind: "", size: 0, modified: nil))
    checkEqual(bare, "0 bytes", "info line: leaves out an empty kind, pixels and date")
}

// MARK: - SQLite signature
if want("SQLite signature") {
    let header = Array("SQLite format 3\0".utf8)
    check(SQLiteSignature.matches(prefix: Data(header + [0x10, 0x00, 0x01])), "sqlite: the header is recognised")
    check(!SQLiteSignature.matches(prefix: Data(header.dropLast())), "sqlite: a cut header is not")
    check(!SQLiteSignature.matches(prefix: Data("SQLite format 4\0".utf8)), "sqlite: another version is not")
    check(!SQLiteSignature.matches(prefix: Data()), "sqlite: empty data is not")
    // Data slices keep their original indices; the check must not depend on them.
    let slice = Data([0xFF] + header + [0x01]).dropFirst()
    check(SQLiteSignature.matches(prefix: slice), "sqlite: a slice is recognised")
}

// MARK: - Media summary
if want("Media summary") {
    let json = """
    {"streams": [
      {"codec_type": "video", "codec_name": "h264", "width": 1920, "height": 1080, "avg_frame_rate": "24000/1001"},
      {"codec_type": "audio", "codec_name": "aac", "channels": 2, "sample_rate": "48000", "tags": {"language": "eng"}},
      {"codec_type": "audio", "codec_name": "ac3", "channels": 6, "sample_rate": "44100", "tags": {"language": "und"}},
      {"codec_type": "subtitle", "codec_name": "subrip", "tags": {"language": "ger"}},
      {"codec_type": "attachment", "codec_name": "ttf"}
    ],
    "format": {"format_long_name": "Matroska / WebM", "duration": "3723.4", "bit_rate": "4200000"}}
    """
    let lines = MediaSummary.lines(fromFFProbe: Data(json.utf8))
    checkEqual(lines, [
        "Matroska / WebM · 1:02:03 · 4.2 Mb/s",
        "Video: h264, 1920 × 1080, 23.98 fps",
        "Audio: aac, stereo, 48 kHz, eng",
        "Audio: ac3, 6 channels, 44.1 kHz",
        "Subtitles: subrip, ger",
    ], "media summary: container, video, audio and subtitle lines")
    checkEqual(MediaSummary.lines(fromFFProbe: Data("not json".utf8)), [], "media summary: garbage gives no lines")
    let still = #"{"streams": [{"codec_type": "video", "codec_name": "mjpeg", "width": 8, "height": 8, "avg_frame_rate": "0/0"}]}"#
    checkEqual(MediaSummary.lines(fromFFProbe: Data(still.utf8)), ["Video: mjpeg, 8 × 8"],
               "media summary: a still has no frame rate")
    let many = #"{"streams": ["# + Array(repeating: #"{"codec_type": "subtitle", "codec_name": "srt"}"#, count: 12)
        .joined(separator: ",") + "]}"
    let capped = MediaSummary.lines(fromFFProbe: Data(many.utf8))
    check(capped.count == 11 && capped.last == "… and 2 more streams", "media summary: long stream lists are cut")
}

// MARK: - Summary
print("\(checks - failures)/\(checks) checks passed")
if failures > 0 {
    print("\(failures) failure(s)")
    exit(1)
}
