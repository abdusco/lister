import AppKit
import Carbon

/// Request Automation access from Lister itself, not an osascript subprocess.
/// Filenames are passed as Apple-event data, never interpolated into source.
enum FinderInfo {
    static let source = """
        on showInfo(paths)
            tell application "Finder"
                repeat with itemPath in paths
                    set targetItem to POSIX file (contents of itemPath) as alias
                    open information window of targetItem
                end repeat
                activate
            end tell
        end showInfo
        """

    static func event(for urls: [URL]) -> NSAppleEventDescriptor {
        let event = NSAppleEventDescriptor(eventClass: AEEventClass(kASAppleScriptSuite),
                                          eventID: AEEventID(kASSubroutineEvent), targetDescriptor: nil,
                                          returnID: AEReturnID(kAutoGenerateReturnID),
                                          transactionID: AETransactionID(kAnyTransactionID))
        event.setParam(NSAppleEventDescriptor(string: "showinfo"), forKeyword: AEKeyword(keyASSubroutineName))
        let paths = NSAppleEventDescriptor.list()
        for (index, url) in urls.enumerated() {
            paths.insert(NSAppleEventDescriptor(string: url.path), at: index + 1)
        }
        let parameters = NSAppleEventDescriptor.list()
        parameters.insert(paths, at: 1)
        event.setParam(parameters, forKeyword: AEKeyword(keyDirectObject))
        return event
    }

    static func show(_ urls: [URL]) {
        guard !urls.isEmpty, Interaction.automaticAnswer == nil else { return }
        let finder = NSAppleEventDescriptor(bundleIdentifier: "com.apple.finder")
        let permission = AEDeterminePermissionToAutomateTarget(finder.aeDesc, typeWildCard, typeWildCard, true)
        guard permission == noErr else {
            showFailure(code: Int(permission), message: "Finder Automation access could not be obtained.")
            return
        }
        var error: NSDictionary?
        guard let script = NSAppleScript(source: source) else {
            showFailure(code: 0, message: "The Finder Get Info script could not be created.")
            return
        }
        script.executeAppleEvent(event(for: urls), error: &error)
        if let error {
            showFailure(code: (error[NSAppleScript.errorNumber] as? NSNumber)?.intValue ?? 0,
                        message: error[NSAppleScript.errorMessage] as? String ?? "Finder could not open Get Info.")
        }
    }

    private static func showFailure(code: Int, message: String) {
        let alert = NSAlert()
        alert.messageText = "Get Info could not be opened"
        if code == Int(errAEEventNotPermitted) {
            alert.informativeText = "macOS has denied Lister access to Finder and will not ask again automatically. Enable Finder under Lister in System Settings → Privacy & Security → Automation, then try again."
            alert.addButton(withTitle: "Open Automation Settings")
            alert.addButton(withTitle: "Cancel")
            if alert.runModal() == .alertFirstButtonReturn,
               let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
                NSWorkspace.shared.open(url)
            }
        } else {
            alert.informativeText = "\(message)\n\nError \(code)."
            alert.runModal()
        }
    }
}
