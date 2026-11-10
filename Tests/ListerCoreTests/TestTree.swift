import Foundation

/// A throwaway folder for one check, removed when the object is freed.
///
/// Items are relative paths: `"a/"` is a folder, `"a/b.txt"` a file holding its
/// own path, and `"name -> target"` a symbolic link (the target is inside the
/// tree, unless it starts with `/` or `.`, which is written as is).
///
/// `snapshot()` lists everything without following links, so a check can
/// assert the whole tree and fail on any unexpected change.
///
/// Keep the tree alive until the last assertion: Swift frees an object after its
/// last use, and the folder goes with it. Never write `let _ = TestTree(...)`.
final class TestTree {
    /// Resolved through `/private`, because the temporary folder is reached via
    /// a symbolic link and listings spell it the resolved way.
    let root: URL

    convenience init(_ items: String...) {
        self.init(items)
    }

    init(_ items: [String]) {
        let made = FileManager.default.temporaryDirectory
            .appendingPathComponent("lister-test-\(UUID().uuidString)", isDirectory: true)
        try! FileManager.default.createDirectory(at: made, withIntermediateDirectories: true)
        let real = realpath(made.path, nil)!
        root = URL(fileURLWithPath: String(cString: real), isDirectory: true)
        free(real)
        add(items)
    }

    deinit {
        // A check may have locked things; they must still go.
        if let paths = FileManager.default.enumerator(atPath: root.path) {
            for case let path as String in paths {
                let full = root.appendingPathComponent(path).path
                chflags(full, 0)
                var info = stat()
                if lstat(full, &info) == 0, info.st_mode & S_IFMT == S_IFDIR { chmod(full, 0o755) }
            }
        }
        try? FileManager.default.removeItem(at: root)
    }

    func url(_ path: String) -> URL { root.appendingPathComponent(path) }

    func add(_ items: [String]) {
        let fm = FileManager.default
        for item in items {
            if let arrow = item.range(of: " -> ") {
                let link = url(String(item[..<arrow.lowerBound]))
                let target = String(item[arrow.upperBound...])
                try! fm.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
                let raw = target.hasPrefix("/") || target.hasPrefix(".")
                try! fm.createSymbolicLink(atPath: link.path, withDestinationPath: raw ? target : url(target).path)
            } else if item.hasSuffix("/") {
                try! fm.createDirectory(at: url(item), withIntermediateDirectories: true)
            } else {
                try! fm.createDirectory(at: url(item).deletingLastPathComponent(), withIntermediateDirectories: true)
                try! Data(item.utf8).write(to: url(item))
            }
        }
    }

    /// Every item, sorted: folders end in "/", links read "name -> target" (the
    /// target relative to the tree when it is inside it).
    func snapshot() -> [String] { Self.listing(of: root) }

    /// `snapshot` for any folder. Links are listed, never followed, and files
    /// named "._…" are included, which `FileManager` leaves out of enumerations.
    static func listing(of root: URL) -> [String] {
        var items: [String] = []
        func walk(_ folder: URL, _ prefix: String) {
            guard let stream = opendir(folder.path) else { return }
            defer { closedir(stream) }
            var names: [String] = []
            while let entry = readdir(stream) {
                let name = withUnsafePointer(to: &entry.pointee.d_name) {
                    $0.withMemoryRebound(to: CChar.self, capacity: Int(NAME_MAX) + 1) { String(cString: $0) }
                }
                if name != ".", name != ".." { names.append(name) }
            }
            for name in names {
                let child = folder.appendingPathComponent(name)
                var info = stat()
                guard lstat(child.path, &info) == 0 else { continue }
                switch info.st_mode & S_IFMT {
                case S_IFLNK:
                    let target = (try? FileManager.default.destinationOfSymbolicLink(atPath: child.path)) ?? "?"
                    let inside = target.hasPrefix(root.path + "/")
                    items.append("\(prefix + name) -> \(inside ? String(target.dropFirst(root.path.count + 1)) : target)")
                case S_IFDIR:
                    items.append(prefix + name + "/")
                    walk(child, prefix + name + "/")
                default:
                    items.append(prefix + name)
                }
            }
        }
        walk(root, "")
        return items.sorted()
    }
}
