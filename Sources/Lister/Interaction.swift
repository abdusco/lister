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
        let maxHeight = floor(visible.height - 32)
        let maxWidth = floor(visible.width - 32)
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
        let naturalWindowWidth = min(alert.window.frame.width, maxWidth)
        let accessory = alert.accessoryView

        // When only a large accessory (such as a long form) overflows, keep
        // NSAlert's native title and detail labels untouched and scroll only
        // the accessory.
        if let accessory {
            alert.accessoryView = nil
            alert.layout()
            let headerSize = alert.window.frame.size
            if headerSize.height <= maxHeight * 0.4 && headerSize.width <= maxWidth {
                let scroll = makeAccessoryScroll(accessory, maxWidth: maxWidth, maxHeight: maxHeight,
                                                 naturalWindowWidth: naturalWindowWidth, alert: alert)
                alert.accessoryView = scroll
                alert.layout()
                return
            }
        }

        let title = alert.messageText
        let detail = alert.informativeText
        alert.messageText = ""
        alert.informativeText = ""

        // Measure the native alert chrome (icon, margins, buttons) with a 1pt
        // tall placeholder at the alert's natural width so we don't dictate a
        // hardcoded size.
        let scroll = makeTextScroll(width: naturalWindowWidth)
        alert.accessoryView = scroll
        alert.layout()

        let chrome = alert.window.frame.size
        let horizontalOverflow = max(0, chrome.width - naturalWindowWidth)
        let contentWidth = max(1, scroll.frame.width - horizontalOverflow)
        scroll.frame.size.width = contentWidth
        let textWidth = max(1, scroll.contentSize.width)
        let textHeight = layoutText(in: scroll, title: title, detail: detail, width: textWidth)

        var bodyHeight = max(1, maxHeight - chrome.height + 1)
        if let accessory {
            let gap: CGFloat = textHeight > 0 ? 12 : 0
            if accessory.frame.height + gap < bodyHeight / 2 && accessory.frame.width <= contentWidth {
                // Keep a small accessory (such as a prompt's text field) visible
                // below the scrolling text.
                bodyHeight -= accessory.frame.height + gap
                scroll.frame.size.height = min(textHeight, bodyHeight)
                let body = AlertDocument(frame: NSRect(x: 0, y: 0, width: contentWidth,
                                                       height: scroll.frame.height + gap + accessory.frame.height))
                scroll.removeFromSuperview()
                body.addSubview(scroll)
                accessory.setFrameOrigin(NSPoint(x: 0, y: scroll.frame.height + gap))
                body.addSubview(accessory)
                alert.accessoryView = body
            } else {
                // Both text and accessory are large: give each its own native
                // scroll view so NSTextView stays a direct scroll documentView.
                let textScrollHeight = textHeight > 0 ? min(textHeight, floor(bodyHeight * 0.4)) : 0
                let accessoryHeight = max(1, bodyHeight - textScrollHeight - gap)
                let accessoryScroll = wrapInScroll(accessory, width: contentWidth,
                                                   height: min(accessory.frame.height, accessoryHeight))
                if textScrollHeight > 0 {
                    scroll.frame.size.height = textScrollHeight
                    let body = AlertDocument(frame: NSRect(x: 0, y: 0, width: contentWidth,
                                                           height: textScrollHeight + gap + accessoryScroll.frame.height))
                    scroll.removeFromSuperview()
                    body.addSubview(scroll)
                    accessoryScroll.setFrameOrigin(NSPoint(x: 0, y: textScrollHeight + gap))
                    body.addSubview(accessoryScroll)
                    alert.accessoryView = body
                } else {
                    alert.accessoryView = accessoryScroll
                }
            }
        } else {
            scroll.frame.size.height = min(textHeight, bodyHeight)
        }
        alert.layout()
        scroll.contentView.scroll(to: .zero)
    }

    private static func makeAccessoryScroll(_ accessory: NSView, maxWidth: CGFloat, maxHeight: CGFloat,
                                            naturalWindowWidth: CGFloat, alert: NSAlert) -> NSScrollView {
        let probe = NSView(frame: NSRect(x: 0, y: 0, width: naturalWindowWidth, height: 1))
        alert.accessoryView = probe
        alert.layout()
        let chrome = alert.window.frame.size
        let horizontalOverflow = max(0, chrome.width - naturalWindowWidth)
        let contentWidth = max(1, probe.frame.width - horizontalOverflow)
        let availableHeight = max(1, maxHeight - chrome.height + 1)
        return wrapInScroll(accessory, width: contentWidth, height: min(accessory.frame.height, availableHeight))
    }

    private static func wrapInScroll(_ view: NSView, width: CGFloat, height: CGFloat) -> NSScrollView {
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = view.frame.width > width
        scroll.autohidesScrollers = true
        if view.isFlipped {
            view.setFrameOrigin(.zero)
            scroll.documentView = view
        } else {
            let document = AlertDocument(frame: NSRect(origin: .zero, size: view.frame.size))
            view.setFrameOrigin(.zero)
            document.addSubview(view)
            scroll.documentView = document
        }
        scroll.contentView.scroll(to: .zero)
        return scroll
    }

    /// Uses `NSTextView.scrollableTextView()` so `NSTextView` is the direct
    /// document view and stays on TextKit 2's viewport-only layout path.
    private static func makeTextScroll(width: CGFloat) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.frame = NSRect(x: 0, y: 0, width: max(1, width), height: 1)
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        if let text = scroll.documentView as? NSTextView {
            text.isEditable = false
            text.isSelectable = true
            text.drawsBackground = false
            text.isAutomaticSpellingCorrectionEnabled = false
            text.isContinuousSpellCheckingEnabled = false
            text.isGrammarCheckingEnabled = false
            text.isAutomaticLinkDetectionEnabled = false
            text.textContainerInset = NSSize(width: 0, height: 2)
            text.textContainer?.lineFragmentPadding = 0
            text.textContainer?.widthTracksTextView = true
        }
        return scroll
    }

    /// Populates the text view without touching `layoutManager` (which would
    /// force a TextKit 1 fallback and full eager layout).
    private static func layoutText(in scroll: NSScrollView, title: String, detail: String, width: CGFloat) -> CGFloat {
        guard let text = scroll.documentView as? NSTextView else { return 0 }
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
        text.frame.size.width = width
        text.textContainer?.containerSize = NSSize(width: width, height: .greatestFiniteMagnitude)
        text.textStorage?.setAttributedString(content)
        guard content.length > 0 else { return 0 }
        let rect = content.boundingRect(
            with: NSSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        return ceil(rect.height) + 2 * text.textContainerInset.height
    }

    private final class AlertDocument: NSView {
        override var isFlipped: Bool { true }
    }
}
