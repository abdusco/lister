import Foundation

/// Archives browsed like folders.
///
/// An archive is unpacked once into a cache folder (with `bsdtar`, which reads
/// zip, tar, 7z, rar and the compressed tar flavours) and that folder is what a
/// pane lists. The pane still shows the archive's own path, so going up from the
/// archive's top returns to the folder it sits in. The cache is keyed by the
/// archive's path, size and modification time, so a changed archive unpacks again.
public enum ArchiveSupport {
    static let extensions: Set<String> = ["zip", "tar", "tgz", "tbz", "tbz2", "txz", "7z", "rar", "jar", "cpio", "xar", "cab", "iso"]
    static let compoundSuffixes = [".tar.gz", ".tar.bz2", ".tar.xz", ".tar.zst", ".tar.lz", ".tar.z"]

    public static func isArchive(_ url: URL) -> Bool {
        let name = url.lastPathComponent.lowercased()
        if compoundSuffixes.contains(where: { name.hasSuffix($0) }) { return true }
        return extensions.contains(url.pathExtension.lowercased())
    }

    public static var cacheRoot: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Lister/Archives", isDirectory: true)
    }

    private static func key(for archive: URL) -> String {
        let attributes = (try? FileManager.default.attributesOfItem(atPath: archive.path)) ?? [:]
        let size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
        let modified = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let text = "\(archive.standardizedFileURL.path)|\(size)|\(modified)"
        var hash: UInt64 = 1469598103934665603
        for byte in text.utf8 { hash = (hash ^ UInt64(byte)) &* 1099511628211 }
        return String(hash, radix: 16)
    }

    /// Where the archive's contents are unpacked.
    public static func contentsFolder(for archive: URL) -> URL {
        cacheRoot.appendingPathComponent(key(for: archive), isDirectory: true)
            .appendingPathComponent("contents", isDirectory: true)
    }

    public static func isUnpacked(_ archive: URL) -> Bool {
        FileManager.default.fileExists(atPath: contentsFolder(for: archive).deletingLastPathComponent()
            .appendingPathComponent("done").path)
    }

    public struct ExtractionError: Error, LocalizedError {
        public let message: String
        public var errorDescription: String? { message }
    }

    /// Unpacks `archive` (blocking). Safe to call from a background queue.
    @discardableResult
    public static func unpack(_ archive: URL) throws -> URL {
        let contents = contentsFolder(for: archive)
        let root = contents.deletingLastPathComponent()
        let manager = FileManager.default
        if isUnpacked(archive) { return contents }
        try? manager.removeItem(at: root)
        try manager.createDirectory(at: contents, withIntermediateDirectories: true)
        try archive.standardizedFileURL.path.write(to: root.appendingPathComponent("source"), atomically: true, encoding: .utf8)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/bsdtar")
        process.arguments = ["-xf", archive.path, "-C", contents.path]
        let errors = Pipe()
        process.standardError = errors
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        let message = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            try? manager.removeItem(at: root)
            let text = String(data: message, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw ExtractionError(message: text.isEmpty ? "The archive could not be read." : text)
        }
        try Data().write(to: root.appendingPathComponent("done"))
        return contents
    }

    /// If `real` is inside an unpacked archive, the archive and the path within it.
    public static func owner(of real: URL) -> (archive: URL, relative: String)? {
        let root = cacheRoot.standardizedFileURL.path + "/"
        let path = real.standardizedFileURL.path
        guard path.hasPrefix(root) else { return nil }
        let parts = path.dropFirst(root.count).split(separator: "/", omittingEmptySubsequences: true)
        guard parts.count >= 2, parts[1] == "contents" else { return nil }
        let sourceFile = cacheRoot.appendingPathComponent(String(parts[0])).appendingPathComponent("source")
        guard let source = try? String(contentsOf: sourceFile, encoding: .utf8) else { return nil }
        return (URL(fileURLWithPath: source), parts.dropFirst(2).joined(separator: "/"))
    }

    /// The path to show for a location: an archive's contents appear under the
    /// archive itself.
    public static func displayURL(for real: URL) -> URL {
        guard let (archive, relative) = owner(of: real) else { return real }
        return relative.isEmpty ? archive : archive.appendingPathComponent(relative)
    }

    /// For a path that goes through an archive file (`/x/a.zip/sub`), the archive
    /// and what follows it, or nil for an ordinary path.
    public static func split(_ url: URL) -> (archive: URL, relative: String)? {
        guard url.isFileURL else { return nil }
        let manager = FileManager.default
        var current = url.standardizedFileURL
        var tail: [String] = []
        while current.path != "/" {
            var isDirectory: ObjCBool = false
            if isArchive(current), manager.fileExists(atPath: current.path, isDirectory: &isDirectory), !isDirectory.boolValue {
                return (current, tail.reversed().joined(separator: "/"))
            }
            tail.append(current.lastPathComponent)
            current = current.deletingLastPathComponent()
        }
        return nil
    }

    /// The location above `real` when it is an archive's top: the folder the
    /// archive sits in. Nil anywhere else.
    public static func parentOutOfArchive(of real: URL) -> URL? {
        guard let (archive, relative) = owner(of: real), relative.isEmpty else { return nil }
        return archive.deletingLastPathComponent()
    }

    // MARK: Creating and extracting

    public enum Format: String, CaseIterable, Sendable {
        case zip, tarGzip, tarBzip2, sevenZip

        public var displayName: String {
            switch self {
            case .zip: return "Zip"
            case .tarGzip: return "Tar + Gzip"
            case .tarBzip2: return "Tar + Bzip2"
            case .sevenZip: return "7-Zip"
            }
        }

        public var fileExtension: String {
            switch self {
            case .zip: return "zip"
            case .tarGzip: return "tar.gz"
            case .tarBzip2: return "tar.bz2"
            case .sevenZip: return "7z"
            }
        }

        var arguments: [String] {
            switch self {
            case .zip: return ["--format", "zip"]
            case .tarGzip: return ["-z"]
            case .tarBzip2: return ["-j"]
            case .sevenZip: return ["--format", "7zip"]
            }
        }
    }

    /// A name for a new archive that does not clash with anything in `folder`.
    public static func newArchiveURL(named base: String, format: Format, in folder: URL) -> URL {
        let manager = FileManager.default
        var candidate = folder.appendingPathComponent("\(base).\(format.fileExtension)")
        var number = 2
        while manager.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(base) \(number).\(format.fileExtension)")
            number += 1
        }
        return candidate
    }

    private static func run(_ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/bsdtar")
        process.arguments = arguments
        let errors = Pipe()
        process.standardError = errors
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        let message = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let text = String(data: message, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw ExtractionError(message: text.isEmpty ? "bsdtar failed." : text)
        }
    }

    /// Packs `items` into a new archive at `destination`.
    public static func create(_ items: [URL], at destination: URL, format: Format) throws {
        var arguments = ["--no-mac-metadata"] + format.arguments + ["-cf", destination.path]
        for item in items {
            arguments += ["-C", item.deletingLastPathComponent().path, item.lastPathComponent]
        }
        do {
            try run(arguments)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }

    /// Unpacks `archive` into `folder` (created if needed).
    public static func extract(_ archive: URL, into folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try run(["-xf", archive.path, "-C", folder.path])
    }

    /// The name of an archive without its archive extension (`a.tar.gz` → `a`).
    public static func baseName(of archive: URL) -> String {
        let name = archive.lastPathComponent
        for suffix in compoundSuffixes where name.lowercased().hasSuffix(suffix) {
            return String(name.dropLast(suffix.count))
        }
        return archive.deletingPathExtension().lastPathComponent
    }
}
