import AppKit
import UniformTypeIdentifiers

/// Lister's place in macOS: the default folder viewer and the file viewer
/// other apps reveal files in. These are system-wide settings, so they are
/// only changed from Settings, never by a self-test.
enum SystemIntegration {
    static let finderURL = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
    static var bundleID: String { Bundle.main.bundleIdentifier ?? "dev.abdus.app.lister" }

    // MARK: Default folder viewer

    /// Whether opening a folder (double-click in an Open panel's results,
    /// `open ~/Documents`, a folder in the Dock) goes to Lister.
    static var isDefaultFolderViewer: Bool {
        guard let app = NSWorkspace.shared.urlForApplication(toOpen: .folder) else { return false }
        return Bundle(url: app)?.bundleIdentifier == bundleID
    }

    /// Makes Lister, or Finder again, the app that opens folders. macOS may ask
    /// the person to confirm the change.
    static func setDefaultFolderViewer(_ useLister: Bool, completion: @escaping (Error?) -> Void) {
        let app = useLister ? Bundle.main.bundleURL : finderURL
        NSWorkspace.shared.setDefaultApplication(at: app, toOpen: .folder) { error in
            DispatchQueue.main.async { completion(error) }
        }
    }

    // MARK: File viewer

    /// The global `NSFileViewer` default names the app that
    /// `NSWorkspace.activateFileViewerSelecting` and "Show in Finder" in many
    /// apps use. Apple's own apps often go straight to Finder regardless.
    static var isFileViewer: Bool {
        get {
            CFPreferencesCopyValue("NSFileViewer" as CFString, kCFPreferencesAnyApplication,
                                   kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? String == bundleID
        }
        set {
            CFPreferencesSetValue("NSFileViewer" as CFString, newValue ? bundleID as CFString : nil,
                                  kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
            CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        }
    }
}
