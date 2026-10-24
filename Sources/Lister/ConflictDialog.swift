import AppKit
import ListerCore
import Quartz
import QuickLookThumbnailing

/// Opus's Confirm File Replace dialog: shown once per clashing item of a copy
/// or move, with the existing and incoming items side by side so the choice
/// can be made on what actually differs.
final class ConflictDialog: NSObject, NSWindowDelegate, NSTextFieldDelegate {
    struct Answer {
        var choice: ConflictChoice
        /// Use the same policy for the rest of the operation's conflicts.
        var applyToAll: Bool
    }

    private let conflict: FileConflict
    private let isMove: Bool
    private let remaining: Int
    private let nameField = NSTextField()
    private let applyAllCheck = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private var replaceButton: NSButton!
    private var keepBothButton: NSButton!
    private var panel: NSPanel?
    private var answer: Answer?
    private var existingPreview: NSView?
    private var incomingPreview: NSView?

    /// `remaining` counts the conflicts after this one.
    init(conflict: FileConflict, isMove: Bool, remaining: Int) {
        self.conflict = conflict
        self.isMove = isMove
        self.remaining = remaining
        super.init()
    }

    /// Returns nil when the whole operation is cancelled. Self-test runs
    /// answer automatically: yes keeps both, no cancels.
    func run() -> Answer? {
        if let automatic = Interaction.automaticAnswer {
            return automatic ? Answer(choice: ConflictChoice(policy: .keepBoth), applyToAll: true) : nil
        }
        let panel = makeWindow()
        panel.makeFirstResponder(nameField)
        NSApp.runModal(for: panel)
        if QLPreviewPanel.sharedPreviewPanelExists(), QLPreviewPanel.shared().isVisible {
            QLPreviewPanel.shared().orderOut(nil)
        }
        panel.orderOut(nil)
        return answer
    }

    // MARK: - Layout

    private struct Info {
        let size: Int64?
        let modified: Date?
        let isFolder: Bool
        let kind: String?

