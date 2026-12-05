import AppKit
import ListerCore
import QuickLookThumbnailing
import UniformTypeIdentifiers

/// Shared icon resolution.
///
/// Uses the real system icon (`NSWorkspace`) so folders, apps, bundles and
/// documents look exactly like they do in Finder. Results are cached because
/// icon lookup is comparatively expensive and listings can be huge.
enum FileIconProvider {
    /// Cancellable handle returned by `thumbnail(for:size:completion:)`.
    final class ThumbnailToken {
        fileprivate let key: String
        fileprivate let id: Int
        fileprivate var cancelled = false

        fileprivate init(key: String, id: Int) {
            self.key = key
            self.id = id
        }

        func cancel() {
            guard !cancelled else { return }
            cancelled = true
            FileIconProvider.cancelThumbnail(key: key, id: id)
        }
    }

    private static let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 4096
        return c
    }()

    static func icon(for item: FileItem, size: CGFloat) -> NSImage? {
        // The destination may not exist yet. Never cache its placeholder icon
        // under that path, or the generic icon can outlive the copy.
        if let ghost = JobQueue.shared.ghost(for: item.url) {
            let image = remoteIcon(for: item) ?? (NSWorkspace.shared.icon(forFile: ghost.source.path).copy() as? NSImage)
            image?.size = NSSize(width: size, height: size)
            return image
        }
        let key = "\(PathUtil.identity(item.url))|\(Int(size))" as NSString
        if let cached = cache.object(forKey: key) { return cached }

        let image = remoteIcon(for: item) ?? typeIcon(for: item) ?? NSWorkspace.shared.icon(forFile: item.url.path)
        image.size = NSSize(width: size, height: size)
        cache.setObject(image, forKey: key)
        return image
    }

    /// Forgets every icon, so the next lookup asks the system again. A lookup
    /// that raced an app install or a type registration can leave a generic
    /// icon in the cache for good otherwise.
    static func resetCaches() {
        cache.removeAllObjects()
        typeCache.removeAllObjects()
        thumbnails.removeAllObjects()
        negativeThumbnails.removeAll()
        OpenWithApps.resetCache()
    }

    /// Icons can change without any file changing: an app is installed, a
    /// volume appears. Those moments are when a stale icon is most likely.
    static func resetCachesOnSystemChanges() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didMountNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { _ in resetCaches() }
        }
    }

    /// Items on a server have no local path to ask for an icon, so they get
    /// the icon of their type: a folder, or what the extension says.
    private static func remoteIcon(for item: FileItem) -> NSImage? {
        guard !item.url.isFileURL else { return nil }
        let type = item.isDirectory ? UTType.folder : (item.contentType.flatMap(UTType.init) ?? .data)
        return NSWorkspace.shared.icon(for: type).copy() as? NSImage
    }

    /// Plain files share one icon per content type, so a folder of mp3s costs
    /// one lookup instead of one per file. Folders, apps, packages, aliases and
    /// files with `dyn.` types still resolve per path.
    private static let typeCache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 512
        return c
    }()

    private static func typeIcon(for item: FileItem) -> NSImage? {
        guard !item.isDirectory, !item.isPackage, !item.isApplication, !item.isAlias, !item.isSymlink,
              let identifier = item.contentType, !identifier.hasPrefix("dyn."), let type = UTType(identifier)
        else { return nil }
        let key = identifier as NSString
        if let cached = typeCache.object(forKey: key) { return cached.copy() as? NSImage }
        let image = NSWorkspace.shared.icon(for: type)
        typeCache.setObject(image, forKey: key)
        return image.copy() as? NSImage
    }

    static func icon(for url: URL, size: CGFloat) -> NSImage? {
        let key = "\(url.path)|\(Int(size))" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        image.size = NSSize(width: size, height: size)
        cache.setObject(image, forKey: key)
        return image
    }

    static func genericFolder(size: CGFloat) -> NSImage? {
        Symbol.image("folder", size: size)
    }

    /// Whether a Details or List row may show a picture of the file. Folders
    /// keep their icon, and nothing is read from a server or a network volume
    /// just to draw a 16 pt row.
    static func wantsRowThumbnail(_ item: FileItem) -> Bool {
        guard item.url.isFileURL, !item.isDirectory, !item.isPackage else { return false }
        return !isOnNetworkVolume(item.url.deletingLastPathComponent())
    }

    /// Looked up once per folder: a listing's files share one volume.
    private static var networkFolders: [String: Bool] = [:]

    private static func isOnNetworkVolume(_ folder: URL) -> Bool {
        if let known = networkFolders[folder.path] { return known }
        let local = (try? folder.resourceValues(forKeys: [.volumeIsLocalKey]))?.volumeIsLocal
        let network = local == false
        if networkFolders.count > 500 { networkFolders.removeAll() }
        networkFolders[folder.path] = network
        return network
    }

    private static let thumbnails: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.totalCostLimit = 96 * 1024 * 1024 // 96 MB of decoded bitmap cost
        c.countLimit = 2048
        return c
    }()
    private static var negativeThumbnails: Set<String> = []
    private static var nextThumbnailID = 0
    private static var inFlightThumbnails: [String: (request: QLThumbnailGenerator.Request, waiters: [(id: Int, completion: (NSImage?) -> Void)])] = [:]

    private static func cancelThumbnail(key: String, id: Int) {
        guard var entry = inFlightThumbnails[key] else { return }
        entry.waiters.removeAll { $0.id == id }
        if entry.waiters.isEmpty {
            QLThumbnailGenerator.shared.cancel(entry.request)
            inFlightThumbnails.removeValue(forKey: key)
        } else {
            inFlightThumbnails[key] = entry
        }
    }

    /// A picture of the file's contents (a photo, a video frame, a PDF page),
    /// as Finder shows in its previews. Calls back on the main thread, with
    /// `nil` when the file has none, so the caller keeps its type icon.
    @discardableResult
    static func thumbnail(for url: URL, size: CGFloat, completion: @escaping (NSImage?) -> Void) -> ThumbnailToken? {
        let keyString = "\(url.path)|\(Int(size))"
        let key = keyString as NSString
        if let cached = thumbnails.object(forKey: key) {
            completion(cached)
            return nil
        }
        if negativeThumbnails.contains(keyString) {
            completion(nil)
            return nil
        }
        nextThumbnailID += 1
        let id = nextThumbnailID
        let token = ThumbnailToken(key: keyString, id: id)
        if var existing = inFlightThumbnails[keyString] {
            existing.waiters.append((id, completion))
            inFlightThumbnails[keyString] = existing
            return token
        }
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: size, height: size),
                                                   scale: scale, representationTypes: .thumbnail)
        inFlightThumbnails[keyString] = (request, [(id, completion)])
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { representation, _ in
            // Quick Look picks its reader from the extension, so a mislabelled
            // file (a WebP named .jpeg) gets nothing; ImageIO sniffs the bytes.
            let image = representation?.nsImage ?? imageIOThumbnail(for: url, size: size, scale: scale)
            DispatchQueue.main.async {
                if let image {
                    let pixels = Int(image.size.width * scale) * Int(image.size.height * scale)
                    thumbnails.setObject(image, forKey: key, cost: max(pixels * 4, 1024))
                } else {
                    if negativeThumbnails.count >= 4096 { negativeThumbnails.removeAll(keepingCapacity: true) }
                    negativeThumbnails.insert(keyString)
                }
                let waiters = inFlightThumbnails.removeValue(forKey: keyString)?.waiters ?? []
                for waiter in waiters {
                    waiter.completion(image)
                }
            }
        }
        return token
    }

    private static func imageIOThumbnail(for url: URL, size: CGFloat, scale: CGFloat) -> NSImage? {
        guard let type = (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType,
              type.conforms(to: .image),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(size * scale),
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        // Points, so the backing pixels stay sharp on Retina.
        return NSImage(cgImage: cgImage, size: NSSize(width: CGFloat(cgImage.width) / scale,
                                                       height: CGFloat(cgImage.height) / scale))
    }
}

