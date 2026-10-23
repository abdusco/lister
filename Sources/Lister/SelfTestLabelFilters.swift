import AppKit
import ListerCore

extension SelfTest {
    /// Filter labels: switching on the Recent assignment in Settings ▸ Labels
    /// styles recently modified files, and only those, in an open pane.
    /// Run in a folder with `fresh.txt` (modified ten minutes ago) and
    /// `old.txt` (dated years back).
    static func verifyLabelFilters(_ controller: MainWindowController) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
        var failed = false
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "ok" : "FAIL")\t\(message)")
            if !condition { failed = true }
        }
        func settle() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.6)) }
        let pane = controller.activePaneRef
        let details = pane.detailsView!
        let recent = LabelBook.standard.definitions[0]
        let blue = recent.textColor.map(LabelRendering.color)

        func isRecent(_ name: String) -> Bool {
            guard let shown = details.labelAppearance(named: name) else { return false }
            return shown.cell.labelStyle?.labels == ["Recent"]
                && shown.cell.nameColorForTesting == blue
                && shown.cell.nameFontForTesting?.fontDescriptor.symbolicTraits.contains(.bold) == true
        }

        check(!isRecent("fresh.txt"), "no file is labelled while the Recent filter is off")

        let page = LabelsSettingsViewController()
        page.setAssignmentEnabled(0, true)
        settle()
        check(Preferences.shared.labels.assignments.first?.enabled == true, "switching on a label filter saves it")
        check(isRecent("fresh.txt"), "a recently modified file shows the Recent label")
        check(!isRecent("old.txt") && details.labelAppearance(named: "old.txt")?.cell.labelStyle == nil,
              "an older file is left alone")

        if let cell = details.labelAppearance(named: "fresh.txt")?.cell {
            cell.backgroundStyle = .emphasized
            let selectedColor = cell.nameColorForTesting
            let selectedBold = cell.nameFontForTesting?.fontDescriptor.symbolicTraits.contains(.bold) == true
            cell.backgroundStyle = .normal
            check(selectedColor == .alternateSelectedControlTextColor && selectedBold && isRecent("fresh.txt"),
                  "a focused selection draws a labelled name in selected text, still bold")
        } else {
            check(false, "a focused selection draws a labelled name in selected text, still bold")
        }

        var book = Preferences.shared.labels
        book.assignments.append(LabelAssignment(name: "Old text", label: "Highlight",
                                                filter: LabelFilter(namePattern: "old.*")))
        Preferences.shared.labels = book
        LabelRendering.invalidate()
        PreferencesWindow.pushToWindows()
        settle()
        check(details.labelAppearance(named: "old.txt")?.row.labelBackground != nil,
              "a background label tints the row")

        page.setWithin(0, amount: "1", unit: 0)
        settle()
        check(Preferences.shared.labels.assignments.first?.filter.within?.seconds == 60, "the within interval can be edited")
        check(!isRecent("fresh.txt"), "narrowing the interval redraws the listing without the label")

        Preferences.shared.labels = .standard
        LabelRendering.invalidate()
        PreferencesWindow.pushToWindows()
        settle()
        check(details.labelAppearance(named: "fresh.txt")?.cell.labelStyle == nil, "switching the filter off removes the label")
        if failed { exit(1) }
    }
}
