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

/// Forklift-style row of tag colours for a menu: one dot per standard tag,
/// ticked when every target has it, and a clear button at the end.
final class TagPillsView: NSView {
    enum State { case none, some, all }

    let names: [String]
    private let states: [State]
    private let canClear: Bool
    private let onPick: (String?) -> Void
    private var hovered: Int?

    private let diameter: CGFloat = 18
    private let gap: CGFloat = 10
    private let inset: CGFloat = 20

    /// `onPick` receives a tag name, or nil for Clear Tags.
    init(names: [String], states: [State], canClear: Bool, onPick: @escaping (String?) -> Void) {
        self.names = names
        self.states = states
        self.canClear = canClear
        self.onPick = onPick
        let count = CGFloat(names.count + 1)
        super.init(frame: NSRect(x: 0, y: 0, width: inset * 2 + count * diameter + (count - 1) * gap, height: 30))
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
        setAccessibilityRole(.group)
        setAccessibilityLabel("Tags")
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func rect(at index: Int) -> NSRect {
        NSRect(x: inset + CGFloat(index) * (diameter + gap), y: (bounds.height - diameter) / 2,
               width: diameter, height: diameter)
    }

    /// Index under `point`: tags first, then `names.count` for clear.
    func index(at point: NSPoint) -> Int? {
        (0...names.count).first { rect(at: $0).insetBy(dx: -gap / 2, dy: -4).contains(point) }
    }

    override func draw(_ dirtyRect: NSRect) {
        for (index, name) in names.enumerated() {
            let dot = rect(at: index)
            let color = TagStyle.color(for: name)
            (hovered == index ? color.highlight(withLevel: 0.2) ?? color : color).setFill()
            NSBezierPath(ovalIn: dot).fill()
            if hovered == index {
                NSColor.labelColor.withAlphaComponent(0.5).setStroke()
                let ring = NSBezierPath(ovalIn: dot.insetBy(dx: -2.5, dy: -2.5))
                ring.lineWidth = 1.5
                ring.stroke()
            }
            NSColor.white.setStroke()
            let mark = NSBezierPath()
            mark.lineWidth = 2
            mark.lineCapStyle = .round
            switch states[index] {
            case .all:
                mark.move(to: NSPoint(x: dot.minX + 5, y: dot.midY))
                mark.line(to: NSPoint(x: dot.minX + 8, y: dot.midY - 3))
                mark.line(to: NSPoint(x: dot.maxX - 5, y: dot.midY + 3.5))
            case .some:
                mark.move(to: NSPoint(x: dot.minX + 5, y: dot.midY))
                mark.line(to: NSPoint(x: dot.maxX - 5, y: dot.midY))
            case .none:
                break
            }
            mark.stroke()
        }
        let clear = rect(at: names.count)
        let symbol = NSImage(systemSymbolName: "xmark.circle", accessibilityDescription: "Clear Tags")?
            .withSymbolConfiguration(.init(pointSize: diameter - 2, weight: .regular))
        let tint: NSColor = !canClear ? .tertiaryLabelColor : (hovered == names.count ? .labelColor : .secondaryLabelColor)
        if let symbol {
            let tinted = NSImage(size: symbol.size, flipped: false) { r in
                symbol.draw(in: r)
                tint.set()
                r.fill(using: .sourceAtop)
                return true
            }
            tinted.draw(in: clear.insetBy(dx: (clear.width - symbol.size.width) / 2, dy: (clear.height - symbol.size.height) / 2))
        }
    }

    override func mouseMoved(with event: NSEvent) {
        let index = index(at: convert(event.locationInWindow, from: nil))
        let usable = index == names.count && !canClear ? nil : index
        if usable != hovered { hovered = usable; needsDisplay = true }
        toolTip = usable.map { $0 == names.count ? "Clear Tags" : names[$0] }
    }

    override func mouseExited(with event: NSEvent) {
        hovered = nil
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard let index = index(at: convert(event.locationInWindow, from: nil)) else { return }
        pick(index)
    }

    /// Picks the dot at `index` (or clear) and closes the menu.
    func pick(_ index: Int) {
        if index == names.count && !canClear { return }
        enclosingMenuItem?.menu?.cancelTracking()
        onPick(index < names.count ? names[index] : nil)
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
