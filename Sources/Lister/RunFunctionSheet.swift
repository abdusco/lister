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

/// A sheet for typing and running JavaScript or Opus functions.
///
/// This is Opus's command line — the reference describes it as "Opens a window
/// where you can directly type and run Opus script code and commands". It runs
/// JavaScript against the scripting API by default, and Opus commands when
/// switched over; the status line reports the result, what ran, what was
/// skipped and what is not implemented yet. Script variables persist for as
/// long as the sheet is open.
final class RunFunctionSheet: NSViewController {

    private weak var controller: MainWindowController?
    private let textView = FunctionTextView()
    private let statusLabel = NSTextField(labelWithString: "")
    private let caption = NSTextField(labelWithString: "")
    private let hint = NSTextField(labelWithString: "")
    private let language = NSSegmentedControl(labels: ["JavaScript", "Opus"], trackingMode: .selectOne,
                                              target: nil, action: nil)
    private var engine: ScriptEngine?
    private var logLines: [String] = []

    private var usesOpus: Bool { language.selectedSegment == 1 }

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
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 560, height: 340))

        caption.font = .systemFont(ofSize: 11)
        caption.textColor = .secondaryLabelColor
        language.selectedSegment = Preferences.shared.runFunctionUsesOpus ? 1 : 0
        language.target = self
        language.action = #selector(languageChanged)
        language.controlSize = .small
        language.setAccessibilityLabel("Language")
        let header = NSStackView(views: [caption, NSView(), language])
        header.orientation = .horizontal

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

        hint.font = .monospacedSystemFont(ofSize: 10, weight: .regular)
        hint.textColor = .tertiaryLabelColor
        hint.maximumNumberOfLines = 4
        updateLanguage()

        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.stringValue = " "
        statusLabel.maximumNumberOfLines = 3

        let runButton = NSButton(title: "Run", target: self, action: #selector(runFunction))
        runButton.keyEquivalent = "\r"
        let closeButton = NSButton(title: "Done", target: self, action: #selector(close))
        closeButton.keyEquivalent = "\u{1b}"

        let buttons = NSStackView(views: [statusLabel, NSView(), closeButton, runButton])
        buttons.orientation = .horizontal
        buttons.spacing = 8
        statusLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let stack = NSStackView(views: [header, scroll, hint, buttons])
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
            header.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 120),
            buttons.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])

        view = root
        FormKeyLoop.install(in: root, order: [textView, language, closeButton, runButton])
        preferredContentSize = root.frame.size
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(textView)
    }

    // MARK: - Actions

    @objc private func languageChanged() {
        Preferences.shared.runFunctionUsesOpus = usesOpus
        updateLanguage()
        view.window?.makeFirstResponder(textView)
    }

    private func updateLanguage() {
        if usesOpus {
            caption.stringValue = "Opus commands — one per line"
            hint.stringValue = """
            Examples:  Go /Applications      Go UP      Go /desktop NEWTAB
                       Select ALL            Set VIEW=List            Refresh
                       Copy TO=/tmp          @confirm:Really delete?  Delete
            """
        } else {
            caption.stringValue = "JavaScript — Shift-Return for a new line"
            hint.stringValue = """
            Examples:  await lister.activePane.go("~/Downloads")
                       lister.activePane.selectWhere(f => f.ext === "jpg")
                       await lister.fs.copy(lister.activePane.selection, lister.otherPane)
            """
        }
    }

    /// Runs the text in the chosen language; used by the Run button and tests.
    func run(_ text: String) -> (summary: String, succeeded: Bool) {
        guard let controller else { return ("No window", false) }
        if usesOpus {
            let report = OpusRunner(controller: controller).run(text)
            return (report.summary, report.didSomething && !report.cancelled)
        }
        let engine = self.engine ?? ScriptEngine(controller: controller)
        self.engine = engine
        logLines = []
        engine.onLog = { [weak self] line in self?.logLines.append(line) }
        let outcome = engine.runInConsole(text)
        if let error = outcome.error {
            DebugLog.shared.log(.warning, "Script", "\(text.replacingOccurrences(of: "\n", with: " ")) → \(error)")
        }
        let lines = logLines + [outcome.error.map { "Error: \($0)" } ?? outcome.value.map { "→ \($0)" } ?? "Done"]
        return (lines.suffix(3).joined(separator: "\n"), outcome.error == nil)
    }

    @objc private func runFunction() {
        let text = textView.string
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            statusLabel.stringValue = usesOpus ? "Type a command first." : "Type some JavaScript first."
            return
        }
        let result = run(text)
        statusLabel.stringValue = result.summary
        statusLabel.textColor = result.succeeded ? .secondaryLabelColor : .systemOrange

        // Clear on success so the sheet is ready for the next command, but keep
        // the text when nothing ran, so a skipped or unimplemented function can
        // be corrected rather than retyped.
        if result.succeeded {
            textView.string = ""
        }

        if ProcessInfo.processInfo.environment["LISTER_DIAGNOSTICS"] != nil {
            let oneLine = text.replacingOccurrences(of: "\n", with: " | ")
            NSLog("%@", "[lister] function \(oneLine) -> \(result.summary)")
        }
    }

    @objc private func close() {
        guard let sheet = view.window else { return }
        sheet.sheetParent?.endSheet(sheet)
    }
}
