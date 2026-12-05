import Foundation

// MARK: - Volume information

/// Capacity of the volume holding a folder, as the status bar reports it.
///
/// Opus shows free space on the status bar (`{df}`), which means it has to know
/// the volume the current folder lives on. macOS reports an *estimated* free
/// space for important usage that can exceed the nominal capacity on APFS
/// (purgeable space counts), so the value is clamped.
public struct VolumeInfo: Sendable, Equatable {
    public let name: String
    public let fileSystem: String?
    public let total: Int64
    public let free: Int64

    public init(name: String, fileSystem: String?, total: Int64, free: Int64) {
        self.name = name
        self.fileSystem = fileSystem
        self.total = total
        self.free = free
    }

    public var used: Int64 { max(0, total - free) }

    public var percentUsed: Int {
        guard total > 0 else { return 0 }
        return Int((Double(used) / Double(total) * 100).rounded())
    }

    public var percentFree: Int { max(0, 100 - percentUsed) }

    /// Reads capacity for the volume containing `url`, or `nil` for a location
    /// with no volume behind it (a search result, a network location that has
    /// gone away).
    public static func read(for url: URL) -> VolumeInfo? {
        let keys: Set<URLResourceKey> = [
            .volumeNameKey,
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeLocalizedFormatDescriptionKey,
        ]
        guard let values = try? url.resourceValues(forKeys: keys) else { return nil }
        let total = Int64(values.volumeTotalCapacity ?? 0)
        guard total > 0 else { return nil }
        let reported = values.volumeAvailableCapacityForImportantUsage
            ?? Int64(values.volumeAvailableCapacity ?? 0)
        return VolumeInfo(name: values.volumeName ?? url.lastPathComponent,
                          fileSystem: values.volumeLocalizedFormatDescription,
                          total: total,
                          free: min(max(reported, 0), total))
    }
}

// MARK: - Context

/// Everything a status bar definition is allowed to refer to.
///
/// Opus evaluates its status bar definition against the current file display:
/// the listing, the selection, the view mode and the volume. Keeping that as one
/// value makes the definition engine testable without a window.
public struct StatusBarContext: Sendable {
    /// Every item in the folder, before filtering.
    public var allItems: [FileItem]
    /// The items actually being displayed.
    public var visibleItems: [FileItem]
    public var selectedItems: [FileItem]
    public var viewMode: ViewMode
    /// True for the source pane. Opus reports this as `{ls}`.
    public var isSource: Bool
    /// Set when the display is showing everything, which Opus reports as `{hse}`.
    public var showEverything: Bool
    /// Opus's format lock, reported as `{fl}`. Not implemented yet.
    public var formatLock: Bool
    public var volume: VolumeInfo?
    /// Calculated folder totals, keyed by the folder's URL as it appears in the
    /// listing. Empty unless "Show folder sizes" is on.
    public var folderSizes: [URL: Int64]

    public let totalItems: Int
    public let totalFolders: Int
    public let totalFiles: Int
    public let selectedItemsCount: Int
    public let selectedFolders: Int
    public let selectedFiles: Int
    public let hiddenItems: Int
    public let hiddenFolders: Int
    public let hiddenFiles: Int

    public let totalFileBytes: Int64
    public let totalFolderBytes: Int64
    public var totalBytes: Int64 { totalFileBytes + totalFolderBytes }
    public let selectedFileBytes: Int64
    public let selectedFolderBytes: Int64
    public var selectedBytes: Int64 { selectedFileBytes + selectedFolderBytes }
    public let hiddenFileBytes: Int64
    public let hiddenFolderBytes: Int64
    public var hiddenBytes: Int64 { hiddenFileBytes + hiddenFolderBytes }

