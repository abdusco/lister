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
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
    func set() { lock.lock(); value = true; lock.unlock() }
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
    var isRunning = false
    var isPaused: Bool { pause.isPaused }
    /// Items not yet written to their destination, keyed by standardized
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
            let key = PathUtil.identity(target)
            ghosts[key] = Ghost(source: source, target: target, fraction: 0)
            return key
        }
    }

    /// Takes in a progress update: the current item's ghost moves on, and
    /// items before it are written, so their ghosts go.
    fileprivate func apply(_ update: FileOperationProgress) {
        fraction = update.fraction
        current = update.currentName
        bytesCompleted = update.bytesCompleted
        bytesTotal = update.bytesTotal
        guard !ghosts.isEmpty else { return }
        let completed = min(update.completed, ghostKeys.count)
        while finishedCount < completed {
            if let key = ghostKeys[finishedCount] { ghosts[key] = nil }
            finishedCount += 1
        }
        if let target = update.currentTarget.map(PathUtil.identity), ghosts[target] != nil {
            ghosts[target]?.fraction = update.itemFraction
            if update.itemFraction >= 1 { ghosts[target] = nil }
        }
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

    @discardableResult
    func enqueue(_ request: FileOperationRequest, completion: @escaping (FileOperationReport) -> Void) -> Job {
        let job = Job(title: Self.title(for: request), request: request, completion: completion)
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
        }
    }

    func togglePause(_ job: Job) {
        if job.isPaused { job.pause.resume() } else { job.pause.pause() }
        changed()
    }

    /// Items still on their way into `folder`, from every queued job.
    func ghosts(in folder: URL) -> [Job.Ghost] {
        let path = PathUtil.identity(folder)
        return jobs.flatMap { $0.ghosts.values.filter { PathUtil.identity($0.target.deletingLastPathComponent()) == path } }
    }

    /// How far along the copy to `url` is, when it is still being written.
    func ghostFraction(for url: URL) -> Double? {
        let key = PathUtil.identity(url)
        for job in jobs { if let ghost = job.ghosts[key] { return ghost.fraction } }
        return nil
    }

    private func startNext() {
        guard !jobs.contains(where: \.isRunning), let job = jobs.first else { return }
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
        // Rows are updated in place: rebuilding them on every progress tick
        // would swallow clicks on their buttons.
        let existing = arrangedSubviews.compactMap { $0 as? JobRow }
        if existing.map(\.job).elementsEqual(jobs, by: ===) {
            existing.forEach { $0.update() }
            return
        }
        arrangedSubviews.forEach { removeArrangedSubview($0); $0.removeFromSuperview() }
        for job in jobs {
            let row = JobRow(job: job)
            addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        }
    }

    /// Test hook: how many rows the bar shows.
    var rowCount: Int { arrangedSubviews.count }

    /// Test hook: the text of each row.
    var rowTexts: [String] { arrangedSubviews.compactMap { ($0 as? JobRow)?.text } }
}

private final class JobRow: NSView {
    let job: Job
    private let label = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")
    private let bar = NSProgressIndicator()
    private let pauseButton = NSButton(title: "", target: nil, action: nil)

    var text: String { label.stringValue + " " + detail.stringValue }

    init(job: Job) {
        self.job = job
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

        for view in [label, detail, bar, pauseButton, cancel] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            detail.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 8),
            detail.centerYAnchor.constraint(equalTo: centerYAnchor),
            bar.leadingAnchor.constraint(equalTo: detail.trailingAnchor, constant: 10),
            bar.widthAnchor.constraint(equalToConstant: 160),
            bar.centerYAnchor.constraint(equalTo: centerYAnchor),
            pauseButton.leadingAnchor.constraint(equalTo: bar.trailingAnchor, constant: 8),
            pauseButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            pauseButton.widthAnchor.constraint(equalToConstant: 18),
            cancel.leadingAnchor.constraint(equalTo: pauseButton.trailingAnchor, constant: 4),
            cancel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            cancel.centerYAnchor.constraint(equalTo: centerYAnchor),
            cancel.widthAnchor.constraint(equalToConstant: 18),
        ])
        update()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func update() {
        let state = job.isPaused ? "Paused: " : (job.isRunning ? "" : "Waiting: ")
        label.stringValue = state + job.title + (job.isRunning && !job.current.isEmpty ? " — \(job.current)" : "")
        if job.isRunning && job.bytesTotal > 0 {
            detail.stringValue = "\(Format.bytes(job.bytesCompleted)) of \(Format.bytes(job.bytesTotal))"
        } else {
            detail.stringValue = ""
        }
        bar.doubleValue = job.isRunning ? job.fraction : 0
        let paused = job.isPaused
        pauseButton.image = Symbol.image(paused ? "play.circle.fill" : "pause.circle.fill", size: 13)
        pauseButton.toolTip = paused ? "Resume" : "Pause"
        pauseButton.setAccessibilityLabel(paused ? "Resume job" : "Pause job")
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.separatorColor.setFill()
        NSRect(x: 0, y: bounds.maxY - 1, width: bounds.width, height: 1).fill()
    }

    @objc private func togglePause() {
        JobQueue.shared.togglePause(job)
    }

    @objc private func cancelJob() {
        JobQueue.shared.cancel(job)
    }
}
