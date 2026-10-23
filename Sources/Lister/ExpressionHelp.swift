import AppKit
import ListerCore

/// The evaluator expression reference, shown in a popover from an ⓘ button
/// wherever an expression can be typed (Settings ▸ Labels, the FAYT bar).
enum ExpressionHelp {
    static func reference(intro: String) -> String {
        let rows = ItemEvaluation.reference.map { entry -> String in
            let names = entry.names.joined(separator: ", ")
            return "  " + names.padding(toLength: max(names.count, 26), withPad: " ", startingAt: 0) + " " + entry.meaning
        }
        return """
        \(intro) A typo or error matches nothing.

        Values
        \(rows.joined(separator: "\n"))

        Operators
          ==  !=  <  >  <=  >=     compare
          and  or  not             combine (also && || !)
          +  -  *  /  mod          arithmetic, + also joins text

        Functions
          contains(name, "draft")  text contains (ignores case)
          match(name, "*.jp*g")    wildcard pattern
          len  left  right  lower  upper  instr  replace

        Examples
          size > 100000000
          ext == "pdf" and age < 7
          not is_dir and contains(tags, "Red")
          match(stem, "IMG_*")
        """
    }

    static func show(from button: NSButton, intro: String) {
        let text = NSTextField(wrappingLabelWithString: reference(intro: intro))
        text.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        text.isSelectable = true
        text.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(text)
        NSLayoutConstraint.activate([
            text.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
            text.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
            text.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
            text.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),
            text.widthAnchor.constraint(equalToConstant: 420),
        ])
        let controller = NSViewController()
        controller.view = content
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = controller
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .maxY)
    }
}