    public init(allItems: [FileItem] = [],
                visibleItems: [FileItem] = [],
                selectedItems: [FileItem] = [],
                viewMode: ViewMode = .details,
                isSource: Bool = true,
                showEverything: Bool = false,
                formatLock: Bool = false,
                volume: VolumeInfo? = nil,
                folderSizes: [URL: Int64] = [:]) {
        self.folderSizes = folderSizes
        self.allItems = allItems
        self.visibleItems = visibleItems
        self.selectedItems = selectedItems
        self.viewMode = viewMode
        self.isSource = isSource
        self.showEverything = showEverything
        self.formatLock = formatLock
        self.volume = volume

        let hasFolderSizes = !folderSizes.isEmpty

        var vFolders = 0
        var vFileBytes: Int64 = 0
        var vFolderBytes: Int64 = 0
        for item in visibleItems {
            if item.isDirectory {
                vFolders += 1
                if hasFolderSizes, let bytes = folderSizes[item.url] { vFolderBytes += bytes }
            } else {
                vFileBytes += item.size
            }
        }
        self.totalItems = visibleItems.count
        self.totalFolders = vFolders
        self.totalFiles = visibleItems.count - vFolders
        self.totalFileBytes = vFileBytes
        self.totalFolderBytes = vFolderBytes

        var sFolders = 0
        var sFileBytes: Int64 = 0
        var sFolderBytes: Int64 = 0
        for item in selectedItems {
            if item.isDirectory {
                sFolders += 1
                if hasFolderSizes, let bytes = folderSizes[item.url] { sFolderBytes += bytes }
            } else {
                sFileBytes += item.size
            }
        }
        self.selectedItemsCount = selectedItems.count
        self.selectedFolders = sFolders
        self.selectedFiles = selectedItems.count - sFolders
        self.selectedFileBytes = sFileBytes
        self.selectedFolderBytes = sFolderBytes

        if allItems.count == visibleItems.count {
            self.hiddenItems = 0
            self.hiddenFolders = 0
            self.hiddenFiles = 0
            self.hiddenFileBytes = 0
            self.hiddenFolderBytes = 0
        } else {
            var shown = Set<URL>()
            shown.reserveCapacity(visibleItems.count)
            for item in visibleItems { shown.insert(item.url) }
            var hItems = 0
            var hFolders = 0
            var hFileBytes: Int64 = 0
            var hFolderBytes: Int64 = 0
            for item in allItems where !shown.contains(item.url) {
                hItems += 1
                if item.isDirectory {
                    hFolders += 1
                    if hasFolderSizes, let bytes = folderSizes[item.url] { hFolderBytes += bytes }
                } else {
                    hFileBytes += item.size
                }
            }
            self.hiddenItems = hItems
            self.hiddenFolders = hFolders
            self.hiddenFiles = hItems - hFolders
            self.hiddenFileBytes = hFileBytes
            self.hiddenFolderBytes = hFolderBytes
        }
    }

    /// Number of groups the listing is broken into; zero when not grouped,
    /// which hides any `{grp}` block.
    public var groupCount: Int = 0

    // MARK: Derived text

    /// Selected items' extensions with their counts, as `{ft:sel}` shows them.
    public var selectedExtensions: String {
        var counts: [String: Int] = [:]
        for item in selectedItems {
            let key = item.isDirectory ? "(folder)" : (item.extensionName.isEmpty ? "(none)" : item.extensionName)
            counts[key, default: 0] += 1
        }
        guard !counts.isEmpty else { return "" }
        return counts.sorted { lhs, rhs in
            lhs.value == rhs.value ? lhs.key < rhs.key : lhs.value > rhs.value
        }
        .map { "\($0.key)(\($0.value))" }
        .joined(separator: ", ")
    }
}

// MARK: - Elements

/// Opus's `{bg}` bar graph, as the default definition uses for free space.
public struct StatusBarBarGraph: Equatable, Sendable {
    /// The width in points, from `w=50`.
    public var width: Int?
    /// `c1`, the colour of the filled part.
    public var filledColour: String?
    /// `c2`, the colour of what remains.
    public var emptyColour: String?

    public init(width: Int? = nil, filledColour: String? = nil, emptyColour: String? = nil) {
        self.width = width
        self.filledColour = filledColour
        self.emptyColour = emptyColour
    }
}

