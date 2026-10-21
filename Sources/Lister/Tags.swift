import AppKit
import ListerCore

/// How Finder tags look: Finder's colours for its seven standard tags, grey
/// for any tag of your own.
enum TagStyle {
    static func color(for name: String) -> NSColor {
        switch FinderTags.colorIndex(of: name) {
        case 1: return .systemGray
        case 2: return .systemGreen
        case 3: return .systemPurple
        case 4: return .systemBlue
        case 5: return .systemYellow
        case 6: return .systemRed
        case 7: return .systemOrange
        default: return .systemGray
        }
    }

    /// A round swatch for menus.
    static func swatch(for name: String, checked: Bool = false) -> NSImage {
        let size = NSSize(width: 14, height: 14)
        let color = color(for: name)
        return NSImage(size: size, flipped: false) { rect in
            let dot = rect.insetBy(dx: 1.5, dy: 1.5)
            color.setFill()
            NSBezierPath(ovalIn: dot).fill()
            if checked {
                NSColor.white.setStroke()
                let tick = NSBezierPath()
                tick.lineWidth = 1.6
                tick.move(to: NSPoint(x: 4, y: 7))
                tick.line(to: NSPoint(x: 6.2, y: 4.8))
                tick.line(to: NSPoint(x: 10, y: 9.2))
                tick.stroke()
            }
            return true
        }
    }
}

/// The coloured dots after a name: one per tag, overlapping like Finder's.
final class TagDotsView: NSView {
    var tags: [String] = [] {
        didSet {
            guard tags != oldValue else { return }
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    private let diameter: CGFloat = 10
    private let step: CGFloat = 7

    override var intrinsicContentSize: NSSize {
        guard !tags.isEmpty else { return NSSize(width: 0, height: 10) }
        return NSSize(width: diameter + step * CGFloat(tags.count - 1) + 2, height: 10)
    }

    override func draw(_ dirtyRect: NSRect) {
        for (index, name) in tags.enumerated() {
            let rect = NSRect(x: CGFloat(index) * step + 1, y: (bounds.height - diameter) / 2, width: diameter, height: diameter)
            NSColor.windowBackgroundColor.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: -1, dy: -1)).fill()
            TagStyle.color(for: name).setFill()
            NSBezierPath(ovalIn: rect).fill()
        }
    }
}
