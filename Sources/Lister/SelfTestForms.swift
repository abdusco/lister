import AppKit
import ListerCore

extension SelfTest {
    static func verifyFormTabbing(_ controller: MainWindowController) {
        var failed = false
        func check(_ value: Bool, _ message: String) {
            print("\(value ? "ok" : "FAIL")\t\(message)")
            if !value { failed = true }
        }
        let infoURLs = [URL(fileURLWithPath: "/tmp/first.txt"),
                        URL(fileURLWithPath: "/tmp/quotes\" and\nnewline.txt")]
        let displayBounds: [Int32] = [-1440, 25, 0, 875]
        let infoParameters = FinderInfo.event(for: infoURLs, screenBounds: displayBounds).paramDescriptor(forKeyword: AEKeyword(keyDirectObject))
        let infoPaths = infoParameters?.atIndex(1)
        check(infoPaths?.numberOfItems == 2 && infoPaths?.atIndex(1)?.stringValue == infoURLs[0].path
              && infoPaths?.atIndex(2)?.stringValue == infoURLs[1].path,
              "Get Info passes every selected path without source interpolation")
        check((1...4).map { infoParameters?.atIndex(2)?.atIndex($0)?.int32Value ?? 0 } == displayBounds,
              "Get Info passes the active display's usable bounds to Finder")
        check(FinderInfo.screenBounds(for: NSRect(x: -1440, y: 25, width: 1440, height: 850), desktopTop: 900) == displayBounds,
              "Get Info converts left-hand displays to Finder coordinates")
        check(FinderInfo.screenBounds(for: NSRect(x: 0, y: 925, width: 1440, height: 850), desktopTop: 900) == [0, -875, 1440, -25],
              "Get Info converts upper displays to Finder coordinates")
        var scriptError: NSDictionary?
        check(NSAppleScript(source: FinderInfo.source)?.compileAndReturnError(&scriptError) == true,
              "Get Info's in-process Finder script compiles")
        func tab(_ window: NSWindow, backwards: Bool = false) {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero,
                                         modifierFlags: backwards ? .shift : [], timestamp: 0,
                                         windowNumber: window.windowNumber, context: nil,
                                         characters: backwards ? "\u{19}" : "\t",
                                         charactersIgnoringModifiers: backwards ? "\u{19}" : "\t", isARepeat: false, keyCode: 48)!
            NSApp.sendEvent(event)
        }
        func focused(_ window: NSWindow, among controls: [NSView]) -> NSView? {
            controls.first { view in
                window.firstResponder === view || (view as? NSControl)?.currentEditor() === window.firstResponder
                    || ((window.firstResponder as? NSView).map { $0.isDescendant(of: view) } ?? false)
            }
        }
        func audit(_ root: NSView, window: NSWindow, name: String) {
            window.makeKeyAndOrderFront(nil)
            root.layoutSubtreeIfNeeded()
            let all = FormKeyLoop.controls(in: root)
            let eligible = all.filter { !$0.isHiddenOrHasHiddenAncestor && $0.canBecomeKeyView }
            guard let first = eligible.first else {
                check(all.allSatisfy { $0.nextKeyView != nil }, "\(name): controls have a key loop")
                return
            }
            window.makeFirstResponder(first)
            var forward = Set<ObjectIdentifier>()
            for _ in 0..<(all.count + 1) {
                if let view = focused(window, among: all) { forward.insert(ObjectIdentifier(view)) }
                tab(window)
            }
            let expected = Set(eligible.map { ObjectIdentifier($0) })
            check(expected.isSubset(of: forward), "\(name): Tab reaches every visible keyboard control")
            window.makeFirstResponder(first)
            var backward = Set<ObjectIdentifier>()
            for _ in 0..<(all.count + 1) {
                if let view = focused(window, among: all) { backward.insert(ObjectIdentifier(view)) }
                tab(window, backwards: true)
            }
            check(expected.isSubset(of: backward), "\(name): Shift-Tab reaches every visible keyboard control")
        }

