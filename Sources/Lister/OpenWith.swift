import AppKit
import UniformTypeIdentifiers

/// The applications Launch Services offers for files, and the default for
/// their type, as Finder's Open With menu lists them.
enum OpenWithApps {
    /// The one content type every file shares, which is what a default is set for.
    static func commonType(of urls: [URL]) -> UTType? {
        let types = Set(urls.prefix(50).compactMap { (try? $0.resourceValues(forKeys: [.contentTypeKey]))?.contentType })
        return types.count == 1 && urls.count > 0 ? types.first : nil
    }

    static func defaultApplication(for urls: [URL]) -> URL? {
        guard let first = urls.first else { return nil }
        if let type = commonType(of: urls) { return NSWorkspace.shared.urlForApplication(toOpen: type) }
        return NSWorkspace.shared.urlForApplication(toOpen: first)
    }

    /// Apps that can open every file, the default first and the rest by name.
    /// Copies of the same app (same bundle id) are listed once.
    static func applications(for urls: [URL]) -> [URL] {
        let sample = Array(urls.prefix(20))
        guard let first = sample.first else { return [] }
        var common = NSWorkspace.shared.urlsForApplications(toOpen: first)
        for url in sample.dropFirst() {
            let these = Set(NSWorkspace.shared.urlsForApplications(toOpen: url).map(\.standardizedFileURL))
            common.removeAll { !these.contains($0.standardizedFileURL) }
        }
        var seen = Set<String>()
        common = common.filter { seen.insert(Bundle(url: $0)?.bundleIdentifier ?? $0.path).inserted }
        common.sort { displayName($0).localizedStandardCompare(displayName($1)) == .orderedAscending }
        if let preferred = defaultApplication(for: urls)?.standardizedFileURL,
           let index = common.firstIndex(where: { $0.standardizedFileURL == preferred }) {
            common.insert(common.remove(at: index), at: 0)
        }
        return common
    }

    static func displayName(_ app: URL) -> String {
        FileManager.default.displayName(atPath: app.path).replacingOccurrences(of: ".app", with: "")
    }

    static func icon(_ app: URL) -> NSImage {
        let image = NSWorkspace.shared.icon(forFile: app.path)
        image.size = NSSize(width: 16, height: 16)
        return image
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
