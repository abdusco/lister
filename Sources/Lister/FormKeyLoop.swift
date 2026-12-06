import AppKit

/// Programmatically built forms need an explicit key-view loop. Keep the order
/// in form order, not Auto Layout's geometric guess (especially for hidden rows).
/// Only plain Tab and Shift-Tab are handled, hidden and disabled controls are
/// skipped, and forms are held weakly so closed dialogs are not retained.
/// Native Open/Save panels keep AppKit's own handling. The forms covered are
/// listed in `--verify-form-tabbing`.
enum FormKeyLoop {
    private final class Form {
        weak var root: NSView?
        let views: [WeakView]
        init(root: NSView, views: [NSView]) {
            self.root = root
            self.views = views.map(WeakView.init)
        }
    }
    private final class WeakView {
        weak var view: NSView?
        init(_ view: NSView) { self.view = view }
    }
    nonisolated(unsafe) private static var forms: [Form] = []
    nonisolated(unsafe) private static var monitor: Any?

    static func controls(in view: NSView) -> [NSView] {
        if let field = view as? NSTextField {
            return field.isEditable ? [field] : []
        }
        if view is NSButton || view is NSDatePicker || view is NSTableView || view is NSTextView {
            return [view]
        }
        return view.subviews.flatMap { controls(in: $0) }
    }

    static func link(_ views: [NSView]) {
        guard !views.isEmpty else { return }
        for view in views { view.nextKeyView = nil }
        for (index, view) in views.enumerated() {
            view.nextKeyView = views[(index + 1) % views.count]
        }
    }

    static func install(in root: NSView, order: [NSView]? = nil) {
        root.window?.autorecalculatesKeyViewLoop = false
        let views = order ?? controls(in: root)
        link(views)
        forms.removeAll { $0.root == nil || $0.root === root }
        forms.append(Form(root: root, views: views))
        if monitor == nil {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                handleTab(event) ? nil : event
            }
        }
    }

    /// AppKit can rewrite next/previous links inside native alerts and hosted
    /// controls. Resolve plain Tab within the active form instead of depending
    /// on those private links; all other keys retain native editing behavior.
    static func handleTab(_ event: NSEvent) -> Bool {
        guard !HotkeyRecorder.isRecording, event.keyCode == 48,
              event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
              let window = event.window, let responder = window.firstResponder else { return false }
        for form in forms.reversed() {
            guard let root = form.root, root.window === window, !root.isHiddenOrHasHiddenAncestor else { continue }
            let views = form.views.compactMap(\.view)
            guard let index = views.firstIndex(where: { view in
                responder === view || (view as? NSControl)?.currentEditor() === responder
                    || ((responder as? NSView).map { $0.isDescendant(of: view) } ?? false)
            }) else { continue }
            let direction = event.modifierFlags.contains(.shift) ? -1 : 1
            for offset in 1...views.count {
                let next = views[(index + direction * offset + views.count) % views.count]
                guard !next.isHiddenOrHasHiddenAncestor, next.canBecomeKeyView,
                      (next as? NSControl)?.isEnabled != false else { continue }
                if window.makeFirstResponder(next) {
                    (next as? NSTextField)?.selectText(nil)
                    if let scroll = next.enclosingScrollView, next.bounds.height <= scroll.contentSize.height {
                        next.scrollToVisible(next.bounds)
                    }
                    return true
                }
            }
            return false
        }
        return false
    }

    static func prepare(_ alert: NSAlert) {
        guard let accessory = alert.accessoryView else { return }
        alert.layout()
        alert.window.contentView?.layoutSubtreeIfNeeded()
        let inputs = controls(in: accessory)
        alert.window.autorecalculatesKeyViewLoop = false
        install(in: accessory, order: inputs + alert.buttons)
        if let first = inputs.first(where: { ($0 as? NSTextView)?.isEditable != false }) {
            alert.window.initialFirstResponder = first
            // `initialFirstResponder` is only consulted while the alert is being
            // ordered in; make the first input the responder now as well, so a
            // prompt is ready for typing the moment it appears.
            alert.window.makeFirstResponder(first)
            (first as? NSTextField)?.selectText(nil)
            if first.enclosingScrollView != nil { first.scrollToVisible(first.bounds) }
        }
    }
}

/// A multiline form input still uses Tab to move focus. Option-Tab inserts a
/// literal tab, so command/function editing remains possible from the keyboard.
class FormTextView: NSTextView {
    override func insertTab(_ sender: Any?) {
        if NSApp.currentEvent?.modifierFlags.contains(.option) == true {
            super.insertTab(sender)
        } else { window?.selectNextKeyView(sender) }
    }

    override func insertBacktab(_ sender: Any?) { window?.selectPreviousKeyView(sender) }
}
