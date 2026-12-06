import Foundation

/// Where a queued file operation waits, following Opus's copy queues: only
/// operations that move data between places wait their turn, in one queue per
/// physical device, and queues run side by side.
public enum JobLane: Hashable, Sendable {
    /// Runs as soon as it is queued: trash, delete, rename, links, a new
    /// folder, a move within one volume.
    case immediate
    /// Waits behind earlier jobs with the same key.
    case queue(String)
}

/// The disk a location lives on, as far as queueing cares.
public struct StorageDevice: Hashable, Sendable {
    /// Same for every volume on one physical disk (or one server).
    public let device: String
    /// Distinguishes volumes on that disk; a move between them copies data.
    public let volume: String
    /// A fixed internal disk. Removable, external and network storage is not.
    public let isFixed: Bool

    public init(device: String, volume: String, isFixed: Bool) {
        self.device = device
        self.volume = volume
        self.isFixed = isFixed
    }

    /// Looks up the disk holding `url`, or the nearest existing folder above it.
    public static func of(_ url: URL) -> StorageDevice? {
        if let endpoint = RemoteEndpoint(url: url) {
            let key = "\(endpoint.scheme.rawValue)://\(endpoint.host)"
            return StorageDevice(device: key, volume: key, isFixed: false)
        }
        guard url.isFileURL else { return nil }
        var probe = url.standardizedFileURL
        var info = statfs()
        while statfs(probe.path, &info) != 0 {
            let parent = probe.deletingLastPathComponent()
            if parent.path == probe.path { return nil }
            probe = parent
        }
        let from = withUnsafeBytes(of: info.f_mntfromname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let mount = withUnsafeBytes(of: info.f_mntonname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let values = try? probe.resourceValues(forKeys: [.volumeIsInternalKey, .volumeIsRemovableKey,
                                                         .volumeIsEjectableKey, .volumeIsLocalKey])
        let isFixed = values?.volumeIsLocal != false && values?.volumeIsInternal == true
            && values?.volumeIsRemovable != true && values?.volumeIsEjectable != true
        return StorageDevice(device: wholeDisk(from) ?? from, volume: mount, isFixed: isFixed)
    }

    /// `/dev/disk4s1` → `disk4`: partitions and APFS volumes share their disk.
    static func wholeDisk(_ source: String) -> String? {
        guard source.hasPrefix("/dev/") else { return nil }
        var name = source.dropFirst(5)
        if name.hasPrefix("r") { name = name.dropFirst() }
        guard name.hasPrefix("disk") else { return nil }
        let digits = name.dropFirst(4).prefix { $0.isNumber }
        return digits.isEmpty ? nil : "disk" + digits
    }
}

public enum JobLanes {

    /// The lane a new operation takes. `others` are the jobs already in the
    /// list, oldest first; an operation touching what one of them reads or
    /// writes waits in that job's queue rather than pulling files from under it.
    public static func lane(for request: FileOperationRequest,
                            others: [(request: FileOperationRequest, lane: JobLane)] = [],
                            device: (URL) -> StorageDevice? = StorageDevice.of) -> JobLane {
        let touched = touchedPaths(request)
        for other in others.reversed() {
            guard case .queue = other.lane else { continue }
            if overlaps(touched, touchedPaths(other.request)) { return other.lane }
        }
        return baseLane(for: request, device: device)
    }

    static func baseLane(for request: FileOperationRequest, device: (URL) -> StorageDevice?) -> JobLane {
        let folder: URL
        switch request.kind {
        case .trash, .delete, .rename, .newFolder, .alias, .symlink:
            return .immediate
        case .duplicate:
            guard let first = request.sources.first else { return .immediate }
            folder = first.deletingLastPathComponent()
        case .copy, .move:
            guard let destination = request.destination else { return .immediate }
            folder = destination
        }
        guard let target = device(folder) else { return .queue("path:" + folder.standardizedFileURL.path) }
        let sources = request.sources.map { device($0.deletingLastPathComponent()) }
        if request.kind == .move, sources.allSatisfy({ $0?.volume == target.volume }) { return .immediate }
        if !target.isFixed { return .queue(target.device) }
        if let removable = sources.compactMap({ $0 }).first(where: { !$0.isFixed }) { return .queue(removable.device) }
        return .queue(target.device)
    }

    /// Paths an operation reads or writes: its sources and where they land.
    static func touchedPaths(_ request: FileOperationRequest) -> [String] {
        var paths = request.sources.map { $0.standardizedFileURL.path }
        switch request.kind {
        case .copy, .move, .alias, .symlink:
            if let destination = request.destination {
                paths += request.sources.map { destination.appendingPathComponent($0.lastPathComponent).standardizedFileURL.path }
            }
        case .rename:
            if let name = request.newName, let source = request.sources.first {
                paths.append(source.deletingLastPathComponent().appendingPathComponent(name).standardizedFileURL.path)
            }
        case .newFolder:
            if let destination = request.destination { paths.append(destination.standardizedFileURL.path) }
        case .trash, .delete, .duplicate:
            break
        }
        return paths
    }

    /// Whether any path in `a` is, contains or is inside any path in `b`.
    static func overlaps(_ a: [String], _ b: [String]) -> Bool {
        func within(_ path: String, _ folder: String) -> Bool {
            path == folder || path.hasPrefix(folder.hasSuffix("/") ? folder : folder + "/")
        }
        return a.contains { x in b.contains { y in within(x, y) || within(y, x) } }
    }

    /// Indices of the `others` whose files `request` reads or writes; it must
    /// not start until they are gone, paused or not.
    public static func holders(for request: FileOperationRequest, others: [FileOperationRequest]) -> [Int] {
        let touched = touchedPaths(request)
        return others.indices.filter { overlaps(touched, touchedPaths(others[$0])) }
    }

    /// One job as the scheduler sees it.
    public struct Slot: Sendable {
        public let lane: JobLane
        public let started: Bool
        public let paused: Bool
        public let wantsResume: Bool
        /// Waiting for a job that holds its files.
        public let blocked: Bool

        public init(lane: JobLane, started: Bool, paused: Bool, wantsResume: Bool = false, blocked: Bool = false) {
            self.lane = lane
            self.started = started
            self.paused = paused
            self.wantsResume = wantsResume
            self.blocked = blocked
        }

        /// Holding its queue's turn: started and not paused.
        var isActive: Bool { started && !paused }
    }

    /// The jobs to start, or to resume, now. A paused job gives up its turn;
    /// asked to resume while another job in its queue runs, it waits for that
    /// one and goes before the jobs queued after it. A blocked job waits.
    public static func ready(_ slots: [Slot]) -> [Int] {
        var result: [Int] = []
        var busy = Set<JobLane>()
        for slot in slots where slot.lane != .immediate && slot.isActive { busy.insert(slot.lane) }
        for (index, slot) in slots.enumerated() where !slot.blocked {
            if slot.lane == .immediate {
                if !slot.started { result.append(index) }
                continue
            }
            guard !busy.contains(slot.lane) else { continue }
            if !slot.started || (slot.paused && slot.wantsResume) {
                result.append(index)
                // Queued paused, it starts paused and leaves the turn free.
                if !(slot.paused && !slot.wantsResume) { busy.insert(slot.lane) }
            }
        }
        return result
    }

    /// Whether resuming the job at `index` has to wait for another job in its queue.
    public static func resumeMustWait(_ index: Int, in slots: [Slot]) -> Bool {
        let lane = slots[index].lane
        guard lane != .immediate else { return false }
        return slots.indices.contains { $0 != index && slots[$0].lane == lane && slots[$0].isActive }
    }
}
