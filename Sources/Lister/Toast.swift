import AppKit

/// A short message near the bottom of a window that fades away on its own,
/// like an Android toast. A new toast in the same window replaces the old one.
final class Toast: NSView {

    static let defaultDuration: TimeInterval = 2
    static let durationRange: ClosedRange<TimeInterval> = 0.5...10

    private static let identifier = NSUserInterfaceItemIdentifier("lister.toast")
    private let label = NSTextField(wrappingLabelWithString: "")
    private var generation = 0

    /// The toast currently shown in `window`, if any.
    static func current(in window: NSWindow?) -> Toast? {
        window?.contentView?.subviews.first { $0.identifier == identifier } as? Toast
    }

    /// Shows `text` for `duration` seconds, clamped to `durationRange`.
    @discardableResult
    static func show(_ text: String, in window: NSWindow, duration: TimeInterval = defaultDuration) -> Toast? {
        guard let content = window.contentView else { return nil }
        let toast = current(in: window) ?? Toast()
        toast.label.stringValue = text
        if toast.superview == nil {
            content.addSubview(toast)
            NSLayoutConstraint.activate([
                toast.centerXAnchor.constraint(equalTo: content.centerXAnchor),
                toast.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -48),
                toast.widthAnchor.constraint(lessThanOrEqualTo: content.widthAnchor, multiplier: 0.8),
            ])
        }
        toast.alphaValue = 1
        toast.generation += 1
        let generation = toast.generation
        let seconds = min(max(duration.isFinite ? duration : defaultDuration, durationRange.lowerBound), durationRange.upperBound)
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak toast] in
            guard let toast, toast.generation == generation else { return }
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.3
                toast.animator().alphaValue = 0
            }, completionHandler: {
                if toast.generation == generation { toast.removeFromSuperview() }
            })
        }
        return toast
    }

    var text: String { label.stringValue }

    private init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.backgroundColor = NSColor(white: 0.12, alpha: 0.88).cgColor
        label.textColor = .white
        label.font = .systemFont(ofSize: NSFont.systemFontSize)
        label.alignment = .center
        label.maximumNumberOfLines = 4
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    // Clicks pass through to the panes underneath.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
