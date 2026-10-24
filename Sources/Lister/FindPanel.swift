import AppKit
import ListerCore

/// Opus's Find Files tool in Simple mode (Tools ▸ Find Files).
///
/// Like Opus's utility panel it sits at the bottom of the Lister, below both
/// panes, with a title bar whose button shrinks it to just that bar. Results go
/// into the active pane as a collection, and Refine searches only the previous
/// results.
final class FindPanelController: NSView {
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
    private let spotlightCheck = NSButton(checkboxWithTitle: "Use Spotlight index", target: nil, action: nil)
    private var query: NSMetadataQuery?
    private var queryObserver: NSObjectProtocol?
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
        super.init(frame: .zero)
        build()
        reset()
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private let bodyView = NSView()
    private let shrinkButton = NSButton()
    private(set) var isShrunk = false
    private var expandedBottom: NSLayoutConstraint?
    private var shrunkBottom: NSLayoutConstraint?

    /// Shows the panel, expanded, with the name field ready to type in.
    func present(location: URL) {
        if !running { locationField.stringValue = location.path }
        isHidden = false
        setShrunk(false)
        FormKeyLoop.install(in: self)
        window?.makeFirstResponder(nameField)
    }

    func close() {
        job?.cancel()
        query?.stop()
        endQuery()
        isHidden = true
    }

    /// The panel's shrink button: collapses it to its title bar.
    @objc private func toggleShrunk() { setShrunk(!isShrunk) }

    func setShrunk(_ value: Bool) {
        isShrunk = value
        bodyView.isHidden = value
        // Hidden views still take part in layout, so swap which edge sets the height.
        expandedBottom?.isActive = !value
        shrunkBottom?.isActive = value
        shrinkButton.image = NSImage(systemSymbolName: value ? "chevron.up" : "chevron.down", accessibilityDescription: value ? "Expand" : "Shrink")
    }

    // MARK: Layout

