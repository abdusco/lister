import AppKit
import ListerCore

private final class FileInfoWindow: NSWindow {
    override func cancelOperation(_ sender: Any?) { performClose(sender) }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command,
           event.charactersIgnoringModifiers == "w" {
            performClose(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

/// A nonmodal inspector owned by Lister. No Apple events or Accessibility access.
/// Sizes describe selected files only; opening Info never walks folder contents.
final class FileInfoPanel: NSWindowController, NSTableViewDataSource, NSTableViewDelegate {
    private let heading = NSTextField(labelWithString: "")
    private let icon = NSImageView()
    private let summary = FormTextView()
    private let table = NSTableView()
    private var items: [FileItem] = []
    private(set) var urls: [URL] = []
    private(set) var summaryText = ""
    var changeAttributes: (([URL]) -> Void)?
    private var positioned = false
    private let frameName: String?

    init(frameName: String? = Interaction.automaticAnswer == nil ? "ListerGetInfo.v1" : nil) {
        self.frameName = frameName
        let window = FileInfoWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 660),
                                    styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                    backing: .buffered, defer: false)
        window.title = "Get Info"
        window.contentMinSize = NSSize(width: 560, height: 580)
        window.isReleasedWhenClosed = false
        super.init(window: window)
        buildContent()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func present(_ urls: [URL], relativeTo parent: NSWindow?) {
        guard !urls.isEmpty, let window else { return }
        self.urls = urls
        refresh()
        if !positioned {
            let screen = parent?.screen ?? NSScreen.main
            if let visible = screen?.visibleFrame {
                window.setFrameOrigin(NSPoint(x: visible.midX - window.frame.width / 2,
                                              y: visible.midY - window.frame.height / 2))
            } else { window.center() }
            if let frameName {
                window.setFrameUsingName(frameName)
                window.setFrameAutosaveName(frameName)
            }
            // A disconnected monitor must not strand the inspector off-screen.
            if !NSScreen.screens.contains(where: { $0.visibleFrame.intersects(window.frame) }) {
                window.center()
            }
            positioned = true
        }
        showWindow(nil)
        window.makeKeyAndOrderFront(nil)
    }

    func refresh() {
        items = urls.compactMap { url in
            var freshURL = url
            freshURL.removeAllCachedResourceValues()
            guard let values = try? freshURL.resourceValues(forKeys: Set(FileItem.resourceKeys)),
                  values.name != nil else { return nil }
            return FileItem(url: freshURL, values: values)
        }
        heading.stringValue = urls.count == 1 ? urls[0].lastPathComponent : "\(urls.count) selected items"
        window?.title = urls.count == 1 ? "Info: \(urls[0].lastPathComponent)" : "Info: \(urls.count) items"
        icon.image = urls.count == 1 ? NSWorkspace.shared.icon(forFile: urls[0].path) : NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)
        func common(_ values: [String]) -> String {
            let unique = Set(values)
            if unique.isEmpty { return "Unavailable" }
            return unique.count == 1 ? (unique.first!.isEmpty ? "None" : unique.first!) : "Multiple values"
        }
        let files = items.filter { !$0.isDirectory }
        let folders = items.count - files.count
        let bytes = files.reduce(Int64(0)) { $0 + $1.size }
        let size = "\(Format.bytes(bytes)) (\(bytes.formatted()) bytes)" + (folders > 0 ? " — folder contents not counted" : "")
        var rows: [(String, String)] = [
            ("Selection", "\(files.count) files, \(folders) folders"),
            ("Kind", common(items.map(\.kind))),
            ("Where", common(urls.map { $0.deletingLastPathComponent().path })),
            ("Size", size),
            ("Created", common(items.map { Format.date($0.created) })),
            ("Modified", common(items.map { Format.date($0.modified) })),
            ("Last opened", common(items.map { Format.date($0.accessed) })),
            ("Locked", common(items.map { AttributeEngine.isLocked($0.url) ? "Yes" : "No" })),
            ("Hidden", common(items.map { AttributeEngine.isHidden($0.url) ? "Yes" : "No" })),
            ("Tags", common(items.map { $0.tags.joined(separator: ", ") })),
            ("Comment", common(items.map { AttributeEngine.finderComment(of: $0.url) ?? "" })),
        ]
        if urls.count == 1 { rows.insert(("Path", urls[0].path), at: 3) }
        if items.count != urls.count { rows.append(("Unavailable", "\(urls.count - items.count) items could not be read. They may have moved or access may be denied.")) }
        summaryText = rows.map { "\($0.0): \($0.1)" }.joined(separator: "\n")
        let text = NSMutableAttributedString()
        for (label, value) in rows {
            text.append(NSAttributedString(string: "\(label): ", attributes: [.font: NSFont.boldSystemFont(ofSize: 12)]))
            text.append(NSAttributedString(string: "\(value)\n", attributes: [.font: NSFont.systemFont(ofSize: 12)]))
        }
        text.addAttribute(.foregroundColor, value: NSColor.labelColor, range: NSRange(location: 0, length: text.length))
        summary.textStorage?.setAttributedString(text)
        table.reloadData()
    }

    private func buildContent() {
        guard let content = window?.contentView else { return }
        heading.font = .boldSystemFont(ofSize: 17)
        heading.lineBreakMode = .byTruncatingMiddle
        icon.imageScaling = .scaleProportionallyUpOrDown
        let header = NSStackView(views: [icon, heading])
        header.spacing = 12
        icon.widthAnchor.constraint(equalToConstant: 40).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 40).isActive = true

        summary.isEditable = false
        summary.isSelectable = true
        summary.drawsBackground = false
        summary.isVerticallyResizable = true
        summary.isHorizontallyResizable = false
        summary.autoresizingMask = [.width]
        summary.textContainer?.widthTracksTextView = true
        summary.textContainerInset = NSSize(width: 4, height: 8)
        let details = NSScrollView()
        details.hasVerticalScroller = true
        details.drawsBackground = false
        details.documentView = summary

        for (id, title, width) in [("name", "Name", 180.0), ("kind", "Kind", 110.0),
                                    ("size", "Size", 80.0), ("path", "Path", 300.0)] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.title = title
            column.width = width
            table.addTableColumn(column)
        }
        table.delegate = self
        table.dataSource = self
        table.usesAlternatingRowBackgroundColors = true
        table.allowsMultipleSelection = true
        let listing = NSScrollView()
        listing.hasVerticalScroller = true
        listing.hasHorizontalScroller = true
        listing.documentView = table
        let label = NSTextField(labelWithString: "Selected items")
        label.font = .boldSystemFont(ofSize: 12)
        let copy = NSButton(title: "Copy Paths", target: self, action: #selector(copyPaths))
        let reveal = NSButton(title: "Reveal", target: self, action: #selector(reveal))
        let attributes = NSButton(title: "Change Attributes…", target: self, action: #selector(editAttributes))
        let close = NSButton(title: "Close", target: self, action: #selector(closeInfo))
        let buttons = NSStackView(views: [copy, reveal, attributes, NSView(), close])
        buttons.spacing = 8
        for view in [header, details, label, listing, buttons] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
            view.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20).isActive = true
            view.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20).isActive = true
        }
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
            details.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 10),
            details.heightAnchor.constraint(equalToConstant: 280),
            label.topAnchor.constraint(equalTo: details.bottomAnchor, constant: 10),
            listing.topAnchor.constraint(equalTo: label.bottomAnchor, constant: 6),
            listing.bottomAnchor.constraint(equalTo: buttons.topAnchor, constant: -16),
            buttons.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16),
        ])
        window?.autorecalculatesKeyViewLoop = false
        FormKeyLoop.install(in: content, order: [summary, table, copy, reveal, attributes, close])
    }

    func numberOfRows(in tableView: NSTableView) -> Int { urls.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard urls.indices.contains(row) else { return nil }
        let url = urls[row]
        let item = items.first { $0.url == url }
        let value: String
        switch tableColumn?.identifier.rawValue {
        case "kind": value = item?.kind ?? "Unavailable"
        case "size": value = item.map { $0.isDirectory ? "—" : Format.bytes($0.size) } ?? "—"
        case "path": value = url.path
        default: value = item?.name ?? url.lastPathComponent
        }
        let field = NSTextField(labelWithString: value)
        field.lineBreakMode = .byTruncatingMiddle
        field.toolTip = value
        return field
    }

    @objc private func copyPaths() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(urls.map(\.path).joined(separator: "\n"), forType: .string)
    }
    @objc private func reveal() { NSWorkspace.shared.activateFileViewerSelecting(urls) }
    @objc private func editAttributes() { changeAttributes?(urls) }
    @objc private func closeInfo() { close() }
}
