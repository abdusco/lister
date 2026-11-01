import AppKit
import ListerCore
import Quartz

/// What the viewer pane should show.
enum ViewerTarget: Equatable {
    case message(String)
    /// A type Quick Look renders.
    case quickLook(URL)
    /// Source code or a file of unknown type: shown as text when its bytes are
    /// text, otherwise handed to Quick Look.
    case textOrQuickLook(URL)
}

/// The viewer pane: a panel to the right of the file displays that previews
/// the active pane's selected file, with Quick Look or as selectable text.
final class ViewerPaneController: NSViewController {

    /// Text longer than this is cut, so opening a log file stays instant.
    static let textLimit = 1 << 20

    private let placeholder = NSTextField(labelWithString: "No file selected")
    private var previewView: QLPreviewView?
    private var textScroll: NSScrollView?
    private var pending: DispatchWorkItem?
    /// Bumped on every request, so a slow read for an old selection is dropped.
    private var generation = 0

    /// The file shown, for the UI checks.
    private(set) var previewedURL: URL?
    /// The placeholder text while no file is shown, for the UI checks.
    var placeholderText: String { placeholder.stringValue }
    var isShowingPreview: Bool { previewView?.isHidden == false }
    var isShowingText: Bool { textScroll?.isHidden == false }
    var textView: NSTextView? { textScroll?.documentView as? NSTextView }

    override func loadView() {
        let root = NSView()
        placeholder.textColor = .secondaryLabelColor
        placeholder.alignment = .center
        placeholder.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(placeholder)
        NSLayoutConstraint.activate([
            placeholder.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            placeholder.centerYAnchor.constraint(equalTo: root.centerYAnchor),
            placeholder.leadingAnchor.constraint(greaterThanOrEqualTo: root.leadingAnchor, constant: 12),
        ])
        view = root
    }

    /// Arrowing through a list changes the selection faster than Quick Look can
    /// render, so a change waits a moment and only the last one is loaded.
    func show(_ target: ViewerTarget, immediately: Bool = false) {
        pending?.cancel()
        generation += 1
        let current = generation
        let apply = DispatchWorkItem { [weak self] in self?.apply(target, generation: current) }
        pending = apply
        if immediately {
            apply.perform()
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: apply)
        }
    }

    private func apply(_ target: ViewerTarget, generation current: Int) {
        switch target {
        case .message(let text):
            previewedURL = nil
            placeholder.stringValue = text
            showOnly(.placeholder)
        case .quickLook(let url):
            showQuickLook(url)
        case .textOrQuickLook(let url):
            guard url != previewedURL else { return }
            // The read happens off the main thread; the sniff decides what it is.
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let loaded = Self.loadText(url)
                DispatchQueue.main.async {
                    guard let self, self.generation == current else { return }
                    if let loaded {
                        self.showText(loaded.text, truncated: loaded.truncated, url: url)
                    } else {
                        self.showQuickLook(url)
                    }
                }
            }
        }
    }

    /// The start of the file as text, or nil when it is binary or unreadable.
    private static func loadText(_ url: URL) -> (text: String, truncated: Bool)? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard var data = try? handle.read(upToCount: textLimit + 1) else { return nil }
        let truncated = data.count > textLimit
        if truncated { data = data.prefix(textLimit) }
        guard TextSniffer.isText(prefix: data.prefix(TextSniffer.prefixLength)) else { return nil }
        // The prefix passed, so a bad byte further in is shown rather than refused.
        let text = TextSniffer.decode(prefix: data) ?? String(decoding: data, as: UTF8.self)
        return (text, truncated)
    }

    // MARK: Showing

    private enum Surface { case placeholder, quickLook, text }

    private func showOnly(_ surface: Surface) {
        placeholder.isHidden = surface != .placeholder
        previewView?.isHidden = surface != .quickLook
        textScroll?.isHidden = surface != .text
        if surface != .quickLook { previewView?.previewItem = nil }
        if surface != .text { textView?.string = "" }
    }

    private func showQuickLook(_ url: URL) {
        guard url != previewedURL || !isShowingPreview else { return }
        previewedURL = url
        let preview = ensurePreviewView()
        showOnly(.quickLook)
        preview.previewItem = url as NSURL
    }

    private func showText(_ text: String, truncated: Bool, url: URL) {
        previewedURL = url
        ensureTextView()
        showOnly(.text)
        var shown = text
        if truncated { shown += "\n\n— Showing the first \(Self.textLimit >> 20) MB —\n" }
        textView?.string = shown
        textView?.scrollToBeginningOfDocument(nil)
    }

    /// Quick Look's view is created on first use; it costs a render process.
    private func ensurePreviewView() -> QLPreviewView {
        if let previewView { return previewView }
        let preview = QLPreviewView(frame: view.bounds, style: .normal)!
        preview.autostarts = true
        pin(preview)
        previewView = preview
        return preview
    }

    @discardableResult
    private func ensureTextView() -> NSScrollView {
        if let textScroll { return textScroll }
        let scroll = NSTextView.scrollableTextView()
        guard let text = scroll.documentView as? NSTextView else { return scroll }
        // Read-only but selectable, so Cmd-A and copy work once it is clicked.
        text.isEditable = false
        text.isSelectable = true
        text.isRichText = false
        text.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        text.textContainerInset = NSSize(width: 8, height: 8)
        scroll.hasVerticalScroller = true
        pin(scroll)
        textScroll = scroll
        return scroll
    }

    private func pin(_ child: NSView) {
        child.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(child)
        NSLayoutConstraint.activate([
            child.topAnchor.constraint(equalTo: view.topAnchor),
            child.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            child.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            child.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
    }

    /// Releases the preview's render process and the text while the pane is hidden.
    func clear() {
        pending?.cancel()
        generation += 1
        previewedURL = nil
        previewView?.close()
        previewView?.removeFromSuperview()
        previewView = nil
        textScroll?.removeFromSuperview()
        textScroll = nil
        placeholder.isHidden = false
    }
}
