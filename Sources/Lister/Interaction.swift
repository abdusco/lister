import AppKit

/// Whether the app may put a modal dialog in front of the person using it.
///
/// Self-test runs have nobody to answer a dialog, so a prompt would block the
/// run forever — which is exactly what happened the first time the harness ran
/// a `Delete` with files selected. In that mode prompts are answered
/// automatically instead, and the default answer is *no*: a headless run can
/// never delete, overwrite or move anything, however it is invoked.
///
/// `--assume-yes` opts into the affirmative answer for checks that need to
/// follow the destructive path.
enum Interaction {

    /// `nil` asks the user; `true` and `false` answer automatically.
    static var automaticAnswer: Bool?
    private(set) static var confirmationCount = 0

    /// Runs a confirmation, returning whether to proceed.
    static func confirm(_ alert: NSAlert, selectableText: Bool = false) -> Bool {
        confirmationCount += 1
        if let automaticAnswer {
            return automaticAnswer
        }
        fitAlert(alert, selectableText: selectableText)
        FormKeyLoop.prepare(alert)
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// Keep native alert buttons outside the scroll view, including when a
    /// script supplies an oversized title or more form fields than fit.
    static func fitAlert(_ alert: NSAlert, selectableText: Bool = false) {
        let screen = NSApp.keyWindow?.screen ?? NSApp.mainWindow?.screen
        let visible = (screen ?? NSScreen.main)?.visibleFrame.size ?? NSSize(width: 800, height: 600)
        let maxHeight = min(540, floor(visible.height * 0.8))
        let maxWidth = min(620, visible.width - 32)
        alert.layout()
        if alert.window.frame.height > maxHeight || alert.window.frame.width > maxWidth {
            scrollAlertBody(alert, maxWidth: maxWidth, maxHeight: maxHeight)
        }
        if selectableText, let content = alert.window.contentView {
            makeLabelsSelectable(in: content)
        }
    }

    private static func makeLabelsSelectable(in view: NSView) {
        if let field = view as? NSTextField, !field.isEditable, !field.stringValue.isEmpty {
            field.isSelectable = true
        }
        for subview in view.subviews { makeLabelsSelectable(in: subview) }
    }

    private static func scrollAlertBody(_ alert: NSAlert, maxWidth: CGFloat, maxHeight: CGFloat) {
        let title = alert.messageText
        let detail = alert.informativeText
        let accessory = alert.accessoryView
        alert.messageText = ""
        alert.informativeText = ""

        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: min(440, maxWidth - 64), height: 1))
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .legacy
        alert.accessoryView = scroll
        alert.layout()

        // Measure the native chrome (including the actual button row) before
        // giving the remaining space to the content.
        let chrome = alert.window.frame.size
        scroll.frame.size.width = max(1, scroll.frame.width - max(0, chrome.width - maxWidth))
        let width = scroll.contentSize.width
        let text = alertText(title: title, detail: detail, width: width)

        let document = AlertDocument(frame: NSRect(x: 0, y: 0, width: width, height: text.frame.height))
        if text.frame.height > 0 { document.addSubview(text) }
        var bodyHeight = max(1, maxHeight - chrome.height)
        if let accessory {
            let gap: CGFloat = text.frame.height > 0 ? 12 : 0
            // Keep a small accessory (such as a prompt's text field) in view
            // while the user reads. Large forms scroll with the dialog body.
            if accessory.frame.height + gap < bodyHeight / 2 && accessory.frame.width <= scroll.frame.width {
                bodyHeight -= accessory.frame.height + gap
                scroll.frame.size.height = min(text.frame.height, bodyHeight)
                let body = AlertDocument(frame: NSRect(x: 0, y: 0, width: scroll.frame.width,
                                                       height: scroll.frame.height + gap + accessory.frame.height))
                scroll.removeFromSuperview()
                body.addSubview(scroll)
                accessory.setFrameOrigin(NSPoint(x: 0, y: scroll.frame.height + gap))
                body.addSubview(accessory)
                alert.accessoryView = body
            } else {
                accessory.setFrameOrigin(NSPoint(x: 0, y: document.frame.height + gap))
                document.frame.size.height = accessory.frame.maxY
                document.frame.size.width = max(width, accessory.frame.width)
                scroll.hasHorizontalScroller = accessory.frame.width > width
                document.addSubview(accessory)
            }
        }
        scroll.frame.size.height = min(document.frame.height, bodyHeight)
        scroll.documentView = document
        alert.layout()
    }

    private static func alertText(title: String, detail: String, width: CGFloat) -> NSTextView {
        let text = NSTextView(frame: NSRect(x: 0, y: 0, width: width, height: 0))
        text.isEditable = false
        text.drawsBackground = false
        text.textContainerInset = NSSize(width: 0, height: 2)
        let content = NSMutableAttributedString()
        if !title.isEmpty {
            content.append(NSAttributedString(string: title, attributes: [
                .font: NSFont.boldSystemFont(ofSize: 13), .foregroundColor: NSColor.labelColor,
            ]))
        }
        if !detail.isEmpty {
            content.append(NSAttributedString(string: title.isEmpty ? detail : "\n\n" + detail, attributes: [
                .font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.labelColor,
            ]))
        }
        guard content.length > 0, let container = text.textContainer, let layout = text.layoutManager else { return text }
        container.widthTracksTextView = false
        container.containerSize = NSSize(width: width, height: .greatestFiniteMagnitude)
        text.textStorage?.setAttributedString(content)
        layout.ensureLayout(for: container)
        text.frame.size.height = ceil(layout.usedRect(for: container).height) + 2 * text.textContainerInset.height
        return text
    }

    private final class AlertDocument: NSView {
        override var isFlipped: Bool { true }
    }
}
