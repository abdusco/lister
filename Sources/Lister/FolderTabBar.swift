import AppKit
import ListerCore

/// Each file display has its own strip. Overflow scrolls without shrinking
/// folder names to nothing; the new-tab button sits just after the last tab.
final class FolderTabBar: NSView {
    /// The local drag type for a whole tab. Carrying an index on the pasteboard
    /// lets the destination ask the window to move the tab it names.
    static let tabDragType = NSPasteboard.PasteboardType("dev.abdus.app.lister.folder-tab")

    private let scroll = NSScrollView()
    private let stack = NSStackView()
    private let addButton = Symbol.button("plus", accessibility: "New Tab", target: nil, action: nil)
    var onSelect: ((Int) -> Void)?
    var onClose: ((Int) -> Void)?
    var onNew: (() -> Void)?
    var onLock: ((Int, PaneView.TabLock) -> Void)?
    var onDuplicate: ((Int) -> Void)?
    /// A tab was dropped on this strip. The parameters are the source index,
    /// the source strip, this strip, and the insertion index in this strip.
    var onMoveTab: ((Int, FolderTabBar, FolderTabBar, Int) -> Void)?
    /// Files were dropped on a tab. Parameters are the files, tab index, the
    /// tab's folder and the drag operation.
    var onDropFiles: (([URL], Int, URL, FileOperationKind) -> Void)?
    /// File URLs dropped between tabs open their folders as new tabs.
    var onDropFolders: (([URL]) -> Void)?
    private var locks: [PaneView.TabLock] = []
    private var tabURLs: [URL] = []
    private var selectedIndex = 0
    private var dropInsertionIndex: Int?
    private var dropTargetIndex: Int?
    private var springIndex: Int?
    private var springWork: DispatchWorkItem?

    private struct Shown: Equatable {
        let urls: [URL]
        let selected: Int
        let source: Bool
        let side: String
        let canCloseLast: Bool
        let locks: [PaneView.TabLock]
    }
    private var shown: Shown?

