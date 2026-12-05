import AppKit
import ListerCore

/// The file display's zoom (⌘= / ⌘- / ⌘0). Views multiply their base text,
/// row, icon and tile sizes by `scale` and redraw on `.displayZoomChanged`.
enum Zoom {
    private struct FontKey: Hashable {
        let size: CGFloat
        let weight: CGFloat
        let monospacedDigits: Bool
    }

    private static var fontCache: [FontKey: NSFont] = [:]

    static var scale: CGFloat { CGFloat(Preferences.shared.displayZoom) }

    static func size(_ base: CGFloat) -> CGFloat { (base * scale).rounded() }

    static func font(ofSize base: CGFloat, weight: NSFont.Weight = .regular, monospacedDigits: Bool = false) -> NSFont {
        let pointSize = size(base)
        let key = FontKey(size: pointSize, weight: weight.rawValue, monospacedDigits: monospacedDigits)
        if let cached = fontCache[key] { return cached }
        let resolved = monospacedDigits
            ? NSFont.monospacedDigitSystemFont(ofSize: pointSize, weight: weight)
            : NSFont.systemFont(ofSize: pointSize, weight: weight)
        if fontCache.count >= 64 { fontCache.removeAll(keepingCapacity: true) }
        fontCache[key] = resolved
        return resolved
    }

    static func set(_ value: Double) {
        guard value != Preferences.shared.displayZoom else { return }
        Preferences.shared.displayZoom = value
        NotificationCenter.default.post(name: .displayZoomChanged, object: nil)
    }
}

extension Notification.Name {
    static let displayZoomChanged = Notification.Name("ListerDisplayZoomChanged")
    static let thumbnailSizeChanged = Notification.Name("ListerThumbnailSizeChanged")
}

/// The Thumbnails view's picture size, shared by every pane.
enum ThumbnailZoom {
    static func set(_ value: Int) {
        guard value != Preferences.shared.thumbnailSize else { return }
        Preferences.shared.thumbnailSize = value
        NotificationCenter.default.post(name: .thumbnailSizeChanged, object: nil)
    }
}
