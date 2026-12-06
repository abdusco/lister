import AppKit
import ListerCore

extension Notification.Name {
    static let jobsChanged = Notification.Name("lister.jobsChanged")
    /// A queued file job finished; `userInfo[JobQueue.reportKey]` is its `FileOperationReport`.
    static let fileOperationFinished = Notification.Name("lister.fileOperationFinished")
}

final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.withLock { value } }
    func set() { lock.withLock { value = true } }
}

/// One queued file operation, as the jobs bar shows it.
final class Job {
    let title: String
    let request: FileOperationRequest
    let cancel = CancelFlag()
    let pause = PauseGate()
    var fraction: Double = 0
    var current = ""
    var bytesCompleted: Int64 = 0
    var bytesTotal: Int64 = 0
    private var sampleTime: TimeInterval?
    private var sampleBytes: Int64 = 0
    private var lastTransferTime: TimeInterval?
    private(set) var speed: Double?
    var isRunning = false
    var isPaused: Bool { pause.isPaused }
    /// The queue this job waits in, or `.immediate`.
    fileprivate(set) var lane: JobLane = .immediate
    /// Paused, asked to resume, and waiting for its queue's running job.
    fileprivate(set) var wantsResume = false
    /// Earlier jobs that read or write this job's files; it waits for them.
    fileprivate var holders: [Job] = []
    private(set) var itemOutcomes: [Int: FileOperationItemOutcome] = [:]
    private(set) var currentIndex: Int?
    /// How far along the item at `currentIndex` is.
    private(set) var currentItemFraction: Double = 0
    var hasItemDetails: Bool { request.sources.count > 1 && (request.kind == .copy || request.kind == .move) }

    /// How far along the item at `index` is while it is being written; nil
    /// for an item that is waiting or finished.
    func itemFraction(at index: Int) -> Double? {
        guard isRunning, currentIndex == index, itemOutcomes[index] == nil else { return nil }
        return currentItemFraction
    }

    func itemStatus(at index: Int) -> String {
        if let outcome = itemOutcomes[index] {
            switch outcome {
            case .completed: return "Done"
            case .skipped: return "Skipped"
            case .failed: return "Failed"
            case .cancelled: return "Cancelled"
            }
        }
        if isRunning && currentIndex == index { return isPaused ? "Paused" : (request.kind == .move ? "Moving" : "Copying") }
        return "Waiting"
    }
    /// Items not yet written to their destination, keyed by display
    /// target path: what they will look like, and how far along each is.
    fileprivate(set) var ghosts: [String: Ghost] = [:]
    /// Ghost keys in source order, and how many leading sources are done, so
    /// each progress update only drops the newly finished items.
    private var ghostKeys: [String?] = []
    private var finishedCount = 0
    fileprivate let completion: (FileOperationReport) -> Void

    struct Ghost {
        let source: URL
        let target: URL
        var fraction: Double
    }

    fileprivate init(title: String, request: FileOperationRequest, completion: @escaping (FileOperationReport) -> Void) {
        self.title = title
        self.request = request
        self.completion = completion
        let planned = Dictionary(request.plannedTargets.map { ($0.source.standardizedFileURL.path, $0) },
                                 uniquingKeysWith: { first, _ in first })
        ghostKeys = request.sources.map { source in
            guard let target = planned[source.standardizedFileURL.path]?.target else { return nil }
            let key = PathUtil.pathKey(target)
            ghosts[key] = Ghost(source: source, target: target, fraction: 0)
            return key
        }
    }

