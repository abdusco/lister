import AppKit
import ListerCore

/// The viewer pane: a panel to the right of the file displays that previews
/// the active pane's focused file. This is the shell; previews come later.
final class ViewerPaneController: NSViewController {

    private let placeholder = NSTextField(labelWithString: "No file selected")

    override func loadView() {
        let root = NSView()
        placeholder.textColor = .secondaryLabelColor
        placeholder.alignment = .center
        placeholder.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(placeholder)
        NSLayoutConstraint.activate([
            placeholder.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            placeholder.centerYAnchor.constraint(equalTo: root.centerYAnchor),
            placeholder.leadingAnchor.constraint(greaterThanOrEqualTo: root.leadingAnchor, constant: 12),
        ])
        view = root
    }
}