/// One laid-out piece of a status bar.
public struct StatusBarElement: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case text(String)
        /// A status bar code awaiting resolution, such as `sd` or `df`.
        case field(String)
        /// A named icon: `dir`, `file`, or an extension such as `txt`.
        case icon(String)
        /// Opus's `{||}`, and also where a newline appeared in the definition.
        case separator
        case gap(Gap)
        case barGraph(StatusBarBarGraph)
    }

    public enum Style: Equatable, Sendable {
        case normal
        case error
        case ok
    }

    public struct Gap: Equatable, Sendable {
        public enum Kind: Equatable, Sendable {
            /// `{pad}` / `{pad30}` — pad to a percentage of the total width.
            case pad
            /// `{rpad}` / `{rpad50}` — leave a percentage of the width free.
            case rightPad
            /// `{width50}` — an absolute width in points.
            case width
        }

        public var kind: Kind
        /// A percentage for `pad`/`rightPad`, or points for `width`.
        public var value: Int?

        public init(kind: Kind, value: Int? = nil) {
            self.kind = kind
            self.value = value
        }
    }

    public var kind: Kind
    public var style: Style
    /// Set inside `<b>...</b>`, which the shipped definitions use for emphasis.
    public var bold: Bool

    public init(kind: Kind, style: Style = .normal, bold: Bool = false) {
        self.kind = kind
        self.style = style
        self.bold = bold
    }

    /// The plain text this element contributes, if any.
    public var text: String? {
        if case .text(let value) = kind { return value }
        return nil
    }
}

// MARK: - Definition

/// An Opus status bar definition.
///
/// The definitions themselves come from Opus's language pack, so the syntax is
/// not invented: `{sd}/{td} folders, {sf}/{tf} files` is the real default. The
/// engine resolves a definition against a `StatusBarContext` into a flat list of
/// elements a view can lay out.
public struct StatusBarDefinition: Sendable {
    /// The definition as written, comments included.
    public let source: String
    private let nodes: [Node]

    public init(_ source: String) {
        self.source = source
        self.nodes = StatusBarDefinition.parse(StatusBarDefinition.strippingComments(source))
    }

    // MARK: Parsing

    /// The shipped definitions carry `//` comments explaining each code, which
    /// Opus strips before evaluating.
    static func strippingComments(_ text: String) -> String {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            guard let comment = line.range(of: "//") else { return String(line) }
            return String(line[line.startIndex..<comment.lowerBound])
        }
        // A newline in a definition is a break between groups, not a line of its
        // own, so blank lines (including those left behind by a comment) drop
        // out rather than producing an empty gap.
        return lines.map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    private enum Token {
        case literal(String)
        case code(String)
        case style(StatusBarElement.Style)
        case bold(Bool)
        case newline
    }

    private indirect enum Node {
        case element(StatusBarElement)
        case block(Block, [Node])
    }

    /// How a `{h!}`/`{h?}` block decides whether to appear.
    private struct Block {
        enum Kind {
            /// `{h!}` — hide the block when any value inside is zero.
            case anyZero
            /// `{h?}` — hide the block when every value inside is zero.
            case allZero
        }

        var kind: Kind
        /// The explicit code from `{h!{dt}}`, if one was given.
        var code: String?
    }

    private static func tokenize(_ text: String) -> [Token] {
        var tokens: [Token] = []
        var literal = ""
        var index = text.startIndex

        func flush() {
            guard !literal.isEmpty else { return }
            tokens.append(.literal(literal))
            literal = ""
        }

        while index < text.endIndex {
            let character = text[index]

            if character == "\n" {
                flush()
                tokens.append(.newline)
                index = text.index(after: index)
            } else if character == "{", let end = matchingBrace(in: text, from: index) {
                flush()
                tokens.append(.code(String(text[text.index(after: index)..<end])))
                index = text.index(after: end)
            } else if character == "<", let end = tagEnd(in: text, from: index) {
                // Markup. The shipped definitions use <b> for emphasis and
                // <#%error_text> spans for colour; other tags carry no meaning
                // on a status bar and are dropped.
                flush()
                let tag = String(text[text.index(after: index)..<end]).lowercased()
                switch tag {
                case "b", "strong": tokens.append(.bold(true))
                case "/b", "/strong": tokens.append(.bold(false))
                case let value where value.hasPrefix("#"):
                    tokens.append(.style(value.contains("error") ? .error
                                         : value.contains("ok") ? .ok : .normal))
                default:
                    break
                }
                index = text.index(after: end)
            } else {
                literal.append(character)
                index = text.index(after: index)
            }
        }
        flush()
        return tokens
    }

