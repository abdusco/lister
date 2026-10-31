import Foundation

/// The evaluator's view of a file: the column-style values an expression can use.
public enum ItemEvaluation {

    public static func variables(for item: FileItem) -> [String: EvalValue] {
        var vars: [String: EvalValue] = [
            "name": .string(item.name),
            "file_name": .string(item.name),
            "file": .string(item.name),
            "stem": .string((item.name as NSString).deletingPathExtension),
            "ext": .string(item.isDirectory ? "" : item.extensionName),
            "fileext": .string(item.isDirectory ? "" : item.extensionName),
            "size": .number(Double(item.size)),
            "is_dir": .bool(item.isDirectory),
            "isdir": .bool(item.isDirectory),
            "hidden": .bool(item.isHidden),
            "kind": .string(item.kind),
            "type": .string(item.kind),
            "path": .string(item.url.path),
            "tags": .string(item.tags.joined(separator: ",")),
            "subfolder": .bool(false),
            "quick_filter": .bool(true),
        ]
        if let modified = item.modified {
            vars["modified"] = .date(modified)
            vars["date"] = .date(modified)
            vars["age"] = .number(Date().timeIntervalSince(modified) / 86400)
        }
        if let created = item.created { vars["created"] = .date(created) }
        if let accessed = item.accessed { vars["accessed"] = .date(accessed) }
        return vars
    }

    /// Every value an expression can use, with its aliases and meaning. The
    /// expression help is built from this, and a core check keeps it in step
    /// with `variables(for:)`.
    public static let reference: [(names: [String], meaning: String)] = [
        (["name", "file_name", "file"], "full file name"),
        (["stem"], "name without extension"),
        (["ext", "fileext"], "extension (empty for folders)"),
        (["size"], "size in bytes"),
        (["is_dir", "isdir"], "true for folders"),
        (["hidden"], "true for hidden items"),
        (["kind", "type"], "kind text, e.g. PDF document"),
        (["path"], "full path"),
        (["tags"], "Finder tags, comma-separated"),
        (["modified", "date"], "last modified date"),
        (["created"], "creation date"),
        (["accessed"], "last opened date"),
        (["age"], "days since last modified"),
        (["subfolder"], "always false here"),
        (["quick_filter"], "always true here"),
    ]

    /// A file with every optional value present, for listing and checking names.
    public static var probe: FileItem {
        var values = URLResourceValues()
        values.contentModificationDate = Date()
        values.creationDate = Date()
        values.contentAccessDate = Date()
        return FileItem(url: URL(fileURLWithPath: "/probe.txt"), values: values)
    }

    /// Whether the expression is true for the item. An expression that fails to
    /// evaluate matches nothing, so a typo shows an empty list rather than everything.
    public static func matches(_ expression: String, _ item: FileItem) -> Bool {
        // Unknown tags/Kind must not make a negative predicate match. Panes
        // wait for enrichment before applying expressions; failed reads do not
        // participate until a later refresh succeeds.
        guard item.metadataState == .complete else { return false }
        return (try? Evaluator(variables: variables(for: item)).evaluate(expression))?.asBool ?? false
    }

    /// The error an expression gives, for showing next to a filter field.
    public static func problem(in expression: String) -> String? {
        let probe = Self.probe
        do { _ = try Evaluator(variables: variables(for: probe)).evaluate(expression); return nil }
        catch { return error.localizedDescription }
    }
}
