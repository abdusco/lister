import AppKit
import ListerCore

/// Breadcrumb path control. Navigation buttons live in the Lister toolbar.
///
/// This is Opus's "Path Bar" toolbar mode — always visible, click any segment to
/// jump, and the trailing empty area doubles as the place to drop a folder.
final class PathBar: ActivatingView {
    private let crumbStack = NSStackView()

    var onNavigate: ((URL) -> Void)?
    /// The `coll://` path being shown in place of a folder path, if any.
    private(set) var shownCollection: String?

    private var currentURL: URL = PathUtil.normalize(URL(fileURLWithPath: NSHomeDirectory()))

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        build()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        build()
    }

    private func build() {
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 30).isActive = true

        crumbStack.orientation = .horizontal
        crumbStack.alignment = .centerY
        crumbStack.spacing = 0
        crumbStack.translatesAutoresizingMaskIntoConstraints = false
        crumbStack.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let scroll = NSScrollView()
        scroll.hasHorizontalScroller = false
        scroll.hasVerticalScroller = false
        scroll.drawsBackground = false
        scroll.horizontalScrollElasticity = .automatic
        scroll.verticalScrollElasticity = .none
        scroll.translatesAutoresizingMaskIntoConstraints = false

        let clipContent = NSView()
        clipContent.translatesAutoresizingMaskIntoConstraints = false
        clipContent.addSubview(crumbStack)
        scroll.documentView = clipContent

        addSubview(scroll)

        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            scroll.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),

            clipContent.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            clipContent.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            clipContent.heightAnchor.constraint(equalTo: scroll.contentView.heightAnchor),
            crumbStack.leadingAnchor.constraint(equalTo: clipContent.leadingAnchor),
            crumbStack.trailingAnchor.constraint(equalTo: clipContent.trailingAnchor),
            crumbStack.centerYAnchor.constraint(equalTo: clipContent.centerYAnchor),
        ])
    }

    /// Shows a results collection instead of a folder path, as Opus does with
    /// `coll://Find Results/`.
    func showCollection(name: String, detail: String) {
        shownCollection = "coll://\(name)/"
        for view in crumbStack.arrangedSubviews {
            crumbStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        let icon = NSImageView(image: NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "Search results")!)
        icon.contentTintColor = .controlAccentColor
        let path = NSTextField(labelWithString: "coll://\(name)/")
        path.font = .systemFont(ofSize: 12, weight: .semibold)
        path.textColor = .controlAccentColor
        let extra = NSTextField(labelWithString: detail)
        extra.font = .systemFont(ofSize: 11)
        extra.textColor = .secondaryLabelColor
        extra.lineBreakMode = .byTruncatingMiddle
        crumbStack.spacing = 6
        for view in [icon, path, extra] { crumbStack.addArrangedSubview(view) }
    }

    /// Rebuilds the breadcrumbs for a new location.
    func update(url: URL) {
        let standardized = url.standardizedFileURL
        if shownCollection == nil, standardized == currentURL, !crumbStack.arrangedSubviews.isEmpty { return }
        shownCollection = nil
        crumbStack.spacing = 0
        currentURL = standardized

        for view in crumbStack.arrangedSubviews {
            crumbStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        let components = PathUtil.breadcrumbs(for: currentURL)
        for (index, component) in components.enumerated() {
            if index > 0 {
                let separator = NSTextField(labelWithString: "›")
                separator.textColor = .tertiaryLabelColor
                separator.font = .systemFont(ofSize: 11)
                crumbStack.addArrangedSubview(separator)
            }

            let button = NSButton(title: component.title, target: self, action: #selector(crumbClicked(_:)))
            button.bezelStyle = .recessed
            button.isBordered = false
            button.font = .systemFont(ofSize: 12, weight: index == components.count - 1 ? .semibold : .regular)
            button.lineBreakMode = .byTruncatingMiddle
            button.attributedTitle = NSAttributedString(
                string: component.title,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 12, weight: index == components.count - 1 ? .semibold : .regular),
                    .foregroundColor: index == components.count - 1 ? NSColor.labelColor : NSColor.secondaryLabelColor,
                ])
            button.sizeToFit()
            button.identifier = NSUserInterfaceItemIdentifier(PathUtil.identity(component.url))
            button.translatesAutoresizingMaskIntoConstraints = false
            crumbStack.addArrangedSubview(button)
        }

        // Scroll so the deepest (current) folder is visible, like Finder.
        DispatchQueue.main.async { [weak self] in
            guard let self, let last = self.crumbStack.arrangedSubviews.last else { return }
            self.crumbStack.scrollToVisible(last.frame)
        }
    }

    /// Test hook: the breadcrumb titles, root first.
    var crumbTitles: [String] { crumbStack.arrangedSubviews.compactMap { ($0 as? NSButton)?.title } }

    @objc private func crumbClicked(_ sender: NSButton) {
        guard let path = sender.identifier?.rawValue else { return }
        onNavigate?(PathUtil.normalize(path: path))
    }

    func dropLocation(at point: NSPoint) -> FileDropLocation? {
        guard shownCollection == nil else { return nil }
        for case let button as NSButton in crumbStack.arrangedSubviews {
            if button.bounds.contains(button.convert(point, from: nil)), let path = button.identifier?.rawValue {
                return FileDropLocation(url: PathUtil.normalize(path: path), rect: convert(button.bounds, from: button),
                                        highlight: .row)
            }
        }
        return FileDropLocation(url: currentURL, rect: bounds)
    }

    func dropLocation(for url: URL) -> FileDropLocation? {
        for case let button as NSButton in crumbStack.arrangedSubviews
        where button.identifier?.rawValue == PathUtil.identity(url) {
            return FileDropLocation(url: url, rect: convert(button.bounds, from: button), highlight: .row)
        }
        return nil
    }

}