    private func label(_ text: String) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.alignment = .right
        return field
    }

    private func build() {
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
                               textCaseCheck, subfoldersCheck, hiddenCheck, spotlightCheck]
        spotlightCheck.toolTip = "Search with macOS's Spotlight index instead of reading every folder. Much faster, but only finds indexed items."
        for view in fixed { view.setContentHuggingPriority(.required, for: .horizontal) }
        for field in [nameField, textField, locationField, excludeField] { fill(field) }
        for field in [sizeField1, sizeField2, daysField] {
            field.widthAnchor.constraint(equalToConstant: 64).isActive = true
        }
        status.setContentHuggingPriority(.defaultLow, for: .horizontal)
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        // Rows with a spare trailing space so the leading controls keep their size.
        func options(_ views: [NSView]) -> NSStackView { row(views + [NSView()]) }

        func makeGrid(_ rows: [[NSView]]) -> NSGridView {
            let grid = NSGridView(views: rows)
            grid.rowSpacing = 8
            grid.columnSpacing = 10
            grid.column(at: 0).xPlacement = .trailing
            grid.column(at: 1).xPlacement = .fill
            for index in 0..<grid.numberOfRows { grid.row(at: index).yPlacement = .center }
            grid.translatesAutoresizingMaskIntoConstraints = false
            return grid
        }
        // As in Opus, the criteria sit on the left and the options common to
        // both modes (where, subfolders, exclude, buttons) on the right.
        let criteria = makeGrid([
            [label("Name"), nameField],
            [NSView(), options([modePopup, caseCheck, partialCheck])],
            [label("Text"), textField],
            [NSView(), options([textCaseCheck])],
            [label("Type"), options([kindPopup])],
            [label("Date"), options([datePopup, datePicker1, datePicker2, daysField])],
            [label("Size"), options([sizePopup, sizeField1, sizeField2])],
        ])
        let common = makeGrid([
            [label("Find in"), locationField],
            [NSView(), options([subfoldersCheck, hiddenCheck])],
            [NSView(), options([spotlightCheck])],
            [label("Exclude"), excludeField],
        ])
        let buttons = row([status, resetButton, refineButton, findButton])
        let right = NSStackView(views: [common, NSView(), buttons])
        right.orientation = .vertical
        right.alignment = .leading
        right.spacing = 8
        right.translatesAutoresizingMaskIntoConstraints = false
        common.setContentHuggingPriority(.defaultLow, for: .horizontal)
        for view in [common, buttons] { view.trailingAnchor.constraint(equalTo: right.trailingAnchor).isActive = true }

        // Title bar: tool name on the left, shrink and close on the right.
        let title = NSPopUpButton()
        title.addItem(withTitle: "Find Files")
        title.isBordered = false
        title.font = .systemFont(ofSize: 12, weight: .semibold)
        shrinkButton.isBordered = false
        shrinkButton.target = self
        shrinkButton.action = #selector(toggleShrunk)
        shrinkButton.toolTip = "Shrink"
        let closeButton = NSButton(image: NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close")!,
                                   target: self, action: #selector(closePressed))
        closeButton.isBordered = false
        closeButton.toolTip = "Close"
        setShrunk(false)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let titleBar = row([title, spacer, shrinkButton, closeButton])
        titleBar.translatesAutoresizingMaskIntoConstraints = false
        let rule = NSBox()
        rule.boxType = .separator
        rule.translatesAutoresizingMaskIntoConstraints = false

        // Both halves share the width equally and stretch with the Lister.
        let columns = NSStackView(views: [criteria, right])
        columns.orientation = .horizontal
        columns.alignment = .top
        columns.distribution = .fillEqually
        columns.spacing = 24
        columns.translatesAutoresizingMaskIntoConstraints = false

        bodyView.translatesAutoresizingMaskIntoConstraints = false
        bodyView.addSubview(columns)
        translatesAutoresizingMaskIntoConstraints = false
        addSubview(rule)
        addSubview(titleBar)
        addSubview(bodyView)
        let margin: CGFloat = 16
        NSLayoutConstraint.activate([
            rule.topAnchor.constraint(equalTo: topAnchor),
            rule.leadingAnchor.constraint(equalTo: leadingAnchor),
            rule.trailingAnchor.constraint(equalTo: trailingAnchor),
            titleBar.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            titleBar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: margin - 6),
            titleBar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -margin),
            bodyView.topAnchor.constraint(equalTo: titleBar.bottomAnchor, constant: 6),
            bodyView.leadingAnchor.constraint(equalTo: leadingAnchor),
            bodyView.trailingAnchor.constraint(equalTo: trailingAnchor),
            columns.topAnchor.constraint(equalTo: bodyView.topAnchor),
            columns.leadingAnchor.constraint(equalTo: bodyView.leadingAnchor, constant: margin),
            columns.trailingAnchor.constraint(equalTo: bodyView.trailingAnchor, constant: -margin),
            columns.bottomAnchor.constraint(equalTo: bodyView.bottomAnchor, constant: -margin),
        ])
        // Shrunk, only the title bar is left.
        expandedBottom = bodyView.bottomAnchor.constraint(equalTo: bottomAnchor)
        shrunkBottom = titleBar.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6)
        setShrunk(isShrunk)
    }

    @objc private func closePressed() { close() }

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
        spotlightCheck.state = .off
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
            if let query {
                query.stop()
                endQuery()
                setRunning(false)
                status.stringValue = "Search stopped"
            }
            return
        }
        let root = URL(fileURLWithPath: (locationField.stringValue as NSString).expandingTildeInPath)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            status.stringValue = "The folder to search does not exist."
            return
        }
        let criteria = criteria()
        if spotlightCheck.state == .on {
            spotlightFind(criteria, root: root)
            return
        }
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

    /// Asks Spotlight for candidates under `root`, then checks them against the
    /// full criteria off the main thread.
    private func spotlightFind(_ criteria: FindCriteria, root: URL) {
        let job = FolderSizingJob()
        self.job = job
        setRunning(true)
        status.stringValue = "Searching Spotlight…"
        let query = NSMetadataQuery()
        query.predicate = FileFinder.spotlightPredicate(for: criteria)
        query.searchScopes = [root]
        self.query = query
        queryObserver = NotificationCenter.default.addObserver(
            forName: .NSMetadataQueryDidFinishGathering, object: query, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            query.stop()
            self.endQuery()
            let paths = (0..<query.resultCount).compactMap {
                (query.result(at: $0) as? NSMetadataItem)?.value(forAttribute: NSMetadataItemPathKey) as? String
            }
            if job.isCancelled { self.setRunning(false); return }
            self.status.stringValue = "Checking \(paths.count) Spotlight match\(paths.count == 1 ? "" : "es")…"
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let found = FileFinder.spotlightFilter(paths: paths, root: root, criteria: criteria,
                                                       isCancelled: { job.isCancelled })
                DispatchQueue.main.async { self?.finish(found, base: root, cancelled: job.isCancelled) }
            }
        }
        if !query.start() {
            endQuery()
            setRunning(false)
            status.stringValue = "Spotlight could not start the search."
        }
    }

    private func endQuery() {
        if let queryObserver { NotificationCenter.default.removeObserver(queryObserver) }
        queryObserver = nil
        query = nil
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

    /// Test hook: the gaps between the right-hand inputs and the panel's edges.
    func inputMargins() -> [(leading: CGFloat, trailing: CGFloat)] {
        guard !isHidden else { return [] }
        let content = self
        content.layoutSubtreeIfNeeded()
        return [locationField, excludeField].map {
            let frame = $0.convert($0.bounds, to: content)
            return (frame.minX, content.bounds.width - frame.maxX)
        }
    }

    /// Test hook: runs a Spotlight search through the panel and waits for it.
    func runSpotlightForTest(_ name: String, in root: URL, timeout: TimeInterval = 10) -> [FileItem] {
        reset()
        nameField.stringValue = name
        locationField.stringValue = root.path
        spotlightCheck.state = .on
        find()
        let deadline = Date(timeIntervalSinceNow: timeout)
        while running && Date() < deadline { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) }
        return results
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
