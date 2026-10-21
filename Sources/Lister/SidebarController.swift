import AppKit
import ListerCore

/// Left-hand places sidebar: favourites, standard folders and mounted volumes.
///
/// Implemented as an `NSOutlineView` with three top-level groups so the user can
/// collapse "Volumes" independently, and so the hierarchy matches Finder's.
final class SidebarController: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate {
    private let outline = NSOutlineView()
    private let scroll = NSScrollView()
    private var sections: [SidebarSection] = []

    /// Invoked when the user picks a location.
    var onSelect: ((URL) -> Void)?

    override func loadView() {
        let container = ActivatingView()
        container.translatesAutoresizingMaskIntoConstraints = false
        // The sidebar must resist being stretched by the split view; without
        // this it takes half the window and never gives the space back.
        container.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        container.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        // A real column (with `.autoresizingMask`) is required or no cell views
        // are ever requested. A *zero* initial width keeps the outline view's
        // intrinsic width small so it cannot force the sidebar divider open.
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("main"))
        column.resizingMask = .autoresizingMask
        column.width = 0
        column.minWidth = 0
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        outline.headerView = nil
        outline.rowSizeStyle = .default
        outline.floatsGroupRows = false
        outline.indentationPerLevel = 12
        outline.selectionHighlightStyle = .regular
        outline.allowsEmptySelection = true
        outline.allowsMultipleSelection = false
        outline.dataSource = self
        outline.delegate = self
        outline.autoresizingMask = [.width, .height]
        outline.style = .sourceList
        outline.columnAutoresizingStyle = .uniformColumnAutoresizingStyle

        scroll.documentView = outline
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true
        scroll.translatesAutoresizingMaskIntoConstraints = false

        container.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: container.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        ])

        self.view = container
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        reload()
    }

    func reload() {
        sections = SidebarModel.sections()
        outline.reloadData()
        for section in sections { outline.expandItem(section) }

        if ProcessInfo.processInfo.environment["LISTER_DIAGNOSTICS"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [self] in
                var report = "[lister] sidebar rows=\(outline.numberOfRows) " +
                    "cols=\(outline.tableColumns.count) " +
                    "outlineFrame=\(outline.frame) " +
                    "scroll=\(scroll.frame) " +
                    "container=\(view.frame) " +
                    "sections=\(sections.count)"
                if let column = outline.tableColumns.first {
                    report += " columnWidth=\(column.width)"
                }
                for row in 0..<min(outline.numberOfRows, 5) {
                    if let cell = outline.view(atColumn: 0, row: row, makeIfNecessary: false) {
                        report += " | row\(row)=\(type(of: cell)) frame=\(cell.frame)"
                    } else {
                        report += " | row\(row)=nil"
                    }
                }
                NSLog("%@", report)
                FileHandle.standardError.write(Data((report + "\n").utf8))
            }
        }
    }

    /// Highlights the row matching `url` so the sidebar tracks pane navigation.
    func select(url: URL) {
        let target = url.standardizedFileURL
        for (sectionIndex, section) in sections.enumerated() {
            for (entryIndex, entry) in section.entries.enumerated() {
                guard entry.url.standardizedFileURL == target else { continue }
                let item: Any = section.entries.count >= 0 ? entry : entry
                let row = outline.row(forItem: item)
                if row >= 0 {
                    outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                } else {
                    _ = (sectionIndex, entryIndex)
                }
                return
            }
        }
        outline.deselectAll(nil)
    }

    // MARK: - Data source

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        guard let item else { return sections.count }
        if let section = item as? SidebarSection { return section.entries.count }
        return 0
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        guard let item else { return sections[index] }
        return (item as! SidebarSection).entries[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        item is SidebarSection
    }

    // MARK: - Delegate

    func outlineView(_ outlineView: NSOutlineView, isGroupItem item: Any) -> Bool {
        item is SidebarSection
    }

    func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
        !(item is SidebarSection)
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        if let section = item as? SidebarSection {
            let cell = NSTableCellView()
            let label = NSTextField(labelWithString: section.title.uppercased())
            label.font = .systemFont(ofSize: 11, weight: .semibold)
            label.textColor = .secondaryLabelColor
            label.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(label)
            cell.textField = label
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            return cell
        }

        guard let entry = item as? SidebarEntry else { return nil }
        let identifier = NSUserInterfaceItemIdentifier("entry")
        let cell: NSTableCellView
        if let reused = outlineView.makeView(withIdentifier: identifier, owner: self) as? NSTableCellView {
            cell = reused
        } else {
            cell = NSTableCellView()
            cell.identifier = identifier

            let image = NSImageView()
            image.translatesAutoresizingMaskIntoConstraints = false
            image.imageScaling = .scaleProportionallyDown
            cell.addSubview(image)
            cell.imageView = image

            let label = NSTextField(labelWithString: "")
            label.translatesAutoresizingMaskIntoConstraints = false
            label.lineBreakMode = .byTruncatingMiddle
            cell.addSubview(label)
            cell.textField = label

            NSLayoutConstraint.activate([
                image.leadingAnchor.constraint(equalTo: cell.leadingAnchor),
                image.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                image.widthAnchor.constraint(equalToConstant: 16),
                image.heightAnchor.constraint(equalToConstant: 16),

                label.leadingAnchor.constraint(equalTo: image.trailingAnchor, constant: 6),
                label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
                label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
        }

        cell.textField?.stringValue = entry.title
        cell.imageView?.image = Symbol.image(entry.symbolName, size: 13)
        cell.imageView?.contentTintColor = .controlAccentColor
        return cell
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        let row = outline.selectedRow
        guard row >= 0, let entry = outline.item(atRow: row) as? SidebarEntry else { return }
        onSelect?(entry.url)
    }
}
