import AppKit
import ListerCore

extension SelfTest {
    static func verifyFormTabbing(_ controller: MainWindowController) {
        var failed = false
        func check(_ value: Bool, _ message: String) {
            print("\(value ? "ok" : "FAIL")\t\(message)")
            if !value { failed = true }
        }
        check(FullDiskAccess.settingsURL.scheme == "x-apple.systempreferences"
              && FullDiskAccess.settingsURL.absoluteString.contains("Privacy_AllFiles"),
              "Full Disk Access opens the Privacy settings pane")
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
            // A few extra steps for focusable views that are not controls,
            // such as the conflict dialog's previews.
            let steps = all.count + 4
            window.makeFirstResponder(first)
            var forward = Set<ObjectIdentifier>()
            for _ in 0..<steps {
                if let view = focused(window, among: all) { forward.insert(ObjectIdentifier(view)) }
                tab(window)
            }
            let expected = Set(eligible.map { ObjectIdentifier($0) })
            check(expected.isSubset(of: forward), "\(name): Tab reaches every visible keyboard control")
            window.makeFirstResponder(first)
            var backward = Set<ObjectIdentifier>()
            for _ in 0..<steps {
                if let view = focused(window, among: all) { backward.insert(ObjectIdentifier(view)) }
                tab(window, backwards: true)
            }
            check(expected.isSubset(of: backward), "\(name): Shift-Tab reaches every visible keyboard control")
        }

