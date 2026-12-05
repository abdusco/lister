import Foundation
import UniformTypeIdentifiers

/// The file-type menu on the filter bar: the groups and extensions present in
/// a folder, and whether an item belongs to a chosen one.
///
/// A token is either `group:Images` or `ext:jpg`.
public enum FileTypes {

    public struct Entry: Equatable, Sendable {
        public let token: String
        public let title: String
        public let count: Int
    }

    static let groups: [(name: String, type: UTType)] = [
        ("Images", .image), ("Audio", .audio), ("Video", .movie),
        ("Documents", .text), ("PDF", .pdf), ("Archives", .archive),
        ("Source Code", .sourceCode),
    ]

    private static let groupByToken: [String: UTType] = Dictionary(
        uniqueKeysWithValues: groups.map { (groupToken($0.name), $0.type) }
    )

    private static let groupBitByToken: [String: UInt8] = Dictionary(
        uniqueKeysWithValues: groups.enumerated().map { (groupToken($0.element.name), UInt8(1 << $0.offset)) }
    )

    public static func groupToken(_ name: String) -> String { "group:\(name)" }
    public static func extensionToken(_ ext: String) -> String { "ext:\(ext.lowercased())" }

    public static func matches(_ item: FileItem, token: String) -> Bool {
        if token.hasPrefix("ext:") {
            return item.extensionName == token.dropFirst(4)
        }
        guard let groupType = groupByToken[token],
              let type = type(of: item) else { return false }
        return type.conforms(to: groupType)
    }

    /// Returns a fast per-listing matcher for a set of file-type tokens, caching
    /// `UTType` conformance bitmasks per distinct content type / extension.
    static func makeMatcher(for tokens: Set<String>) -> (FileItem) -> Bool {
        var extensions: Set<String> = []
        var groupMask: UInt8 = 0
        for token in tokens {
            if token.hasPrefix("ext:") {
                extensions.insert(String(token.dropFirst(4)))
            } else if let bit = groupBitByToken[token] {
                groupMask |= bit
            }
        }
        if groupMask == 0 {
            return { item in extensions.contains(item.extensionName) }
        }
        var cache: [String: UInt8] = [:]
        return { item in
            if !extensions.isEmpty && extensions.contains(item.extensionName) { return true }
            let key = item.contentType ?? (item.extensionName.isEmpty ? "" : "." + item.extensionName)
            guard !key.isEmpty else { return false }
            let bits: UInt8
            if let cached = cache[key] {
                bits = cached
            } else {
                bits = Self.groupBitmask(for: item)
                cache[key] = bits
            }
            return (bits & groupMask) != 0
        }
    }

    private static func groupBitmask(for item: FileItem) -> UInt8 {
        guard let type = type(of: item) else { return 0 }
        var mask: UInt8 = 0
        for (index, group) in groups.enumerated() where type.conforms(to: group.type) {
            mask |= UInt8(1 << index)
        }
        return mask
    }

    /// Groups, then extensions, that occur among the files in `items`.
    public static func entries(in items: [FileItem]) -> (groups: [Entry], extensions: [Entry]) {
        var groupCounts = Array(repeating: 0, count: groups.count)
        var extensionCounts: [String: Int] = [:]
        var maskCache: [String: UInt8] = [:]

        for item in items where !item.isDirectory {
            let ext = item.extensionName
            if !ext.isEmpty {
                extensionCounts[ext, default: 0] += 1
            }
            let key = item.contentType ?? (ext.isEmpty ? "" : "." + ext)
            guard !key.isEmpty else { continue }
            let mask: UInt8
            if let cached = maskCache[key] {
                mask = cached
            } else {
                mask = groupBitmask(for: item)
                maskCache[key] = mask
            }
            if mask != 0 {
                for index in 0..<groups.count where (mask & UInt8(1 << index)) != 0 {
                    groupCounts[index] += 1
                }
            }
        }

        var groupEntries: [Entry] = []
        groupEntries.reserveCapacity(groups.count)
        for (index, group) in groups.enumerated() where groupCounts[index] > 0 {
            groupEntries.append(Entry(token: groupToken(group.name), title: group.name, count: groupCounts[index]))
        }
        let extensionEntries = extensionCounts
            .map { Entry(token: extensionToken($0.key), title: "." + $0.key, count: $0.value) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        return (groupEntries, extensionEntries)
    }

    static func type(of item: FileItem) -> UTType? {
        if let identifier = item.contentType, let type = UTType(identifier) { return type }
        return item.extensionName.isEmpty ? nil : UTType(filenameExtension: item.extensionName)
    }

    /// How the viewer pane should show a file.
    public enum PreviewRoute: Equatable, Sendable {
        /// Source code: always shown as text.
        case text
        /// No useful type (`.go`, no extension): look at the bytes to decide.
        case sniff
        /// Anything with a type Quick Look already renders.
        case quickLook
    }

    /// `plainTextAsText` sends plain text (`.txt`, `.log`, `.md`) to the text view
    /// instead of Quick Look.
    public static func previewRoute(of item: FileItem, plainTextAsText: Bool = false) -> PreviewRoute {
        guard let type = type(of: item), !type.isDynamic, type != .data else { return .sniff }
        if type.conforms(to: .image) { return .quickLook }  // SVG is text too, but is drawn
        if type.conforms(to: .sourceCode) { return .text }
        if plainTextAsText, type.conforms(to: .plainText) { return .text }
        // Extensions get reused: `.mod` is tracker music and `.ts` is video, but
        // `go.mod` and `app.ts` are text. Real media is binary, so the sniff
        // sends it on to Quick Look.
        if type.conforms(to: .audiovisualContent) { return .sniff }
        // Structured text (YAML, JSON, XML) reads better as text than in Quick Look.
        // Plain text, RTF and HTML stay with Quick Look, which renders them well.
        if type.conforms(to: .text), !type.conforms(to: .plainText),
           !type.conforms(to: .rtf), !type.conforms(to: .html) { return .text }
        return .quickLook
    }
}
