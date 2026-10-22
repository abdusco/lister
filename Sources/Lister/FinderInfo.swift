import AppKit
import Carbon

/// Request Automation access from Lister itself, not an osascript subprocess.
/// Filenames are passed as Apple-event data, never interpolated into source.
enum FinderInfo {
    static let source = """
        on showInfo(paths, screenBounds)
            tell application "Finder"
                set stagger to 0
                repeat with itemPath in paths
                    set targetItem to POSIX file (contents of itemPath) as alias
                    set infoWindow to information window of targetItem
                    set alreadyOpen to visible of infoWindow
                    open infoWindow
                    if not alreadyOpen then
                        set windowBounds to bounds of infoWindow
                        set windowWidth to (item 3 of windowBounds) - (item 1 of windowBounds)
                        set windowHeight to (item 4 of windowBounds) - (item 2 of windowBounds)
                        set leftEdge to item 1 of screenBounds
                        set topEdge to item 2 of screenBounds
                        set rightEdge to item 3 of screenBounds
                        set bottomEdge to item 4 of screenBounds
                        set newX to round (leftEdge + (rightEdge - leftEdge - windowWidth) / 2 + stagger) rounding down
                        set newY to round (topEdge + (bottomEdge - topEdge - windowHeight) / 2 + stagger) rounding down
                        if newX + windowWidth > rightEdge then set newX to rightEdge - windowWidth
                        if newY + windowHeight > bottomEdge then set newY to bottomEdge - windowHeight
                        if newX < leftEdge then set newX to leftEdge
                        if newY < topEdge then set newY to topEdge
                        set position of infoWindow to {newX, newY}
                        set stagger to (stagger + 24) mod 192
                    end if
                end repeat
                activate
            end tell
        end showInfo
        """

    /// Finder uses top-left desktop coordinates; AppKit uses bottom-left.
    /// Use the primary display's top even when Lister is on another display.
    static func screenBounds(for frame: NSRect, desktopTop: CGFloat) -> [Int32] {
        [Int32(frame.minX.rounded()), Int32((desktopTop - frame.maxY).rounded()),
         Int32(frame.maxX.rounded()), Int32((desktopTop - frame.minY).rounded())]
    }

    static func event(for urls: [URL], screenBounds: [Int32]) -> NSAppleEventDescriptor {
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
        let bounds = NSAppleEventDescriptor.list()
        for (index, coordinate) in screenBounds.enumerated() {
            bounds.insert(NSAppleEventDescriptor(int32: coordinate), at: index + 1)
        }
        parameters.insert(bounds, at: 2)
        event.setParam(parameters, forKeyword: AEKeyword(keyDirectObject))
        return event
    }

    static func show(_ urls: [URL]) {
        guard !urls.isEmpty, Interaction.automaticAnswer == nil else { return }
        guard let screen = NSApp.keyWindow?.screen ?? NSScreen.main ?? NSScreen.screens.first,
              let primary = NSScreen.screens.first else { return }
        let bounds = screenBounds(for: screen.visibleFrame, desktopTop: primary.frame.maxY)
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
        script.executeAppleEvent(event(for: urls, screenBounds: bounds), error: &error)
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