// MARK: - List mode

/// Compact, single-column list (Opus's "List" mode): one icon, one name.
final class FileListView: NSView, NSTableViewDataSource, NSTableViewDelegate, PaneActivating, TableContextMenuProvider {
    let tableView = ActivatingTableView()
    private let scroll = NSScrollView()

    var onPaneActivate: (() -> Void)? {
        get { tableView.onPaneActivate }
        set { tableView.onPaneActivate = newValue }
    }

    var baseURL: URL = PathUtil.normalize(URL(fileURLWithPath: NSHomeDirectory()))
    private var items: [FileItem] = []

    var onOpen: ((FileItem) -> Void)?
    var onContextAction: ((PaneAction, FileItem) -> Void)?
    var showsCheckboxes = false
    var checkedURLs: Set<URL> = []
    var onToggleCheck: ((FileItem) -> Void)?
    var previewURLs: Set<URL> = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        build()
    }

    required init?(coder: NSCoder) { super.init(coder: coder); build() }

    private func build() {
        translatesAutoresizingMaskIntoConstraints = false
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        column.title = "Name"
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.rowHeight = Zoom.size(18)
        tableView.dataSource = self
        tableView.delegate = self
        tableView.allowsMultipleSelection = true
        tableView.usesAlternatingRowBackgroundColors = false
        tableView.backgroundColor = .clear
        tableView.style = .plain
        tableView.target = self
        tableView.doubleAction = #selector(doubleClicked)
        tableView.registerForDraggedTypes([.fileURL])

        scroll.documentView = tableView
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    func update(items: [FileItem], baseURL: URL) {
        self.items = items
        self.baseURL = baseURL
        tableView.reloadData()
    }

    /// Rows show a picture of the file in place of its icon.
    var showsThumbnails = false

    func refreshAppearance() {
        let selection = tableView.selectedRowIndexes
        tableView.rowHeight = Zoom.size(18)
        tableView.reloadData()
        tableView.selectRowIndexes(selection, byExtendingSelection: false)
    }

    func refreshCutDisplay() {
        tableView.enumerateAvailableRowViews { rowView, _ in
            for case let cell as FileNameCell in rowView.subviews { cell.applyCutDimming() }
        }
    }

    func refreshGhostDisplay() {
        tableView.enumerateAvailableRowViews { rowView, _ in
            for case let cell as FileNameCell in rowView.subviews { cell.applyGhost() }
        }
    }

    func refreshCheckboxDisplay(for urls: Set<URL>? = nil) {
        tableView.enumerateAvailableRowViews { [weak self] rowView, row in
            guard let self, row < self.items.count else { return }
            let item = self.items[row]
            if let urls, !urls.contains(item.url) { return }
            guard let cell = rowView.view(atColumn: 0) as? FileNameCell else { return }
            cell.setCheckbox(visible: self.showsCheckboxes, checked: self.checkedURLs.contains(item.url)) { [weak self] in
                self?.onToggleCheck?(item)
            }
        }
    }

    var selectedItems: [FileItem] {
        tableView.selectedRowIndexes.compactMap { $0 < items.count ? items[$0] : nil }
    }

    var selectionCount: Int { tableView.selectedRowIndexes.count }
    var allItems: [FileItem] { items }
    func selectAll() { tableView.selectAll(nil) }

    @discardableResult
    func beginRename(at index: Int, commit: @escaping (String) -> Void, cancel: @escaping () -> Void) -> Bool {
        guard index >= 0, index < items.count else { return false }
        tableView.scrollRowToVisible(index)
        tableView.layoutSubtreeIfNeeded()
        guard let cell = tableView.view(atColumn: 0, row: index, makeIfNecessary: true) as? FileNameCell else { return false }
        cell.beginRename(commit: commit, cancel: cancel)
        tableView.scrollToVisible(tableView.rect(ofRow: index))
        DispatchQueue.main.async { [weak self] in
            guard let self, index < self.tableView.numberOfRows else { return }
            self.tableView.scrollToVisible(self.tableView.rect(ofRow: index))
        }
        return true
    }
    func scrollAnchor() -> ScrollAnchor? {
        tableView.scrollAnchor { $0 < self.items.count ? self.items[$0].url : nil }
    }

    func restore(_ anchor: ScrollAnchor) {
        guard let row = items.firstIndex(where: { $0.url.standardizedFileURL.path == anchor.path }) else { return }
        tableView.restore(anchor, row: row)
    }

    func selectRows(_ indexes: IndexSet) {
        tableView.selectRowIndexes(indexes, byExtendingSelection: false)
        if let first = indexes.first { tableView.scrollRowToVisible(first) }
    }
    func focusTable() { window?.makeFirstResponder(tableView) }

    func item(at row: Int) -> FileItem? { row < items.count ? items[row] : nil }

    @objc private func doubleClicked() {
        let row = tableView.clickedRow
        guard row >= 0, row < items.count else { return }
        onOpen?(items[row])
    }

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    func tableViewSelectionDidChange(_ notification: Notification) {
        NotificationCenter.default.post(name: .paneSelectionChanged, object: self)
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard row < items.count else { return nil }
        return FileDropTarget.writer(for: items[row].url)
    }


    func dropLocation(named name: String) -> FileDropLocation? {
        guard let index = items.firstIndex(where: { $0.name == name }) else { return nil }
        let rect = tableView.rect(ofRow: index)
        return dropLocation(at: tableView.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil))
    }

    func pasteboardWriter(named name: String) -> NSPasteboardWriting? {
        guard let index = items.firstIndex(where: { $0.name == name }) else { return nil }
        return tableView(tableView, pasteboardWriterForRow: index)
    }

    func dropLocation(at point: NSPoint) -> FileDropLocation {
        let row = tableView.row(at: tableView.convert(point, from: nil))
        if items.indices.contains(row), items[row].isBrowsable {
            return FileDropLocation(url: items[row].url, rect: tableView.rect(ofRow: row),
                                    springLoads: true, highlight: .row)
        }
        return FileDropLocation(url: baseURL, rect: tableView.visibleRect)
    }

    func tableView(_ tableView: NSTableView, menuFor event: NSEvent) -> NSMenu? {
        let row = tableView.row(at: tableView.convert(event.locationInWindow, from: nil))
        if row >= 0, !tableView.selectedRowIndexes.contains(row) {
            tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        if row < 0 { tableView.deselectAll(nil) }
        return ContextMenuBuilder.build(hasSelection: tableView.selectedRowIndexes.count > 0,
                                        items: selectedItems, folder: baseURL) { [weak self] action in
            guard let self else { return }
            let item = row >= 0 && row < self.items.count ? self.items[row] : nil
            if action == .newFolder || action == .paste || action == .selectAll || action == .refresh {
                self.onContextAction?(action, FileItem(url: self.baseURL, values: URLResourceValues()))
            } else {
                self.onContextAction?(action, item ?? FileItem(url: self.baseURL, values: URLResourceValues()))
            }
        }
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let identifier = NSUserInterfaceItemIdentifier("listRow")
        let view = (tableView.makeView(withIdentifier: identifier, owner: self) as? TintedTableRowView)
            ?? TintedTableRowView()
        view.identifier = identifier
        view.index = row
        if row < items.count {
            view.isPreviewed = previewURLs.contains(items[row].url)
            view.labelBackground = LabelRendering.background(for: items[row])
        } else {
            view.isPreviewed = false
            view.labelBackground = nil
        }
        return view
    }

    func setPreview(_ urls: Set<URL>) {
        previewURLs = urls
        tableView.enumerateAvailableRowViews { [weak self] rowView, row in
            guard let self, let view = rowView as? TintedTableRowView, row < self.items.count else { return }
            view.isPreviewed = urls.contains(self.items[row].url)
        }
    }

    func scrollToRows(_ rows: IndexSet) {
        if let first = rows.first { tableView.scrollRowToVisible(first) }
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row < items.count else { return nil }
        let identifier = NSUserInterfaceItemIdentifier("listCell")
        let cell: FileNameCell
        if let reused = tableView.makeView(withIdentifier: identifier, owner: self) as? FileNameCell {
            cell = reused
        } else {
            cell = FileNameCell(identifier: identifier)
        }
        let item = items[row]
        cell.configure(item: item, thumbnails: showsThumbnails)
        cell.setCheckbox(visible: showsCheckboxes, checked: checkedURLs.contains(item.url)) { [weak self] in
            self?.onToggleCheck?(item)
        }
        return cell
    }
}