        let rename = BatchRenameDialog(names: ["a.txt", "b.txt"], others: [])
        let panel = rename.makeWindow()
        defer { panel.orderOut(nil) }
        panel.makeKeyAndOrderFront(nil)
        for mode in [BatchRename.Mode.findReplace, .regex, .wildcard] {
            var settings = BatchRename()
            settings.mode = mode
            settings.oldPattern = "a"
            settings.newPattern = "b"
            rename.load(settings)
            let controls = FormKeyLoop.controls(in: panel.contentView!)
            if mode != .wildcard,
               let find = controls.compactMap({ $0 as? NSTextField }).first(where: { $0.placeholderString == "Find" }),
               let replace = controls.compactMap({ $0 as? NSTextField }).first(where: { $0.placeholderString == "Replace with" }) {
                panel.makeFirstResponder(find)
                tab(panel)
                check(focused(panel, among: controls) === replace, "\(mode): Tab moves from Find to Replace")
                tab(panel, backwards: true)
                check(focused(panel, among: controls) === find, "\(mode): Shift-Tab moves from Replace to Find")
                replace.isEnabled = false
                tab(panel)
                check(focused(panel, among: controls) !== replace, "\(mode): Tab skips disabled fields")
                replace.isEnabled = true
            }
            audit(panel.contentView!, window: panel, name: "Rename \(mode)")
        }
        panel.orderOut(nil)

        let settings = PreferencesWindow()
        defer { settings.window?.orderOut(nil) }
        for page in PreferencesWindow.tabs {
            guard let viewController = settings.viewController(for: page.id), let window = settings.window else { continue }
            // A detached page cannot become a key view: use the real selected page.
            if let tabs = window.contentViewController as? NSTabViewController,
               let index = PreferencesWindow.tabs.firstIndex(where: { $0.id == page.id }) {
                tabs.selectedTabViewItemIndex = index
            }
            audit(viewController.view, window: window, name: "Settings \(page.title)")
        }
        settings.window?.orderOut(nil)

        panel.makeKeyAndOrderFront(nil)
        if let input = FormKeyLoop.controls(in: panel.contentView!).first(where: { !$0.isHiddenOrHasHiddenAncestor && $0.canBecomeKeyView }) {
            panel.makeFirstResponder(input)
            var recorded: KeyChord?
            HotkeyRecorder.begin { recorded = $0 }
            tab(panel)
            check(recorded?.keyCode == 48 && !HotkeyRecorder.isRecording, "Tab can still be captured by the hotkey recorder")
            HotkeyRecorder.cancel()
        }
        panel.orderOut(nil)

        controller.findPanel?.present(location: controller.activePaneRef.currentURL)
        if let form = controller.findPanel, let window = controller.window {
            audit(form, window: window, name: "Find Files")
            form.close()
        }
        controller.syncPanel?.present()
        if let form = controller.syncPanel, let window = controller.window {
            audit(form, window: window, name: "Synchronize")
            form.close()
        }
        let attrs = SetAttrDialog(items: [])
        let attributesWindow = attrs.makeWindow()
        audit(attributesWindow.contentView!, window: attributesWindow, name: "Attributes")
        attributesWindow.setContentSize(attributesWindow.contentMinSize)
        attributesWindow.contentView?.layoutSubtreeIfNeeded()
        let attributeControls = FormKeyLoop.controls(in: attributesWindow.contentView!)
        let visibleControls = attributeControls.filter { !$0.isHiddenOrHasHiddenAncestor }
        check(visibleControls.allSatisfy {
            let rect = $0.convert($0.bounds, to: attributesWindow.contentView)
            return rect.width > 0 && rect.height > 0 && attributesWindow.contentView!.bounds.insetBy(dx: -1, dy: -1).contains(rect)
        }, "Attributes: every control fits at minimum window size")
        check(attributeControls.compactMap { $0 as? NSDatePicker }.allSatisfy { !$0.isEnabled },
              "Attributes: timestamps stay disabled until explicitly selected")
        if let modified = attributeControls.compactMap({ $0 as? NSButton }).first(where: { $0.title == "Set last modified time" }) {
            modified.performClick(nil)
            check(attributeControls.compactMap { $0 as? NSDatePicker }.last?.isEnabled == true,
                  "Attributes: clicking the timestamp option enables its editor")
        }
        attributesWindow.orderOut(nil)