    override init(frame: NSRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        }
        heightAnchor.constraint(equalToConstant: 30).isActive = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = false
        scroll.hasVerticalScroller = false
        scroll.verticalScrollElasticity = .none
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        addButton.target = self
        addButton.action = #selector(newTab)
        addButton.toolTip = "New Tab"
        let document = NSView()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)
        // The new-tab button rides just after the last tab inside the scroll
        // document, so it follows the strip instead of being pinned to the
        // far right edge of the pane.
        document.addSubview(addButton)
        scroll.documentView = document
        registerForDraggedTypes([.fileURL, Self.tabDragType])
        addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            document.heightAnchor.constraint(equalTo: scroll.contentView.heightAnchor),
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            stack.centerYAnchor.constraint(equalTo: document.centerYAnchor),
            addButton.leadingAnchor.constraint(equalTo: stack.trailingAnchor, constant: 4),
            addButton.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            addButton.centerYAnchor.constraint(equalTo: document.centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        NSColor.separatorColor.setFill()
        NSRect(x: bounds.minX, y: bounds.maxY - 0.5, width: bounds.width, height: 0.5).fill()
        drawDropInsertion()
    }

    func update(urls: [URL], selected: Int, source: Bool, side: String, canCloseLast: Bool = false,
                locks: [PaneView.TabLock] = []) {
        let next = Shown(urls: urls, selected: selected, source: source, side: side,
                         canCloseLast: canCloseLast, locks: locks)
        if next == shown { return }
        shown = next
        self.locks = locks
        tabURLs = urls
        selectedIndex = selected
        addButton.setAccessibilityLabel("New tab in \(side) pane")
        if stack.arrangedSubviews.count == urls.count {
            for (index, url) in urls.enumerated() {
                guard let group = stack.arrangedSubviews[index] as? FolderTabItem else { continue }
                let name = url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent
                let mode = locks.indices.contains(index) ? locks[index] : .unlocked
                let canClose = mode == .unlocked && (urls.count > 1 || canCloseLast)
                group.update(name: name, path: url.path, mode: mode, index: index,
                             selected: index == selected, source: source, side: side,
                             canClose: canClose, dragEnabled: urls.count > 1)
            }
        } else {
            for child in stack.arrangedSubviews {
                stack.removeArrangedSubview(child)
                child.removeFromSuperview()
            }
            for (index, url) in urls.enumerated() {
                let name = url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent
                let button = FolderTabButton(title: name, target: self, action: #selector(selectTab(_:)))
                button.tag = index
                button.bezelStyle = .inline
                button.isBordered = false
                button.font = .systemFont(ofSize: 11)
                button.contentTintColor = .labelColor
                let mode = locks.indices.contains(index) ? locks[index] : .unlocked
                button.image = Symbol.image(mode == .unlocked ? "folder" : "lock.fill", size: 12)
                button.imagePosition = .imageLeading
                button.imageHugsTitle = true
                button.lineBreakMode = .byTruncatingMiddle
                button.toolTip = "\(url.path)\n\(mode.title)"
                button.setAccessibilityLabel("\(side.capitalized) tab \(index + 1): \(name)")
                button.translatesAutoresizingMaskIntoConstraints = false
                button.setAccessibilityValue(index == selected ? "selected" : "")
                let close = NSButton(image: Symbol.image("xmark", size: 9, weight: .semibold) ?? NSImage(),
                                     target: self, action: #selector(closeTab(_:)))
                close.translatesAutoresizingMaskIntoConstraints = false
                close.isBordered = false
                close.bezelStyle = .inline
                close.imageScaling = .scaleNone
                close.contentTintColor = .secondaryLabelColor
                close.setAccessibilityLabel("Close \(side) tab \(index + 1)")
                close.tag = index
                close.isEnabled = mode == .unlocked && (urls.count > 1 || canCloseLast)
                close.isHidden = mode != .unlocked
                close.toolTip = "Close Tab"
                let group = FolderTabItem(titleButton: button, closeButton: close,
                                          selected: index == selected, source: source,
                                          index: index, dragEnabled: urls.count > 1)
                group.sourceBar = self
                let menu = NSMenu()
                menu.autoenablesItems = false
                menu.delegate = self
                group.menu = menu
                button.menu = menu
                close.menu = menu
                stack.addArrangedSubview(group)
            }
        }
        applyDropAppearance()
        layoutSubtreeIfNeeded()
        if stack.arrangedSubviews.indices.contains(selected) {
            stack.scrollToVisible(stack.arrangedSubviews[selected].frame)
        }
    }

    // MARK: - Drops on tabs

    /// Test hook: the folders the strip currently shows.
    var urlsForTesting: [URL] { tabURLs }

    /// Test hook: a tab's frame in the strip's coordinates.
    func tabFrameForTesting(_ index: Int) -> NSRect? {
        guard stack.arrangedSubviews.indices.contains(index) else { return nil }
        let item = stack.arrangedSubviews[index]
        return convert(item.bounds, from: item)
    }

    private struct TabDrop {
        let index: Int
        let folder: URL?
        let operation: NSDragOperation
    }

    private func proposedDrop(_ sender: NSDraggingInfo) -> TabDrop? {
        guard let window else { return nil }
        let point = convert(sender.draggingLocation, from: nil)
        guard bounds.contains(point) else { return nil }

        if sender.draggingPasteboard.string(forType: Self.tabDragType) != nil {
            guard let source = sender.draggingSource as? NSView, source.window === window else { return nil }
            return TabDrop(index: insertionIndex(at: point), folder: nil, operation: .move)
        }

        let urls = FileDropTarget.urls(from: sender.draggingPasteboard)
        guard !urls.isEmpty else { return nil }
        guard let index = tabIndex(at: point), tabURLs.indices.contains(index) else {
            return TabDrop(index: tabURLs.count, folder: nil, operation: .copy)
        }
        let destination = tabURLs[index]
        // AppKit narrows a source's mask as modifiers change. Lister's own
        // views always support copy, move and link, as they do in the listing.
        let sourceView = sender.draggingSource as? NSView
        let isLocal = sourceView?.window?.windowController is MainWindowController
        let allowed = isLocal ? FileDragPolicy.supported : sender.draggingSourceOperationMask
        let operation = FileDragPolicy.operation(modifiers: NSEvent.modifierFlags, allowed: allowed,
                                                sameVolume: FileDragPolicy.sameVolume(urls, destination: destination))
        guard FileDragPolicy.accepts(urls, destination: destination, operation: operation) else { return nil }
        return TabDrop(index: index, folder: destination, operation: operation)
    }

    private func tabIndex(at point: NSPoint) -> Int? {
        for (index, item) in stack.arrangedSubviews.enumerated() {
            let frame = convert(item.bounds, from: item)
            if frame.contains(point) { return index }
        }
        return nil
    }

    /// Tabs are narrow, so a tab drag uses the nearer edge as its insertion
    /// point instead of requiring the pointer to land in the gap between two.
    private func insertionIndex(at point: NSPoint) -> Int {
        for (index, item) in stack.arrangedSubviews.enumerated() {
            let frame = convert(item.bounds, from: item)
            if point.x < frame.midX { return index }
        }
        return stack.arrangedSubviews.count
    }

    private func updateDrop(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let drop = proposedDrop(sender) else {
            clearDrop()
            return []
        }
        let insertion = drop.folder == nil ? drop.index : nil
        let target = drop.folder == nil ? nil : drop.index
        if insertion != dropInsertionIndex || target != dropTargetIndex {
            dropInsertionIndex = insertion
            dropTargetIndex = target
            applyDropAppearance()
        }
        scheduleSpringLoad(drop)
        return drop.operation
    }

    /// Hovering a tab with files springs to it after the same pause as a folder
    /// row. The selected tab is already on screen, so hovering it does nothing.
    private func scheduleSpringLoad(_ drop: TabDrop) {
        guard drop.folder != nil, drop.index != selectedIndex else {
            cancelSpringLoad()
            return
        }
        guard springIndex != drop.index else { return }
        cancelSpringLoad()
        springIndex = drop.index
        let work = DispatchWorkItem { [weak self] in
            guard let self, let index = self.springIndex else { return }
            self.springWork = nil
            self.springIndex = nil
            guard self.tabURLs.indices.contains(index), self.selectedIndex != index else { return }
            self.onSelect?(index)
        }
        springWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + FileDragPolicy.springLoadDelay, execute: work)
    }

    private func cancelSpringLoad() {
        springWork?.cancel()
        springWork = nil
        springIndex = nil
    }

    private func applyDropAppearance() {
        for (index, item) in stack.arrangedSubviews.enumerated() {
            (item as? FolderTabItem)?.isDropTarget = index == dropTargetIndex
        }
        needsDisplay = true
    }

    private func clearDrop() {
        cancelSpringLoad()
        guard dropInsertionIndex != nil || dropTargetIndex != nil else { return }
        dropInsertionIndex = nil
        dropTargetIndex = nil
        applyDropAppearance()
    }

    private func insertionX(_ index: Int) -> CGFloat {
        let items = stack.arrangedSubviews
        if items.indices.contains(index) {
            let frame = convert(items[index].bounds, from: items[index])
            return frame.minX - 1
        }
        if let last = items.last {
            let frame = convert(last.bounds, from: last)
            return frame.maxX + 1
        }
        return scroll.frame.minX + 2
    }

    private func drawDropInsertion() {
        guard let index = dropInsertionIndex else { return }
        let x = insertionX(index)
        guard x >= scroll.frame.minX - 1, x <= scroll.frame.maxX + 1 else { return }
        NSColor.controlAccentColor.setFill()
        NSRect(x: x - 1, y: 4, width: 2, height: bounds.height - 8).fill()
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { updateDrop(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { updateDrop(sender) }
    override func draggingExited(_ sender: NSDraggingInfo?) { clearDrop() }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        proposedDrop(sender) != nil
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let drop = proposedDrop(sender) else {
            clearDrop()
            return false
        }
        clearDrop()

        if let raw = sender.draggingPasteboard.string(forType: Self.tabDragType) {
            guard drop.folder == nil, let sourceIndex = Int(raw) else { return false }
            let sourceBar = (sender.draggingSource as? FolderTabItem)?.sourceBar
                ?? sender.draggingSource as? FolderTabBar
            guard let sourceBar else { return false }
            onMoveTab?(sourceIndex, sourceBar, self, drop.index)
            return true
        }

        let urls = FileDropTarget.urls(from: sender.draggingPasteboard)
        guard !urls.isEmpty else { return false }
        guard let folder = drop.folder else {
            onDropFolders?(urls)
            return true
        }
        onDropFiles?(urls, drop.index, folder, FileDragPolicy.kind(for: drop.operation))
        return true
    }

    @objc private func selectTab(_ sender: NSButton) {
        if NSApp.currentEvent?.modifierFlags.contains(.option) == true {
            let mode = locks.indices.contains(sender.tag) ? locks[sender.tag] : .unlocked
            onLock?(sender.tag, PaneView.TabLock(rawValue: (mode.rawValue + 1) % 4)!)
        } else { onSelect?(sender.tag) }
    }
    @objc private func lockTab(_ sender: NSMenuItem) {
        guard let mode = PaneView.TabLock(rawValue: sender.tag % 4) else { return }
        onLock?(sender.tag / 4, mode)
    }
    @objc private func duplicateTab(_ sender: NSMenuItem) { onDuplicate?(sender.tag) }
    @objc private func closeMenuTab(_ sender: NSMenuItem) { onClose?(sender.tag) }
    @objc private func closeTab(_ sender: NSButton) { onClose?(sender.tag) }
    @objc private func newTab() { onNew?() }
}

/// A tab title that starts a drag instead of running a mouse-tracking loop.
/// The stock button would swallow mouse-dragged events, leaving no way to pick
/// a tab up; a click on mouse-up still runs the button's action.
private final class FolderTabButton: NSButton {
    var onDrag: ((NSEvent) -> Void)?
    private var downEvent: NSEvent?
    private var isDragging = false

    override func mouseDown(with event: NSEvent) {
        downEvent = event
        isDragging = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let downEvent, !isDragging else { return }
        let dx = event.locationInWindow.x - downEvent.locationInWindow.x
        let dy = event.locationInWindow.y - downEvent.locationInWindow.y
        guard dx * dx + dy * dy >= 9 else { return }
        isDragging = true
        onDrag?(event)
    }

    override func mouseUp(with event: NSEvent) {
        let dragged = isDragging
        downEvent = nil
        isDragging = false
        guard !dragged, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        performClick(nil)
    }
}

/// A macOS tab is one surface with an inset leading close control. The close
/// control appears on hover; it is not another toolbar button beside the tab.
extension FolderTabBar: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard let tabIndex = stack.arrangedSubviews.firstIndex(where: { $0.menu === menu }) else { return }
        let mode = locks.indices.contains(tabIndex) ? locks[tabIndex] : .unlocked
        let canClose = mode == .unlocked && (tabURLs.count > 1 || (shown?.canCloseLast ?? false))
        func entry(_ title: String, _ action: Selector, tag: Int = tabIndex) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.tag = tag
            return item
        }
        menu.addItem(entry("New Tab", #selector(newTab)))
        menu.addItem(entry("Duplicate Tab", #selector(duplicateTab(_:))))
        menu.addItem(.separator())
        let lockMenu = NSMenu()
        for lock in PaneView.TabLock.allCases {
            let item = entry(lock.title, #selector(lockTab(_:)), tag: tabIndex * 4 + lock.rawValue)
            item.state = mode == lock ? .on : .off
            lockMenu.addItem(item)
        }
        let lockItem = NSMenuItem(title: "Lock Tab", action: nil, keyEquivalent: "")
        lockItem.submenu = lockMenu
        menu.addItem(lockItem)
        menu.addItem(.separator())
        let closeItem = entry("Close Tab", #selector(closeMenuTab(_:)))
        closeItem.isEnabled = canClose
        menu.addItem(closeItem)
        MenuIcons.apply(to: menu)
    }
}

private final class FolderTabItem: NSView {
    private let titleButton: FolderTabButton
    private let closeButton: NSButton
    private var selected: Bool
    private var source: Bool
    private(set) var index: Int
    private var dragEnabled: Bool
    weak var sourceBar: FolderTabBar?
    private var tracking: NSTrackingArea?
    var isDropTarget = false {
        didSet {
            guard isDropTarget != oldValue else { return }
            updateColors()
        }
    }

    func update(name: String, path: String, mode: PaneView.TabLock, index: Int,
                selected: Bool, source: Bool, side: String, canClose: Bool, dragEnabled: Bool) {
        self.index = index
        self.selected = selected
        self.source = source
        self.dragEnabled = dragEnabled
        if titleButton.title != name { titleButton.title = name }
        titleButton.tag = index
        titleButton.image = Symbol.image(mode == .unlocked ? "folder" : "lock.fill", size: 12)
        titleButton.toolTip = "\(path)\n\(mode.title)"
        titleButton.setAccessibilityLabel("\(side.capitalized) tab \(index + 1): \(name)")
        titleButton.setAccessibilityValue(selected ? "selected" : "")
        closeButton.tag = index
        closeButton.setAccessibilityLabel("Close \(side) tab \(index + 1)")
        closeButton.isEnabled = canClose
        closeButton.isHidden = mode != .unlocked
        updateColors()
    }

    init(titleButton: FolderTabButton, closeButton: NSButton, selected: Bool, source: Bool,
         index: Int, dragEnabled: Bool) {
        self.titleButton = titleButton
        self.closeButton = closeButton
        self.selected = selected
        self.source = source
        self.index = index
        self.dragEnabled = dragEnabled
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 5
        addSubview(titleButton)
        addSubview(closeButton)
        closeButton.alphaValue = 0
        titleButton.onDrag = { [weak self] event in self?.beginDrag(with: event) }
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 24),
            widthAnchor.constraint(greaterThanOrEqualToConstant: 110),
            widthAnchor.constraint(lessThanOrEqualToConstant: 220),
            titleButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 25),
            titleButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -25),
            titleButton.topAnchor.constraint(equalTo: topAnchor),
            titleButton.bottomAnchor.constraint(equalTo: bottomAnchor),
            closeButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 5),
            closeButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            closeButton.widthAnchor.constraint(equalToConstant: 16),
            closeButton.heightAnchor.constraint(equalToConstant: 16),
        ])
        updateColors()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func beginDrag(with event: NSEvent) {
        guard dragEnabled else { return }
        let pasteboardItem = NSPasteboardItem()
        pasteboardItem.setString(String(index), forType: FolderTabBar.tabDragType)
        let draggingItem = NSDraggingItem(pasteboardWriter: pasteboardItem)
        if let representation = bitmapImageRepForCachingDisplay(in: bounds) {
            cacheDisplay(in: bounds, to: representation)
            let image = NSImage(size: bounds.size)
            image.addRepresentation(representation)
            draggingItem.setDraggingFrame(bounds, contents: image)
        } else {
            draggingItem.setDraggingFrame(bounds, contents: nil)
        }
        beginDraggingSession(with: [draggingItem], event: event, source: self)
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: min(220, max(110, titleButton.intrinsicContentSize.width + 50)), height: 24)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let background: NSColor
            if isDropTarget {
                background = NSColor.controlAccentColor.withAlphaComponent(0.24)
            } else if selected {
                background = NSColor.controlColor
            } else {
                background = .clear
            }
            layer?.backgroundColor = background.cgColor
            titleButton.contentTintColor = selected && source ? .labelColor : .secondaryLabelColor
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
        if let window {
            let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            closeButton.alphaValue = bounds.contains(point) && closeButton.isEnabled ? 1 : 0
        }
    }

    override func mouseEntered(with event: NSEvent) {
        closeButton.alphaValue = closeButton.isEnabled ? 1 : 0
    }

    override func mouseExited(with event: NSEvent) { closeButton.alphaValue = 0 }

    override func mouseDown(with event: NSEvent) { titleButton.performClick(nil) }
}

extension FolderTabItem: NSDraggingSource {
    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? .move : []
    }
}
