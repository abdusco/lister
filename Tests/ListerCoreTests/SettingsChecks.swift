import Foundation

// Favourites, inline rename text, external opens and label filters.
// Moved out of main.swift unchanged; main.swift calls runSettingsChecks().

func runSettingsChecks() {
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

}
