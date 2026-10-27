import AppKit

/// The panel behind `lister.ui.progress`: a title, a bar and a status line,
/// with an optional Stop button. It floats above its window without being
/// modal, so the script keeps running and Lister stays usable.
final class ScriptProgress: NSObject {
    private let panel: NSPanel
    private let titleLabel = NSTextField(labelWithString: "")
    private let bar = NSProgressIndicator()
    private let statusLabel = NSTextField(labelWithString: "")
    private let stopButton = NSButton(title: "Stop", target: nil, action: nil)
    private weak var parent: NSWindow?
    private var lastDrawn = Date.distantPast
    private(set) var isCancelled = false

    var title: String { titleLabel.stringValue }
    var status: String { statusLabel.stringValue }
    var fraction: Double? { bar.isIndeterminate ? nil : bar.doubleValue / max(bar.maxValue, 1) }
    var isVisible: Bool { panel.isVisible }

    init(title: String, cancellable: Bool, over parent: NSWindow?) {
        self.parent = parent
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 380, height: 100),
                        styleMask: [.titled, .utilityWindow, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()
        panel.title = "Lister"
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false

        titleLabel.stringValue = title
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail
        bar.style = .bar
        bar.isIndeterminate = true
        bar.minValue = 0
        bar.startAnimation(nil)
        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingMiddle
        stopButton.target = self
        stopButton.action = #selector(stop)
        stopButton.bezelStyle = .rounded
        stopButton.controlSize = .small
        stopButton.isHidden = !cancellable

        let barRow = NSStackView(views: [bar, stopButton])
        barRow.orientation = .horizontal
        barRow.spacing = 10
        let stack = NSStackView(views: [titleLabel, barRow, statusLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 16, bottom: 14, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            content.widthAnchor.constraint(equalToConstant: 380),
            barRow.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32),
            titleLabel.widthAnchor.constraint(equalTo: barRow.widthAnchor),
            statusLabel.widthAnchor.constraint(equalTo: barRow.widthAnchor),
        ])
        panel.contentView = content
        panel.setContentSize(content.fittingSize)
        show()
    }

    private func show() {
        if let parent {
            let frame = parent.frame
            panel.setFrameTopLeftPoint(NSPoint(x: frame.midX - panel.frame.width / 2, y: frame.maxY - 60))
            parent.addChildWindow(panel, ordered: .above)
        } else {
            panel.center()
        }
        panel.orderFront(nil)
    }

    /// `total` nil (or 0) shows an indeterminate bar.
    func update(title: String?, status: String?, value: Double?, total: Double?) {
        if let title { titleLabel.stringValue = title }
        if let status { statusLabel.stringValue = status }
        if let total, total > 0 {
            if bar.isIndeterminate {
                bar.stopAnimation(nil)
                bar.isIndeterminate = false
            }
            bar.maxValue = total
            bar.doubleValue = min(max(value ?? bar.doubleValue, 0), total)
        } else if total != nil, !bar.isIndeterminate {
            bar.isIndeterminate = true
            bar.startAnimation(nil)
        }
        // A script looping without awaiting never lets the run loop draw, so
        // draw now, a few times a second at most.
        guard Date().timeIntervalSince(lastDrawn) > 0.05 else { return }
        lastDrawn = Date()
        panel.contentView?.displayIfNeeded()
        CATransaction.flush()
    }

    @objc private func stop() {
        isCancelled = true
        stopButton.isEnabled = false
        stopButton.title = "Stopping…"
    }

    func close() {
        parent?.removeChildWindow(panel)
        panel.orderOut(nil)
    }
}
