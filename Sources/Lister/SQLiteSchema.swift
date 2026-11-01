import Foundation
import SQLite3

/// Reads the `CREATE` statements of a SQLite database, for the viewer pane.
enum SQLiteSchema {
    /// The schema as SQL text, or nil if the file can't be opened as a database
    /// (corrupt, encrypted). Call it off the main thread.
    static func text(of url: URL) -> String? {
        // Read-only and immutable: previewing must never write a journal or
        // `-shm` file next to the database, or wait on a lock held by its app.
        var components = URLComponents()
        components.scheme = "file"
        components.path = url.path
        components.queryItems = [URLQueryItem(name: "mode", value: "ro"), URLQueryItem(name: "immutable", value: "1")]
        guard let uri = components.string else { return nil }
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK else { return nil }

        // `sqlite_sequence` and friends are SQLite's own bookkeeping.
        let query = "SELECT sql FROM sqlite_master WHERE sql IS NOT NULL AND name NOT LIKE 'sqlite\\_%' ESCAPE '\\' ORDER BY rowid"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(statement) }
        var statements: [String] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            if let sql = sqlite3_column_text(statement, 0) { statements.append(String(cString: sql) + ";") }
        }
        let body = statements.isEmpty ? "-- no tables" : statements.joined(separator: "\n\n")
        return "-- SQLite database schema\n\n" + body + "\n"
    }
}
