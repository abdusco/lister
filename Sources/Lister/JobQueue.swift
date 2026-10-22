import AppKit
import ListerCore

extension Notification.Name {
    static let jobsChanged = Notification.Name("lister.jobsChanged")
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
    var fraction: Double = 0
    var current = ""
    var isRunning = false
    fileprivate let completion: (FileOperationReport) -> Void

    fileprivate init(title: String, request: FileOperationRequest, completion: @escaping (FileOperationReport) -> Void) {
        self.title = title
        self.request = request
        self.completion = completion
    }
}

/// Copies, moves and deletes wait their turn in one queue, as Opus's copy
/// queues do, so two big copies do not fight over the same disk. The jobs bar
/// lists them with progress and lets each be cancelled. Used from the main
/// thread only.
final class JobQueue {
    nonisolated(unsafe) static let shared = JobQueue()

    private(set) var jobs: [Job] = []
    private let engine = FileOperations()

    static func title(for request: FileOperationRequest) -> String {
        let count = request.sources.count
        let what = count == 1 ? "“\(request.sources[0].lastPathComponent)”" : "\(count) items"
        let place = request.destination.map { " to “\($0.lastPathComponent)”" } ?? ""
        switch request.kind {
        case .copy: return "Copying \(what)\(place)"
        case .alias: return "Creating aliases for \(what)\(place)"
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
        if !job.isRunning, let index = jobs.firstIndex(where: { $0 === job }) {
            jobs.remove(at: index)
            var report = FileOperationReport(kind: job.request.kind)
            report.cancelled = true
            job.completion(report)
            changed()
        }
    }

    private func startNext() {
        guard !jobs.contains(where: \.isRunning), let job = jobs.first else { return }
        job.isRunning = true
        let flag = job.cancel
        engine.run(job.request, isCancelled: { flag.isSet }, progress: { [weak self, weak job] update in
            guard let job else { return }
            job.fraction = update.fraction
            job.current = update.currentName
            self?.changed()
        }, completion: { [weak self] report in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.jobs.removeAll { $0 === job }
                self.changed()
                job.completion(report)
                self.startNext()
            }
        })
    }

    private func changed() {
        NotificationCenter.default.post(name: .jobsChanged, object: nil)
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
        arrangedSubviews.forEach { removeArrangedSubview($0); $0.removeFromSuperview() }
        isHidden = jobs.isEmpty
        for job in jobs {
            let row = JobRow(job: job)
            addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        }
    }

    /// Test hook: how many rows the bar shows.
    var rowCount: Int { arrangedSubviews.count }
}

private final class JobRow: NSView {
    private let job: Job

    init(job: Job) {
        self.job = job
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 28).isActive = true

        let label = NSTextField(labelWithString: job.isRunning && !job.current.isEmpty
                                ? "\(job.title) — \(job.current)" : (job.isRunning ? job.title : "Waiting: \(job.title)"))
        label.font = .systemFont(ofSize: 11)
        label.lineBreakMode = .byTruncatingMiddle
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let bar = NSProgressIndicator()
        bar.style = .bar
        bar.isIndeterminate = !job.isRunning
        bar.minValue = 0
        bar.maxValue = 1
        bar.doubleValue = job.fraction
        if !job.isRunning { bar.isIndeterminate = false; bar.doubleValue = 0 }
        bar.controlSize = .small

        let cancel = NSButton(title: "", target: self, action: #selector(cancelJob))
        cancel.isBordered = false
        cancel.image = Symbol.image("xmark.circle.fill", size: 13)
        cancel.contentTintColor = .secondaryLabelColor
        cancel.setAccessibilityLabel("Cancel job")
        cancel.toolTip = "Cancel"

        for view in [label, bar, cancel] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            bar.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 10),
            bar.widthAnchor.constraint(equalToConstant: 160),
            bar.centerYAnchor.constraint(equalTo: centerYAnchor),
            cancel.leadingAnchor.constraint(equalTo: bar.trailingAnchor, constant: 8),
            cancel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            cancel.centerYAnchor.constraint(equalTo: centerYAnchor),
            cancel.widthAnchor.constraint(equalToConstant: 18),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.separatorColor.setFill()
        NSRect(x: 0, y: bounds.maxY - 1, width: bounds.width, height: 1).fill()
    }

    @objc private func cancelJob() {
        JobQueue.shared.cancel(job)
    }
}