    /// Takes in a progress update: the current item's ghost moves on, and
    /// items before it are written, so their ghosts go.
    func apply(_ update: FileOperationProgress, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        if let start = sampleTime, now - start >= 1 {
            let delta = update.bytesTransferred - sampleBytes
            if delta > 0 {
                let rate = Double(delta) / (now - start)
                speed = speed.map { $0 * 0.6 + rate * 0.4 } ?? rate
                lastTransferTime = now
            }
            sampleTime = now
            sampleBytes = update.bytesTransferred
        } else if sampleTime == nil {
            sampleTime = now
            sampleBytes = update.bytesTransferred
        }
        fraction = update.fraction
        current = update.currentName
        bytesCompleted = update.bytesCompleted
        bytesTotal = update.bytesTotal
        if request.sources.indices.contains(update.completed), !update.currentName.isEmpty {
            currentIndex = update.completed
            currentItemFraction = update.itemFraction
            if let outcome = update.itemOutcome { itemOutcomes[update.completed] = outcome }
        } else {
            currentIndex = nil
        }
        guard !ghosts.isEmpty else { return }
        let completed = min(update.completed, ghostKeys.count)
        while finishedCount < completed {
            if let key = ghostKeys[finishedCount] { ghosts[key] = nil }
            finishedCount += 1
        }
        if let target = update.currentTarget.map(PathUtil.pathKey), ghosts[target] != nil {
            ghosts[target]?.fraction = update.itemFraction
            if update.itemFraction >= 1 { ghosts[target] = nil }
        }
    }

    fileprivate func resetSpeed() {
        sampleTime = nil
        speed = nil
        lastTransferTime = nil
    }

    var currentSpeed: Double? {
        guard !isPaused, let speed, let lastTransferTime,
              ProcessInfo.processInfo.systemUptime - lastTransferTime < 3 else { return nil }
        return speed
    }
}

/// Copies, moves and deletes wait their turn in one queue, as Opus's copy
/// queues do, so two big copies do not fight over the same disk. The jobs bar
/// lists them with progress and lets each be cancelled. Used from the main
/// thread only.
final class JobQueue {
    nonisolated(unsafe) static let shared = JobQueue()
    static let reportKey = "report"

    private(set) var jobs: [Job] = []
    private let engine = FileOperations()

    static func title(for request: FileOperationRequest) -> String {
        let count = request.sources.count
        let what = count == 1 ? "“\(request.sources[0].lastPathComponent)”" : "\(count) items"
        let place = request.destination.map { " to “\($0.lastPathComponent)”" } ?? ""
        switch request.kind {
        case .copy: return "Copying \(what)\(place)"
        case .alias: return "Creating aliases for \(what)\(place)"
        case .symlink: return "Creating symbolic links for \(what)\(place)"
        case .move: return "Moving \(what)\(place)"
        case .trash: return "Trashing \(what)"
        case .delete: return "Deleting \(what)"
        case .duplicate: return "Duplicating \(what)"
        case .rename: return "Renaming \(what)"
        case .newFolder: return "Creating a folder"
        }
    }

    /// Test hook: while set, no job starts or resumes on its own.
    var isHeldForTest = false {
        didSet { if !isHeldForTest { startNext() } }
    }

    @discardableResult
    func enqueue(_ request: FileOperationRequest, completion: @escaping (FileOperationReport) -> Void) -> Job {
        let job = Job(title: Self.title(for: request), request: request, completion: completion)
        job.lane = JobLanes.lane(for: request, others: jobs.map { ($0.request, $0.lane) })
        job.holders = JobLanes.holders(for: request, others: jobs.map(\.request)).map { jobs[$0] }
        jobs.append(job)
        changed()
        startNext()
        return job
    }

    func cancel(_ job: Job) {
        job.cancel.set()
        job.pause.resume()
        if !job.isRunning, let index = jobs.firstIndex(where: { $0 === job }) {
            jobs.remove(at: index)
            var report = FileOperationReport(kind: job.request.kind)
            report.cancelled = true
            job.completion(report)
            changed()
            startNext()
        }
    }

    /// Pausing hands the job's turn to the next one in its queue. Resuming
    /// while another job in that queue runs waits for it; Run Now does not.
    func togglePause(_ job: Job) {
        if job.wantsResume {
            job.wantsResume = false
        } else if job.isPaused {
            if job.isRunning, let index = jobs.firstIndex(where: { $0 === job }),
               JobLanes.resumeMustWait(index, in: slots) {
                job.wantsResume = true
            } else {
                job.pause.resume()
            }
        } else {
            job.pause.pause()
        }
        job.resetSpeed()
        changed()
        startNext()
    }

    /// Whether Run Now applies: the job is waiting, or paused behind another,
    /// and no earlier job is using its files.
    func canRunNow(_ job: Job) -> Bool {
        guard let index = jobs.firstIndex(where: { $0 === job }), !isBlocked(job) else { return false }
        if !job.isRunning { return true }
        return job.isPaused && JobLanes.resumeMustWait(index, in: slots)
    }

