import AppKit
import ListerCore

/// A multi-line text view where Cmd-Return runs the function.
///
/// Return inserts a line break, as in any editor, and Cmd-Return runs (the
/// Run button carries the same key equivalent).
private final class FunctionTextView: FormTextView {
    var onRun: (() -> Void)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if window?.firstResponder === self, modifiers == .command,
           event.charactersIgnoringModifiers == "\r" || event.keyCode == 76 {
            onRun?()
            return true
        }
        return super.performKeyEquivalent(with: event)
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
    private let outputScroll = NSScrollView()
    private let output = NSTextView()
    /// The most a single result adds to the transcript, and the most the
    /// transcript keeps; huge values are cut rather than laid out in full.
    static let maxEntryLength = 20_000
    static let maxTranscriptLength = 200_000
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
        sheet.styleMask = [.titled, .resizable]
        sheet.contentMinSize = NSSize(width: 480, height: 320)
        sheet.setContentSize(NSSize(width: 640, height: 440))
        sheet.autorecalculatesKeyViewLoop = false
        parent.beginSheet(sheet)
    }

    // MARK: - View

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 640, height: 440))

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

        let input = NSScrollView()
        input.hasVerticalScroller = true
        input.borderType = .bezelBorder
        input.documentView = textView
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true

        hint.font = .monospacedSystemFont(ofSize: 10, weight: .regular)
        hint.textColor = .tertiaryLabelColor
        hint.maximumNumberOfLines = 4
        hint.lineBreakMode = .byTruncatingTail
        hint.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        updateLanguage()

        // Results go into a scrolling transcript, never into a label: a label
        // sizes itself to its text, and one long result would stretch the sheet.
        output.isEditable = false
        output.isSelectable = true
        output.isRichText = false
        output.minSize = NSSize(width: 0, height: 0)
        output.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        output.isVerticallyResizable = true
        output.isHorizontallyResizable = false
        output.autoresizingMask = [.width]
        output.textContainer?.widthTracksTextView = true
        output.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        output.textContainerInset = NSSize(width: 4, height: 6)
        output.setAccessibilityLabel("Output")
        outputScroll.documentView = output
        outputScroll.hasVerticalScroller = true
        outputScroll.borderType = .bezelBorder

        let split = NSSplitView()
        split.isVertical = false
        split.dividerStyle = .thin
        split.addArrangedSubview(input)
        split.addArrangedSubview(outputScroll)
        split.setHoldingPriority(.defaultLow + 1, forSubviewAt: 0)

        let runButton = NSButton(title: "Run", target: self, action: #selector(runFunction))
        runButton.keyEquivalent = "\r"
        runButton.keyEquivalentModifierMask = .command
        runButton.toolTip = "Run (Cmd-Return)"
        let clearButton = NSButton(title: "Clear", target: self, action: #selector(clearOutput))
        let closeButton = NSButton(title: "Done", target: self, action: #selector(close))
        closeButton.keyEquivalent = "\u{1b}"

        let buttons = NSStackView(views: [clearButton, NSView(), closeButton, runButton])
        buttons.orientation = .horizontal
        buttons.spacing = 8

        // The rows keep their natural height; their spacer views would otherwise let them stretch.
        for row in [header, buttons] {
            row.setHuggingPriority(.required, for: .vertical)
        }
        let rows: [NSView] = [header, split, hint, buttons]
        for row in rows {
            row.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(row)
            NSLayoutConstraint.activate([
                row.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
                row.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            ])
        }
        // The split view takes whatever height the fixed rows leave.
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: root.topAnchor, constant: 16),
            split.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 8),
            hint.topAnchor.constraint(equalTo: split.bottomAnchor, constant: 8),
            buttons.topAnchor.constraint(equalTo: hint.bottomAnchor, constant: 8),
            buttons.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16),
            split.heightAnchor.constraint(greaterThanOrEqualToConstant: 160),
        ])

        view = root
        FormKeyLoop.install(in: root, order: [textView, language, output, clearButton, closeButton, runButton])
        preferredContentSize = root.frame.size
        DispatchQueue.main.async { split.setPosition(max(70, split.bounds.height * 0.35), ofDividerAt: 0) }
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
            caption.stringValue = "Opus commands — one per line, Cmd-Return to run"
            hint.stringValue = """
            Examples:  Go /Applications      Go UP      Go /desktop NEWTAB
                       Select ALL            Set VIEW=List            Refresh
                       Copy TO=/tmp          @confirm:Really delete?  Delete
            """
        } else {
            caption.stringValue = "JavaScript — Cmd-Return to run"
            hint.stringValue = """
            Examples:  await lister.activePane.go("~/Downloads")
                       lister.activePane.select(lister.activePane.items.filter(f => f.ext === "jpg"))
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
        let engine = self.engine ?? ScriptEngine(controller: controller, name: "Lister — Run Function")
        self.engine = engine
        logLines = []
        engine.onLog = { [weak self] line in self?.logLines.append(line) }
        let outcome = engine.runInConsole(text)
        if let error = outcome.error {
            DebugLog.shared.log(.warning, "Script", "\(text.replacingOccurrences(of: "\n", with: " ")) → \(error)")
        }
        let lines = logLines + [outcome.error.map { "Error: \($0)" } ?? outcome.value.map { "→ \($0)" } ?? "Done"]
        return (lines.joined(separator: "\n"), outcome.error == nil)
    }

    /// Text the transcript shows: everything so far, for tests.
    var transcript: String { output.string }

    private func append(_ input: String, _ result: (summary: String, succeeded: Bool)) {
        var summary = result.summary
        if summary.count > Self.maxEntryLength {
            let extra = summary.count - Self.maxEntryLength
            summary = String(summary.prefix(Self.maxEntryLength)) + "… (\(extra) more characters)"
        }
        let font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        let entry = NSMutableAttributedString()
        if !output.string.isEmpty { entry.append(NSAttributedString(string: "\n")) }
        entry.append(NSAttributedString(string: "> " + input.replacingOccurrences(of: "\n", with: "\n  ") + "\n",
                                        attributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor]))
        entry.append(NSAttributedString(string: summary + "\n",
                                        attributes: [.font: font, .foregroundColor: result.succeeded ? NSColor.labelColor : NSColor.systemOrange]))
        guard let storage = output.textStorage else { return }
        storage.append(entry)
        if storage.length > Self.maxTranscriptLength {
            storage.deleteCharacters(in: NSRange(location: 0, length: storage.length - Self.maxTranscriptLength))
        }
        output.scrollToEndOfDocument(nil)
    }

    @objc private func clearOutput() {
        output.string = ""
    }

    /// Test hook: types text into the input and presses Run.
    func submit(_ text: String) {
        textView.string = text
        runFunction()
    }

    /// Test hook: types text into the input and presses Return; true when it
    /// became a line break rather than a run.
    func pressReturnInserts(_ text: String) -> Bool {
        textView.string = text
        textView.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        let before = output.string
        textView.insertNewline(nil)
        return textView.string == text + "\n" && output.string == before
    }

    /// Test hook: types text into the input and presses Cmd-Return.
    func submitWithCommandReturn(_ text: String) -> Bool {
        textView.string = text
        textView.window?.makeFirstResponder(textView)
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                           timestamp: 0, windowNumber: textView.window?.windowNumber ?? 0,
                                           context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
                                           isARepeat: false, keyCode: 36) else { return false }
        return textView.performKeyEquivalent(with: event)
    }

    @objc private func runFunction() {
        let text = textView.string
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            NSSound.beep()
            return
        }
        let result = run(text)
        append(text, result)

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
        // Drops console variables and event listeners along with the sheet.
        engine = nil
        sheet.sheetParent?.endSheet(sheet)
    }
}
