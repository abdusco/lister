import AppKit
import ListerCore

/// Opus's Find Files tool in Simple mode (Tools ▸ Find Files).
///
/// Opus docks it at the bottom of the Lister; here it is a small utility panel.
/// Results go into the active pane as a collection, and Refine searches only
/// the previous results.
final class FindPanelController: NSWindowController {
    private let nameField = NSTextField()
    private let modePopup = NSPopUpButton()
    private let caseCheck = NSButton(checkboxWithTitle: "Case sensitive", target: nil, action: nil)
    private let partialCheck = NSButton(checkboxWithTitle: "Partial match", target: nil, action: nil)
    private let textField = NSTextField()
    private let textCaseCheck = NSButton(checkboxWithTitle: "Case sensitive", target: nil, action: nil)
    private let kindPopup = NSPopUpButton()
    private let sizePopup = NSPopUpButton()
    private let sizeField1 = NSTextField()
    private let sizeField2 = NSTextField()
    private let datePopup = NSPopUpButton()
    private let datePicker1 = NSDatePicker()
    private let datePicker2 = NSDatePicker()
    private let daysField = NSTextField()
    private let locationField = NSTextField()
    private let subfoldersCheck = NSButton(checkboxWithTitle: "Search subfolders", target: nil, action: nil)
    private let hiddenCheck = NSButton(checkboxWithTitle: "Include hidden items", target: nil, action: nil)
    private let excludeField = NSTextField()
    private let findButton = NSButton(title: "Find", target: nil, action: nil)
    private let refineButton = NSButton(title: "Refine", target: nil, action: nil)
    private let resetButton = NSButton(title: "Reset", target: nil, action: nil)
    private let status = NSTextField(labelWithString: "")

    private let targetPane: () -> PaneView
    private var results: [FileItem] = []
    private var job: FolderSizingJob?
    private var running = false

    private static let sizeTests: [(String, FindCriteria.Comparison)] = [
        ("Ignore", .ignore), ("Equals", .equals), ("Smaller Than", .lessThan), ("Greater Than", .greaterThan),
        ("Between", .between), ("Not Between", .notBetween), ("+/- 25%", .plusMinus25), ("+/- 50%", .plusMinus50),
    ]
    private static let dateTests: [(String, FindCriteria.DateTest)] = [
        ("Ignore", .ignore), ("On", .on), ("Before", .before), ("After", .after),
        ("Between", .between), ("Not Between", .notBetween), ("Within (days)", .withinDays),
    ]