    private func isBlocked(_ job: Job) -> Bool {
        job.holders.contains { holder in jobs.contains { $0 === holder } }
    }

    /// Starts a waiting job, or resumes a paused one, alongside whatever runs.
    func runNow(_ job: Job) {
        guard jobs.contains(where: { $0 === job }), !isBlocked(job) else { return }
        if job.isRunning {
            job.wantsResume = false
            if job.isPaused { job.pause.resume() }
            job.resetSpeed()
        } else {
            start(job)
        }
        changed()
    }

    private var slots: [JobLanes.Slot] {
        jobs.map { JobLanes.Slot(lane: $0.lane, started: $0.isRunning, paused: $0.isPaused,
                                 wantsResume: $0.wantsResume, blocked: isBlocked($0)) }
    }

    /// Items still on their way into `folder`, from every queued job.
    func ghosts(in folder: URL) -> [Job.Ghost] {
        let path = PathUtil.pathKey(folder)
        return jobs.flatMap { $0.ghosts.values.filter { PathUtil.pathKey($0.target.deletingLastPathComponent()) == path } }
    }

    /// How far along the copy to `url` is, when it is still being written.
    func ghostFraction(for url: URL) -> Double? {
        ghost(for: url)?.fraction
    }

    func ghost(for url: URL) -> Job.Ghost? {
        guard jobs.contains(where: { !$0.ghosts.isEmpty }) else { return nil }
        let key = PathUtil.pathKey(url)
        for job in jobs { if let ghost = job.ghosts[key] { return ghost } }
        return nil
    }

    private func startNext() {
        guard !isHeldForTest else { return }
        let ready = JobLanes.ready(slots).map { jobs[$0] }
        guard !ready.isEmpty else { return }
        for job in ready {
            if job.isRunning {
                job.wantsResume = false
                job.pause.resume()
                job.resetSpeed()
            } else {
                start(job)
            }
        }
        changed()
    }

    private func start(_ job: Job) {
        job.isRunning = true
        let flag = job.cancel
        engine.run(job.request, isCancelled: { flag.isSet }, pause: job.pause, progress: { [weak self, weak job] update in
            guard let job else { return }
            job.apply(update)
            self?.progressChanged()
        }, completion: { [weak self] report in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.jobs.removeAll { $0 === job }
                self.changed()
                // Before the completion, so listeners hear of it before the caller resumes.
                NotificationCenter.default.post(name: .fileOperationFinished, object: nil,
                                                userInfo: [Self.reportKey: report])
                job.completion(report)
                self.startNext()
            }
        })
    }

    private func changed() {
        pendingProgress?.cancel()
        pendingProgress = nil
        lastPost = Date()
        NotificationCenter.default.post(name: .jobsChanged, object: nil)
    }

    private var lastPost = Date.distantPast
    private var pendingProgress: DispatchWorkItem?

    /// Progress can arrive once per file, thousands of times for a quick move,
    /// and every pane reacts to the notification, so post it at most ten
    /// times a second, always ending with the latest state.
    private func progressChanged() {
        let wait = 0.1 - Date().timeIntervalSince(lastPost)
        guard wait > 0 else { return changed() }
        guard pendingProgress == nil else { return }
        let work = DispatchWorkItem { [weak self] in self?.changed() }
        pendingProgress = work
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: work)
    }
}

