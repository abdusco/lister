import Foundation

/// Opus's labels, kept as Finder tags so they travel with the file and show up
/// in Finder, Spotlight and every other app.
public enum FinderTags {

    public struct Standard: Equatable, Sendable {
        public let name: String
        /// Finder's colour index, as stored with the tag.
        public let colorIndex: Int
    }

    /// The seven tags Finder starts with, in its own order.
    public static let standard: [Standard] = [
        Standard(name: "Red", colorIndex: 6), Standard(name: "Orange", colorIndex: 7),
        Standard(name: "Yellow", colorIndex: 5), Standard(name: "Green", colorIndex: 2),
        Standard(name: "Blue", colorIndex: 4), Standard(name: "Purple", colorIndex: 3),
        Standard(name: "Gray", colorIndex: 1),
    ]

    public static func colorIndex(of name: String) -> Int? {
        standard.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.colorIndex
    }

    public static func tags(of url: URL) -> [String] {
        (try? url.resourceValues(forKeys: [.tagNamesKey]))?.tagNames ?? []
    }

    /// Replaces a file's tags. Standard names keep Finder's colours.
    @discardableResult
    public static func set(_ names: [String], on url: URL) -> Bool {
        do { try (url as NSURL).setResourceValue(names, forKey: .tagNamesKey); return true } catch { return false }
    }

    public enum Mode: Sendable { case replace, add, toggle }

    /// Applies `names` to every URL. With `toggle`, tags that all the files
    /// already have are removed, otherwise they are added to all of them.
    public static func apply(_ names: [String], mode: Mode, to urls: [URL]) -> [URL] {
        var failed: [URL] = []
        let wanted = names.compactMap { name in
            standard.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.name ?? name
        }
        let existing = urls.map { (url: $0, tags: tags(of: $0)) }
        let allHave: Set<String>
        if mode == .toggle {
            allHave = Set(wanted).filter { name in
                existing.allSatisfy { entry in entry.tags.contains { $0.caseInsensitiveCompare(name) == .orderedSame } }
            }
        } else {
            allHave = []
        }
        for (url, current) in existing {
            var result: [String]
            switch mode {
            case .replace: result = wanted
            case .add: result = current + wanted.filter { name in !current.contains { $0.caseInsensitiveCompare(name) == .orderedSame } }
            case .toggle:
                result = current.filter { name in !allHave.contains { $0.caseInsensitiveCompare(name) == .orderedSame } }
                result += wanted.filter { name in
                    !allHave.contains(name) && !result.contains { $0.caseInsensitiveCompare(name) == .orderedSame }
                }
            }
            if result != current && !set(result, on: url) { failed.append(url) }
        }
        return failed
    }

    /// Removes every tag.
    public static func clear(_ urls: [URL]) -> [URL] { apply([], mode: .replace, to: urls) }
}
