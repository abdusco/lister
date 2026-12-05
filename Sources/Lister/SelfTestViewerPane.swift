import AppKit
import ListerCore

extension SelfTest {
    /// Viewer pane: hidden by default, toggled from the View menu, and its
    /// visibility and width are saved.
    static func verifyViewerPane(_ controller: MainWindowController) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
        var failed = false
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "ok" : "FAIL")\t\(message)")
            if !condition { failed = true }
        }
        func settle() { waitIdle(controller, max: 0.3) }
        if NSApp.mainMenu == nil { AppMenu.install() }
        func menuItem(_ action: Selector) -> NSMenuItem? {
            func search(_ menu: NSMenu) -> NSMenuItem? {
                for item in menu.items {
                    if item.action == action { return item }
                    if let sub = item.submenu, let found = search(sub) { return found }
                }
                return nil
            }
            return NSApp.mainMenu.flatMap(search)
        }

        let toggle = #selector(FileCommandActions.toggleViewerPane(_:))
        check(menuItem(toggle) != nil, "viewer pane is in the View menu")
        check(!controller.isViewerPaneVisible && !Preferences.shared.viewerPaneVisible,
              "the viewer pane starts hidden")

        controller.toggleViewerPane(nil)
        settle()
        check(controller.isViewerPaneVisible && Preferences.shared.viewerPaneVisible,
              "toggling shows the viewer pane and saves it")
        let width = Double(controller.viewerPaneWidth)
        check(MainWindowController.viewerPaneWidthRange.contains(controller.viewerPaneWidth),
              "the viewer pane's width is within its range")
        check(abs(width - Preferences.shared.viewerPaneWidth) < 2,
              "the viewer pane opens at its saved width")

        // Previews follow the selection. Run in a folder with only `fresh.txt`.
        let pane = controller.activePaneRef
        let viewer = controller.viewerPaneController
        check(viewer.previewedURL == nil && viewer.placeholderText == "No file selected",
              "with nothing selected the viewer pane says so")
        pane.selectMatching("fresh.txt", action: .select)
        waitUntil { viewer.previewedURL?.lastPathComponent == "fresh.txt" && viewer.isShowingPreview }
        check(viewer.previewedURL?.lastPathComponent == "fresh.txt" && viewer.isShowingPreview,
              "selecting a file previews it")
        pane.selectMatching("fresh.txt", action: .remove)
        waitUntil { viewer.previewedURL == nil && !viewer.isShowingPreview }
        check(viewer.previewedURL == nil && !viewer.isShowingPreview,
              "clearing the selection clears the preview")

        // Text files with no registered type are read as text. The fixture also
        // holds `main.go`, `blob.dat` (NUL bytes) and `big.xyz` (over 1 MB).
        func select(_ name: String) {
            pane.selectMatching("*", action: .remove)
            pane.selectMatching(name, action: .select)
            waitUntil(0.6) { viewer.previewedURL?.lastPathComponent == name }
        }
        // First text the pane ever shows is a 1 MB single line: TextKit 2 took
        // about a minute to draw it, so the view must stay responsive.
        pane.selectMatching("*", action: .remove)
        pane.selectMatching("oneline.xyz", action: .select)
        var worstStall = 0.0
        let lineStart = Date()
        while Date().timeIntervalSince(lineStart) < 2 {
            let step = Date()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
            worstStall = max(worstStall, Date().timeIntervalSince(step))
        }
        check(viewer.isShowingText && worstStall < 5, "a 1 MB single line does not freeze the viewer pane")
        select("main.go")
        check(viewer.isShowingText && viewer.textView?.string.contains("package main") == true
              && !viewer.isShowingPreview,
              "a .go file is shown as text")
        check(viewer.textView?.isSelectable == true && viewer.textView?.isEditable == false,
              "the text is selectable and read-only")
        controller.window?.makeFirstResponder(viewer.textView)
        controller.selectAll(nil)
        let length = (viewer.textView?.string as NSString?)?.length ?? -1
        check(length > 0 && viewer.textView?.selectedRange() == NSRange(location: 0, length: length),
              "Cmd-A in the viewer pane selects all the text, not the files")
        check(pane.selectedItems.map(\.name) == ["main.go"], "Cmd-A in the viewer pane leaves the file selection alone")
        // The panel with the keyboard wears the outline; Esc hands the keys back to the list.
        select("main.go")
        pane.focusContent()
        check(pane.showsActiveOutline && !viewer.hasFocus && !pane.outlineDimmed,
              "the file pane is outlined while it has the keys")
        controller.window?.makeFirstResponder(viewer.textView)
        check(viewer.hasFocus && viewer.view.layer?.borderWidth == 2 && pane.outlineDimmed,
              "focusing the viewer text outlines the viewer and greys the pane's outline")
        viewer.textView?.cancelOperation(nil)
        check(!viewer.hasFocus && viewer.view.layer?.borderWidth == 0 && !pane.outlineDimmed
              && !(controller.window?.firstResponder === viewer.textView),
              "Esc in the viewer text returns the keys and the outline to the file list")
        select("blob.dat")
        check(!viewer.isShowingText, "a binary file is not shown as text")
        // `.mod` is typed as audio, `.yaml` as structured text; neither is Quick Look material.
        select("go.mod")
        check(viewer.isShowingText && viewer.textView?.string.contains("module example.com/x") == true,
              "go.mod is shown as text although .mod is an audio type")
        select("app.yaml")
        check(viewer.isShowingText && viewer.textView?.string.contains("items:") == true,
              "a YAML file is shown as text")
        // A SQLite file is recognised by its header and shown as its schema.
        select("store.bin")
        let schema = viewer.textView?.string ?? ""
        check(viewer.isShowingText && !viewer.isShowingPreview && schema.hasPrefix("-- SQLite database schema")
              && schema.contains("CREATE TABLE people") && schema.contains("CREATE INDEX people_name")
              && schema.contains("CREATE VIEW names"),
              "a SQLite file is shown as its schema")
        check(!schema.contains("sqlite_sequence"), "the schema leaves out SQLite's own tables")
        select("clip.mkv")
        waitUntil(2) { viewer.placeholderText.hasPrefix("No preview available") && viewer.placeholderText.components(separatedBy: "\n").count > 2 }
        check(!viewer.isShowingPreview && viewer.placeholderText.hasPrefix("No preview available"),
              "a file Quick Look can't render says so")
        // `file` (or `ffprobe`, when installed) describes it under the message.
        check(viewer.placeholderText.components(separatedBy: "\n").count > 2,
              "an unsupported file is described under the message")
        select("big.xyz")
        check(viewer.isShowingText && viewer.textView?.string.hasSuffix("MB —\n") == true,
              "a file over 1 MB is cut with a note")
        select("fresh.txt")
        check(!viewer.isShowingText && viewer.isShowingPreview, "a .txt file still uses Quick Look")

        // The strip above the preview. `fresh.txt` holds "x\n"; `dot.png` is 1x1.
        select("fresh.txt")
        check(viewer.isShowingInfo && viewer.infoName == "fresh.txt"
              && viewer.infoDetails.contains(Format.bytes(2)),
              "the info strip shows the file name and size")
        select("dot.png")
        waitUntil { viewer.infoDetails.contains("1 × 1") }
        check(viewer.infoDetails.contains("1 × 1"), "the info strip shows an image's pixel size")
        pane.selectMatching("*", action: .remove)
        waitUntil { !viewer.isShowingInfo }
        check(!viewer.isShowingInfo, "the info strip is hidden when nothing is selected")

        // Settings: text size, the info strip, and plain text in the text view.
        PreferencesWindow.present(page: "viewer")
        guard let settings = PreferencesWindow.current?.viewController(for: "viewer") as? ViewerSettingsViewController else {
            exit(1)
        }
        select("main.go")
        settings.chooseTextSize(16)
        settle()
        check(Preferences.shared.viewerTextSize == 16 && viewer.textView?.font?.pointSize == 16,
              "the text size setting resizes the text at once")
        settings.chooseTextSize(12)
        settings.click("info")
        settle()
        check(!Preferences.shared.viewerShowInfo && !viewer.isShowingInfo, "turning the info strip off hides it")
        settings.click("info")
        settle()
        check(Preferences.shared.viewerShowInfo && viewer.isShowingInfo && viewer.infoName == "main.go",
              "turning the info strip on shows it again")
        select("fresh.txt")
        check(!viewer.isShowingText && viewer.isShowingPreview, "plain text uses Quick Look by default")
        settings.click("plainText")
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.6))
        check(viewer.isShowingText && viewer.textView?.string == "x\n", "the plain text setting switches .txt to the text view")
        settings.click("plainText")
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.6))
        check(!viewer.isShowingText && viewer.isShowingPreview, "and switching it off goes back to Quick Look")

        // Wrap lines: a checkbox under the text, remembered.
        select("main.go")
        check(viewer.isShowingWrapBox && viewer.isWrapping && Preferences.shared.viewerWrap,
              "text wraps by default, with a checkbox under it")
        viewer.clickWrapBox()
        check(!viewer.isWrapping && !Preferences.shared.viewerWrap, "unchecking Wrap lines stops the wrapping and saves it")
        select("fresh.txt")
        check(!viewer.isShowingWrapBox, "the checkbox is hidden when no text is shown")
        select("main.go")
        check(!viewer.isWrapping, "the choice holds for the next file")
        viewer.clickWrapBox()
        check(viewer.isWrapping, "checking it again wraps again")

        // Cmd-Plus, Cmd-Minus and Cmd-0 size the text while it has focus, for this session.
        let displayZoom = Preferences.shared.displayZoom
        controller.window?.makeFirstResponder(viewer.textView)
        controller.zoomIn(nil)
        check(viewer.textSize == 13 && Preferences.shared.viewerTextSize == 12 && Preferences.shared.displayZoom == displayZoom,
              "zoom in with the text focused enlarges it for the session only")
        controller.zoomOut(nil)
        controller.zoomOut(nil)
        check(viewer.textSize == 11, "zoom out makes it smaller")
        controller.zoomReset(nil)
        check(viewer.textSize == 12, "actual size goes back to the size from Settings")
        controller.zoomIn(nil)
        settings.chooseTextSize(14)
        check(viewer.textSize == 14, "choosing a size in Settings replaces the session zoom")
        settings.chooseTextSize(12)
        controller.window?.makeFirstResponder(nil)
        controller.zoomIn(nil)
        check(viewer.textSize == 12 && Preferences.shared.displayZoom != displayZoom,
              "with the file list focused the same keys still zoom the display")
        controller.zoomReset(nil)
        PreferencesWindow.current?.window?.close()

        controller.toggleViewerPane(nil)
        settle()
        check(!controller.isViewerPaneVisible && !Preferences.shared.viewerPaneVisible,
              "toggling again hides the viewer pane and saves it")

        print(failed ? "FAIL\tviewer pane" : "ok\tviewer pane checks passed")
    }
}
