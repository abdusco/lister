import AppKit

/// Small AppKit layout builders that replace repeated stack, table column,
/// and text-cell constraint boilerplate across settings and dialogs.
extension NSStackView {
    static func vstack(_ views: [NSView], spacing: CGFloat = 8,
                       alignment: NSLayoutConstraint.Attribute = .leading) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = alignment
        stack.spacing = spacing
        return stack
    }

    static func hstack(_ views: [NSView], spacing: CGFloat = 8,
                       alignment: NSLayoutConstraint.Attribute = .centerY) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.alignment = alignment
        stack.spacing = spacing
        return stack
    }
}

extension NSTableView {
    func addColumns(_ specs: [(id: String, title: String, width: CGFloat)]) {
        for spec in specs {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(spec.id))
            column.title = spec.title
            column.width = spec.width
            addTableColumn(column)
        }
    }
}

extension NSTableCellView {
    static func textCell(_ text: String, inset: CGFloat = 4,
                         configure: (NSTextField) -> Void = { _ in }) -> NSTableCellView {
        let cell = NSTableCellView()
        let field = NSTextField(labelWithString: text)
        field.lineBreakMode = .byTruncatingTail
        field.translatesAutoresizingMaskIntoConstraints = false
        configure(field)
        cell.addSubview(field)
        cell.textField = field
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: inset),
            field.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -inset),
            field.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }
}
