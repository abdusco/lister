import Foundation

/// A temporary folder that goes away when the object is freed.
/// `"a/"` is a folder, `"a/b.txt"` a file, `"name -> target"` a symbolic link.
/// Keep the object alive until the last assertion.
final class TestTree {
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

    /// Every item, sorted. Links are listed, not followed.
    func snapshot() -> [String] { Self.listing(of: root) }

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