    /// The index of the `}` closing the `{` at `start`, honouring nesting so
    /// `{h!{dt}}` is one token.
    private static func matchingBrace(in text: String, from start: String.Index) -> String.Index? {
        var depth = 0
        var index = start
        while index < text.endIndex {
            if text[index] == "{" { depth += 1 }
            if text[index] == "}" {
                depth -= 1
                if depth == 0 { return index }
            }
            index = text.index(after: index)
        }
        return nil
    }

    /// The code a `{h!...}` block tests, from `{hi}?{si}` or `{dt}`.
    private static func blockCode(_ body: String) -> String? {
        guard let open = body.firstIndex(of: "{"), let close = body[open...].firstIndex(of: "}") else {
            let trimmed = body.trimmingCharacters(in: CharacterSet(charactersIn: "?"))
            return trimmed.isEmpty ? nil : trimmed
        }
        return String(body[body.index(after: open)..<close])
    }

    /// The index of the `>` closing the tag at `start`. Bounded so a stray `<`
    /// in a value cannot swallow the rest of the definition.
    private static func tagEnd(in text: String, from start: String.Index) -> String.Index? {
        var index = text.index(after: start)
        var length = 0
        while index < text.endIndex, length < 24 {
            if text[index] == ">" { return index }
            if text[index] == "<" { return nil }
            index = text.index(after: index)
            length += 1
        }
        return nil
    }

    private static func parse(_ text: String) -> [Node] {
        var stack: [[Node]] = [[]]
        var blocks: [Block] = []
        var style = StatusBarElement.Style.normal
        var bold = false

        func append(_ node: Node) {
            stack[stack.count - 1].append(node)
        }

        func open(_ block: Block) {
            blocks.append(block)
            stack.append([])
        }

        func close() {
            guard let children = stack.popLast(), let block = blocks.popLast() else { return }
            stack[stack.count - 1].append(.block(block, children))
        }

        for token in tokenize(text) {
            switch token {
            case .literal(let value):
                append(.element(StatusBarElement(kind: .text(value), style: style, bold: bold)))
            case .style(let value):
                style = value
            case .bold(let value):
                bold = value
            case .newline:
                append(.element(StatusBarElement(kind: .separator)))
            case .code(let code):
                if code == "h!" {
                    // Bare `{h!}` opens a block when none is open and closes one
                    // otherwise, which is how the shipped definitions pair them.
                    if blocks.isEmpty {
                        open(Block(kind: .anyZero, code: nil))
                    } else {
                        close()
                    }
                } else if code.hasPrefix("h!") {
                    open(Block(kind: .anyZero, code: blockCode(String(code.dropFirst(2)))))
                } else if code.hasPrefix("h?") {
                    open(Block(kind: .allZero, code: blockCode(String(code.dropFirst(2)))))
                } else {
                    append(.element(element(for: code, style: style, bold: bold)))
                }
            }
        }

        while !blocks.isEmpty { close() }
        return stack[0]
    }

    private static func element(for code: String,
                                style: StatusBarElement.Style,
                                bold: Bool) -> StatusBarElement {
        let lowered = code.lowercased()
        if code == "||" {
            return StatusBarElement(kind: .separator, style: style, bold: bold)
        }
        if lowered.hasPrefix("bg") {
            return StatusBarElement(kind: .barGraph(StatusBarBarGraph(
                width: option(in: code, named: "w"),
                filledColour: option(in: code, named: "c1"),
                emptyColour: option(in: code, named: "c2"))),
                style: style, bold: bold)
        }
        // `{i}`, `{i:dir}`, `{i:file}` and `{i:.txt}` are all icons.
        if lowered == "i" || lowered.hasPrefix("i:") {
            return StatusBarElement(kind: .icon(String(code.dropFirst(2))), style: style, bold: bold)
        }
        if lowered.hasPrefix("pad") {
            return StatusBarElement(kind: .gap(.init(kind: .pad, value: Int(code.dropFirst(3)))),
                                    style: style, bold: bold)
        }
        if lowered.hasPrefix("rpad") {
            return StatusBarElement(kind: .gap(.init(kind: .rightPad, value: Int(code.dropFirst(4)))),
                                    style: style, bold: bold)
        }
        if lowered.hasPrefix("width") {
            return StatusBarElement(kind: .gap(.init(kind: .width, value: Int(code.dropFirst(5)))),
                                    style: style, bold: bold)
        }
        return StatusBarElement(kind: .field(code), style: style, bold: bold)
    }

