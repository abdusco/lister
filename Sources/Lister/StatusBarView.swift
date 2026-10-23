import AppKit
import ListerCore

/// Opus's status bar, drawn from a `StatusBarDefinition`.
///
/// The definition decides what appears and where the breaks fall; this view only
/// measures and places. That keeps the bar honest to Opus's own definitions
/// rather than to a fixed set of fields, so a different one — `Set STATUSBAR`,
/// or any of the shipped presets — changes the bar without any code here
/// changing.
final class StatusBarView: NSView {

    private enum Content {
        case view(NSView)
        case gap(StatusBarElement.Gap)
        case separator
    }

    private struct Slot {
        var content: Content
        /// The measured width, or a fixed one for icons and bar graphs.
        var width: CGFloat
        var origin: CGFloat
    }

    private var slots: [Slot] = []
    private var plainText = ""

    /// Horizontal inset at each end.
    private let inset: CGFloat = 8
    /// A gap never closes up completely, so a squeezed bar stays readable.
    private let minimumGap: CGFloat = 6
    /// The width `{||}` and a definition newline contribute.
    private let separatorWidth: CGFloat = 10
    /// Icons are a fixed size rather than measured.
    private let iconWidth: CGFloat = 15

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        setAccessibilityRole(.staticText)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// The bar's text as one string, which is what accessibility reads and what
    /// the UI checks assert on.
    var accessibilityText: String { plainText }

    // MARK: - Content

    func update(definition: StatusBarDefinition, context: StatusBarContext) {
        plainText = definition.text(context)
        setAccessibilityLabel(plainText)
        toolTip = plainText
        build(definition.resolve(context), context: context)
    }

    /// Shows a plain message instead of a definition, for a state a definition
    /// cannot express — an unreadable folder, say.
    func update(message: String) {
        plainText = message
        setAccessibilityLabel(message)
        toolTip = message
        build([StatusBarElement(kind: .text(message), style: .error)],
              context: StatusBarContext())
    }

    private func build(_ elements: [StatusBarElement], context: StatusBarContext) {
        for slot in slots {
            if case .view(let view) = slot.content { view.removeFromSuperview() }
        }

        slots = elements.compactMap { element in
            switch element.kind {
            case .text(let value):
                return Slot(content: .view(label(value, element)), width: 0, origin: 0)
            case .icon(let name):
                return Slot(content: .view(icon(name)), width: iconWidth, origin: 0)
            case .barGraph(let graph):
                let view = BarGraphView(graph: graph, context: context)
                return Slot(content: .view(view), width: view.preferredWidth, origin: 0)
            case .gap(let gap):
                return Slot(content: .gap(gap), width: 0, origin: 0)
            case .separator:
                return Slot(content: .separator, width: 0, origin: 0)
            case .field:
                // `resolve` turns every field into text.
                return nil
            }
        }

        for slot in slots {
            if case .view(let view) = slot.content { addSubview(view) }
        }
        needsLayout = true
    }