/// The strip at the bottom of the Lister that lists running and waiting jobs.
/// It takes no room while the queue is empty.
final class JobsBar: NSStackView {
    /// Fast operations should not briefly resize both file displays.
    var presentationDelay: TimeInterval = 0.3
    private var pendingPresentation: DispatchWorkItem?
    private(set) var presentationCount = 0
    private var expanded = false
    private var expandedItems: Set<ObjectIdentifier> = []
    /// What decides the rows' layout: which jobs, which of them run, and which
    /// can be run now. Progress alone updates the rows in place.
    private var displayedLayout: [String] = []
    private static func layoutKey(_ jobs: [Job]) -> [String] {
        jobs.map { "\(ObjectIdentifier($0).hashValue):\($0.isRunning):\(JobQueue.shared.canRunNow($0))" }
    }
    private var rows: [JobRow] = []
    private var refreshTimer: Timer?
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        orientation = .vertical
        spacing = 0
        alignment = .leading
        distribution = .fill
        isHidden = true
        NotificationCenter.default.addObserver(forName: .jobsChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func refresh() {
        let jobs = JobQueue.shared.jobs
        if jobs.isEmpty {
            pendingPresentation?.cancel()
            pendingPresentation = nil
            isHidden = true
            expanded = false
            expandedItems.removeAll()
            displayedLayout = []
            rebuild([])
            refreshTimer?.invalidate()
            refreshTimer = nil
        } else if isHidden && presentationDelay > 0 {
            guard pendingPresentation == nil else { return }
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.pendingPresentation = nil
                guard !JobQueue.shared.jobs.isEmpty else { return }
                self.presentationCount += 1
                self.isHidden = false
                self.refresh()
            }
            pendingPresentation = work
            DispatchQueue.main.asyncAfter(deadline: .now() + presentationDelay, execute: work)
            return
        }
        isHidden = jobs.isEmpty
        if !jobs.isEmpty && refreshTimer == nil {
            refreshTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.rows.forEach { $0.update() } }
            }
        }
        // Rows are updated in place: rebuilding them on every progress tick
        // would swallow clicks on their buttons.
        let layout = Self.layoutKey(jobs)
        if layout == displayedLayout {
            rows.forEach { $0.update() }
            itemViews.forEach { $0.update() }
            return
        }
        displayedLayout = layout
        let identities = Set(jobs.map(ObjectIdentifier.init))
        expandedItems.formIntersection(identities)
        rebuild(jobs)
    }

    private func rebuild(_ jobs: [Job]) {
        arrangedSubviews.forEach { removeArrangedSubview($0); $0.removeFromSuperview() }
        rows = []
        itemViews = []
        guard !jobs.isEmpty else { return }
        // Every started job gets a full row; jobs can run side by side.
        let started = jobs.filter(\.isRunning)
        let active = started.isEmpty ? [jobs[0]] : started
        let waiting = jobs.filter { job in !active.contains { $0 === job } }
        for (index, job) in active.enumerated() {
            let last = index == active.count - 1
            let row = JobRow(job: job, active: true, waitingCount: last ? waiting.count : 0, expanded: expanded,
                             itemsExpanded: expandedItems.contains(ObjectIdentifier(job)), toggleItems: { [weak self] in
                self?.toggleItems(job)
            }, toggleQueue: { [weak self] in
                guard let self else { return }
                self.expanded.toggle()
                self.rebuild(JobQueue.shared.jobs)
            })
            rows.append(row)
            addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
            if expandedItems.contains(ObjectIdentifier(job)) {
                let details = JobItemsView(job: job)
                itemViews.append(details)
                addArrangedSubview(details)
                details.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
            }
        }
        if expanded && !waiting.isEmpty {
            let scroll = NSScrollView()
            scroll.hasVerticalScroller = true
            scroll.drawsBackground = false
            let list = NSStackView()
            list.orientation = .vertical
            list.spacing = 0
            list.alignment = .leading
            scroll.documentView = list
            list.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                list.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
                list.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
                list.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            ])
            for job in waiting {
                let waitingRow = JobRow(job: job, active: false, itemsExpanded: expandedItems.contains(ObjectIdentifier(job)), toggleItems: { [weak self] in
                    self?.toggleItems(job)
                })
                rows.append(waitingRow)
                list.addArrangedSubview(waitingRow)
                waitingRow.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
                if expandedItems.contains(ObjectIdentifier(job)) {
                    let details = JobItemsView(job: job)
                    itemViews.append(details)
                    list.addArrangedSubview(details)
                    details.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
                }
            }
            addArrangedSubview(scroll)
            scroll.translatesAutoresizingMaskIntoConstraints = false
            scroll.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
            let detailHeight = waiting.filter { expandedItems.contains(ObjectIdentifier($0)) }
                .reduce(0) { $0 + min($1.request.sources.count, 4) * 24 }
            scroll.heightAnchor.constraint(equalToConstant: CGFloat(min(waiting.count * 28 + detailHeight, 160))).isActive = true
        }
    }

    private var itemViews: [JobItemsView] = []
    private func toggleItems(_ job: Job) {
        let id = ObjectIdentifier(job)
        if expandedItems.contains(id) { expandedItems.remove(id) } else { expandedItems.insert(id) }
        rebuild(JobQueue.shared.jobs)
    }

    /// Test hook: how many rows the bar shows.
    var rowCount: Int { rows.count }

    /// Test hook: the text of each row.
    var rowTexts: [String] { rows.map(\.text) }
    func toggleExpandedForTest() { expanded.toggle(); rebuild(JobQueue.shared.jobs) }
    func toggleItemsForTest(_ job: Job) { rows.first { $0.job === job }?.clickItemsForTest() }
    /// Test hook: clicks the job's Run Now button; false when it has none.
    func runNowForTest(_ job: Job) -> Bool { rows.first { $0.job === job }?.clickRunNowForTest() ?? false }
    var itemDetailTexts: [[String]] { itemViews.map { view in
        view.job.request.sources.indices.map { "\(view.job.request.sources[$0].lastPathComponent): \(view.job.itemStatus(at: $0))" }
    } }
    /// Test hook: per expanded job, the bar value shown for each item.
    var itemBarValues: [[Double?]] { itemViews.map { $0.update(); return $0.itemBarValues } }
    var queueCanScroll: Bool {
        layoutSubtreeIfNeeded()
        guard let scroll = arrangedSubviews.compactMap({ $0 as? NSScrollView }).first,
              let document = scroll.documentView else { return false }
        return document.frame.height > scroll.contentView.bounds.height
    }
}

