import AppKit
import ListerCore

/// Filter labels in the file displays: which label an item gets, and the
/// colours and font that label draws it with.
enum LabelRendering {
    private struct ItemKey: Hashable {
        let url: URL
        let size: Int64
        let modified: Date?
        let created: Date?
        let accessed: Date?
        let tags: [String]
        let isHidden: Bool

        init(_ item: FileItem) {
            url = item.url
            size = item.size
            modified = item.modified
            created = item.created
            accessed = item.accessed
            tags = item.tags
            isHidden = item.isHidden
        }
    }

    private struct FontKey: Hashable {
        let fontName: String
        let pointSize: CGFloat
        let bold: Bool
        let italic: Bool
    }

    private static var cachedBook: LabelBook?
    private static var cachedCompiled: CompiledLabelBook?
    private static var styles: [ItemKey: LabelStyle?] = [:]
    private static var fontCache: [FontKey: NSFont] = [:]

    /// Bumped whenever the labels change, so panes know to redraw.
    private(set) static var generation = 0

    static var book: LabelBook {
        if let cachedBook { return cachedBook }
        let book = Preferences.shared.labels
        cachedBook = book
        cachedCompiled = book.compiled()
        return book
    }

    private static var compiled: CompiledLabelBook {
        if let cachedCompiled { return cachedCompiled }
        let c = book.compiled()
        cachedCompiled = c
        return c
    }

    /// Forgets the labels and every resolved style, after Settings changed them.
    static func invalidate() {
        cachedBook = nil
        cachedCompiled = nil
        styles.removeAll()
        generation += 1
    }

    /// The label style for an item, or nil when no assignment matches. Every
    /// cell of a row asks, so the answer is remembered until the file changes.
    static func style(for item: FileItem) -> LabelStyle? {
        let compiled = compiled
        guard compiled.hasActiveAssignments else { return nil }
        let key = ItemKey(item)
        if let cached = styles[key] { return cached }
        if styles.count > 20_000 { styles.removeAll(keepingCapacity: true) }
        let style = compiled.style(for: item)
        styles[key] = style
        return style
    }

    static func color(_ color: LabelColor) -> NSColor {
        NSColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: 1)
    }

    /// Background colours are tinted, not opaque, so text stays readable in
    /// both light and dark mode.
    static func background(for item: FileItem) -> NSColor? {
        background(for: style(for: item))
    }

    static func background(for style: LabelStyle?) -> NSColor? {
        style?.backgroundColor.map { color($0).withAlphaComponent(0.35) }
    }

    static func textColor(for style: LabelStyle?, default fallback: NSColor) -> NSColor {
        style?.textColor.map(color) ?? fallback
    }

    static func font(_ base: NSFont, style: LabelStyle?) -> NSFont {
        guard let style, style.bold || style.italic else { return base }
        let key = FontKey(fontName: base.fontName, pointSize: base.pointSize, bold: style.bold, italic: style.italic)
        if let cached = fontCache[key] { return cached }
        var traits: NSFontDescriptor.SymbolicTraits = []
        if style.bold { traits.insert(.bold) }
        if style.italic { traits.insert(.italic) }
        let descriptor = base.fontDescriptor.withSymbolicTraits(base.fontDescriptor.symbolicTraits.union(traits))
        let resolved = NSFont(descriptor: descriptor, size: base.pointSize) ?? base
        if fontCache.count >= 64 { fontCache.removeAll(keepingCapacity: true) }
        fontCache[key] = resolved
        return resolved
    }
}