        init(_ url: URL) {
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey,
                                                           .isDirectoryKey, .localizedTypeDescriptionKey])
            isFolder = values?.isDirectory == true
            size = isFolder ? nil : values?.fileSize.map(Int64.init)
            modified = values?.contentModificationDate
            kind = values?.localizedTypeDescription
        }
    }

    func makeWindow() -> NSPanel {
        if let panel { return panel }
        let existing = Info(conflict.existing)
        let incoming = Info(conflict.source)
        let name = conflict.existing.lastPathComponent

        let title = NSTextField(wrappingLabelWithString:
            "“\(name)” already exists in “\(conflict.existing.deletingLastPathComponent().lastPathComponent)”")
        title.font = .boldSystemFont(ofSize: 14)
        let subtitle = NSTextField(wrappingLabelWithString: isMove
            ? "Choose what to do with the item being moved."
            : "Choose what to do with the item being copied.")
        subtitle.textColor = .secondaryLabelColor

        let grid = comparisonGrid(existing: existing, incoming: incoming)

        let nameLabel = NSTextField(labelWithString: "Name:")
        nameField.stringValue = conflict.source.lastPathComponent
        nameField.delegate = self
        nameField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        nameField.toolTip = "Edit the name to copy the incoming item under a new name"
        let nameRow = NSStackView(views: [nameLabel, nameField])
        nameRow.spacing = 8

        applyAllCheck.title = "Do the same for the remaining \(remaining) conflict\(remaining == 1 ? "" : "s")"
        applyAllCheck.isHidden = remaining == 0

        let cancel = button("Cancel", #selector(cancel))
        cancel.keyEquivalent = "\u{1b}"
        cancel.toolTip = "Stop the whole operation"
        let skip = button("Skip", #selector(skip))
        skip.toolTip = "Leave both items as they are"
        let renameOld = button("Rename Old", #selector(renameOld))
        renameOld.toolTip = "Give the existing item a free name and keep the incoming one's"
        let keepNewer = button("Keep Newer", #selector(keepNewer))
        keepNewer.toolTip = "Replace only if the incoming item was modified more recently"
        keepBothButton = button("Keep Both", #selector(keepBoth))
        keepBothButton.toolTip = "Give the incoming item a free name"
        replaceButton = button("Replace", #selector(replace))
        replaceButton.toolTip = "Replace the existing item; it goes to the Trash"
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let buttons = NSStackView(views: [cancel, spacer, skip, renameOld, keepNewer, keepBothButton, replaceButton])
        buttons.spacing = 8

        let stack = NSStackView(views: [title, subtitle, grid, nameRow, applyAllCheck, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.setCustomSpacing(4, after: title)
        stack.setCustomSpacing(18, after: grid)
        stack.setCustomSpacing(20, after: applyAllCheck)
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false
        for view in [title, subtitle, grid, nameRow, buttons] {
            view.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -40).isActive = true
        }

        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 660, height: 400),
                            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        panel.title = isMove ? "Move" : "Copy"
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        let content = panel.contentView!
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            content.widthAnchor.constraint(equalToConstant: 660),
        ])
        updateDefaultButton(in: panel)
        panel.initialFirstResponder = nameField
        let previews = [existingPreview, incomingPreview].compactMap { $0 }
        FormKeyLoop.install(in: content, order: previews + [nameField, applyAllCheck, cancel, skip, renameOld,
                                                            keepNewer, keepBothButton, replaceButton])
        panel.layoutIfNeeded()
        panel.center()
        self.panel = panel
        return panel
    }

    private func button(_ title: String, _ action: Selector) -> NSButton {
        NSButton(title: title, target: self, action: action)
    }

    /// Existing and incoming side by side. Values that differ are bold, and the
    /// newer and larger item are marked, as in Opus.
    private func comparisonGrid(existing: Info, incoming: Info) -> NSView {
        let header = { (text: String) -> NSTextField in
            let label = NSTextField(labelWithString: text)
            label.font = .boldSystemFont(ofSize: NSFont.smallSystemFontSize)
            label.textColor = .secondaryLabelColor
            return label
        }
        let rowLabel = { (text: String) -> NSTextField in
            let label = NSTextField(labelWithString: text)
            label.textColor = .secondaryLabelColor
            label.alignment = .right
            return label
        }
        func value(_ text: String, bold: Bool, mark: String? = nil) -> NSView {
            let label = NSTextField(labelWithString: text)
            label.lineBreakMode = .byTruncatingMiddle
            label.font = bold ? .boldSystemFont(ofSize: NSFont.systemFontSize) : .systemFont(ofSize: NSFont.systemFontSize)
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            guard let mark else { return label }
            let badge = NSTextField(labelWithString: mark)
            badge.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold)
            badge.textColor = .controlAccentColor
            let row = NSStackView(views: [label, badge])
            row.spacing = 6
            return row
        }

        let sizeText = { (info: Info) -> String in
            if info.isFolder { return "Folder" }
            guard let size = info.size else { return "—" }
            let short = ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
            return size < 1000 ? short : short + " (\(size.formatted()) bytes)"
        }
        let dateFormatter = DateFormatter()
        dateFormatter.dateStyle = .medium
        dateFormatter.timeStyle = .medium
        let dateText = { (info: Info) -> String in info.modified.map(dateFormatter.string) ?? "—" }

        let sizesDiffer = existing.size != incoming.size
        let datesDiffer = existing.modified != incoming.modified
        let kindsDiffer = existing.kind != incoming.kind
        let markSizes = sizesDiffer && existing.size != nil && incoming.size != nil
        let existingLarger = (existing.size ?? 0) > (incoming.size ?? 0)
        let existingNewer = (existing.modified ?? .distantPast) > (incoming.modified ?? .distantPast)

        let grid = NSGridView(views: [
            [NSGridCell.emptyContentView, header("EXISTING"), header(isMove ? "BEING MOVED" : "BEING COPIED")],
            [NSGridCell.emptyContentView, thumbnail(for: conflict.existing), thumbnail(for: conflict.source)],
            [rowLabel("Location"),
             value(conflict.existing.deletingLastPathComponent().path, bold: false),
             value(conflict.source.deletingLastPathComponent().path, bold: false)],
            [rowLabel("Kind"),
             value(existing.kind ?? "—", bold: kindsDiffer),
             value(incoming.kind ?? "—", bold: kindsDiffer)],
            [rowLabel("Size"),
             value(sizeText(existing), bold: sizesDiffer, mark: markSizes && existingLarger ? "Larger" : nil),
             value(sizeText(incoming), bold: sizesDiffer, mark: markSizes && !existingLarger ? "Larger" : nil)],
            [rowLabel("Modified"),
             value(dateText(existing), bold: datesDiffer, mark: datesDiffer && existingNewer ? "Newer" : nil),
             value(dateText(incoming), bold: datesDiffer, mark: datesDiffer && !existingNewer ? "Newer" : nil)],
        ])
        grid.rowSpacing = 6
        grid.columnSpacing = 14
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 1).width = 260
        grid.column(at: 2).width = 260
        grid.row(at: 1).bottomPadding = 6
        if existing.size == incoming.size, existing.modified == incoming.modified, !existing.isFolder {
            let same = NSTextField(labelWithString: "Same size and modification date.")
            same.textColor = .secondaryLabelColor
            grid.addRow(with: [NSGridCell.emptyContentView, same])
            grid.mergeCells(inHorizontalRange: NSRange(location: 1, length: 2),
                            verticalRange: NSRange(location: grid.numberOfRows - 1, length: 1))
        }
        return grid
    }

    /// The file's icon at once, replaced by a Quick Look thumbnail when one
    /// can be made. Fills the column so images can actually be compared.
    /// Click it (or Tab to it) and press Space for Quick Look.
    private func thumbnail(for url: URL) -> NSView {
        let size = CGSize(width: 260, height: 220)
        let urls = [conflict.existing, conflict.source]
        let view = PreviewImageView(urls: urls, index: urls.firstIndex(of: url) ?? 0)
        view.image = NSWorkspace.shared.icon(forFile: url.path)
        if url == conflict.existing { existingPreview = view } else { incomingPreview = view }
        view.imageScaling = .scaleProportionallyUpOrDown
        view.imageAlignment = .alignCenter
        view.translatesAutoresizingMaskIntoConstraints = false
        view.widthAnchor.constraint(equalToConstant: size.width).isActive = true
        view.heightAnchor.constraint(equalToConstant: size.height).isActive = true
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let request = QLThumbnailGenerator.Request(fileAt: url, size: size,
                                                   scale: scale, representationTypes: .thumbnail)
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [weak view] thumbnail, _ in
            guard let image = thumbnail?.nsImage else { return }
            DispatchQueue.main.async { view?.image = image }
        }
        return view
    }

    // MARK: - Name editing

    private var typedName: String? {
        let name = nameField.stringValue.trimmingCharacters(in: .whitespaces)
        return name.isEmpty || name == conflict.source.lastPathComponent ? nil : name
    }

    func controlTextDidChange(_ obj: Notification) {
        if let panel { updateDefaultButton(in: panel) }
    }

    /// Opus turns Replace into Rename once the name is edited. Otherwise
    /// Return keeps both, so the default never overwrites anything.
    private func updateDefaultButton(in panel: NSPanel) {
        let renaming = typedName != nil
        replaceButton.title = renaming ? (isMove ? "Move as New Name" : "Copy as New Name") : "Replace"
        replaceButton.keyEquivalent = renaming ? "\r" : ""
        keepBothButton.keyEquivalent = renaming ? "" : "\r"
        applyAllCheck.isEnabled = !renaming
    }

    // MARK: - Actions

    private func finish(_ policy: ConflictPolicy) {
        answer = Answer(choice: ConflictChoice(policy: policy), applyToAll: applyAllCheck.state == .on)
        NSApp.stopModal()
    }

    @objc private func replace() {
        if let typedName {
            if typedName.contains("/") {
                NSSound.beep()
                return
            }
            answer = Answer(choice: ConflictChoice(policy: .stop, newName: typedName), applyToAll: false)
            NSApp.stopModal()
        } else {
            finish(.replace)
        }
    }

    @objc private func keepBoth() { finish(.keepBoth) }
    @objc private func renameOld() { finish(.renameOld) }
    @objc private func keepNewer() { finish(.keepNewer) }
    @objc private func skip() { finish(.skip) }

    @objc private func cancel() {
        answer = nil
        NSApp.stopModal()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if NSApp.modalWindow === sender { cancel() }
        return true
    }
}

