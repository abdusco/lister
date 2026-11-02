import Foundation

/// A named local destination. An empty alias is represented by nil.
public struct QuickGoLocation: Codable, Equatable, Sendable {
    public var name: String
    public var path: String
    public var alias: String?

    public init(name: String, path: String, alias: String? = nil) {
        self.name = name
        self.path = path
        self.alias = alias
    }
}

public enum QuickGo {
    /// Aliases are single path components; keeping the alphabet small makes
    /// the @alias/subfolder syntax unambiguous.
    public static func validAlias(_ alias: String) -> Bool {
        !alias.isEmpty && alias.unicodeScalars.allSatisfy {
            CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_"
        }
    }

    /// Resolves only explicitly saved aliases, never a favourite's display name.
    public static func resolveAlias(_ input: String, locations: [QuickGoLocation]) -> String? {
        guard input.hasPrefix("@") else { return nil }
        let parts = input.dropFirst().split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
        guard let first = parts.first, !first.isEmpty,
              let location = locations.first(where: { $0.alias?.caseInsensitiveCompare(String(first)) == .orderedSame }),
              location.path.hasPrefix("/") else { return nil }
        guard parts.count == 2, !parts[1].isEmpty else { return location.path }
        return (location.path as NSString).appendingPathComponent(String(parts[1]))
    }
}