    /// Reads `w=50` out of `bg+w=50,f=2`, as text so a colour can be read too.
    private static func option(in code: String, named name: String) -> String? {
        for part in code.split(separator: ",") {
            let fields = part.split(separator: "=", maxSplits: 1)
            if fields.count == 2, fields[0].hasSuffix(name) {
                return String(fields[1])
            }
        }
        return nil
    }

    private static func option(in code: String, named name: String) -> Int? {
        option(in: code, named: name).flatMap(Int.init)
    }

    // MARK: Resolving

    /// Resolves the definition for a context into the elements a view draws.
    /// Blocks that evaluate away are removed, as are the values inside them.
    public func resolve(_ context: StatusBarContext) -> [StatusBarElement] {
        var out: [StatusBarElement] = []
        walk(nodes, context, into: &out)
        return StatusBarDefinition.tidy(out)
    }

    private func walk(_ nodes: [Node], _ context: StatusBarContext, into out: inout [StatusBarElement]) {
        for node in nodes {
            switch node {
            case .element(let element):
                if case .field(let code) = element.kind {
                    out.append(StatusBarElement(kind: .text(StatusBarDefinition.value(of: code, in: context)),
                                                style: element.style,
                                                bold: element.bold))
                } else {
                    out.append(element)
                }
            case .block(let block, let children):
                guard !isHidden(block, children, context) else { continue }
                walk(children, context, into: &out)
            }
        }
    }

    private func isHidden(_ block: Block, _ children: [Node], _ context: StatusBarContext) -> Bool {
        let codes = StatusBarDefinition.codes(in: children)
        if let code = block.code {
            return StatusBarDefinition.isZero(code, context)
        }
        guard !codes.isEmpty else { return false }
        let zeros = codes.map { StatusBarDefinition.isZero($0, context) }
        switch block.kind {
        case .anyZero: return zeros.contains(true)
        case .allZero: return zeros.allSatisfy { $0 }
        }
    }

    private static func codes(in nodes: [Node]) -> [String] {
        var found: [String] = []
        for node in nodes {
            switch node {
            case .element(let element):
                if case .field(let code) = element.kind { found.append(code) }
            case .block(_, let children):
                found.append(contentsOf: codes(in: children))
            }
        }
        return found
    }

    private static func isZero(_ code: String, _ context: StatusBarContext) -> Bool {
        let value = value(of: code, in: context)
        return value.isEmpty || value == "0"
    }

    /// Drops values that resolved to nothing and the gaps they leave stranded.
    ///
    /// A hidden block leaves its own literals behind, so without this a
    /// definition full of optional parts would render with runs of empty space
    /// and doubled separators. The spaces that separate an icon from its value
    /// are *not* removed, because they are real layout.
    private static func tidy(_ elements: [StatusBarElement]) -> [StatusBarElement] {
        // Empty values first.
        var stage = elements.filter { element in
            if case .text(let value) = element.kind { return !value.isEmpty }
            return true
        }

        // Separators that lead, trail or abut another separator have nothing to
        // separate.
        var separated: [StatusBarElement] = []
        for element in stage {
            if isSeparator(element), separated.isEmpty || isSeparator(separated[separated.count - 1]) {
                continue
            }
            separated.append(element)
        }
        while let last = separated.last, isSeparator(last) { separated.removeLast() }
        stage = separated

        // Whitespace-only literals at an edge or beside a separator add nothing;
        // anywhere else they are the gap between two values.
        var result: [StatusBarElement] = []
        for (index, element) in stage.enumerated() {
            if isWhitespaceOnly(element) {
                let leading = index == 0 || isSeparator(stage[index - 1])
                let trailing = index == stage.count - 1 || isSeparator(stage[index + 1])
                if leading || trailing { continue }
                if let last = result.last, isWhitespaceOnly(last) { continue }
            }
            result.append(element)
        }
        while let last = result.last, isWhitespaceOnly(last) { result.removeLast() }
        return result
    }