        let fixture = FileManager.default.temporaryDirectory.appendingPathComponent("ListerAttributes-\(UUID().uuidString)")
        do {
            try FileManager.default.createDirectory(at: fixture, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: fixture) }
            let files = [fixture.appendingPathComponent("first.txt"), fixture.appendingPathComponent("second.txt")]
            for file in files { try Data("attributes".utf8).write(to: file) }
            _ = AttributeEngine.setFinderComment("existing comment", on: files[0])
            let dialog = SetAttrDialog(items: files)
            let window = dialog.makeWindow()
            defer { window.orderOut(nil) }
            let controls = FormKeyLoop.controls(in: window.contentView!)
            check(dialog.request().description == nil, "Attributes: mixed comments are preserved by default")
            let oldAnswer = Interaction.automaticAnswer
            Interaction.automaticAnswer = nil
            DispatchQueue.main.async {
                for title in ["Hidden", "Change Finder comment"] {
                    controls.compactMap { $0 as? NSButton }.first { $0.title == title }?.performClick(nil)
                }
                controls.compactMap { $0 as? NSButton }.first { $0.title == "Apply Changes" }?.performClick(nil)
            }
            let request = dialog.run()
            Interaction.automaticAnswer = oldAnswer
            check(request?.description == "", "Attributes: Apply can explicitly clear mixed comments")
            if let request {
                let report = AttributeEngine.apply(request, to: files)
                check(report.failures.isEmpty && files.allSatisfy(AttributeEngine.isHidden),
                      "Attributes: clicked controls apply to every selected file")
                check(files.allSatisfy { AttributeEngine.finderComment(of: $0) == nil },
                      "Attributes: comments are cleared on every selected file")
                var reveal = SetAttrRequest()
                reveal.turnOff = "h"
                _ = AttributeEngine.apply(reveal, to: [files[0]])
                let mixed = SetAttrDialog(items: files)
                let mixedWindow = mixed.makeWindow()
                defer { mixedWindow.orderOut(nil) }
                check(!mixed.request().turnOn.contains("h") && !mixed.request().turnOff.contains("h"),
                      "Attributes: mixed hidden flags are unchanged until chosen")
                let hidden = FormKeyLoop.controls(in: mixedWindow.contentView!).compactMap { $0 as? NSButton }.first { $0.title == "Hidden" }
                hidden?.performClick(nil)
                check(mixed.request().turnOn.contains("h"), "Attributes: clicking a mixed attribute enables it")
            } else { check(false, "Attributes: Apply returns the edited request") }
        } catch { check(false, "Attributes fixture: \(error.localizedDescription)") }

        let prompt = NSAlert()
        prompt.messageText = "Form navigation test"
        prompt.accessoryView = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        prompt.addButton(withTitle: "Save")
        prompt.addButton(withTitle: "Cancel")
        FormKeyLoop.prepare(prompt)
        audit(prompt.window.contentView!, window: prompt.window, name: "Single-field prompts")
        prompt.window.orderOut(nil)

        let palette = CommandPalette(controller: controller)
        let sheet = NSWindow(contentViewController: palette)
        sheet.autorecalculatesKeyViewLoop = false
        audit(palette.view, window: sheet, name: "Run Function")
        sheet.orderOut(nil)

        if let window = controller.window {
            window.makeKeyAndOrderFront(nil)
            for backwards in [false, true] {
                let pane = controller.activePaneRef
                pane.focusFilter()
                let editor = window.firstResponder
                tab(window, backwards: backwards)
                check(window.firstResponder !== editor, "filter bar: \(backwards ? "Shift-Tab" : "Tab") returns to files")
                pane.beginFind(initial: "")
                tab(window, backwards: backwards)
                check(!pane.isFinding, "find-as-you-type: \(backwards ? "Shift-Tab" : "Tab") returns to files")
            }
        }
        if failed { exit(1) }
    }
}
