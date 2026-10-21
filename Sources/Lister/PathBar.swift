import AppKit
import ListerCore

/// Breadcrumb path control. Navigation buttons live in the Lister toolbar.
///
/// This is Opus's "Path Bar" toolbar mode — always visible, click any segment to
/// jump, and the trailing empty area doubles as the place to drop a folder.
final class PathBar: ActivatingView {
    private let crumbStack = NSStackView()

    var onNavigate: ((URL) -> Void)?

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

    /// Rebuilds the breadcrumbs for a new location.
    func update(url: URL) {
        currentURL = url.standardizedFileURL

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
            button.identifier = NSUserInterfaceItemIdentifier(component.url.path)
            button.translatesAutoresizingMaskIntoConstraints = false
            crumbStack.addArrangedSubview(button)
        }

        // Scroll so the deepest (current) folder is visible, like Finder.
        DispatchQueue.main.async { [weak self] in
            guard let self, let last = self.crumbStack.arrangedSubviews.last else { return }
            self.crumbStack.scrollToVisible(last.frame)
        }
    }

    @objc private func crumbClicked(_ sender: NSButton) {
        guard let path = sender.identifier?.rawValue else { return }
        onNavigate?(PathUtil.normalize(path: path))
    }

}
