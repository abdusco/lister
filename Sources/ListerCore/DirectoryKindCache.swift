import Foundation

/// Native Kind wording is stable enough to reuse for the lifetime of the app.
/// Keep this separate from file metadata: tags and resolved UTIs are still read
/// for every entry. Restart Lister after changing system language/type registrations.
final class DirectoryKindCache: @unchecked Sendable {
    static let shared = DirectoryKindCache()

    private let lock = NSLock()
    private var descriptions: [String: String] = [:]
    private let capacity: Int
    private let resolve: @Sendable (URL) -> String?

    init(capacity: Int = 1024, resolve: @escaping @Sendable (URL) -> String? = {
        try? $0.resourceValues(forKeys: [.localizedTypeDescriptionKey]).localizedTypeDescription
    }) {
        self.capacity = max(1, capacity)
        self.resolve = resolve
    }

    func description(for url: URL, values: URLResourceValues) -> String? {
        // These descriptions can depend on the individual file, not just its UTI.
        guard values.isDirectory == false, values.isSymbolicLink == false,
              values.isPackage != true, values.isAliasFile != true,
              values.isApplication != true, !url.pathExtension.isEmpty,
              let type = values.typeIdentifier else { return resolve(url) }

        // Include the miss lookup under the lock: concurrent panes/workers must
        // not all ask LaunchServices for the same description at startup.
        lock.lock()
        defer { lock.unlock() }
        if let cached = descriptions[type] { return cached }
        guard let description = resolve(url) else { return nil }
        if descriptions.count >= capacity { descriptions.removeAll(keepingCapacity: true) }
        descriptions[type] = description
        return description
    }
}
