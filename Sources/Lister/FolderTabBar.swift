import AppKit

/// Each file display has its own strip. Overflow scrolls without shrinking
/// folder names to nothing, and the new-tab button remains reachable.
final class FolderTabBar: NSView {
    private let scroll = NSScrollView()
    private let stack = NSStackView()
    private let addButton = Symbol.button("plus", accessibility: "New Tab", target: nil, action: nil)
    var onSelect: ((Int) -> Void)?
    var onClose: ((Int) -> Void)?
    var onNew: (() -> Void)?
    var onLock: ((Int, PaneView.TabLock) -> Void)?
    var onDuplicate: ((Int) -> Void)?
    private var locks: [PaneView.TabLock] = []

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
        let document = NSView()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)
        scroll.documentView = document
        addButton.target = self
        addButton.action = #selector(newTab)
        addButton.toolTip = "New Tab"
        addSubview(scroll)
        addSubview(addButton)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            scroll.trailingAnchor.constraint(equalTo: addButton.leadingAnchor, constant: -4),
            addButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            addButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            document.heightAnchor.constraint(equalTo: scroll.contentView.heightAnchor),
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            stack.centerYAnchor.constraint(equalTo: document.centerYAnchor),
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
    }

    func update(urls: [URL], selected: Int, source: Bool, side: String, canCloseLast: Bool = false,
                locks: [PaneView.TabLock] = []) {
        self.locks = locks
        addButton.setAccessibilityLabel("New tab in \(side) pane")
        for child in stack.arrangedSubviews {
            stack.removeArrangedSubview(child)
            child.removeFromSuperview()
        }
        for (index, url) in urls.enumerated() {
            let name = url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent
            let button = NSButton(title: name, target: self, action: #selector(selectTab(_:)))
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
                                      selected: index == selected, source: source)
            let menu = NSMenu()
            func entry(_ title: String, _ action: Selector, tag: Int = index) -> NSMenuItem {
                let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
                item.target = self
                item.tag = tag
                return item
            }
            menu.autoenablesItems = false
            menu.addItem(entry("New Tab", #selector(newTab)))
            menu.addItem(entry("Duplicate Tab", #selector(duplicateTab(_:))))
            menu.addItem(.separator())
            let lockMenu = NSMenu()
            for lock in PaneView.TabLock.allCases {
                let item = entry(lock.title, #selector(lockTab(_:)), tag: index * 4 + lock.rawValue)
                item.state = mode == lock ? .on : .off
                lockMenu.addItem(item)
            }
            let lockItem = NSMenuItem(title: "Lock Tab", action: nil, keyEquivalent: "")
            lockItem.submenu = lockMenu
            menu.addItem(lockItem)
            menu.addItem(.separator())
            let closeItem = entry("Close Tab", #selector(closeMenuTab(_:)))
            closeItem.isEnabled = close.isEnabled
            menu.addItem(closeItem)
            MenuIcons.apply(to: menu)
            group.menu = menu
            button.menu = menu
            close.menu = menu
            stack.addArrangedSubview(group)
        }
        layoutSubtreeIfNeeded()
        if stack.arrangedSubviews.indices.contains(selected) {
            stack.scrollToVisible(stack.arrangedSubviews[selected].frame)
        }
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

/// A macOS tab is one surface with an inset leading close control. The close
/// control appears on hover; it is not another toolbar button beside the tab.
private final class FolderTabItem: NSView {
    private let titleButton: NSButton
    private let closeButton: NSButton
    private let selected: Bool
    private let source: Bool
    private var tracking: NSTrackingArea?

    init(titleButton: NSButton, closeButton: NSButton, selected: Bool, source: Bool) {
        self.titleButton = titleButton
        self.closeButton = closeButton
        self.selected = selected
        self.source = source
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 5
        addSubview(titleButton)
        addSubview(closeButton)
        closeButton.alphaValue = 0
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

    override var intrinsicContentSize: NSSize {
        NSSize(width: min(220, max(110, titleButton.intrinsicContentSize.width + 50)), height: 24)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = selected ? NSColor.controlColor.cgColor : NSColor.clear.cgColor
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
