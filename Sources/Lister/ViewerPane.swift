import AppKit
import ListerCore
import Quartz
import QuickLookThumbnailing
import UniformTypeIdentifiers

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
    private let nameLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(labelWithString: "")
    private let infoStrip = NSStackView()
    private let separator = NSBox()
    /// Holds the placeholder and whichever preview is showing, under the strip.
    private let content = NSView()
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
    /// The strip above the preview, for the UI checks.
    var isShowingInfo: Bool { !infoStrip.isHidden }
    var infoName: String { nameLabel.stringValue }
    var infoDetails: String { detailLabel.stringValue }

    override func loadView() {
        nameLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        nameLabel.lineBreakMode = .byTruncatingMiddle
        detailLabel.font = .systemFont(ofSize: 11)
        detailLabel.textColor = .secondaryLabelColor
        detailLabel.lineBreakMode = .byTruncatingTail
        for label in [nameLabel, detailLabel] {
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        infoStrip.orientation = .vertical
        infoStrip.alignment = .leading
        infoStrip.spacing = 2
        infoStrip.edgeInsets = NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
        infoStrip.setViews([nameLabel, detailLabel], in: .top)
        infoStrip.isHidden = true
        separator.boxType = .separator
        separator.isHidden = true

        placeholder.textColor = .secondaryLabelColor
        placeholder.alignment = .center
        // The summary under "No preview available" can run to several lines.
        placeholder.maximumNumberOfLines = 0
        placeholder.lineBreakMode = .byWordWrapping
        placeholder.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(placeholder)
        NSLayoutConstraint.activate([
            placeholder.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -12),
            placeholder.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            placeholder.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            placeholder.leadingAnchor.constraint(greaterThanOrEqualTo: content.leadingAnchor, constant: 12),
        ])

        // A hidden arranged view takes no room, so the strip simply disappears.
        let root = NSStackView(views: [infoStrip, separator, content])
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 0
        content.setContentHuggingPriority(.defaultLow, for: .vertical)
        for row in [infoStrip, separator, content] {
            row.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
        }
        view = root
    }

    /// Arrowing through a list changes the selection faster than Quick Look can
    /// render, so a change waits a moment and only the last one is loaded.
    /// `info` is the selected file, summarised in the strip above the preview.
    func show(_ target: ViewerTarget, info: FileItem? = nil, immediately: Bool = false) {
        pending?.cancel()
        generation += 1
        let current = generation
        let apply = DispatchWorkItem { [weak self] in
            self?.showInfo(info, generation: current)
            self?.apply(target, generation: current)
        }
        pending = apply
        if immediately {
            apply.perform()
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: apply)
        }
    }

    /// Picks up changed Settings. The caller refreshes the pane afterwards, which
    /// re-reads the strip and the route; forgetting the file makes it reload.
    /// Returns false when no viewer setting changed, so the caller can skip it.
    func applyPreferences() -> Bool {
        let preferences = Preferences.shared
        let signature = [preferences.viewerTextSize, preferences.viewerShowInfo ? 1 : 0,
                         preferences.viewerPlainTextAsText ? 1 : 0]
        guard signature != appliedSettings else { return false }
        appliedSettings = signature
        textView?.font = Self.textFont
        previewedURL = nil
        return true
    }

    /// The viewer settings last applied, to tell a real change from a click
    /// elsewhere in Settings. Nil until the first call, which then counts as a change.
    private var appliedSettings: [Double]?

    private static var textFont: NSFont {
        .monospacedSystemFont(ofSize: CGFloat(Preferences.shared.viewerTextSize), weight: .regular)
    }

    private func showInfo(_ item: FileItem?, generation current: Int) {
        guard let item, Preferences.shared.viewerShowInfo else {
            infoStrip.isHidden = true
            separator.isHidden = true
            return
        }
        nameLabel.stringValue = item.name
        detailLabel.stringValue = FileInfoLine.details(for: item)
        infoStrip.isHidden = false
        separator.isHidden = false
        // Image sizes come from the file header, read off the main thread.
        guard UTType(filenameExtension: item.extensionName)?.conforms(to: .image) == true else { return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let source = CGImageSourceCreateWithURL(item.url as CFURL, nil),
                  let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = props[kCGImagePropertyPixelWidth] as? Int,
                  let height = props[kCGImagePropertyPixelHeight] as? Int else { return }
            DispatchQueue.main.async {
                guard let self, self.generation == current else { return }
                self.detailLabel.stringValue = FileInfoLine.details(for: item, pixels: (width, height))
            }
        }
    }

    private func apply(_ target: ViewerTarget, generation current: Int) {
        switch target {
        case .message(let text):
            previewedURL = nil
            placeholder.stringValue = text
            showOnly(.placeholder)
        case .quickLook(let url):
            load(url, sniffText: false, generation: current)
        case .textOrQuickLook(let url):
            load(url, sniffText: true, generation: current)
        }
    }

    /// The read happens off the main thread; what the bytes are decides the view.
    private func load(_ url: URL, sniffText: Bool, generation current: Int) {
        guard url != previewedURL else { return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            // A database is recognised by its header, whatever its type says.
            let loaded = Self.loadSchema(url) ?? (sniffText ? Self.loadText(url) : nil)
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

    /// A SQLite file's schema, or nil for any other file.
    private static func loadSchema(_ url: URL) -> (text: String, truncated: Bool)? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        let head = try? handle.read(upToCount: SQLiteSignature.header.count)
        try? handle.close()
        guard let head, SQLiteSignature.matches(prefix: head),
              let schema = SQLiteSchema.text(of: url) else { return nil }
        return schema.count > textLimit ? (String(schema.prefix(textLimit)), true) : (schema, false)
    }

    /// The start of the file as text, or nil when it is binary or unreadable.
    private static func loadText(_ url: URL) -> (text: String, truncated: Bool)? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        // Sniff the first 8 KB before reading more, so a large video that gets
        // here by its extension costs one small read.
        guard var data = try? handle.read(upToCount: TextSniffer.prefixLength),
              TextSniffer.isText(prefix: data) else { return nil }
        if data.count == TextSniffer.prefixLength,
           let rest = try? handle.read(upToCount: textLimit + 1 - data.count) {
            data.append(rest)
        }
        let truncated = data.count > textLimit
        if truncated { data = data.prefix(textLimit) }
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
        // An unsupported file already says so; don't flash its icon again.
        guard url != previewedURL || placeholder.isHidden else { return }
        previewedURL = url
        let preview = ensurePreviewView()
        showOnly(.quickLook)
        preview.previewItem = url as NSURL
        checkPreviewable(url)
    }

    /// Quick Look draws a generic icon for a type it has no renderer for (MKV,
    /// for one). Asking for a real thumbnail finds that out; it errors when
    /// there is none. The preview shows meanwhile, so normal files don't wait.
    private func checkPreviewable(_ url: URL) {
        let current = generation
        let request = QLThumbnailGenerator.Request(
            fileAt: url, size: CGSize(width: 128, height: 128), scale: 1,
            representationTypes: .thumbnail)
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [weak self] _, error in
            guard error != nil else { return }
            DispatchQueue.main.async {
                guard let self, self.generation == current else { return }
                self.showUnsupported(url)
            }
        }
    }

    private static let unsupportedMessage = "No preview available for this type"

    /// Says there is no preview, then adds what `ffprobe` or `file` can tell.
    private func showUnsupported(_ url: URL) {
        previewedURL = url
        placeholder.stringValue = Self.unsupportedMessage
        showOnly(.placeholder)
        let current = generation
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let lines = FileSummary.lines(for: url)
            guard !lines.isEmpty else { return }
            DispatchQueue.main.async {
                guard let self, self.generation == current else { return }
                self.placeholder.stringValue = ([Self.unsupportedMessage, ""] + lines).joined(separator: "\n")
            }
        }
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
        text.font = Self.textFont
        // Touching `layoutManager` switches the view to TextKit 1. TextKit 2
        // resolves attributes for a whole paragraph on every visual line it
        // draws, so one 1 MB line (minified JSON) hung the app for a minute.
        _ = text.layoutManager
        text.textContainerInset = NSSize(width: 8, height: 8)
        scroll.hasVerticalScroller = true
        pin(scroll)
        textScroll = scroll
        return scroll
    }

    private func pin(_ child: NSView) {
        child.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(child)
        NSLayoutConstraint.activate([
            child.topAnchor.constraint(equalTo: content.topAnchor),
            child.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            child.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            child.trailingAnchor.constraint(equalTo: content.trailingAnchor),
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
        infoStrip.isHidden = true
        separator.isHidden = true
    }
}
