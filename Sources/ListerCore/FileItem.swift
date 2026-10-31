import Foundation

/// A single entry in a directory listing.
///
/// Populated entirely from `URLResourceValues` gathered during directory
/// enumeration, so constructing a `FileItem` never touches the filesystem again.
public struct FileItem: Hashable, Sendable, Identifiable {
    public enum MetadataState: String, Sendable { case pending, complete, failed }
    /// Pending items have filesystem attributes, but Kind, UTI and tags are unknown.
    public var metadataState: MetadataState = .complete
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
        metadataState = source.metadataState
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

    /// `kind` may supply a native description already resolved for this UTI.
    public init(url: URL, values: URLResourceValues, kind: String? = nil,
                metadataState: MetadataState = .complete) {
        self.metadataState = metadataState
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
        self.kind = metadataState == .pending ? "" : kind ?? values.localizedTypeDescription ?? (values.isDirectory == true ? "Folder" : "Document")
        self.contentType = values.typeIdentifier
        self.extensionName = url.pathExtension.lowercased()
        self.tags = values.tagNames ?? []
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

    public static let essentialKeys = fastKeys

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
        let parent = url.deletingLastPathComponent().standardizedFileURL.pathComponents
        let root = base.standardizedFileURL.pathComponents
        guard parent.count > root.count, Array(parent.prefix(root.count)) == root else { return "" }
        return parent.dropFirst(root.count).joined(separator: "/")
    }
}
