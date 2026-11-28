import AppKit

/// Shared menu vocabulary. Preserve custom images such as Finder tag swatches.
enum MenuIcons {
    static func apply(to menu: NSMenu) {
        for item in menu.items where !item.isSeparatorItem {
            if item.image == nil, let symbol = symbol(for: item.title) {
                item.image = Symbol.image(symbol, size: 14)
            }
            if let submenu = item.submenu { apply(to: submenu) }
        }
    }

    private static func symbol(for title: String) -> String? {
        if title.hasPrefix("Undo") { return "arrow.uturn.backward" }
        if title.hasPrefix("Redo") { return "arrow.uturn.forward" }
        if title.hasPrefix("Locked") { return "lock" }
        if title.hasPrefix("Extract") { return "archivebox" }
        switch title {
        case "New Window": return "macwindow.badge.plus"
        case "New Tab", "Open in New Tab": return "plus.square.on.square"
        case "New Folder": return "folder.badge.plus"
        case "Open": return "folder"
        case "Open With", "Open With…", "Open by Default With": return "arrow.up.forward.app"
        case "Quick Look": return "eye"
        case "Get Info": return "info.circle"
        case "Change Attributes…", "Change Attributes & Times…": return "slider.horizontal.3"
        case "Rename…", "Batch Rename…", "Batch Inline Rename…": return "pencil"
        case "Duplicate", "Duplicate Tab": return "plus.square.on.square"
        case "Make Link", "Make Alias", "Make Symbolic Link",
             "Make Alias in Other Pane", "Make Symbolic Link in Other Pane": return "arrowshape.turn.up.right"
        case "Show Original": return "arrow.uturn.backward.circle"
        case "Copy": return "doc.on.doc"
        case "Cut": return "scissors"
        case "Paste", "Paste Into Folder": return "doc.on.clipboard"
        case "Copy Path", "Copy Folder Path", "Copy to Clipboard as Paths": return "link"
        case "Move to Folder…": return "folder"
        case "Copy to Other Pane": return "doc.on.doc"
        case "Move to Other Pane": return "arrow.left.arrow.right"
        case "Reveal in Finder": return "folder.badge.magnifyingglass"
        case "Open in Terminal": return "terminal"
        case "Tags", "Clear Tags": return "tag"
        case "Add to Archive": return "archivebox"
        case "Eject": return "eject"
        case "Move to Trash": return "trash"
        case "Delete Immediately…": return "trash.slash"
        case "Select All", "Invert Selection": return "checkmark.circle"
        case "Refresh": return "arrow.clockwise"
        case "View": return "rectangle.grid.2x2"
        case "Sort By": return "arrow.up.arrow.down"
        case "Details", "List": return "list.bullet"
        case "Icons": return "square.grid.2x2"
        case "Columns": return "rectangle.split.3x1"
        case "Thumbnails": return "photo.on.rectangle"
        case "Larger Thumbnails": return "plus.magnifyingglass"
        case "Smaller Thumbnails": return "minus.magnifyingglass"
        case "Lock Tab": return "lock"
        case "Unlocked": return "lock.open"
        case "Close Tab", "Close Window": return "xmark"
        case "Settings…": return "gearshape"
        case "Command Palette…": return "command"
        case "Run Function…": return "terminal"
        case "Full Disk Access…": return "lock.shield"
        case "Navigation Lock": return "link.circle"
        case "Recent Folders": return "clock.arrow.circlepath"
        case "Checkbox Mode": return "checkmark.square"
        case "Selection to Checkboxes", "Checkboxes to Selection": return "checkmark.square"
        case "Back": return "chevron.left"
        case "Forward": return "chevron.right"
        case "Up": return "arrow.up"
        case "Home": return "house"
        case "Find…", "Find Files…": return "magnifyingglass"
        default: return nil
        }
    }
}
