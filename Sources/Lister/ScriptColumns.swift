import AppKit
import JavaScriptCore
import ListerCore

/// A column a script asked for with `lister.columns.add`.
struct ScriptColumnDefinition {
    let id: String
    let title: String
    let width: CGFloat
    let alignment: NSTextAlignment
    let value: JSValue
}

extension Notification.Name {
    /// Script columns were added or removed (the Scripts folder was reloaded).
    static let scriptColumnsChanged = Notification.Name("lister.scriptColumnsChanged")
}

/// Columns contributed by scripts in the Scripts folder, shown in Details
/// view next to the built-in ones.
///
/// Values are computed on first display and cached per file, keyed on the
/// file's size and modification date so an edited file is asked about again.
/// A value function may return a promise; the cell fills in when it settles.
final class ScriptColumns {
    static let shared = ScriptColumns()
    static let prefix = "script."

    struct Column {
        /// The table column identifier, `script.<id>`.
        let identifier: String
        let title: String
        let width: CGFloat
        let alignment: NSTextAlignment
        let value: JSValue
        let engine: ScriptEngine
    }

    private(set) var columns: [Column] = []
    private var cache: [String: String] = [:]
    private var pending: [String: [() -> Void]] = [:]

    static func isScriptColumn(_ identifier: String) -> Bool { identifier.hasPrefix(prefix) }

    func column(_ identifier: String) -> Column? {
        columns.first { $0.identifier == identifier }
    }

    func replaceAll(_ columns: [Column]) {
        self.columns = columns
        cache = [:]
        pending = [:]
        NotificationCenter.default.post(name: .scriptColumnsChanged, object: nil)
    }

    /// The cell text, or "" while a promised value is still on its way;
    /// `ready` is called once it arrives.
    func text(_ column: Column, for item: FileItem, ready: @escaping () -> Void) -> String {
        guard item.metadataState == .complete else { return "" }
        let key = "\(column.identifier)\u{0}\(item.url.path)\u{0}\(item.size)\u{0}\(item.modified?.timeIntervalSince1970 ?? 0)"
        if let cached = cache[key] { return cached }
        if pending[key] != nil {
            pending[key]?.append(ready)
            return ""
        }
        pending[key] = [ready]
        let immediate = column.engine.columnText(column.value, for: item) { [weak self] text in
            // A reload in between clears `pending`, so stale answers are dropped.
            guard let self, self.pending[key] != nil else { return }
            self.cache[key] = text
            let waiting = self.pending.removeValue(forKey: key) ?? []
            waiting.forEach { $0() }
        }
        if let immediate {
            pending[key] = nil
            cache[key] = immediate
            return immediate
        }
        return cache[key] ?? ""
    }
}