        let infoFixture = FileManager.default.temporaryDirectory.appendingPathComponent("ListerInfo-\(UUID().uuidString)")
        do {
            try FileManager.default.createDirectory(at: infoFixture, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: infoFixture) }
            let files = [infoFixture.appendingPathComponent("first.txt"), infoFixture.appendingPathComponent("quotes\" and\nnewline.txt")]
            try Data("abc".utf8).write(to: files[0])
            try Data("12345".utf8).write(to: files[1])
            let frameName = "ListerInfoTest-\(UUID().uuidString)"
            defer { NSWindow.removeFrame(usingName: frameName) }
            let info = FileInfoPanel(frameName: frameName)
            defer { info.close() }
            info.present(files, relativeTo: controller.window)
            check(info.urls == files && info.summaryText.contains("2 files") && info.summaryText.contains("8 bytes"),
                  "Get Info summarizes the complete selection and combined size")
            if let window = info.window, let root = window.contentView {
                audit(root, window: window, name: "Get Info")
                window.setContentSize(window.contentMinSize)
                root.layoutSubtreeIfNeeded()
                let controls = FormKeyLoop.controls(in: root)
                let table = controls.compactMap { $0 as? NSTableView }.first
                let summary = controls.compactMap { $0 as? NSTextView }.first
                check((summary?.bounds.width ?? 0) > 100 && (summary?.bounds.height ?? 0) > 0
                      && summary?.string.contains("8 bytes") == true,
                      "Get Info renders its selectable metadata summary")
                check(table?.numberOfRows == files.count, "Get Info lists every selected item")
                check(controls.allSatisfy {
                    let visible = $0.enclosingScrollView ?? $0
                    return root.bounds.insetBy(dx: -1, dy: -1).contains(visible.convert(visible.bounds, to: root))
                }, "Get Info controls fit at minimum window size")
                var attributeTargets: [URL] = []
                info.changeAttributes = { attributeTargets = $0 }
                controls.compactMap { $0 as? NSButton }.first { $0.title == "Change Attributes…" }?.performClick(nil)
                check(attributeTargets == files, "Get Info edits attributes for the entire inspected selection")
                window.setFrameOrigin(NSPoint(x: window.frame.minX + 20, y: window.frame.minY + 20))
                let movedFrame = window.frame
                info.close()
                info.present(files, relativeTo: controller.window)
                check(window.frame == movedFrame, "Get Info keeps its position after closing and reopening")
                window.saveFrame(usingName: frameName)
                info.close()
                let restored = FileInfoPanel(frameName: frameName)
                restored.present(files, relativeTo: controller.window)
                check(restored.window?.frame == movedFrame, "Get Info restores its saved position and size in a new inspector")
                restored.close()
            }
            info.present([files[0]], relativeTo: controller.window)
            check(info.summaryText.contains(files[0].path) && info.summaryText.contains("3 bytes"),
                  "Get Info updates when a different selection is inspected")
            try FileManager.default.removeItem(at: files[0])
            info.refresh()
            check(info.summaryText.contains("could not be read"), "Get Info reports files that became unavailable")
        } catch { check(false, "Get Info fixture: \(error.localizedDescription)") }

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

        let conflictFixture = FileManager.default.temporaryDirectory.appendingPathComponent("ListerConflict-\(UUID().uuidString)")
        do {
            let fm = FileManager.default
            let incomingFolder = conflictFixture.appendingPathComponent("incoming")
            let existingFolder = conflictFixture.appendingPathComponent("existing")
            try fm.createDirectory(at: incomingFolder, withIntermediateDirectories: true)
            try fm.createDirectory(at: existingFolder, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: conflictFixture) }
            let incoming = incomingFolder.appendingPathComponent("report.txt")
            let existing = existingFolder.appendingPathComponent("report.txt")
            try Data("a longer incoming file".utf8).write(to: incoming)
            try Data("old".utf8).write(to: existing)
            try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -86_400)], ofItemAtPath: existing.path)
            let conflict = FileConflict(source: incoming, existing: existing)

            let dialog = ConflictDialog(conflict: conflict, isMove: false, remaining: 2)
            let window = dialog.makeWindow()
            let controls = FormKeyLoop.controls(in: window.contentView!)
            let buttons = controls.compactMap { $0 as? NSButton }
            let field = controls.compactMap { $0 as? NSTextField }.first
            audit(window.contentView!, window: window, name: "Conflict")
            check(window.initialFirstResponder === field && field?.stringValue == "report.txt",
                  "Conflict: the name field starts focused with the incoming name")
            func texts(in view: NSView) -> [String] {
                ((view as? NSTextField).map { [$0.stringValue] } ?? []) + view.subviews.flatMap(texts)
            }
            let labels = Set(texts(in: window.contentView!))
            check(labels.contains(existingFolder.path) && labels.contains(incomingFolder.path),
                  "Conflict: both locations are shown")
            check(labels.contains("Newer") && labels.contains("Larger"), "Conflict: the newer and larger item are marked")
            func images(in view: NSView) -> [NSImageView] {
                ((view as? NSImageView).map { [$0] } ?? []) + view.subviews.flatMap(images)
            }
            let previews = images(in: window.contentView!).filter(\.acceptsFirstResponder)
            check(previews.count == 2 && previews.allSatisfy { $0.frame.width >= 200 && window.makeFirstResponder($0) },
                  "Conflict: both previews are large and can take focus for Quick Look")
            window.makeFirstResponder(field)
            check(buttons.first { $0.keyEquivalent == "\r" }?.title == "Keep Both",
                  "Conflict: Return keeps both rather than replacing")
            check(buttons.contains { $0.title.hasPrefix("Do the same for the remaining 2") && !$0.isHidden },
                  "Conflict: the remaining conflicts can share the answer")
            if let path = ProcessInfo.processInfo.environment["LISTER_CONFLICT_SHOT"],
               let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            }
            field?.stringValue = "report 2025.txt"
            dialog.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
            check(buttons.first { $0.keyEquivalent == "\r" }?.title == "Copy as New Name",
                  "Conflict: editing the name turns Replace into Copy as New Name")
            field?.stringValue = "report.txt"
            dialog.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))

            let oldAnswer = Interaction.automaticAnswer
            Interaction.automaticAnswer = nil
            DispatchQueue.main.async {
                buttons.first { $0.title.hasPrefix("Do the same") }?.performClick(nil)
                buttons.first { $0.title == "Keep Newer" }?.performClick(nil)
            }
            let answer = dialog.run()
            Interaction.automaticAnswer = oldAnswer
            check(answer?.choice == ConflictChoice(policy: .keepNewer) && answer?.applyToAll == true,
                  "Conflict: a clicked choice can apply to the remaining conflicts")
        } catch { check(false, "Conflict fixture: \(error.localizedDescription)") }

        let prompt = NSAlert()
        prompt.messageText = "Form navigation test"
        prompt.accessoryView = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        prompt.addButton(withTitle: "Save")
        prompt.addButton(withTitle: "Cancel")
        FormKeyLoop.prepare(prompt)
        audit(prompt.window.contentView!, window: prompt.window, name: "Single-field prompts")
        prompt.window.orderOut(nil)

        let palette = RunFunctionSheet(controller: controller)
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
