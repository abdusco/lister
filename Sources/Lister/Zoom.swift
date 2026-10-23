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
}