/// A conflict dialog preview that can take focus, so Space opens Quick Look
/// on it. Both items are offered, so the arrow keys in Quick Look flip
/// between the existing and incoming file.
private final class PreviewImageView: NSImageView, QLPreviewPanelDataSource {
    private let urls: [URL]
    private let index: Int

    init(urls: [URL], index: Int) {
        self.urls = urls
        self.index = index
        super.init(frame: .zero)
        focusRingType = .exterior
        toolTip = "Click and press Space for Quick Look"
    }

    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override var canBecomeKeyView: Bool { true }
    override func becomeFirstResponder() -> Bool { needsDisplay = true; return true }
    override func resignFirstResponder() -> Bool { needsDisplay = true; return true }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill() }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        if event.clickCount == 2 { togglePreview() }
    }

    override func keyDown(with event: NSEvent) {
        if event.charactersIgnoringModifiers == " " { togglePreview() } else { super.keyDown(with: event) }
    }

    private func togglePreview() {
        guard let panel = QLPreviewPanel.shared() else { return }
        if panel.isVisible {
            panel.orderOut(nil)
        } else {
            // The dialog runs modally; the preview panel must still take events.
            panel.worksWhenModal = true
            panel.makeKeyAndOrderFront(nil)
            panel.currentPreviewItemIndex = index
        }
    }

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }

    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = self
        panel.reloadData()
        panel.currentPreviewItemIndex = index
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = nil
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { urls.count }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        urls[index] as NSURL
    }
}
