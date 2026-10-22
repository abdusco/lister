import AppKit
import ListerCore

extension SelfTest {
    /// Every prompt with an input should be ready for typing as soon as it
    /// appears. This check exercises the real alert windows; a timer dismisses
    /// each one after inspecting its first responder.
    static func verifyPopupFocus(_ controller: MainWindowController) {
        var failed = false
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "ok" : "FAIL")\t\(message)")
            if !condition { failed = true }
        }

        let savedAnswer = Interaction.automaticAnswer
        Interaction.automaticAnswer = nil
        defer { Interaction.automaticAnswer = savedAnswer }

        func checkFocus(_ name: String, alert: NSAlert, input: NSView) {
            var focused = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                let responder = alert.window.firstResponder
                let editor = (input as? NSControl)?.currentEditor()
                focused = responder === input || (editor != nil && responder === editor)
                NSApp.stopModal(withCode: .alertSecondButtonReturn)
            }
            _ = alert.runModal()
            check(focused, "\(name) focuses its first input")
        }

        let pane = controller.activePaneRef
        for action in [SelectionPattern.Action.add, .remove] {
            let prompt = pane.makeSelectPatternAlert(action)
            checkFocus(action == .add ? "Select by Pattern" : "Deselect by Pattern",
                       alert: prompt.alert, input: prompt.field)
        }

        let go = controller.makeGoToFolderAlert()
        checkFocus("Go to Folder", alert: go.alert, input: go.field)

        // Save Filter and Save Rename Preset both go through
        // Interaction.confirm, so this is that shared path.
        let alert = NSAlert()
        alert.messageText = "Save this filter as"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            let responder = alert.window.firstResponder
            let editor = field.currentEditor()
            check(responder === field || (editor != nil && responder === editor),
                  "Interaction.confirm focuses a prompt input")
            NSApp.stopModal(withCode: .alertSecondButtonReturn)
        }
        _ = Interaction.confirm(alert)

        if failed { exit(1) }
    }
}
