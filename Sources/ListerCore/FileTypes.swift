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

    public static func groupToken(_ name: String) -> String { "group:\(name)" }
    public static func extensionToken(_ ext: String) -> String { "ext:\(ext.lowercased())" }

    public static func matches(_ item: FileItem, token: String) -> Bool {
        if token.hasPrefix("ext:") {
            return item.extensionName.lowercased() == token.dropFirst(4)
        }
        guard token.hasPrefix("group:"), let group = groups.first(where: { groupToken($0.name) == token }),
              let type = type(of: item) else { return false }
        return type.conforms(to: group.type)
    }

    /// Groups, then extensions, that occur among the files in `items`.
    public static func entries(in items: [FileItem]) -> (groups: [Entry], extensions: [Entry]) {
        let files = items.filter { !$0.isDirectory }
        let groupEntries = groups.compactMap { group -> Entry? in
            let token = groupToken(group.name)
            let count = files.filter { matches($0, token: token) }.count
            return count > 0 ? Entry(token: token, title: group.name, count: count) : nil
        }
        let byExtension = Dictionary(grouping: files.filter { !$0.extensionName.isEmpty }) { $0.extensionName.lowercased() }
        let extensionEntries = byExtension
            .map { Entry(token: extensionToken($0.key), title: "." + $0.key, count: $0.value.count) }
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