private final class JobRow: NSView {
    let job: Job
    private let label = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")
    private let bar = NSProgressIndicator()
    private let pauseButton = NSButton(title: "", target: nil, action: nil)
    private let queueButton = NSButton(title: "", target: nil, action: nil)
    private let itemsButton = NSButton(title: "", target: nil, action: nil)
    private let runNowButton = NSButton(title: "", target: nil, action: nil)
    private let toggleQueue: (() -> Void)?
    private let toggleItems: (() -> Void)?

    var text: String { label.stringValue + " " + detail.stringValue }

    init(job: Job, active: Bool, waitingCount: Int = 0, expanded: Bool = false, itemsExpanded: Bool = false,
         toggleItems: (() -> Void)? = nil, toggleQueue: (() -> Void)? = nil) {
        self.job = job
        self.toggleQueue = toggleQueue
        self.toggleItems = toggleItems
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 28).isActive = true

        label.font = .systemFont(ofSize: 11)
        label.lineBreakMode = .byTruncatingMiddle
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        detail.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        detail.textColor = .secondaryLabelColor
        detail.setContentHuggingPriority(.required, for: .horizontal)

        bar.style = .bar
        bar.minValue = 0
        bar.maxValue = 1
        bar.isIndeterminate = false
        bar.controlSize = .small

        pauseButton.target = self
        pauseButton.action = #selector(togglePause)
        pauseButton.isBordered = false
        pauseButton.contentTintColor = .secondaryLabelColor

