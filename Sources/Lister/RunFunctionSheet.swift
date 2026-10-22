import AppKit
import ListerCore

/// A text view where Return runs the function.
///
/// A function can be several lines, so the view has to be multi-line, but then
/// Return would insert a newline instead of running. Opus resolves this with a
/// dedicated run key; here Return runs and Shift-Return (or Option-Return)
/// inserts a line break.
private final class FunctionTextView: FormTextView {
    var onRun: (() -> Void)?

    override func insertNewline(_ sender: Any?) {
        let modifiers = NSApp.currentEvent?.modifierFlags ?? []
        if modifiers.contains(.shift) || modifiers.contains(.option) {
            super.insertNewline(sender)
        } else {
            onRun?()
        }
    }
}

/// A sheet for typing and running Opus functions.
///
/// This is Opus's command line — the reference describes it as "Opens a window
/// where you can directly type and run Opus script code and commands". It is
/// the most direct way to use the command language, and it doubles as a way to
/// see which parts of the language this clone implements: the status line under
/// the text view reports what ran, what was skipped and what is not implemented
/// yet.
final class RunFunctionSheet: NSViewController {

    private weak var controller: MainWindowController?
    private let textView = FunctionTextView()
    private let statusLabel = NSTextField(labelWithString: "")

    init(controller: MainWindowController) {
        self.controller = controller
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used; this UI is built in code")
    }

    /// Shows the palette as a sheet on the controller's window.
    static func present(for controller: MainWindowController) {
        guard let parent = controller.window else { return }
        let palette = RunFunctionSheet(controller: controller)
        let sheet = NSWindow(contentViewController: palette)
        sheet.title = "Run Function"
        sheet.styleMask = [.titled]
        sheet.autorecalculatesKeyViewLoop = false
        parent.beginSheet(sheet)
    }

    // MARK: - View

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 560, height: 320))

        let caption = NSTextField(labelWithString: "Opus commands — one per line")
        caption.font = .systemFont(ofSize: 11)
        caption.textColor = .secondaryLabelColor

        textView.isRichText = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        textView.textContainerInset = NSSize(width: 4, height: 6)
        textView.string = ""
        textView.onRun = { [weak self] in self?.runFunction() }

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.documentView = textView

        let hint = NSTextField(labelWithString: """
        Examples:  Go /Applications      Go UP      Go /desktop NEWTAB
                   Select ALL            Set VIEW=List            Refresh
                   Copy TO=/tmp          @confirm:Really delete?  Delete
        """)
        hint.font = .monospacedSystemFont(ofSize: 10, weight: .regular)
        hint.textColor = .tertiaryLabelColor
        hint.maximumNumberOfLines = 4

        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.stringValue = " "
        statusLabel.maximumNumberOfLines = 2

        let runButton = NSButton(title: "Run", target: self, action: #selector(runFunction))
        runButton.keyEquivalent = "\r"
        let closeButton = NSButton(title: "Done", target: self, action: #selector(close))
        closeButton.keyEquivalent = "\u{1b}"

        let buttons = NSStackView(views: [statusLabel, NSView(), closeButton, runButton])
        buttons.orientation = .horizontal
        buttons.spacing = 8
        statusLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let stack = NSStackView(views: [caption, scroll, hint, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 16),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16),
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 120),
            buttons.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])

        view = root
        FormKeyLoop.install(in: root, order: [textView, closeButton, runButton])
        preferredContentSize = root.frame.size
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(textView)
    }

    // MARK: - Actions

    @objc private func runFunction() {
        guard let controller else { return }
        let text = textView.string
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            statusLabel.stringValue = "Type a command first."
            return
        }
        let report = OpusRunner(controller: controller).run(text)
        statusLabel.stringValue = report.summary
        statusLabel.textColor = report.didSomething ? .secondaryLabelColor : .systemOrange

        // Clear on success so the sheet is ready for the next command, but keep
        // the text when nothing ran, so a skipped or unimplemented function can
        // be corrected rather than retyped.
        if report.didSomething && !report.cancelled {
            textView.string = ""
        }

        if ProcessInfo.processInfo.environment["LISTER_DIAGNOSTICS"] != nil {
            let oneLine = text.replacingOccurrences(of: "\n", with: " | ")
            NSLog("%@", "[lister] function \(oneLine) -> \(report.summary)")
        }
    }

    @objc private func close() {
        guard let sheet = view.window else { return }
        sheet.sheetParent?.endSheet(sheet)
    }
}
