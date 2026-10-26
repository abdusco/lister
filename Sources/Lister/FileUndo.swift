import AppKit
import ListerCore

/// A window's sequential Mac undo/redo history for successful file operations.
/// Text editors retain their own undo manager through the responder chain.
final class FileUndo {
    let manager = UndoManager()
    var didChange: (() -> Void)?
    var didFail: ((FileOperationReport) -> Void)?
    private let engine = FileOperations()

    init() {
        manager.levelsOfUndo = 100
        manager.groupsByEvent = false
    }

    func record(_ report: FileOperationReport) {
        let name: String
        switch report.kind {
        case .trash: name = "Move to Trash"
        case .rename: name = "Rename"
        case .copy: name = "Copy"
        case .alias: name = "Create Alias"
        case .symlink: name = "Create Symbolic Link"
        case .move: name = "Move"
        case .duplicate: name = "Duplicate"
        case .newFolder: name = "New Folder"
        case .delete: return
        }
        record(report.undoSteps, name: name)
    }

    private func record(_ steps: [FileUndoStep], name: String) {
        guard !steps.isEmpty else { return }
        let newGroup = !manager.isUndoing && !manager.isRedoing
        if newGroup { manager.beginUndoGrouping() }
        manager.registerUndo(withTarget: self) { target in target.apply(steps, name: name) }
        manager.setActionName(name)
        if newGroup { manager.endUndoGrouping() }
    }

    private func apply(_ steps: [FileUndoStep], name: String) {
        let report = engine.applyUndo(steps)
        record(report.undoSteps, name: name)
        didChange?()
        if !report.failures.isEmpty { didFail?(report) }
    }
}
