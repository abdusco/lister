import Foundation

/// SF Symbol names known to the running system.
///
/// macOS keeps the installed catalog in CoreGlyphs; reading it gives the editor
/// the same symbols SF Symbols itself knows about. If that private resource is
/// not where an OS release puts it, a small hand-picked list keeps the field
/// useful, and typing any other symbol name still works.
enum SFSymbolCatalog {
    static let names: [String] = {
        let paths = [
            "/System/Library/CoreServices/CoreGlyphs.bundle/Contents/Resources/symbol_order.plist",
            "/System/Library/PrivateFrameworks/SFSymbols.framework/Versions/A/Resources/CoreGlyphs.bundle/Contents/Resources/symbol_order.plist",
            "/System/Library/PrivateFrameworks/CoreGlyphs.framework/Versions/A/Resources/CoreGlyphs.bundle/Contents/Resources/symbol_order.plist",
        ]
        for path in paths {
            if let names = NSArray(contentsOfFile: path) as? [String], !names.isEmpty {
                return names
            }
        }
        return fallback
    }()

    /// Names containing `query` anywhere, case-insensitively. An empty query
    /// returns the whole catalog.
    static func matching(_ query: String) -> [String] {
        guard !query.isEmpty else { return names }
        return names.filter { $0.range(of: query, options: .caseInsensitive) != nil }
    }

    private static let fallback = [
        "command", "externaldrive", "externaldrive.fill", "externaldrive.badge.timemachine",
        "folder", "folder.badge.plus", "folder.badge.gearshape", "doc.on.doc", "doc.text",
        "archivebox", "tray.and.arrow.down", "tray.and.arrow.up", "tray.full", "shippingbox",
        "arrow.clockwise", "arrow.up", "arrow.down", "square.and.arrow.up", "square.and.arrow.down",
        "trash", "play.fill", "stop.fill", "pause.fill", "power", "eject", "terminal",
        "gearshape", "wrench.and.screwdriver", "hammer", "star", "bolt", "clock", "calendar",
        "tag", "magnifyingglass", "checkmark.circle", "xmark.circle", "info.circle",
        "questionmark.circle", "plus", "minus", "pencil", "link", "lock", "key",
        "cloud", "network", "server.rack", "desktopcomputer", "laptopcomputer", "iphone",
        "camera", "photo", "film", "music.note", "waveform", "list.bullet", "tablecells",
        "square.grid.2x2", "rectangle.split.3x1", "photo.on.rectangle", "sidebar.left",
        "bookmark", "flag", "bell", "envelope", "paperplane", "printer", "house",
    ]
}
