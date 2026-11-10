import Foundation

extension FileOperations {

    /// Performs a batch rename planned by `BatchRename`, inside one folder.
    ///
    /// The steps are ordered so nothing is overwritten (see
    /// `BatchRename.steps`). If a step fails, the items already moved aside to
    /// temporary names are put back where they started rather than being left
    /// under a hidden `.rename-` name.
    ///
    /// `succeeded` holds the final URLs; `failures` the items that could not be
    /// renamed, keyed by their original URL.
    public func applyRenames(_ entries: [BatchRename.Entry], in folder: URL) -> FileOperationReport {
        var report = FileOperationReport(kind: .rename)
        let manager = FileManager.default
        let steps = BatchRename.steps(for: entries)

        // Where each item currently is, by the name it started with, so a
        // failure can send it home.
        var origin: [String: String] = [:]      // current name → starting name

        func url(_ name: String) -> URL { folder.appendingPathComponent(name) }

        for step in steps {
            do {
                try manager.moveItem(at: url(step.from), to: url(step.to))
                report.undoSteps.insert(.landedMove(from: url(step.to), to: url(step.from)), at: 0)
                origin[step.to] = origin.removeValue(forKey: step.from) ?? step.from
            } catch {
                let start = origin[step.from] ?? step.from
                report.failures.append(FileOperationFailure(url: url(start), message: error.localizedDescription))
                // Put back anything left under a temporary name.
                for (current, starting) in origin where current.hasPrefix(".rename-") {
                    do {
                        try manager.moveItem(at: url(current), to: url(starting))
                        report.undoSteps.insert(.landedMove(from: url(starting), to: url(current)), at: 0)
                    } catch { /* Keep the completed journal for recovery. */ }
                }
                return report
            }
        }

        for step in steps where !step.to.hasPrefix(".rename-") {
            report.succeeded.append(url(step.to))
        }
        return report
    }
}