// MARK: - Icons mode

/// Grid of large icons. Double-click opens, arrow keys move, Return opens —
/// Finder's icon view, which is what most Mac users expect from a file manager.
final class FileIconsView: NSView, NSCollectionViewDataSource, NSCollectionViewDelegate, PaneActivating, CollectionContextMenuProvider {
    let collectionView = ActivatingCollectionView()
    private let scroll = NSScrollView()

    var onPaneActivate: (() -> Void)? {
        get { collectionView.onPaneActivate }
        set { collectionView.onPaneActivate = newValue }
    }

    var baseURL: URL = PathUtil.normalize(URL(fileURLWithPath: NSHomeDirectory()))
    private var items: [FileItem] = []

    var onOpen: ((FileItem) -> Void)?
    var onContextAction: ((PaneAction, FileItem) -> Void)?
    var showsCheckboxes = false
    var checkedURLs: Set<URL> = []
    var onToggleCheck: ((FileItem) -> Void)?
    private var previewURLs: Set<URL> = []

    /// Thumbnails mode: large pictures sized by `Preferences.thumbnailSize`.
    var showsThumbnails = false {
        didSet { if showsThumbnails != oldValue { refreshAppearance() } }
    }
    private var pinch: CGFloat = 0
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        build()
    }

    required init?(coder: NSCoder) { super.init(coder: coder); build() }

    func setPreview(_ urls: Set<URL>) {
        previewURLs = urls
        for case let view as IconItem in collectionView.visibleItems() {
            guard let indexPath = collectionView.indexPath(for: view),
                  indexPath.item < items.count else { continue }
            view.setPreviewed(urls.contains(items[indexPath.item].url))
        }
    }

    func scrollToRows(_ rows: IndexSet) {
        if let first = rows.first {
            collectionView.scrollToItems(at: [IndexPath(item: first, section: 0)],
                                         scrollPosition: .nearestHorizontalEdge)
        }
    }

    private func build() {
        translatesAutoresizingMaskIntoConstraints = false

        let layout = NSCollectionViewFlowLayout()
        layout.itemSize = itemSize
        layout.minimumInteritemSpacing = 8
        layout.minimumLineSpacing = 12
        layout.sectionInset = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)

        collectionView.collectionViewLayout = layout
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.isSelectable = true
        collectionView.allowsMultipleSelection = true
        collectionView.backgroundColors = [.clear]
        collectionView.register(IconItem.self, forItemWithIdentifier: IconItem.identifier)

        scroll.documentView = collectionView
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    func update(items: [FileItem], baseURL: URL) {
        self.items = items
        self.baseURL = baseURL
        collectionView.reloadData()
    }

    /// The picture size in thumbnails mode, `nil` for ordinary icons.
    var thumbnailSize: CGFloat? { showsThumbnails ? CGFloat(Preferences.shared.thumbnailSize) : nil }

    private var itemSize: NSSize {
        guard let side = thumbnailSize else { return NSSize(width: Zoom.size(108), height: Zoom.size(92)) }
        return NSSize(width: side + 20, height: side + 14 + Zoom.size(30))
    }

    func refreshAppearance() {
        let selection = collectionView.selectionIndexPaths
        (collectionView.collectionViewLayout as? NSCollectionViewFlowLayout)?.itemSize = itemSize
        collectionView.reloadData()
        collectionView.selectionIndexPaths = selection
    }

    /// Pinching resizes thumbnails a step at a time.
    override func magnify(with event: NSEvent) {
        guard showsThumbnails else { return super.magnify(with: event) }
        if event.phase == .began { pinch = 0 }
        pinch += event.magnification
        guard abs(pinch) >= 0.2 else { return }
        let current = Preferences.shared.thumbnailSize
        ThumbnailZoom.set(pinch > 0 ? ThumbnailSize.larger(than: current) : ThumbnailSize.smaller(than: current))
        pinch = 0
    }

    func refreshCutDisplay() {
        for case let cell as IconItem in collectionView.visibleItems() { cell.applyCutDimming() }
    }

    func refreshCheckboxDisplay(for urls: Set<URL>? = nil) {
        for case let cell as IconItem in collectionView.visibleItems() {
            guard let indexPath = collectionView.indexPath(for: cell),
                  indexPath.item < items.count else { continue }
            let item = items[indexPath.item]
            if let urls, !urls.contains(item.url) { continue }
            cell.setCheckbox(visible: showsCheckboxes, checked: checkedURLs.contains(item.url)) { [weak self] in
                self?.onToggleCheck?(item)
            }
        }
    }

    var selectedItems: [FileItem] {
        collectionView.selectionIndexPaths.compactMap { $0.item < items.count ? items[$0.item] : nil }
    }

    var selectionCount: Int { collectionView.selectionIndexPaths.count }
    var allItems: [FileItem] { items }

    func selectAll() {
        collectionView.selectItems(at: Set((0..<items.count).map { IndexPath(item: $0, section: 0) }),
                                   scrollPosition: [])
    }

    func scrollAnchor() -> ScrollAnchor? {
        guard let clip = collectionView.enclosingScrollView?.contentView else { return nil }
        let visible = collectionView.indexPathsForVisibleItems().map(\.item).filter { $0 < items.count }.sorted()
        let selected = collectionView.selectionIndexPaths.map(\.item).sorted().first { visible.contains($0) }
        guard let index = selected ?? visible.first,
              let frame = collectionView.collectionViewLayout?.layoutAttributesForItem(at: IndexPath(item: index, section: 0))?.frame
        else { return nil }
        return ScrollAnchor(path: items[index].url.standardizedFileURL.path, offset: frame.minY - clip.bounds.minY)
    }

    func restore(_ anchor: ScrollAnchor) {
        guard let scroll = collectionView.enclosingScrollView,
              let index = items.firstIndex(where: { $0.url.standardizedFileURL.path == anchor.path }) else { return }
        collectionView.layoutSubtreeIfNeeded()
        guard let frame = collectionView.collectionViewLayout?.layoutAttributesForItem(at: IndexPath(item: index, section: 0))?.frame
        else { return }
        scroll.scrollDocument(toY: frame.minY - anchor.offset)
    }

    func selectRows(_ indexes: IndexSet) {
        collectionView.selectionIndexPaths = Set(indexes.map { IndexPath(item: $0, section: 0) })
        if let first = indexes.first {
            collectionView.scrollToItems(at: [IndexPath(item: first, section: 0)], scrollPosition: .nearestHorizontalEdge)
        }
    }

    func focusCollection() {
        window?.makeFirstResponder(collectionView)
    }

    @discardableResult
    func beginRename(at index: Int, commit: @escaping (String) -> Void, cancel: @escaping () -> Void) -> Bool {
        guard index >= 0, index < items.count else { return false }
        let path = IndexPath(item: index, section: 0)
        collectionView.scrollToItems(at: [path], scrollPosition: .nearestHorizontalEdge)
        collectionView.layoutSubtreeIfNeeded()
        guard let cell = collectionView.item(at: path) as? IconItem else { return false }
        cell.beginRename(name: items[index].name, isDirectory: items[index].isDirectory, commit: commit, cancel: cancel)
        return true
    }

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        items.count
    }

    func dropLocation(at point: NSPoint) -> FileDropLocation {
        let local = collectionView.convert(point, from: nil)
        if let path = collectionView.indexPathForItem(at: local), items.indices.contains(path.item),
           items[path.item].isBrowsable,
           let rect = collectionView.collectionViewLayout?.layoutAttributesForItem(at: path)?.frame {
            return FileDropLocation(url: items[path.item].url, rect: rect,
                                    springLoads: true, highlight: .row)
        }
        return FileDropLocation(url: baseURL, rect: collectionView.visibleRect)
    }

    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let cell = collectionView.makeItem(withIdentifier: IconItem.identifier, for: indexPath) as! IconItem
        if indexPath.item < items.count {
            let item = items[indexPath.item]
            cell.configure(item: item, thumbnailSize: thumbnailSize)
            cell.setCheckbox(visible: showsCheckboxes, checked: checkedURLs.contains(item.url)) { [weak self] in
                self?.onToggleCheck?(item)
            }
            cell.setPreviewed(previewURLs.contains(item.url))
            cell.onActivate = { [weak self] in
                self?.onPaneActivate?()
                self?.onOpen?(item)
            }
            cell.onContextAction = { [weak self] action in
                self?.onPaneActivate?()
                self?.onContextAction?(action, item)
            }
        }
        return cell
    }

    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
        onPaneActivate?()
        NotificationCenter.default.post(name: .paneSelectionChanged, object: self)
    }

    func collectionView(_ collectionView: NSCollectionView, didDeselectItemsAt indexPaths: Set<IndexPath>) {
        NotificationCenter.default.post(name: .paneSelectionChanged, object: self)
    }

    func collectionView(_ collectionView: NSCollectionView,
                        draggingSession session: NSDraggingSession,
                        willBeginAt screenPoint: NSPoint,
                        forItemsAt indexPaths: Set<IndexPath>) {
        session.draggingFormation = .stack
    }

    func collectionView(_ collectionView: NSCollectionView,
                        pasteboardWriterForItemAt indexPath: IndexPath) -> NSPasteboardWriting? {
        guard indexPath.item < items.count else { return nil }
        return FileDropTarget.writer(for: items[indexPath.item].url)
    }

    func dropLocation(named name: String) -> FileDropLocation? {
        guard let index = items.firstIndex(where: { $0.name == name }),
              let rect = collectionView.collectionViewLayout?
                .layoutAttributesForItem(at: IndexPath(item: index, section: 0))?.frame else { return nil }
        return dropLocation(at: collectionView.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil))
    }

    func pasteboardWriter(named name: String) -> NSPasteboardWriting? {
        guard let index = items.firstIndex(where: { $0.name == name }) else { return nil }
        return collectionView(collectionView, pasteboardWriterForItemAt: IndexPath(item: index, section: 0))
    }

    func collectionView(_ collectionView: NSCollectionView, menuFor event: NSEvent) -> NSMenu? {
        let point = collectionView.convert(event.locationInWindow, from: nil)
        let indexPath = collectionView.indexPathForItem(at: point)
        if let indexPath, !collectionView.selectionIndexPaths.contains(indexPath) {
            collectionView.deselectAll(nil)
            collectionView.selectItems(at: [indexPath], scrollPosition: [])
        }
        if indexPath == nil { collectionView.deselectAll(nil) }
        let target: FileItem? = indexPath.flatMap { $0.item < items.count ? items[$0.item] : nil }
        return ContextMenuBuilder.build(hasSelection: !collectionView.selectionIndexPaths.isEmpty,
                                        items: selectedItems, folder: baseURL) { [weak self] action in
            guard let self else { return }
            if action == .newFolder || action == .paste || action == .selectAll || action == .refresh {
                self.onContextAction?(action, FileItem(url: self.baseURL, values: URLResourceValues()))
            } else {
                self.onContextAction?(action, target ?? FileItem(url: self.baseURL, values: URLResourceValues()))
            }
        }
    }
}

