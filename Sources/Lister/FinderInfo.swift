import AppKit

/// Finder owns the native, editable Get Info windows. Pass paths as arguments,
/// never as AppleScript source (filenames can contain quotes and newlines).
enum FinderInfo {
    static func arguments(for urls: [URL]) -> [String] {
        ["-e", """
        on run paths
            tell application "Finder"
                repeat with itemPath in paths
                    set targetItem to POSIX file (contents of itemPath) as alias
                    open information window of targetItem
                end repeat
                activate
            end tell
        end run
        """, "--"] + urls.map(\.path)
    }

    static func show(_ urls: [URL]) {
        guard !urls.isEmpty, Interaction.automaticAnswer == nil else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = arguments(for: urls)
            let errors = Pipe()
            process.standardError = errors
            process.standardOutput = FileHandle.nullDevice
            var failure: String?
            do {
                try process.run()
                let data = errors.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                if process.terminationStatus != 0 {
                    failure = String(data: data, encoding: .utf8) ?? "Finder could not open Get Info."
                }
            } catch { failure = error.localizedDescription }
            if let failure {
                DispatchQueue.main.async {
                    let alert = NSAlert()
                    alert.messageText = "Get Info could not be opened"
                    alert.informativeText = "Allow Lister to control Finder in System Settings → Privacy & Security → Automation.\n\n\(failure)"
                    alert.runModal()
                }
            }
        }
    }
}
