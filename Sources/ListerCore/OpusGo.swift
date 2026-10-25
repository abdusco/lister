import Foundation

/// Opus path aliases.
///
/// Opus addresses well-known locations with a leading-slash alias rather than a
/// real path, so that a button keeps working across machines:
///
/// ```text
/// Go /mydocuments
/// @hideifpath:!/desktop
/// ```
///
/// The reference installation uses the aliases (`/desktop` appears in the
/// `@hideifpath` examples in the language pack) but does not enumerate them, so
/// the table below is Opus's published alias list mapped onto the macOS
/// locations that mean the same thing. Aliases are matched case-insensitively
/// and always win over a real path of the same name, which is what makes
/// `Go /desktop` reach the Desktop rather than a directory called `desktop` at
/// the root.
public enum OpusAlias {

    /// Alias name (no leading slash, lower case) → macOS path.
    ///
    /// `~` is expanded when the alias is resolved.
    public static let table: [String: String] = [
        "home": "~",
        "desktop": "~/Desktop",
        "mydocuments": "~/Documents",
        "mydownloads": "~/Downloads",
        "mypictures": "~/Pictures",
        "mymusic": "~/Music",
        "myvideos": "~/Movies",
        "temp": "~/Library/Caches/TemporaryItems",

        // Opus names for the machine and its volumes.
        "computer": "/",
        "mycomputer": "/",
        "thispc": "/",
        "network": "/Network",
        "applications": "/Applications",
        "utilities": "/Applications/Utilities",
    ]

    /// The alias name in `token` if it is one, otherwise `nil`.
    ///
    /// A token is only an alias when it starts with `/` and its remainder is a
    /// known name, so `/Applications` resolves as an alias while
    /// `/Applications/Safari.app` does not.
    public static func name(in token: String) -> String? {
        guard token.hasPrefix("/") else { return nil }
        let name = String(token.dropFirst()).lowercased()
        return table[name] == nil ? nil : name
    }

    /// Resolves an alias to a URL.
    public static func url(for name: String) -> URL? {
        guard let path = table[name.lowercased()] else { return nil }
        return url(forPath: path)
    }

    /// Resolves a destination token — an alias such as `/desktop`, or a path —
    /// to a URL.
    public static func resolve(_ token: String) -> URL? {
        if let name = name(in: token) {
            return url(for: name)
        }
        return url(forPath: token)
    }

    /// Expands a `~`-prefixed path and standardises it. Server addresses
    /// (`sftp://host/path`, `smb://nas/share`) are kept as URLs.
    public static func url(forPath path: String) -> URL {
        if path.contains("://") { return PathUtil.normalize(path: path) }
        return URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL
    }
}

/// A `Go` command, decoded.
///
/// `Go` is Opus's navigation command. It takes one destination — either a path,
/// an alias, or a direction — plus flags that say *how* to open it:
///
/// ```text
/// Go UP
/// Go /mydocuments
/// Go PATH="~/Documents" NEWTAB
/// Go BACK
/// ```
///
/// This type only decodes the command; turning a destination into a navigation
/// is the app layer's job, which keeps the decoding testable.
public struct OpusGoRequest: Equatable {

    /// Where to go.
    public enum Destination: Equatable {
        /// A literal path, possibly `~`-prefixed.
        case path(String)
        /// An Opus alias such as `/desktop`, stored lower-cased and unslashed.
        case alias(String)
        /// One level up, i.e. `Go UP`.
        case up
        /// The previous folder in the history.
        case back
        /// The next folder in the history.
        case forward
        /// The root of the current drive, i.e. `Go ROOT`.
        case root
    }

    public var destination: Destination?
    /// `NEWTAB` — open the destination in a new tab.
    public var opensInNewTab = false
    /// `OPENINDEST` — open in the destination pane instead of the source.
    public var opensInDestinationPane = false
    /// `OPENINNEW` / `NEW` — open the destination in a new Lister.
    public var opensInNewLister = false
    /// `REFRESH` — re-read the destination after navigating.
    public var refreshes = false
    /// Argument keywords that were present but that this clone does not act on,
    /// upper-cased and in order. Reported rather than silently ignored.
    public var unhandledKeywords: [String] = []

    /// Decodes a `Go` command. Returns `nil` for any other command.
    public static func decode(_ command: OpusCommandLanguage.Command) -> OpusGoRequest? {
        guard command.isNamed("Go") else { return nil }
        var request = OpusGoRequest()

        // A keyword destination wins over a positional one, matching Opus.
        if command.has("UP") {
            request.destination = .up
        } else if command.has("BACK") {
            request.destination = .back
        } else if command.has("FORWARD") {
            request.destination = .forward
        } else if command.has("ROOT") {
            request.destination = .root
        } else if let path = command.value(of: "PATH") ?? command.positional.first {
            request.destination = Self.destination(forPath: path)
        }

        request.opensInNewTab = command.has("NEWTAB")
        request.opensInDestinationPane = command.has("OPENINDEST")
        request.opensInNewLister = command.has("OPENINNEW") || command.has("NEW")
        request.refreshes = command.has("REFRESH")

        let handled: Set<String> = ["UP", "BACK", "FORWARD", "ROOT", "PATH",
                                    "NEWTAB", "OPENINDEST", "OPENINNEW", "NEW",
                                    "REFRESH"]
        request.unhandledKeywords = command.arguments
            .compactMap(\.keyword)
            .filter { !handled.contains($0) }

        return request
    }

    /// Classifies a destination token as an alias or a literal path.
    public static func destination(forPath path: String) -> Destination {
        if let alias = OpusAlias.name(in: path) {
            return .alias(alias)
        }
        return .path(path)
    }

    /// The URL a destination refers to, if it can be resolved without the
    /// current location. `up`, `back`, `forward` and `root` are relative to the
    /// current folder, so they return `nil`.
    public func resolvedURL() -> URL? {
        switch destination {
        case .alias(let name): return OpusAlias.url(for: name)
        case .path(let path): return OpusAlias.url(forPath: path)
        case .up, .back, .forward, .root, .none: return nil
        }
    }
}