        let cancel = NSButton(title: "", target: self, action: #selector(cancelJob))
        cancel.isBordered = false
        cancel.image = Symbol.image("xmark.circle.fill", size: 13)
        cancel.contentTintColor = .secondaryLabelColor
        cancel.setAccessibilityLabel("Cancel job")
        cancel.toolTip = "Cancel"

        queueButton.title = "\(expanded ? "▾" : "▸") \(waitingCount) waiting"
        queueButton.font = .systemFont(ofSize: 11)
        queueButton.isBordered = false
        queueButton.contentTintColor = .secondaryLabelColor
        queueButton.target = self
        queueButton.action = #selector(toggleQueueAction)
        queueButton.isHidden = waitingCount == 0
        queueButton.setAccessibilityLabel(expanded ? "Hide waiting jobs" : "Show waiting jobs")
        itemsButton.title = itemsExpanded ? "▾" : "▸"
        itemsButton.isBordered = false
        itemsButton.target = self
        itemsButton.action = #selector(toggleItemsAction)
        itemsButton.isHidden = !job.hasItemDetails
        itemsButton.toolTip = itemsExpanded ? "Hide items" : "Show items"
        itemsButton.setAccessibilityLabel(itemsExpanded ? "Hide job items" : "Show job items")
        bar.isHidden = !active
        pauseButton.isHidden = !active
        let canRunNow = JobQueue.shared.canRunNow(job)
        runNowButton.title = "Run Now"
        runNowButton.font = .systemFont(ofSize: 11)
        runNowButton.bezelStyle = .inline
        runNowButton.controlSize = .small
        runNowButton.target = self
        runNowButton.action = #selector(runNow)
        runNowButton.isHidden = !canRunNow
        runNowButton.toolTip = "Start this job now, alongside the running one"

        for view in [itemsButton, label, detail, bar, runNowButton, pauseButton, cancel, queueButton] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            itemsButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            itemsButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            itemsButton.widthAnchor.constraint(equalToConstant: job.hasItemDetails ? 16 : 0),
            label.leadingAnchor.constraint(equalTo: itemsButton.trailingAnchor, constant: 4),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            detail.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 8),
            detail.centerYAnchor.constraint(equalTo: centerYAnchor),
            bar.leadingAnchor.constraint(equalTo: detail.trailingAnchor, constant: 10),
            bar.widthAnchor.constraint(equalToConstant: active ? 160 : 0),
            bar.centerYAnchor.constraint(equalTo: centerYAnchor),
            runNowButton.leadingAnchor.constraint(equalTo: bar.trailingAnchor, constant: canRunNow ? 8 : 0),
            runNowButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            pauseButton.leadingAnchor.constraint(equalTo: runNowButton.trailingAnchor, constant: 8),
            pauseButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            pauseButton.widthAnchor.constraint(equalToConstant: active ? 18 : 0),
            cancel.leadingAnchor.constraint(equalTo: pauseButton.trailingAnchor, constant: 4),
            queueButton.leadingAnchor.constraint(equalTo: cancel.trailingAnchor, constant: 4),
            queueButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            queueButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            queueButton.widthAnchor.constraint(equalToConstant: waitingCount == 0 ? 0 : 80),
            cancel.centerYAnchor.constraint(equalTo: centerYAnchor),
            cancel.widthAnchor.constraint(equalToConstant: 18),
        ])
        update()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func update() {
        let state = job.wantsResume ? "Resuming next: " : (job.isPaused ? "Paused: " : (job.isRunning ? "" : "Waiting: "))
        label.stringValue = state + job.title + (job.isRunning && !job.current.isEmpty ? " — \(job.current)" : "")
        if job.isRunning && job.bytesTotal > 0 {
            detail.stringValue = "\(Format.bytes(job.bytesCompleted)) of \(Format.bytes(job.bytesTotal))"
            if let speed = job.currentSpeed {
                detail.stringValue += " · \(Format.bytes(Int64(speed)))/s"
                let remaining = Double(max(0, job.bytesTotal - job.bytesCompleted)) / speed
                if remaining > 0 && remaining < 86400 * 30 {
                    let seconds = Int(ceil(remaining))
                    let estimate = seconds < 60 ? "\(seconds) sec" : "\((seconds + 59) / 60) min"
                    detail.stringValue += " · \(estimate) left"
                }
            }
        } else {
            detail.stringValue = ""
        }
        bar.doubleValue = job.isRunning ? job.fraction : 0
        let paused = job.isPaused && !job.wantsResume
        pauseButton.image = Symbol.image(paused ? "play.circle.fill" : "pause.circle.fill", size: 13)
        pauseButton.toolTip = paused ? "Resume" : "Pause"
        pauseButton.setAccessibilityLabel(paused ? "Resume job" : "Pause job")
    }

    @objc private func runNow() { JobQueue.shared.runNow(job) }
    func clickRunNowForTest() -> Bool {
        guard !runNowButton.isHidden else { return false }
        runNowButton.performClick(nil)
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.separatorColor.setFill()
        NSRect(x: 0, y: bounds.maxY - 1, width: bounds.width, height: 1).fill()
    }

    @objc private func togglePause() {
        JobQueue.shared.togglePause(job)
    }

    @objc private func toggleQueueAction() { toggleQueue?() }
    @objc private func toggleItemsAction() { toggleItems?() }
    func clickItemsForTest() { itemsButton.performClick(nil) }

    @objc private func cancelJob() {
        JobQueue.shared.cancel(job)
    }
}

