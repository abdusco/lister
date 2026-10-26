import AppKit
import ListerCore

/// The find-as-you-type bar, at the bottom of a file display. Its colour and
/// label say which mode the text puts it in, as Opus's FAYT does.
final class FindBar: NSView, NSTextFieldDelegate {
    let field = NSTextField()
    private let modeLabel = NSTextField(labelWithString: "Find")
    private let hint = NSTextField(labelWithString: "")
    private let tint = NSView()
    private let backdrop = NSView()
    private let help = NSButton()
    private var hintText = ""
    private var problem: String?

    var onChange: ((String) -> Void)?
    var onCommit: ((NSEvent.ModifierFlags) -> Void)?
    var onCancel: (() -> Void)?
    /// Find mode's Up and Down arrows: previous or next match.
    var onStep: ((Bool) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        isHidden = true

        // Opaque, so rows scrolling underneath never show through the text.
        backdrop.wantsLayer = true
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
        hint.lineBreakMode = .byTruncatingTail
        hint.translatesAutoresizingMaskIntoConstraints = false
        help.isBordered = false
        help.image = NSImage(systemSymbolName: "info.circle", accessibilityDescription: "Expression help")
        help.imagePosition = .imageOnly
        help.contentTintColor = .secondaryLabelColor
        help.refusesFirstResponder = true
        help.toolTip = "Show the expression reference"
        help.target = self
        help.action = #selector(helpClicked(_:))
        help.isHidden = true
        help.translatesAutoresizingMaskIntoConstraints = false
        addSubview(modeLabel)
        addSubview(field)
        addSubview(hint)
        addSubview(help)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 28),
            modeLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            modeLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            modeLabel.widthAnchor.constraint(equalToConstant: 44),
            field.leadingAnchor.constraint(equalTo: modeLabel.trailingAnchor, constant: 4),
            field.centerYAnchor.constraint(equalTo: centerYAnchor),
            field.trailingAnchor.constraint(equalTo: hint.leadingAnchor, constant: -8),
            hint.trailingAnchor.constraint(equalTo: help.leadingAnchor, constant: -6),
            hint.centerYAnchor.constraint(equalTo: centerYAnchor),
            hint.widthAnchor.constraint(greaterThanOrEqualToConstant: 80),
            hint.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, multiplier: 0.5),
            help.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            help.centerYAnchor.constraint(equalTo: centerYAnchor),
            help.widthAnchor.constraint(equalToConstant: 16),
        ])
        hint.setContentCompressionResistancePriority(.required, for: .horizontal)
        applyColors()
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
        setProblem(nil)
    }

    /// Sets the text as typing would, updating the mode.
    func replaceText(_ text: String) {
        field.stringValue = text
        applyMode()
    }

    func setHint(_ text: String) {
        hintText = text
        refreshHint()
    }

    /// Shows an expression's error in place of the hint, or clears it.
    func setProblem(_ text: String?) {
        problem = text
        refreshHint()
    }

    private func refreshHint() {
        hint.stringValue = problem.map { "⚠︎ \($0)" } ?? hintText
        hint.textColor = problem == nil ? .secondaryLabelColor : .systemRed
        hint.toolTip = problem
    }

    /// Test access.
    var hintForTesting: String { hint.stringValue }
    var modeForTesting: String { modeLabel.stringValue }
    var backdropColorForTesting: CGColor? { backdrop.layer?.backgroundColor }

    private var mode: FindAsYouType.Mode { FindAsYouType.parse(field.stringValue).mode }

    private func modeStyle() -> (title: String, color: NSColor) {
        switch mode {
        case .find: return ("Find", .secondaryLabelColor)
        case .select: return ("Select", .controlAccentColor)
        case .expression: return ("Expr", .systemPurple)
        case .range: return ("Range", .systemOrange)
        }
    }

    private func applyMode() {
        let style = modeStyle()
        modeLabel.stringValue = style.title
        modeLabel.textColor = style.color
        help.isHidden = mode != .expression
        if mode != .expression { setProblem(nil) }
        applyColors()
    }

    /// Layer colours are fixed CGColors, so they are resolved again whenever
    /// the appearance changes (dark ↔ light).
    private func applyColors() {
        let style = modeStyle()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            backdrop.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
            tint.layer?.backgroundColor = style.color.withAlphaComponent(mode == .find ? 0.08 : 0.18).cgColor
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    @objc private func helpClicked(_ sender: NSButton) {
        ExpressionHelp.show(from: sender, intro: "Type :=expression to select the items it is true for, or :~= for the rest. Use :\\= to search for a name starting with =.")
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
        case #selector(NSResponder.moveUp(_:)) where mode == .find:
            onStep?(false)
            return true
        case #selector(NSResponder.moveDown(_:)) where mode == .find:
            onStep?(true)
            return true
        default:
            return false
        }
    }
}