    private static func isSeparator(_ element: StatusBarElement) -> Bool {
        if case .separator = element.kind { return true }
        return false
    }

    private static func isWhitespaceOnly(_ element: StatusBarElement) -> Bool {
        guard case .text(let value) = element.kind else { return false }
        return value.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// The plain text of a resolved definition, with gaps collapsed. Used for
    /// accessibility and for tests, which cannot measure a drawn bar.
    public func text(_ context: StatusBarContext) -> String {
        Self.text(from: resolve(context))
    }

    public static func text(from elements: [StatusBarElement]) -> String {
        var raw = ""
        for element in elements {
            switch element.kind {
            case .text(let value): raw.append(value)
            case .separator: raw.append(" | ")
            case .gap: raw.append("  ")
            case .field, .icon, .barGraph: break
            }
        }
        var collapsed = ""
        collapsed.reserveCapacity(raw.count)
        var lastWasSpace = false
        for ch in raw {
            if ch == " " {
                if !lastWasSpace {
                    collapsed.append(ch)
                    lastWasSpace = true
                }
            } else {
                collapsed.append(ch)
                lastWasSpace = false
            }
        }
        return collapsed.trimmingCharacters(in: .whitespaces)
    }

    // MARK: Codes

    /// The value of a single Opus status bar code.
    ///
    /// The code list is taken from the language pack, which documents every one
    /// (`{sd}` "Selected folders", `{df}` "Disk space free", and so on).
    public static func value(of code: String, in context: StatusBarContext) -> String {
        // The dual-display definitions suffix codes with L or R; each pane has
        // its own status bar here, so the suffix is not meaningful.
        var name = code
        if name.count > 2, let last = name.last, last.isUppercase {
            name = String(name.dropLast())
        }
        let lowered = name.lowercased()

        switch lowered {
        case "ti": return "\(context.totalItems)"
        case "si": return "\(context.selectedItemsCount)"
        case "td": return "\(context.totalFolders)"
        case "sd": return "\(context.selectedFolders)"
        case "tf": return "\(context.totalFiles)"
        case "sf": return "\(context.selectedFiles)"
        case "hi": return "\(context.hiddenItems)"
        case "hd": return "\(context.hiddenFolders)"
        case "hf": return "\(context.hiddenFiles)"
        case "grp": return "\(context.groupCount)"

        case "tb", "tba": return Format.bytes(context.totalBytes)
        case "sb", "sba": return Format.bytes(context.selectedBytes)
        case "tbf": return Format.bytes(context.totalFileBytes)
        case "tbd": return Format.bytes(context.totalFolderBytes)
        case "sbf": return Format.bytes(context.selectedFileBytes)
        case "sbd": return Format.bytes(context.selectedFolderBytes)
        case "hb", "hba": return Format.bytes(context.hiddenBytes)
        case "hbf": return Format.bytes(context.hiddenFileBytes)
        case "hbd": return Format.bytes(context.hiddenFolderBytes)

        case "df": return context.volume.map { Format.bytes($0.free) } ?? ""
        case "dfa": return context.volume.map { Format.bytesShort($0.free) } ?? ""
        case "du": return context.volume.map { Format.bytes($0.used) } ?? ""
        case "dt": return context.volume.map { Format.bytes($0.total) } ?? ""
        case "pf": return context.volume.map { "\($0.percentFree)" } ?? ""
        case "pu": return context.volume.map { "\($0.percentUsed)" } ?? ""
        case "dlab": return context.volume?.name ?? ""
        case "fsys": return context.volume?.fileSystem ?? ""
        case "dlet": return ""

        case "ls": return context.isSource ? "Source" : "Dest"
        case "vm": return context.viewMode.displayName
        case "fl": return context.formatLock ? "FL" : ""
        case "hse": return context.showEverything ? "Everything" : ""
        case "cp": return "0"
        case "busy", "var": return ""

        case "ft:sel", "ft:sel,frame": return context.selectedExtensions
        case "smp3", "tmp3": return ""

        default: break
        }

        if lowered.hasPrefix("sel:") {
            return selectedField(String(name.dropFirst(4)), context)
        }
        return ""
    }

    private static func selectedField(_ field: String, _ context: StatusBarContext) -> String {
        guard let item = context.selectedItems.first else { return "" }
        switch field.lowercased() {
        case "name": return item.name
        case "size": return item.isDirectory ? "" : Format.bytes(item.size)
        case "create": return Format.date(item.created)
        case "write": return Format.date(item.modified)
        case "access": return Format.date(item.accessed)
        case "attr": return item.isDirectory ? "d" : "-"
        case "desc": return item.kind
        case "path": return item.url.path
        case "index": return context.selectedItems.isEmpty ? "" : "1"
        default: return ""
        }
    }
}

// MARK: - Shipped definitions

/// Opus's own status bar definitions, as they appear in `english.dll`.
///
/// Opus offers four definition slots; these are the ones it ships with. They are
/// reproduced verbatim — including the `//` comments that explain each code —
/// so the clone's status bar is the reference program's, not an approximation.
public enum StatusBarPresets {
    /// The default definition: folder and file counts with icons, the extension
    /// summary, hidden and "Show Everything" indicators, media duration, sizes,
    /// lister state, format lock, free space and a bar graph.
    ///
    /// Codes this clone cannot yet supply (media duration, the extension frame)
    /// resolve to nothing, and the `{h!}` blocks around them drop out.
    public static let standard = """
    // Selected/total folder and file counts:
    {i:dir}  {sd} / {td}
    {i:file}  {sf} / {tf}
    // Selected file extensions and counts:
    {h!} {ft:sel,frame} {h!}
    // Hidden item count, or "Everything" indicator when in Show Everything mode:
    {h!} <#%error_text><b>{hi} hidden</b></#> {h!}
    {h!} <#%ok_text><b>{hse}</b></#> {h!}
    // Selected/Total music and video duration (if available):
    {h!} {smp3} /{h!}{h!} {tmp3} {h!}
    // Selected/total size in bytes:
    {sba} / {tba} {rpad}
    // Lister state (if applicable):
    {h!} {ls} {h!}
    // Format lock:
    {fl}
    // Free space count, and bar graph:
    {h!{dt}} {df} {bg+w=50,f=2,g=3,t=n,c1=#68f040,c2=#f06840}{h!}
    """

