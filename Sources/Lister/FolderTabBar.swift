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

    override init(frame: NSRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 30).isActive = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = false
        scroll.hasVerticalScroller = false
        scroll.verticalScrollElasticity = .none
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 3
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

    func update(urls: [URL], selected: Int, source: Bool, side: String) {
        addButton.setAccessibilityLabel("New tab in \(side) pane")
        for child in stack.arrangedSubviews {
            stack.removeArrangedSubview(child)
            child.removeFromSuperview()
        }
        for (index, url) in urls.enumerated() {
            let name = url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent
            let button = NSButton(title: name, target: self, action: #selector(selectTab(_:)))
            button.tag = index
            button.bezelStyle = .recessed
            button.setButtonType(.toggle)
            button.state = index == selected ? .on : .off
            button.font = .systemFont(ofSize: 11, weight: index == selected ? .semibold : .regular)
            button.contentTintColor = index == selected && source ? .controlAccentColor : .labelColor
            button.lineBreakMode = .byTruncatingMiddle
            button.toolTip = url.path
            button.setAccessibilityLabel("\(side.capitalized) tab \(index + 1): \(name)")
            button.translatesAutoresizingMaskIntoConstraints = false
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: 60).isActive = true
            button.widthAnchor.constraint(lessThanOrEqualToConstant: 170).isActive = true
            let close = Symbol.button("xmark", accessibility: "Close \(side) tab \(index + 1)", target: self, action: #selector(closeTab(_:)))
            close.tag = index
            close.isEnabled = urls.count > 1
            close.toolTip = "Close Tab"
            let group = NSStackView(views: [button, close])
            group.orientation = .horizontal
            group.spacing = 0
            stack.addArrangedSubview(group)
        }
        layoutSubtreeIfNeeded()
        if stack.arrangedSubviews.indices.contains(selected) {
            stack.scrollToVisible(stack.arrangedSubviews[selected].frame)
        }
    }

    @objc private func selectTab(_ sender: NSButton) { onSelect?(sender.tag) }
    @objc private func closeTab(_ sender: NSButton) { onClose?(sender.tag) }
    @objc private func newTab() { onNew?() }
}
