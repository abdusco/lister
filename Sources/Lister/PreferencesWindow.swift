import AppKit
import ListerCore

/// Modeless settings window.
///
/// Preferences are written straight to `UserDefaults`, and panes pick the
/// changes up through `syncPreferences()`.
final class PreferencesWindow: NSWindowController {
    private static var shared: PreferencesWindow?

    private let showHidden = NSButton(checkboxWithTitle: "Show hidden files", target: nil, action: nil)
    private let foldersFirst = NSButton(checkboxWithTitle: "Folders before files", target: nil, action: nil)
    private let caseSensitive = NSButton(checkboxWithTitle: "Case-sensitive sorting", target: nil, action: nil)
    private let folderSizes = NSButton(checkboxWithTitle: "Show folder sizes", target: nil, action: nil)
    private let confirmDelete = NSButton(checkboxWithTitle: "Ask before deleting", target: nil, action: nil)
    private let hideSidebar = NSButton(checkboxWithTitle: "Hide sidebar by default on new windows", target: nil, action: nil)
    private let favouritesView = NSTextView()

    static func present() {
        let controller = shared ?? PreferencesWindow()
        shared = controller
        controller.reload()
        controller.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 420),
                              styleMask: [.titled, .closable],
                              backing: .buffered,
                              defer: false)
        window.title = "Settings"
        super.init(window: window)
        build()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func build() {
        guard let window else { return }

        let generalTitle = header("General")
        let viewTitle = header("Listing")

        for checkbox in [showHidden, foldersFirst, caseSensitive, folderSizes, confirmDelete, hideSidebar] {
            checkbox.target = self
            checkbox.action = #selector(apply)
        }

        let generalGrid = NSGridView(views: [
            [showHidden],
            [foldersFirst],
            [caseSensitive],
            [folderSizes],
            [confirmDelete],
            [hideSidebar],
        ])
        generalGrid.rowSpacing = 6
        generalGrid.columnSpacing = 8
        generalGrid.column(at: 0).xPlacement = .leading

        let favouritesTitle = header("Favourites")
        let hint = NSTextField(wrappingLabelWithString: "One folder path per line. These appear at the top of the sidebar.")
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.heightAnchor.constraint(equalToConstant: 110).isActive = true

        favouritesView.isEditable = true
        favouritesView.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        favouritesView.autoresizingMask = [.width]
        scroll.documentView = favouritesView

        let stack = NSStackView(views: [generalTitle, generalGrid,
                                        viewTitle, favouritesTitle, hint, scroll])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 20, bottom: 16, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.setHuggingPriority(.defaultLow, for: .horizontal)
        stack.setCustomSpacing(16, after: generalGrid)

        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
        ])
        window.contentView = content
    }

    private func header(_ title: String) -> NSTextField {
        let label = NSTextField(labelWithString: title)
        label.font = .boldSystemFont(ofSize: 13)
        return label
    }

    private func reload() {
        let preferences = Preferences.shared
        showHidden.state = preferences.showHidden ? .on : .off
        foldersFirst.state = preferences.foldersFirst ? .on : .off
        caseSensitive.state = preferences.caseSensitiveSort ? .on : .off
        folderSizes.state = preferences.calculateFolderSizes ? .on : .off
        confirmDelete.state = preferences.confirmDelete ? .on : .off
        hideSidebar.state = .off
        favouritesView.string = preferences.favourites.joined(separator: "\n")
    }

    @objc private func apply() {
        let preferences = Preferences.shared
        preferences.showHidden = showHidden.state == .on
        preferences.foldersFirst = foldersFirst.state == .on
        preferences.caseSensitiveSort = caseSensitive.state == .on
        preferences.calculateFolderSizes = folderSizes.state == .on
        preferences.confirmDelete = confirmDelete.state == .on

        let lines = favouritesView.string
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        if !lines.isEmpty {
            preferences.favourites = lines.map { PathUtil.normalize(path: $0).path }
        }

        // Push changes into every open window so nothing needs a relaunch.
        for window in NSApp.windows {
            guard let controller = window.windowController as? MainWindowController else { continue }
            controller.toggleSidebarIfNeeded(preferences)
            for pane in controller.allPanes() {
                pane.syncPreferences()
            }
        }
    }
}