    /// "Dual display, source/dest item counts" — the classic Explorer-style bar.
    public static let sourceAndDestination = """
    {fl}{||}{h!}{ls}{h!}{||}{sd}/{td} folders, {sf}/{tf} files, {sba} selected ({df} free){rpad50}{||}{h!{tiD}}{tdD} folders, {tfD} files ({dfD} free){rpad50}{h!}
    """

    /// "Explorer-style (Windows 2000)".
    public static let explorer = """
    {h?{si}} {ti} object(s) {h!}{||}{h!{hi}?{si}} (plus {hf} hidden) {h!}{||}{h!{si}} {si} object(s) selected{h!}{h?{si}} (Disk free space: {dfa}) {h!}{pad}{||}{h?{si}} {tba}{h!}{h!{si}} {sba}{pad15}{h!}
    """

    /// The compact single-line bar Opus shows when the tree is visible.
    public static let compact = """
     {sd}/{td} folders, {sf}/{tf} files, {sba} selected {||}{h!} ({hi} hidden items) {h!}{rpad}{||} {pu}% full, {df} free {||}{fl}{||}{h!}{ls}{h!}
    """

    /// The definitions Opus offers in its "Definitions" preference page, in the
    /// order the page lists them.
    public static let all: [(name: String, definition: String)] = [
        ("Icons, colors, duration and graph", standard),
        ("Dual display, source/dest item counts", sourceAndDestination),
        ("Explorer-style (Windows 2000)", explorer),
        ("Compact", compact),
    ]
}
