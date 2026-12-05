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

    /// Lazily resolves a single lowercased variable name for `item`.
    static func value(named name: String, for item: FileItem, now: Date) -> EvalValue? {
        switch name {
        case "name", "file_name", "file": return .string(item.name)
        case "stem": return .string((item.name as NSString).deletingPathExtension)
        case "ext", "fileext": return .string(item.isDirectory ? "" : item.extensionName)
        case "size": return .number(Double(item.size))
        case "is_dir", "isdir": return .bool(item.isDirectory)
        case "hidden": return .bool(item.isHidden)
        case "kind", "type": return .string(item.kind)
        case "path": return .string(item.url.path)
        case "tags": return .string(item.tags.joined(separator: ","))
        case "subfolder": return .bool(false)
        case "quick_filter": return .bool(true)
        case "modified", "date": return item.modified.map(EvalValue.date)
        case "age": return item.modified.map { .number(now.timeIntervalSince($0) / 86400) }
        case "created": return item.created.map(EvalValue.date)
        case "accessed": return item.accessed.map(EvalValue.date)
        default: return nil
        }
    }

    /// Pre-compiles an evaluator expression for repeated per-item matching.
    public static func compile(_ expression: String) -> (@Sendable (FileItem, Date) -> Bool)? {
        guard let program = try? Evaluator.compile(expression) else { return nil }
        return { item, now in
            let evaluator = Evaluator { key in value(named: key, for: item, now: now) }
            return (try? evaluator.evaluate(program))?.asBool ?? false
        }
    }

    /// Whether the expression is true for the item. An expression that fails to
    /// evaluate matches nothing, so a typo shows an empty list rather than everything.
    public static func matches(_ expression: String, _ item: FileItem) -> Bool {
        guard let matcher = compile(expression) else { return false }
        return matcher(item, Date())
    }

    /// The error an expression gives, for showing next to a filter field.
    public static func problem(in expression: String) -> String? {
        let probe = Self.probe
        do { _ = try Evaluator(variables: variables(for: probe)).evaluate(expression); return nil }
        catch { return error.localizedDescription }
    }
}
