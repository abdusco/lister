import Foundation

/// A single entry in a directory listing.
///
/// Populated entirely from `URLResourceValues` gathered during directory
/// enumeration, so constructing a `FileItem` never touches the filesystem again.
public struct FileItem: Hashable, Sendable, Identifiable {
    public let url: URL
    public let name: String
    public let isDirectory: Bool
    public let isSymlink: Bool
    public let isPackage: Bool
    public let isAlias: Bool
    public let isHidden: Bool
    public let isApplication: Bool
    public let isReadable: Bool
    public let isWritable: Bool

    public let size: Int64
    public let allocatedSize: Int64
    public let modified: Date?
    public let created: Date?
    public let accessed: Date?
    /// When the item was put in its current folder ("Date Added").
    public let added: Date?

    public let kind: String
    public let contentType: String?
    public let extensionName: String
    /// Finder tags (the clone's labels), in the order they were assigned.
    public let tags: [String]
    /// True for anything that a double-click should navigate into rather than open.
    public var isBrowsable: Bool { isDirectory && !isPackage }

    public var id: URL { url }

    /// A placeholder for an item still being copied to `url`: it looks like
    /// `source` under its new name.
    public init(ghostOf source: FileItem, at url: URL) {
        self.url = url
        name = url.lastPathComponent
        isDirectory = source.isDirectory
        isSymlink = source.isSymlink
        isPackage = source.isPackage
        isAlias = source.isAlias
        isHidden = source.isHidden
        isApplication = source.isApplication
        isReadable = source.isReadable
        isWritable = source.isWritable
        size = source.size
        allocatedSize = source.allocatedSize
        modified = source.modified
        created = source.created
        accessed = source.accessed
        added = nil
        kind = source.kind
        contentType = source.contentType
        extensionName = url.pathExtension.lowercased()
        tags = source.tags
    }

    /// An item built from known values rather than read from disk.
    public init(url: URL, name: String, isDirectory: Bool, isSymlink: Bool = false, isHidden: Bool = false,
                isReadable: Bool = true, isWritable: Bool = true, size: Int64 = 0, modified: Date? = nil,
                kind: String, contentType: String? = nil) {
        self.url = url
        self.name = name
        self.isDirectory = isDirectory
        self.isSymlink = isSymlink
        isPackage = false
        isAlias = false
        self.isHidden = isHidden
        isApplication = false
        self.isReadable = isReadable
        self.isWritable = isWritable
        self.size = size
        allocatedSize = size
        self.modified = modified
        created = nil
        accessed = nil
        added = nil
        self.kind = kind
        self.contentType = contentType
        extensionName = (name as NSString).pathExtension.lowercased()
        tags = []
    }

    /// `kind` can supply a cached native description for this resolved UTI.
    public init(url: URL, values: URLResourceValues, kind: String? = nil) {
        self.url = url
        self.name = values.name ?? url.lastPathComponent
        self.isDirectory = values.isDirectory ?? false
        self.isSymlink = values.isSymbolicLink ?? false
        self.isPackage = values.isPackage ?? false
        self.isAlias = values.isAliasFile ?? false
        self.isHidden = values.isHidden ?? false
        self.isApplication = values.isApplication ?? false
        self.isReadable = values.isReadable ?? true
        self.isWritable = values.isWritable ?? false
        self.size = Int64(values.fileSize ?? 0)
        self.allocatedSize = Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? values.fileSize ?? 0)
        self.modified = values.contentModificationDate
        self.created = values.creationDate
        self.accessed = values.contentAccessDate
        self.added = values.addedToDirectoryDate
        self.kind = kind ?? values.localizedTypeDescription ?? (values.isDirectory == true ? "Folder" : "Document")
        self.contentType = values.typeIdentifier
        self.extensionName = Self.extractExtension(from: self.name)
        self.tags = values.tagNames ?? []
    }

    private static func extractExtension(from name: String) -> String {
        let utf8 = name.utf8
        guard let dot = utf8.lastIndex(of: UInt8(ascii: ".")),
              dot > utf8.startIndex else { return "" }
        let start = utf8.index(after: dot)
        guard start < utf8.endIndex else { return "" }
        var needsLowercase = false
        for byte in utf8[start...] {
            if byte >= 0x80 || (byte >= UInt8(ascii: "A") && byte <= UInt8(ascii: "Z")) {
                needsLowercase = true
                break
            }
        }
        let slice = String(name[start...])
        return needsLowercase ? slice.lowercased() : slice
    }

    /// Resource keys required to build a `FileItem`.
    public static let resourceKeys: [URLResourceKey] = [
        .nameKey, .isDirectoryKey, .isSymbolicLinkKey, .isPackageKey, .isAliasFileKey,
        .isHiddenKey, .isApplicationKey, .isReadableKey, .isWritableKey,
        .fileSizeKey, .fileAllocatedSizeKey, .totalFileAllocatedSizeKey,
        .contentModificationDateKey, .creationDateKey, .contentAccessDateKey,
        .addedToDirectoryDateKey, .localizedTypeDescriptionKey, .typeIdentifierKey, .tagNamesKey,
    ]

    /// The keys that describe an entry in its folder. The three left out — the
    /// type description, the UTI and the tags — cost more than the rest
    /// together, because each one is answered by LaunchServices or an extended
    /// attribute rather than by the file system record. A refresh asks for
    /// these first and keeps the item it already has when they agree, which is
    /// what makes following a busy folder cheap.
    public static let fastKeys: [URLResourceKey] = resourceKeys.filter {
        $0 != .localizedTypeDescriptionKey && $0 != .typeIdentifierKey && $0 != .tagNamesKey
    }

    /// Whether a `fastKeys` read of the same entry matches this item: same
    /// kind of entry, same size and same dates. Metadata events separately
    /// invalidate entries whose tags or Finder information may have changed.
    public func matchesFastRead(_ values: URLResourceValues) -> Bool {
        (values.isDirectory ?? false) == isDirectory
            && (values.isSymbolicLink ?? false) == isSymlink
            && (values.isPackage ?? false) == isPackage
            && (values.isAliasFile ?? false) == isAlias
            && (values.isHidden ?? false) == isHidden
            && (values.isApplication ?? false) == isApplication
            && (values.isReadable ?? true) == isReadable
            && (values.isWritable ?? false) == isWritable
            && Int64(values.fileSize ?? 0) == size
            && Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? values.fileSize ?? 0) == allocatedSize
            && values.contentModificationDate == modified
            && values.creationDate == created
            && values.contentAccessDate == accessed
            && values.addedToDirectoryDate == added
    }

    /// The extension bucket used for "group by type" style sorting. Folders and
    /// extension-less files sort under an empty key, like Opus does.
    public var extensionKey: String { isDirectory ? "" : extensionName }
}

public extension FileItem {
    /// The folder this item is in, relative to `base`, for Flat View's
    /// Location column. Empty for an item directly inside `base`.
    func location(relativeTo base: URL) -> String {
        let rootPath = base.standardizedFileURL.path
        return location(relativeToStandardizedPath: rootPath)
    }

    /// Fast variant when the caller already has `base.standardizedFileURL.path`.
    func location(relativeToStandardizedPath rootPath: String) -> String {
        let full = url.standardizedFileURL.path
        guard let lastSlash = full.lastIndex(of: "/") else { return "" }
        let parent = full[..<lastSlash]
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        guard parent.count >= prefix.count, parent.hasPrefix(prefix) else { return "" }
        return String(parent.dropFirst(prefix.count))
    }
}
