import AppKit

/// Actions a pane can perform on an item, shared by the context menu, the
/// toolbar and keyboard shortcuts so behaviour cannot drift between them.
enum PaneAction: Equatable {
    case open
    case openInNewTab
    case openWith
    case revealInFinder
    case getInfo
    case rename
    case duplicate
    case copy
    case cut
    case paste
    case moveToFolder
    case copyToOtherPane
    case moveToOtherPane
    case newFolder
    case delete
    case trash
    case selectAll
    case invertSelection
    case copyPath
    case refresh
    case sortBy(SortKey)
    case changeView(ViewMode)
    case openInTerminal
    case eject
}

import ListerCore

/// Builds the item context menu. Kept in one place so details, list, icon and
/// empty-area menus all offer the same verbs.
enum ContextMenuBuilder {
    static func build(hasSelection: Bool, canEject: Bool = false, handler: @escaping (PaneAction) -> Void) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        func add(_ title: String, _ action: PaneAction, enabled: Bool = true, key: String = "") {
            let item = NSMenuItem(title: title, action: #selector(MenuTarget.fire(_:)), keyEquivalent: key)
            item.target = MenuTarget.shared
            item.isEnabled = enabled
            item.representedObject = ActionBox(action: action, handler: handler)
            menu.addItem(item)
        }

        if hasSelection {
            add("Open", .open)
            add("Open in New Tab", .openInNewTab)
            add("Open With", .openWith)
            menu.addItem(.separator())
            add("Get Info", .getInfo)
            add("Rename…", .rename, key: "")
            add("Duplicate", .duplicate)
            add("Copy Path", .copyPath)
            add("Reveal in Finder", .revealInFinder)
            add("Open in Terminal", .openInTerminal)
            menu.addItem(.separator())
            add("Copy", .copy, key: "c")
            add("Cut", .cut, key: "x")
            add("Move to Folder…", .moveToFolder)
            add("Copy to Other Pane", .copyToOtherPane)
            add("Move to Other Pane", .moveToOtherPane)
            menu.addItem(.separator())
            if canEject {
                add("Eject", .eject)
                menu.addItem(.separator())
            }
            add("Move to Trash", .trash)
            add("Delete Immediately…", .delete)
        } else {
            add("New Folder", .newFolder)
            add("Paste", .paste)
            menu.addItem(.separator())
            add("Select All", .selectAll)
            add("Invert Selection", .invertSelection)
            menu.addItem(.separator())
            add("Refresh", .refresh)
        }

        return menu
    }
}

/// Small box that carries a closure through `representedObject`.
final class ActionBox: NSObject {
    let action: PaneAction
    let handler: (PaneAction) -> Void

    init(action: PaneAction, handler: @escaping (PaneAction) -> Void) {
        self.action = action
        self.handler = handler
    }
}

/// Single Objective-C target for every programmatic context-menu item.
final class MenuTarget: NSObject {
    static let shared = MenuTarget()

    @objc func fire(_ sender: NSMenuItem) {
        guard let box = sender.representedObject as? ActionBox else { return }
        box.handler(box.action)
    }
}