    private func label(_ value: String, _ element: StatusBarElement) -> NSTextField {
        let field = NSTextField(labelWithString: value)
        field.font = element.bold ? .systemFont(ofSize: 11, weight: .semibold)
                                  : .systemFont(ofSize: 11)
        field.textColor = colour(for: element.style)
        field.lineBreakMode = .byClipping
        field.allowsDefaultTighteningForTruncation = false
        if value.hasSuffix(" hidden") {
            field.toolTip = "Click to show or hide hidden files in this tab"
            field.addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(hiddenClicked)))
        }
        return field
    }

    /// Clicking the "N hidden" count.
    var onHiddenClick: (() -> Void)?

    @objc private func hiddenClicked() { onHiddenClick?() }

    /// Test access: performs a click on the hidden count, if one is shown.
    @discardableResult
    func clickHiddenCount() -> Bool {
        for slot in slots {
            if case .view(let view) = slot.content, let field = view as? NSTextField,
               field.stringValue.hasSuffix(" hidden") {
                hiddenClicked()
                return true
            }
        }
        return false
    }

    private func colour(for style: StatusBarElement.Style) -> NSColor {
        switch style {
        case .normal: return .secondaryLabelColor
        case .error: return .systemRed
        case .ok: return .systemGreen
        }
    }

    private func icon(_ name: String) -> NSImageView {
        let symbol: String
        switch name.lowercased() {
        case "dir": symbol = "folder"
        default: symbol = "doc"
        }
        let view = NSImageView()
        view.image = Symbol.image(symbol, size: 10)
        view.contentTintColor = .tertiaryLabelColor
        view.imageScaling = .scaleProportionallyDown
        return view
    }

    // MARK: - Layout

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        guard !slots.isEmpty else { return }

        let available = bounds.width - inset * 2
        guard available > 0 else { return }

        for index in slots.indices where slots[index].width == 0 {
            if case .view(let view) = slots[index].content {
                slots[index].width = view.fittingSize.width
            }
        }

        var sizes = [CGFloat](repeating: 0, count: slots.count)

        // Fixed gaps and pads, left to right. `{pad30}` means "the content up to
        // here occupies 30% of the bar", so it has to be resolved in order.
        var cursor: CGFloat = 0
        for index in slots.indices {
            switch slots[index].content {
            case .view:
                sizes[index] = slots[index].width
                cursor += sizes[index]
            case .separator:
                sizes[index] = separatorWidth
                cursor += sizes[index]
            case .gap(let gap):
                if gap.kind == .width {
                    sizes[index] = CGFloat(gap.value ?? 0)
                    cursor += sizes[index]
                } else if gap.kind == .pad, let percent = gap.value {
                    sizes[index] = max(minimumGap, available * CGFloat(percent) / 100 - cursor)
                    cursor += sizes[index]
                }
                // Right padding and valueless gaps need the whole bar measured
                // first, so they are resolved below.
            }
        }

        // `{rpad}` pushes everything after it to the right edge.
        var rightPadded = false
        for index in slots.indices {
            guard case .gap(let gap) = slots[index].content, gap.kind == .rightPad else { continue }
            let before = sizes[0..<index].reduce(0, +)
            let after = sizes[(index + 1)...].reduce(0, +)
            sizes[index] = rightPadded
                ? minimumGap
                : max(minimumGap, available - before - after)
            rightPadded = true
        }

        // Whatever is left over is shared by the gaps with no width of their own.
        let flexible = slots.indices.filter { index in
            guard case .gap(let gap) = slots[index].content else { return false }
            return gap.value == nil && gap.kind != .width
        }
        let used = sizes.reduce(0, +)
        if !flexible.isEmpty, available > used {
            let share = (available - used) / CGFloat(flexible.count)
            for index in flexible { sizes[index] = share }
        }

        var origin = inset
        for index in slots.indices {
            slots[index].origin = origin
            if case .view(let view) = slots[index].content {
                let height = min(max(view.fittingSize.height, 1), bounds.height)
                view.frame = NSRect(x: origin,
                                    y: (bounds.height - height) / 2,
                                    width: sizes[index],
                                    height: height)
            }
            origin += sizes[index]
        }
    }
}

// MARK: - Bar graph

/// Opus's `{bg}` bar graph. The default definition uses it to show free space,
/// filling with the used portion so the bar reads as pressure on the volume.
final class BarGraphView: NSView {
    private let graph: StatusBarBarGraph
    private let fraction: CGFloat

    init(graph: StatusBarBarGraph, context: StatusBarContext) {
        self.graph = graph
        if let volume = context.volume, volume.total > 0 {
            self.fraction = CGFloat(Double(volume.used) / Double(volume.total))
        } else {
            self.fraction = 0
        }
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    var preferredWidth: CGFloat { CGFloat(graph.width ?? 60) }

    override var intrinsicContentSize: NSSize {
        NSSize(width: preferredWidth, height: 10)
    }

    override func draw(_ dirtyRect: NSRect) {
        let track = bounds.insetBy(dx: 0, dy: 2)
        guard track.width > 1, track.height > 1 else { return }
        let radius = track.height / 2

        (Self.colour(graph.emptyColour) ?? .systemGreen).withAlphaComponent(0.85).setFill()
        NSBezierPath(roundedRect: track, xRadius: radius, yRadius: radius).fill()

        let filled = track.width * min(max(fraction, 0), 1)
        guard filled > 0.5 else { return }
        (Self.colour(graph.filledColour) ?? .systemOrange).withAlphaComponent(0.9).setFill()
        NSBezierPath(roundedRect: NSRect(x: track.minX, y: track.minY, width: filled, height: track.height),
                     xRadius: radius, yRadius: radius).fill()
    }

    /// Parses `#68f040`, which is the form the definitions use.
    private static func colour(_ hex: String?) -> NSColor? {
        guard var hex, hex.hasPrefix("#") else { return nil }
        hex.removeFirst()
        guard hex.count == 6, let value = UInt32(hex, radix: 16) else { return nil }
        return NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
                       green: CGFloat((value >> 8) & 0xFF) / 255,
                       blue: CGFloat(value & 0xFF) / 255,
                       alpha: 1)
    }
}
