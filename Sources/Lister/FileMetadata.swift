import AppKit
import CoreServices
import ImageIO
import UniformTypeIdentifiers
import ListerCore

/// The slower per-file details behind the optional Details columns: Spotlight
/// attributes and POSIX ownership. Read only when such a column is showing.
struct FileMetadata {
    var lastOpened: Date?
    var permissions = ""
    var owner = ""
    var group = ""
    var dimensions = ""
    var pixelWidth: Int?
    var pixelHeight: Int?
    var aspectRatio = ""
    var duration = ""
    var codecs = ""
    var title = ""
    var album = ""
    var authors = ""
    var year = ""
    var genre = ""
    var track = ""
    var rating = ""
    var comments = ""

    private static let spotlightKeys: CFArray = [
        kMDItemLastUsedDate,
        kMDItemPixelWidth,
        kMDItemPixelHeight,
        kMDItemDurationSeconds,
        kMDItemCodecs,
        kMDItemTitle,
        kMDItemAlbum,
        kMDItemAuthors,
        kMDItemRecordingYear,
        kMDItemMusicalGenre,
        kMDItemAudioTrackNumber,
        kMDItemStarRating,
        kMDItemFinderComment,
    ] as CFArray

    static func read(_ url: URL) -> FileMetadata {
        var meta = FileMetadata()
        if let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) {
            meta.owner = attributes[.ownerAccountName] as? String ?? ""
            meta.group = attributes[.groupOwnerAccountName] as? String ?? ""
            if let mode = (attributes[.posixPermissions] as? NSNumber)?.intValue {
                let type = attributes[.type] as? FileAttributeType
                meta.permissions = permissionString(mode, directory: type == .typeDirectory, link: type == .typeSymbolicLink)
            }
        }
        guard let item = MDItemCreateWithURL(nil, url as CFURL),
              let raw = MDItemCopyAttributes(item, spotlightKeys) as? [String: Any] else {
            meta.readImageSizeIfMissing(url)
            return meta
        }
        func value(_ key: CFString) -> Any? { raw[key as String] }
        func text(_ key: CFString) -> String {
            switch value(key) {
            case let string as String: return string
            case let list as [String]: return list.joined(separator: ", ")
            case let number as NSNumber: return number.stringValue
            default: return ""
            }
        }
        meta.lastOpened = value(kMDItemLastUsedDate) as? Date
        if let width = (value(kMDItemPixelWidth) as? NSNumber)?.intValue,
           let height = (value(kMDItemPixelHeight) as? NSNumber)?.intValue {
            meta.setPixelSize(width: width, height: height)
        }
        if let seconds = (value(kMDItemDurationSeconds) as? NSNumber)?.doubleValue {
            meta.duration = durationString(seconds)
        }
        meta.codecs = text(kMDItemCodecs)
        meta.title = text(kMDItemTitle)
        meta.album = text(kMDItemAlbum)
        meta.authors = text(kMDItemAuthors)
        meta.year = text(kMDItemRecordingYear)
        meta.genre = text(kMDItemMusicalGenre)
        meta.track = text(kMDItemAudioTrackNumber)
        if let stars = (value(kMDItemStarRating) as? NSNumber)?.intValue, stars > 0 {
            meta.rating = String(repeating: "★", count: min(stars, 5))
        }
        meta.comments = text(kMDItemFinderComment)
        meta.readImageSizeIfMissing(url)
        return meta
    }

    private mutating func setPixelSize(width: Int, height: Int) {
        guard width > 0, height > 0 else { return }
        pixelWidth = width
        pixelHeight = height
        dimensions = "\(width) × \(height)"
        aspectRatio = Format.aspectRatio(width: width, height: height)
    }

    /// Spotlight skips unindexed volumes and some formats; an image's header
    /// still gives its size without decoding the pixels.
    private mutating func readImageSizeIfMissing(_ url: URL) {
        guard pixelWidth == nil,
              let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .image),
              let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              var width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              var height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue else { return }
        // EXIF orientations 5–8 are a quarter turn; report the size as shown.
        if let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue, (5...8).contains(orientation) {
            swap(&width, &height)
        }
        setPixelSize(width: width, height: height)
    }

    static func permissionString(_ mode: Int, directory: Bool, link: Bool) -> String {
        let flags: [(Int, Character)] = [(0o400, "r"), (0o200, "w"), (0o100, "x"),
                                         (0o040, "r"), (0o020, "w"), (0o010, "x"),
                                         (0o004, "r"), (0o002, "w"), (0o001, "x")]
        let bits = String(flags.map { mode & $0.0 != 0 ? $0.1 : "-" })
        return (link ? "l" : directory ? "d" : "-") + bits
    }

    static func durationString(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        let h = total / 3600, m = total / 60 % 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}

/// Reads `FileMetadata` off the main thread and remembers it per file version.
final class FileMetadataCache {
    static let shared = FileMetadataCache()

    private struct Key: Hashable { let url: URL; let modified: Date? }
    private var cache: [Key: FileMetadata] = [:]
    private var pending: Set<Key> = []
    private var waiters: [Key: [() -> Void]] = [:]
    private let queue: OperationQueue = {
        let q = OperationQueue()
        q.name = "lister.metadata"
        q.qualityOfService = .utility
        q.maxConcurrentOperationCount = 4
        return q
    }()

    /// The metadata if already read; otherwise starts reading it and calls
    /// `ready` on the main thread once it is available.
    func metadata(for item: FileItem, ready: @escaping () -> Void) -> FileMetadata? {
        let key = Key(url: item.url, modified: item.modified)
        if let hit = cache[key] { return hit }
        waiters[key, default: []].append(ready)
        guard pending.insert(key).inserted else { return nil }
        queue.addOperation {
            let meta = FileMetadata.read(item.url)
            DispatchQueue.main.async {
                if self.cache.count > 20_000 { self.cache.removeAll() }
                self.cache[key] = meta
                self.pending.remove(key)
                self.waiters.removeValue(forKey: key)?.forEach { $0() }
            }
        }
        return nil
    }
}