/// A bounded, view-virtualized list: large selections must not create a view per file.
private final class JobItemsView: NSScrollView, NSTableViewDataSource, NSTableViewDelegate {
    let job: Job
    private let table = NSTableView()

    init(job: Job) {
        self.job = job
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: CGFloat(min(job.request.sources.count, 4) * 24)).isActive = true
        drawsBackground = false
        hasVerticalScroller = true
        table.headerView = nil
        table.backgroundColor = .clear
        table.rowHeight = 24
        table.intercellSpacing = .zero
        table.selectionHighlightStyle = .none
        let name = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        name.title = "Item"
        name.resizingMask = .autoresizingMask
        let state = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("state"))
        state.title = "Status"
        state.width = 150
        state.minWidth = 150
        state.maxWidth = 150
        table.addTableColumn(name)
        table.addTableColumn(state)
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        documentView = table
    }

    required init?(coder: NSCoder) { fatalError("not used") }
    func update() { table.reloadData() }
    func numberOfRows(in tableView: NSTableView) -> Int { job.request.sources.count }
    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        guard let column else { return nil }
        let id = column.identifier
        if id.rawValue == "state" {
            let cell = tableView.makeView(withIdentifier: id, owner: nil) as? JobItemStatusView ?? JobItemStatusView()
            cell.identifier = id
            cell.show(status: job.itemStatus(at: row), fraction: job.itemFraction(at: row), paused: job.isPaused)
            return cell
        }
        let field = tableView.makeView(withIdentifier: id, owner: nil) as? NSTextField ?? NSTextField(labelWithString: "")
        field.identifier = id
        field.font = .systemFont(ofSize: 11)
        field.lineBreakMode = .byTruncatingMiddle
        field.stringValue = "    " + job.request.sources[row].lastPathComponent
        field.textColor = .labelColor
        return field
    }

    /// Test hook: the bar shown for each item, nil where the item shows only its status.
    var itemBarValues: [Double?] {
        (0..<table.numberOfRows).map { row in
            (table.view(atColumn: 1, row: row, makeIfNecessary: true) as? JobItemStatusView)?.barValue
        }
    }
}

/// An item's status in the job's item list: a bar for the file being written,
/// otherwise its state in words.
private final class JobItemStatusView: NSView {
    private let label = NSTextField(labelWithString: "")
    private let bar = NSProgressIndicator()
    private var percentWidth: NSLayoutConstraint!
    private var barBeforeLabel: NSLayoutConstraint!
    private var fullWidth: NSLayoutConstraint!

    var barValue: Double? { bar.isHidden ? nil : bar.doubleValue }

    init() {
        super.init(frame: .zero)
        label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        label.textColor = .secondaryLabelColor
        label.lineBreakMode = .byTruncatingTail
        bar.style = .bar
        bar.controlSize = .small
        bar.isIndeterminate = false
        bar.minValue = 0
        bar.maxValue = 1
        for view in [bar, label] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: leadingAnchor),
            bar.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        percentWidth = label.widthAnchor.constraint(equalToConstant: 44)
        barBeforeLabel = bar.trailingAnchor.constraint(equalTo: label.leadingAnchor, constant: -6)
        fullWidth = label.leadingAnchor.constraint(equalTo: leadingAnchor)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func show(status: String, fraction: Double?, paused: Bool) {
        if let fraction {
            bar.isHidden = false
            bar.doubleValue = fraction
            label.alignment = .right
            label.stringValue = paused ? "Paused" : "\(Int((fraction * 100).rounded(.down)))%"
        } else {
            bar.isHidden = true
            label.alignment = .left
            label.stringValue = status
        }
        // Deactivate before activating so the two layouts never conflict.
        if fraction == nil {
            NSLayoutConstraint.deactivate([percentWidth, barBeforeLabel])
            fullWidth.isActive = true
        } else {
            fullWidth.isActive = false
            NSLayoutConstraint.activate([percentWidth, barBeforeLabel])
        }
    }
}
