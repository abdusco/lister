import AppKit
import ListerCore

/// A headless-ish mode that runs Opus functions against a real Lister window.
///
/// Checking the UI used to mean launching the app, bringing it to the front and
/// typing into it with `osascript`. That fights with whatever the person is
/// actually doing: keystrokes land in the wrong app and their clicks land in
/// the middle of a test.
///
/// This mode removes the whole problem. The app drives itself:
///
/// * it launches with `.prohibited` activation policy, so it never becomes
///   frontmost and never takes focus;
/// * its window is positioned far off-screen, so nothing appears;
/// * functions are passed on the command line, so no keystrokes are synthesised;
/// * the window is rendered straight into a PNG with `cacheDisplay`, so no
///   screen capture of the desktop is needed.
///
/// The result is a check that runs in its own process, touches nothing on
/// screen, and can be run while the machine is in use.
///
/// Usage:
///
///     Lister.app/Contents/MacOS/Lister \
///         --function "Go /usr/share" \
///         --function "Select ALL" \
///         --capture /tmp/lister.png \
///         --settle 1.2
///
/// Dialogs cannot be answered here, so prompts are answered automatically and
/// the default answer is *no* — a headless run can never delete or overwrite
/// anything. `--assume-yes` opts into the affirmative answer.
///
/// Output is tab-separated so a shell script can assert on it:
///
///     function <text>   <report summary>
///     state    <left path>  <left count>  <right path>  <right count>  <active side>
enum SelfTest {

    struct Options {
        /// Functions to run, in order.
        var functions: [String] = []
        /// Where to render the window, if anywhere.
        var capture: String?
        /// Seconds to let the initial listing load before starting, and to let
        /// a capture settle afterwards.
        var settle: Double = 1.0
        /// Whether prompts should be answered "yes" rather than "no".
        var assumeYes = false
    }

    /// Parses self-test flags, or returns `nil` for a normal launch.
    static func options(from arguments: [String]) -> Options? {
        var options = Options()
        var index = 1
        var requested = false

        while index < arguments.count {
            let argument = arguments[index]
            switch argument {
            case "--function", "--capture", "--settle":
                guard index + 1 < arguments.count else { break }
                let value = arguments[index + 1]
                index += 1
                switch argument {
                case "--function":
                    options.functions.append(value)
                    requested = true
                case "--capture":
                    options.capture = value
                    requested = true
                default:
                    options.settle = Double(value) ?? options.settle
                }
            case "--assume-yes":
                options.assumeYes = true
                requested = true
            default:
                break
            }
            index += 1
        }

        return requested ? options : nil
    }

    /// Runs the requested functions and exits. Never returns.
    static func run(_ options: Options, delegate: AppDelegate) -> Never {
        // Nothing can answer a dialog here, so answer them automatically. The
        // default is "no", which keeps a headless run from ever deleting or
        // overwriting anything.
        Interaction.automaticAnswer = options.assumeYes

        let controller = delegate.openWindow()

        // Keep the window off-screen. It is a real window with real layout, but
        // it is never composited anywhere the person can see.
        controller.window?.setFrameOrigin(NSPoint(x: -20000, y: -20000))

        settle(options.settle)

        for function in options.functions {
            let report = OpusRunner(controller: controller).run(function)
            let oneLine = function.replacingOccurrences(of: "\n", with: " | ")
            print("function\t\(oneLine)\t\(report.summary)")
            settle(0.25)
            print("state\t\(describe(controller))")
        }

        if let path = options.capture {
            settle(options.settle)
            capture(controller, to: path)
        }

        exit(0)
    }

    // MARK: - Helpers

    /// Pumps the run loop so asynchronous directory loads can finish.
    ///
    /// The app never activates, so the run loop is otherwise idle.
    private static func settle(_ seconds: Double) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    private static func describe(_ controller: MainWindowController) -> String {
        let panes = controller.allPanes()
        let paths = panes.map(\.directoryURL.path).joined(separator: "\t")
        let counts = panes.map { String($0.allItems.count) }.joined(separator: "\t")
        let active = controller.activePaneRef === panes.first ? "left" : "right"
        return "\(paths)\t\(counts)\t\(active)"
    }

    /// Renders the window's content view into a PNG.
    ///
    /// This draws the view hierarchy directly, so it works for a window that is
    /// off-screen and does not involve the window server or the desktop.
    private static func capture(_ controller: MainWindowController, to path: String) {
        guard let view = controller.window?.contentView else {
            FileHandle.standardError.write(Data("capture: no window\n".utf8))
            return
        }
        view.layoutSubtreeIfNeeded()
        guard let representation = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            FileHandle.standardError.write(Data("capture: no bitmap\n".utf8))
            return
        }
        view.cacheDisplay(in: view.bounds, to: representation)
        guard let data = representation.representation(using: .png, properties: [:]) else {
            FileHandle.standardError.write(Data("capture: encoding failed\n".utf8))
            return
        }
        do {
            try data.write(to: URL(fileURLWithPath: path))
            print("capture\t\(path)\t\(representation.pixelsWide)x\(representation.pixelsHigh)")
        } catch {
            FileHandle.standardError.write(Data("capture: \(error)\n".utf8))
        }
    }
}
