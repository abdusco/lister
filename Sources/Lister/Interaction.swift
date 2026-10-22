import AppKit

/// Whether the app may put a modal dialog in front of the person using it.
///
/// Self-test runs have nobody to answer a dialog, so a prompt would block the
/// run forever — which is exactly what happened the first time the harness ran
/// a `Delete` with files selected. In that mode prompts are answered
/// automatically instead, and the default answer is *no*: a headless run can
/// never delete, overwrite or move anything, however it is invoked.
///
/// `--assume-yes` opts into the affirmative answer for checks that need to
/// follow the destructive path.
enum Interaction {

    /// `nil` asks the user; `true` and `false` answer automatically.
    static var automaticAnswer: Bool?
    private(set) static var confirmationCount = 0

    /// Runs a confirmation, returning whether to proceed.
    static func confirm(_ alert: NSAlert) -> Bool {
        confirmationCount += 1
        if let automaticAnswer {
            return automaticAnswer
        }
        FormKeyLoop.prepare(alert)
        return alert.runModal() == .alertFirstButtonReturn
    }
}
