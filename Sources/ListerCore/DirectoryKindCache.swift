import Foundation

/// Native Kind wording is stable enough to reuse for the lifetime of the app.
/// Keep this separate from file metadata: tags and resolved UTIs are still read
/// for every entry. Restart Lister after changing system language/type registrations.
final class DirectoryKindCache: @unchecked Sendable {
    static let shared = DirectoryKindCache()

    private let condition = NSCondition()
    private var descriptions: [String: String] = [:]
    private var inFlight: Set<String> = []
    private let capacity: Int
    private let resolve: @Sendable (URL) -> String?

    init(capacity: Int = 1024, resolve: @escaping @Sendable (URL) -> String? = {
        try? $0.resourceValues(forKeys: [.localizedTypeDescriptionKey]).localizedTypeDescription
    }) {
        self.capacity = max(1, capacity)
        self.resolve = resolve
    }

    private static func hasExtension(_ name: String) -> Bool {
        let utf8 = name.utf8
        guard let dot = utf8.lastIndex(of: UInt8(ascii: ".")) else { return false }
        return dot > utf8.startIndex && utf8.index(after: dot) < utf8.endIndex
    }

    func description(for url: URL, values: URLResourceValues) -> String? {
        // These descriptions can depend on the individual file, not just its UTI.
        guard values.isDirectory == false, values.isSymbolicLink == false,
              values.isPackage != true, values.isAliasFile != true,
              values.isApplication != true,
              Self.hasExtension(values.name ?? url.lastPathComponent),
              let type = values.typeIdentifier else { return resolve(url) }

        // Coalesce concurrent misses for the same UTI without holding the lock
        // across LaunchServices IPC for different UTIs.
        condition.lock()
        while true {
            if let cached = descriptions[type] {
                condition.unlock()
                return cached
            }
            if !inFlight.contains(type) {
                inFlight.insert(type)
                condition.unlock()
                break
            }
            condition.wait()
        }

        let description = resolve(url)

        condition.lock()
        inFlight.remove(type)
        if let description {
            if descriptions.count >= capacity { descriptions.removeAll(keepingCapacity: true) }
            descriptions[type] = description
        }
        condition.broadcast()
        condition.unlock()
        return description
    }
}
