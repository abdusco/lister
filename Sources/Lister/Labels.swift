import AppKit
import ListerCore

/// Filter labels in the file displays: which label an item gets, and the
/// colours and font that label draws it with.
enum LabelRendering {
    private struct Key: Hashable {
        let url: URL
        let modified: Date?
    }

    private static var cachedBook: LabelBook?
    private static var styles: [Key: LabelStyle?] = [:]

    /// Bumped whenever the labels change, so panes know to redraw.
    private(set) static var generation = 0

    static var book: LabelBook {
        if let cachedBook { return cachedBook }
        let book = Preferences.shared.labels
        cachedBook = book
        return book
    }

    /// Forgets the labels and every resolved style, after Settings changed them.
    static func invalidate() {
        cachedBook = nil
        styles.removeAll()
        generation += 1
    }

    /// The label style for an item, or nil when no assignment matches. Every
    /// cell of a row asks, so the answer is remembered until the file changes.
    static func style(for item: FileItem) -> LabelStyle? {
        let book = book
        guard book.hasActiveAssignments else { return nil }
        let key = Key(url: item.url, modified: item.modified)
        if let cached = styles[key] { return cached }
        if styles.count > 20_000 { styles.removeAll() }
        let style = book.style(for: item)
        styles[key] = style
        return style
    }

    static func color(_ color: LabelColor) -> NSColor {
        NSColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: 1)
    }

    /// Background colours are tinted, not opaque, so text stays readable in
    /// both light and dark mode.
    static func background(for item: FileItem) -> NSColor? {
        style(for: item)?.backgroundColor.map { color($0).withAlphaComponent(0.35) }
    }

    static func textColor(for style: LabelStyle?, default fallback: NSColor) -> NSColor {
        style?.textColor.map(color) ?? fallback
    }

    static func font(_ base: NSFont, style: LabelStyle?) -> NSFont {
        guard let style, style.bold || style.italic else { return base }
        var traits: NSFontDescriptor.SymbolicTraits = []
        if style.bold { traits.insert(.bold) }
        if style.italic { traits.insert(.italic) }
        let descriptor = base.fontDescriptor.withSymbolicTraits(base.fontDescriptor.symbolicTraits.union(traits))
        return NSFont(descriptor: descriptor, size: base.pointSize) ?? base
    }
}
