import AppKit
import ListerCore

/// The file display's zoom (⌘= / ⌘- / ⌘0). Views multiply their base text,
/// row, icon and tile sizes by `scale` and redraw on `.displayZoomChanged`.
enum Zoom {
    static var scale: CGFloat { CGFloat(Preferences.shared.displayZoom) }

    static func size(_ base: CGFloat) -> CGFloat { (base * scale).rounded() }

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