/// A single icon-view cell: big icon, two-line centred label.
final class IconItem: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("IconItem")

    private let icon = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private let selectionBackground = NSView()
    private let previewEdge = NSView()
    private let checkButton = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private lazy var iconWidth = icon.widthAnchor.constraint(equalToConstant: 52)
    private lazy var iconHeight = icon.heightAnchor.constraint(equalToConstant: 52)

    var onActivate: (() -> Void)?
    var onContextAction: ((PaneAction) -> Void)?
    private var onToggleCheck: (() -> Void)?

    override func loadView() {
        view = NSView()
        view.wantsLayer = true

        selectionBackground.wantsLayer = true
        selectionBackground.layer?.cornerRadius = 6
        selectionBackground.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(selectionBackground)

        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.imageScaling = .scaleProportionallyUpOrDown
        view.addSubview(icon)
        imageView = icon

        label.translatesAutoresizingMaskIntoConstraints = false
        label.alignment = .center
        label.font = .systemFont(ofSize: 11)
        label.maximumNumberOfLines = 2
        label.lineBreakMode = .byTruncatingMiddle
        label.cell?.wraps = true
        view.addSubview(label)
        textField = label

        checkButton.controlSize = .small
        checkButton.target = self
        checkButton.action = #selector(checkClicked)
        checkButton.translatesAutoresizingMaskIntoConstraints = false
        checkButton.isHidden = true
        view.addSubview(checkButton)

        previewEdge.wantsLayer = true
        previewEdge.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        previewEdge.translatesAutoresizingMaskIntoConstraints = false
        previewEdge.isHidden = true
        view.addSubview(previewEdge)

        NSLayoutConstraint.activate([
            previewEdge.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 1),
            previewEdge.topAnchor.constraint(equalTo: view.topAnchor, constant: 2),
            previewEdge.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -2),
            previewEdge.widthAnchor.constraint(equalToConstant: 5),

            checkButton.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 5),
            checkButton.topAnchor.constraint(equalTo: view.topAnchor, constant: 5),
            checkButton.widthAnchor.constraint(equalToConstant: 14),
            checkButton.heightAnchor.constraint(equalToConstant: 14),

            icon.topAnchor.constraint(equalTo: view.topAnchor, constant: 6),
            icon.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            iconWidth,
            iconHeight,

            label.topAnchor.constraint(equalTo: icon.bottomAnchor, constant: 4),
            label.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 2),
            label.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -2),

            selectionBackground.topAnchor.constraint(equalTo: view.topAnchor, constant: 2),
            selectionBackground.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -2),
            selectionBackground.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 2),
            selectionBackground.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -2),
        ])
    }

    @objc private func checkClicked(_ sender: NSButton) {
        onToggleCheck?()
    }

    func setCheckbox(visible: Bool, checked: Bool, toggle: (() -> Void)?) {
        onToggleCheck = toggle
        checkButton.isHidden = !visible
        checkButton.state = checked ? .on : .off
    }

    func setPreviewed(_ previewed: Bool) {
        previewEdge.isHidden = !previewed
    }

    /// Test access: the checkbox state drawn on this icon.
    var checkboxVisibleForTesting: Bool { !checkButton.isHidden }
    var checkboxCheckedForTesting: Bool { checkButton.state == .on }
    var previewedForTesting: Bool { !previewEdge.isHidden }
    var iconSideForTesting: CGFloat { iconWidth.constant }

    override var isSelected: Bool {
        didSet { updateSelectionAppearance() }
    }

    private func updateSelectionAppearance() {
        let background = labelBackground ?? .clear
        selectionBackground.layer?.backgroundColor = isSelected
            ? NSColor.selectedContentBackgroundColor.withAlphaComponent(0.35).cgColor
            : background.cgColor
        label.textColor = isSelected ? .labelColor
            : LabelRendering.textColor(for: labelStyle, default: isHiddenItem ? .tertiaryLabelColor : .secondaryLabelColor)
    }

    private var labelStyle: LabelStyle?
    private var labelBackground: NSColor?
    private var isHiddenItem = false
    private var thumbnailToken: FileIconProvider.ThumbnailToken?

    override func prepareForReuse() {
        super.prepareForReuse()
        thumbnailToken?.cancel()
        thumbnailToken = nil
    }

    func configure(item: FileItem, thumbnailSize: CGFloat? = nil) {
        thumbnailToken?.cancel()
        thumbnailToken = nil
        label.stringValue = item.name
        labelStyle = LabelRendering.style(for: item)
        labelBackground = LabelRendering.background(for: labelStyle)
        isHiddenItem = item.isHidden
        label.font = LabelRendering.font(Zoom.font(ofSize: 11), style: labelStyle)
        let side = thumbnailSize ?? Zoom.size(52)
        if iconWidth.constant != side { iconWidth.constant = side }
        if iconHeight.constant != side { iconHeight.constant = side }
        icon.alphaValue = item.isHidden ? 0.5 : 1.0
        icon.image = FileIconProvider.icon(for: item, size: side)
        shownURL = item.url
        if !item.isDirectory && item.url.isFileURL {
            // Icons ask for twice their size so a small picture stays sharp;
            // thumbnails are already large.
            thumbnailToken = FileIconProvider.thumbnail(for: item.url, size: thumbnailSize ?? Zoom.size(104)) { [weak self] image in
                guard let self, let image, self.shownURL == item.url else { return }
                self.icon.image = image
            }
        }
        view.alphaValue = FileClipboard.isCut(item.url) || JobQueue.shared.ghostFraction(for: item.url) != nil ? 0.4 : 1.0
        view.toolTip = item.name
        updateSelectionAppearance()
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { onActivate?() }
        super.mouseDown(with: event)
    }

    private let renamer = InlineRenamer()
    private var shownURL: URL?

    /// Re-applies the cut dimming after the clipboard changed.
    func applyCutDimming() {
        guard let url = shownURL else { return }
        view.alphaValue = FileClipboard.isCut(url) || JobQueue.shared.ghostFraction(for: url) != nil ? 0.4 : 1.0
    }

    /// Edits the name in place.
    func beginRename(name: String, isDirectory: Bool, commit: @escaping (String) -> Void, cancel: @escaping () -> Void) {
        renamer.begin(on: label, name: name, isDirectory: isDirectory, commit: commit, cancel: cancel)
    }
}