    init(targetPane: @escaping () -> PaneView) {
        self.targetPane = targetPane
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 560, height: 440),
                            styleMask: [.titled, .closable, .resizable, .utilityWindow],
                            backing: .buffered, defer: false)
        panel.title = "Find Files"
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        super.init(window: panel)
        build(in: panel)
        reset()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func present(location: URL) {
        if !running { locationField.stringValue = location.path }
        showWindow(nil)
        window?.makeFirstResponder(nameField)
    }

    // MARK: Layout

    private func label(_ text: String) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.alignment = .right
        return field
    }

    private func build(in panel: NSPanel) {
        modePopup.addItems(withTitles: ["Wildcards", "Regular expressions", "Any word"])
        kindPopup.addItems(withTitles: ["All files and folders", "Files", "Folders", "Junctions and Links"])
        for (title, _) in Self.sizeTests { sizePopup.addItem(withTitle: title) }
        for (title, _) in Self.dateTests { datePopup.addItem(withTitle: title) }
        for picker in [datePicker1, datePicker2] {
            picker.datePickerStyle = .textFieldAndStepper
            picker.datePickerElements = .yearMonthDay
        }
        daysField.placeholderString = "days"
        sizeField1.placeholderString = "KB"
        sizeField2.placeholderString = "KB"
        nameField.placeholderString = "Name"
        textField.placeholderString = "Text contained in the file"
        excludeField.placeholderString = "Names, paths or wildcards, comma separated"
        for field in [nameField, textField, locationField, excludeField] { field.target = self; field.action = #selector(find) }

        findButton.target = self; findButton.action = #selector(find); findButton.keyEquivalent = "\r"
        refineButton.target = self; refineButton.action = #selector(refine)
        resetButton.target = self; resetButton.action = #selector(resetPressed)
        for control in [datePopup, sizePopup] as [NSPopUpButton] { control.target = self; control.action = #selector(testChanged) }
        status.textColor = .secondaryLabelColor
        status.lineBreakMode = .byTruncatingMiddle

        // A two-column grid: right-aligned labels, and a content column that
        // takes the rest of the width. Inputs fill it, so resizing the window
        // stretches them and keeps both side margins equal.
        func row(_ views: [NSView]) -> NSStackView {
            let stack = NSStackView(views: views)
            stack.orientation = .horizontal
            stack.spacing = 8
            stack.distribution = .fill
            return stack
        }
        func fill(_ view: NSView) { view.setContentHuggingPriority(.defaultLow, for: .horizontal) }
        let fixed: [NSView] = [modePopup, kindPopup, datePopup, sizePopup, caseCheck, partialCheck,
                               textCaseCheck, subfoldersCheck, hiddenCheck]
        for view in fixed { view.setContentHuggingPriority(.required, for: .horizontal) }
        for field in [nameField, textField, locationField, excludeField] { fill(field) }
        for field in [sizeField1, sizeField2, daysField] {
            field.widthAnchor.constraint(equalToConstant: 64).isActive = true
        }
        status.setContentHuggingPriority(.defaultLow, for: .horizontal)
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        // Rows with a spare trailing space so the leading controls keep their size.
        func options(_ views: [NSView]) -> NSStackView { row(views + [NSView()]) }

        let grid = NSGridView(views: [
            [label("Name"), nameField],
            [NSView(), options([modePopup, caseCheck, partialCheck])],
            [label("Text"), textField],
            [NSView(), options([textCaseCheck])],
            [label("Type"), options([kindPopup])],
            [label("Date"), options([datePopup, datePicker1, datePicker2, daysField])],
            [label("Size"), options([sizePopup, sizeField1, sizeField2])],
            [label("Find in"), locationField],
            [NSView(), options([subfoldersCheck, hiddenCheck])],
            [label("Exclude"), excludeField],
            [NSView(), row([status, resetButton, refineButton, findButton])],
        ])
        grid.rowSpacing = 10
        grid.columnSpacing = 10
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 1).xPlacement = .fill
        for index in 0..<grid.numberOfRows { grid.row(at: index).yPlacement = .center }
        grid.translatesAutoresizingMaskIntoConstraints = false

        let content = panel.contentView!
        content.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            grid.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            grid.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
            grid.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16),
            content.widthAnchor.constraint(greaterThanOrEqualToConstant: 460),
        ])
        content.layoutSubtreeIfNeeded()
        panel.setContentSize(NSSize(width: 560, height: grid.fittingSize.height + 32))
        panel.contentMinSize = NSSize(width: 460, height: grid.fittingSize.height + 32)
        panel.contentMaxSize = NSSize(width: 1400, height: grid.fittingSize.height + 32)
    }

    // MARK: State

    @objc private func resetPressed() { reset() }

    func reset() {
        nameField.stringValue = ""
        textField.stringValue = ""
        modePopup.selectItem(at: 0)
        caseCheck.state = .off
        textCaseCheck.state = .off
        partialCheck.state = .on
        kindPopup.selectItem(at: 0)
        sizePopup.selectItem(at: 0)
        datePopup.selectItem(at: 0)
        sizeField1.stringValue = ""
        sizeField2.stringValue = ""
        daysField.stringValue = "7"
        datePicker1.dateValue = Date()
        datePicker2.dateValue = Date()
        subfoldersCheck.state = .on
        hiddenCheck.state = .off
        excludeField.stringValue = ""
        results = []
        refineButton.isEnabled = false
        status.stringValue = ""
        testChanged()
    }

    @objc private func testChanged() {
        let date = Self.dateTests[max(0, datePopup.indexOfSelectedItem)].1
        datePicker1.isHidden = date == .ignore || date == .withinDays
        datePicker2.isHidden = date != .between && date != .notBetween
        daysField.isHidden = date != .withinDays
        let size = Self.sizeTests[max(0, sizePopup.indexOfSelectedItem)].1
        sizeField1.isHidden = size == .ignore
        sizeField2.isHidden = size != .between && size != .notBetween
    }

    /// The criteria the panel currently describes.
    func criteria() -> FindCriteria {
        var c = FindCriteria()
        c.name = nameField.stringValue
        c.nameMode = [.wildcard, .regex, .anyWord][max(0, modePopup.indexOfSelectedItem)]
        c.nameCaseSensitive = caseCheck.state == .on
        c.partialMatch = partialCheck.state == .on
        c.text = textField.stringValue
        c.textCaseSensitive = textCaseCheck.state == .on
        c.kind = [.all, .files, .folders, .links][max(0, kindPopup.indexOfSelectedItem)]
        c.sizeTest = Self.sizeTests[max(0, sizePopup.indexOfSelectedItem)].1
        c.size1 = Int64(sizeField1.stringValue) ?? 0
        c.size2 = Int64(sizeField2.stringValue) ?? 0
        c.dateTest = Self.dateTests[max(0, datePopup.indexOfSelectedItem)].1
        c.date1 = datePicker1.dateValue
        c.date2 = datePicker2.dateValue
        c.withinDays = Int(daysField.stringValue) ?? 7
        c.searchSubfolders = subfoldersCheck.state == .on
        c.includeHidden = hiddenCheck.state == .on
        c.exclude = excludeField.stringValue.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        return c
    }

    // MARK: Running

    @objc func find() {
        if running {
            job?.cancel()
            return
        }
        let root = URL(fileURLWithPath: (locationField.stringValue as NSString).expandingTildeInPath)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            status.stringValue = "The folder to search does not exist."
            return
        }
        let criteria = criteria()
        let job = FolderSizingJob()
        self.job = job
        setRunning(true)
        status.stringValue = "Searching…"
        var count = 0
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let found = FileFinder.search(roots: [root], criteria: criteria, isCancelled: { job.isCancelled }) { _ in
                count += 1
                if count % 200 == 0 {
                    let current = count
                    DispatchQueue.main.async { self?.status.stringValue = "Searching… \(current) found" }
                }
            }
            DispatchQueue.main.async { self?.finish(found, base: root, cancelled: job.isCancelled) }
        }
    }

    @objc func refine() {
        guard !results.isEmpty else { return }
        let criteria = criteria()
        let job = FolderSizingJob()
        self.job = job
        setRunning(true)
        let previous = results
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let found = FileFinder.refine(previous, criteria: criteria, isCancelled: { job.isCancelled })
            DispatchQueue.main.async {
                let base = URL(fileURLWithPath: self?.locationField.stringValue ?? "/")
                self?.finish(found, base: base, cancelled: job.isCancelled)
            }
        }
    }

    private func finish(_ found: [FileItem], base: URL, cancelled: Bool) {
        setRunning(false)
        results = found
        refineButton.isEnabled = !found.isEmpty
        status.stringValue = "\(found.count) item\(found.count == 1 ? "" : "s") found" + (cancelled ? " (stopped)" : "")
        targetPane().showCollection(found, base: base)
    }

    private func setRunning(_ value: Bool) {
        running = value
        findButton.title = value ? "Stop" : "Find"
        refineButton.isEnabled = !value && !results.isEmpty
        resetButton.isEnabled = !value
    }

    /// Test hook: the gaps between each full-width input and the panel's edges.
    func inputMargins() -> [(leading: CGFloat, trailing: CGFloat)] {
        guard let content = window?.contentView else { return [] }
        content.layoutSubtreeIfNeeded()
        return [nameField, textField, locationField, excludeField].map {
            let frame = $0.convert($0.bounds, to: content)
            return (frame.minX, content.bounds.width - frame.maxX)
        }
    }

    /// Test hook: runs a search synchronously with these criteria and shows
    /// the results in the target pane.
    func runForTest(_ criteria: FindCriteria, in root: URL) -> [FileItem] {
        let found = FileFinder.search(roots: [root], criteria: criteria)
        results = found
        locationField.stringValue = root.path
        targetPane().showCollection(found, base: root)
        return found
    }
}
