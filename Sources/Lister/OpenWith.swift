import AppKit
import ListerCore
import UniformTypeIdentifiers

/// The applications Launch Services offers for files, and the default for
/// their type, as Finder's Open With menu lists them.
enum OpenWithApps {
    private struct AppInfo {
        let bundleID: String
        let displayName: String
        let icon: NSImage
    }

    private static var appCache: [String: AppInfo] = [:]

    static func resetCache() {
        appCache.removeAll()
    }

    private static func info(for app: URL) -> AppInfo {
        let key = app.standardizedFileURL.path
        if let cached = appCache[key] { return cached }
        let bundleID = Bundle(url: app)?.bundleIdentifier ?? app.path
        let name = FileManager.default.displayName(atPath: app.path).replacingOccurrences(of: ".app", with: "")
        let image = NSWorkspace.shared.icon(forFile: app.path)
        image.size = NSSize(width: 16, height: 16)
        let entry = AppInfo(bundleID: bundleID, displayName: name, icon: image)
        if appCache.count >= 256 { appCache.removeAll(keepingCapacity: true) }
        appCache[key] = entry
        return entry
    }

    /// Fast in-memory `commonType` using already-loaded `FileItem.contentType`.
    static func commonType(of items: [FileItem]) -> UTType? {
        guard !items.isEmpty else { return nil }
        var shared: String?
        for item in items.prefix(50) {
            guard let id = item.contentType else { return commonType(of: items.map(\.url)) }
            if let existing = shared {
                if existing != id { return nil }
            } else {
                shared = id
            }
        }
        return shared.flatMap(UTType.init)
    }

    /// The one content type every file shares, which is what a default is set for.
    static func commonType(of urls: [URL]) -> UTType? {
        let types = Set(urls.prefix(50).compactMap { (try? $0.resourceValues(forKeys: [.contentTypeKey]))?.contentType })
        return types.count == 1 && urls.count > 0 ? types.first : nil
    }

    static func defaultApplication(for urls: [URL], commonType: UTType? = nil) -> URL? {
        guard let first = urls.first else { return nil }
        if let type = commonType ?? self.commonType(of: urls) { return NSWorkspace.shared.urlForApplication(toOpen: type) }
        return NSWorkspace.shared.urlForApplication(toOpen: first)
    }

    /// Apps that can open every file, the default first and the rest by name.
    /// Copies of the same app (same bundle id) are listed once.
    static func applications(for urls: [URL], preferred: URL? = nil, computePreferred: Bool = true) -> [URL] {
        // Deduplicate by extension so 20 `.txt` files only query LaunchServices once.
        var sample: [URL] = []
        var seenExts = Set<String>()
        for url in urls.prefix(50) {
            let ext = url.pathExtension.lowercased()
            if ext.isEmpty || seenExts.insert(ext).inserted {
                sample.append(url)
                if sample.count >= 20 { break }
            }
        }
        guard let first = sample.first else { return [] }
        var common = NSWorkspace.shared.urlsForApplications(toOpen: first)
        for url in sample.dropFirst() {
            let these = Set(NSWorkspace.shared.urlsForApplications(toOpen: url).map(\.standardizedFileURL))
            common.removeAll { !these.contains($0.standardizedFileURL) }
        }
        var seen = Set<String>()
        let keyed: [(url: URL, name: String)] = common.compactMap { app in
            let meta = info(for: app)
            guard seen.insert(meta.bundleID).inserted else { return nil }
            return (app, meta.displayName)
        }
        var sorted = keyed.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }.map(\.url)
        let resolvedPreferred = (computePreferred ? (preferred ?? defaultApplication(for: urls)) : preferred)?.standardizedFileURL
        if let resolvedPreferred,
           let index = sorted.firstIndex(where: { $0.standardizedFileURL == resolvedPreferred }) {
            sorted.insert(sorted.remove(at: index), at: 0)
        }
        return sorted
    }

    static func displayName(_ app: URL) -> String {
        info(for: app).displayName
    }

    static func icon(_ app: URL) -> NSImage {
        info(for: app).icon
    }

    /// Makes `app` the default for the files' type, then opens them with it.
    static func setDefault(_ app: URL, for urls: [URL], window: NSWindow?) {
        guard let type = commonType(of: urls) else { return }
        NSWorkspace.shared.setDefaultApplication(at: app, toOpen: type) { error in
            DispatchQueue.main.async {
                if let error {
                    let alert = NSAlert(error: error)
                    alert.messageText = "\(displayName(app)) could not be made the default for \(typeName(type)) files"
                    if Interaction.automaticAnswer == nil { alert.runModal() }
                    return
                }
                NSWorkspace.shared.open(urls, withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
            }
        }
    }

    static func typeName(_ type: UTType) -> String {
        type.localizedDescription ?? type.preferredFilenameExtension?.uppercased() ?? type.identifier
    }

    /// Asks for any application, starting in /Applications.
    static func chooseApplication(message: String) -> URL? {
        let panel = NSOpenPanel()
        panel.message = message
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        return panel.runModal() == .OK ? panel.url : nil
    }
}
