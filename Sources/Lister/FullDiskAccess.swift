import AppKit

/// Full Disk Access is a TCC setting with no request API: an app cannot make
/// macOS show the grant prompt. This explains the setting once and opens the
/// exact System Settings pane.
enum FullDiskAccess {
    static let settingsURL = URL(string:
        "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!
    private static let offeredKey = "hasOfferedFullDiskAccess.v1"

    static var isGranted: Bool {
        let protected = [
            NSHomeDirectory() + "/Library/Application Support/com.apple.TCC/TCC.db",
            NSHomeDirectory() + "/Library/Safari/Bookmarks.plist",
            NSHomeDirectory() + "/Library/Mail",
        ]
        for path in protected {
            if let handle = FileHandle(forReadingAtPath: path) {
                let read = (try? handle.read(upToCount: 1)) ?? nil
                try? handle.close()
                if read != nil { return true }
            }
        }
        return false
    }

    static func offerIfNeeded() {
        guard Interaction.automaticAnswer == nil else { return }
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: offeredKey) else { return }
        defaults.set(true, forKey: offeredKey)
        if !isGranted { present() }
    }

    static func present() {
        let alert = NSAlert()
        alert.messageText = "Full Disk Access"
        alert.informativeText = """
            Lister needs Full Disk Access to browse protected locations such as \
            Mail, Messages, Safari and other applications' data. macOS does not \
            let an app request this automatically.

            Open System Settings and enable Lister under Full Disk Access. If it \
            is not listed, click + and choose Lister.app. You can continue using \
            Lister without it, but protected folders will remain inaccessible.
            """
        alert.addButton(withTitle: "Open Full Disk Access Settings")
        alert.addButton(withTitle: "Continue Without")
        if alert.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.open(settingsURL)
        }
    }
}
