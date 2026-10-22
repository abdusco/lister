import AppKit
import ListerCore

/// The find-as-you-type bar, at the bottom of a file display. Its colour and
/// label say which mode the text puts it in, as Opus's FAYT does.
final class FindBar: NSView, NSTextFieldDelegate {
    let field = NSTextField()
    private let modeLabel = NSTextField(labelWithString: "Find")
    private let hint = NSTextField(labelWithString: "")
    private let tint = NSView()

    var onChange: ((String) -> Void)?
    var onCommit: ((NSEvent.ModifierFlags) -> Void)?
    var onCancel: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        isHidden = true

        // Opaque, so rows scrolling underneath never show through the text.
        let backdrop = NSView()
        backdrop.wantsLayer = true
        backdrop.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        addSubview(backdrop)
        tint.wantsLayer = true
        tint.translatesAutoresizingMaskIntoConstraints = false
        addSubview(tint)
        let rule = NSBox()
        rule.boxType = .separator
        rule.translatesAutoresizingMaskIntoConstraints = false
        addSubview(rule)
        NSLayoutConstraint.activate([
            backdrop.leadingAnchor.constraint(equalTo: leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: trailingAnchor),
            backdrop.topAnchor.constraint(equalTo: topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: bottomAnchor),
            tint.leadingAnchor.constraint(equalTo: leadingAnchor),
            tint.trailingAnchor.constraint(equalTo: trailingAnchor),
            tint.topAnchor.constraint(equalTo: topAnchor),
            tint.bottomAnchor.constraint(equalTo: bottomAnchor),
            rule.leadingAnchor.constraint(equalTo: leadingAnchor),
            rule.trailingAnchor.constraint(equalTo: trailingAnchor),
            rule.topAnchor.constraint(equalTo: topAnchor),
        ])

        modeLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        modeLabel.translatesAutoresizingMaskIntoConstraints = false
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 13)
        field.delegate = self
        field.translatesAutoresizingMaskIntoConstraints = false
        field.setAccessibilityLabel("Find")
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor
        hint.alignment = .right
        hint.translatesAutoresizingMaskIntoConstraints = false
        addSubview(modeLabel)
        addSubview(field)
        addSubview(hint)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 28),
            modeLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            modeLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            modeLabel.widthAnchor.constraint(equalToConstant: 44),
            field.leadingAnchor.constraint(equalTo: modeLabel.trailingAnchor, constant: 4),
            field.centerYAnchor.constraint(equalTo: centerYAnchor),
            field.trailingAnchor.constraint(equalTo: hint.leadingAnchor, constant: -8),
            hint.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            hint.centerYAnchor.constraint(equalTo: centerYAnchor),
            hint.widthAnchor.constraint(greaterThanOrEqualToConstant: 80),
        ])
        hint.setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    var text: String { field.stringValue }

    func show(text: String) {
        isHidden = false
        field.stringValue = text
        window?.makeFirstResponder(field)
        field.currentEditor()?.selectedRange = NSRange(location: (text as NSString).length, length: 0)
        applyMode()
    }

    func hide() {
        isHidden = true
    }

    func setHint(_ text: String) {
        hint.stringValue = text
    }

    private func applyMode() {
        let (mode, _) = FindAsYouType.parse(field.stringValue)
        let (title, color): (String, NSColor)
        switch mode {
        case .find: (title, color) = ("Find", .secondaryLabelColor)
        case .select: (title, color) = ("Select", .controlAccentColor)
        case .range: (title, color) = ("Range", .systemOrange)
        }
        modeLabel.stringValue = title
        modeLabel.textColor = color
        tint.layer?.backgroundColor = color.withAlphaComponent(mode == .find ? 0.08 : 0.18).cgColor
    }

    func controlTextDidChange(_ notification: Notification) {
        applyMode()
        onChange?(field.stringValue)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
            onCommit?(NSApp.currentEvent?.modifierFlags ?? [])
            return true
        case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)):
            onCommit?([])
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            onCancel?()
            return true
        default:
            return false
        }
    }
}
