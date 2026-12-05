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
                       alignment: NSLayoutConstraint.Attribute = .centerY,
                       distribution: NSStackView.Distribution = .gravityAreas) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.alignment = alignment
        stack.spacing = spacing
        stack.distribution = distribution
        return stack
    }
}

extension NSGridView {
    static func formGrid(_ rows: [[NSView]], rowSpacing: CGFloat = 8, columnSpacing: CGFloat = 10) -> NSGridView {
        let grid = NSGridView(views: rows)
        grid.rowSpacing = rowSpacing
        grid.columnSpacing = columnSpacing
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 1).xPlacement = .fill
        for index in 0..<grid.numberOfRows { grid.row(at: index).yPlacement = .center }
        grid.translatesAutoresizingMaskIntoConstraints = false
        return grid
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
