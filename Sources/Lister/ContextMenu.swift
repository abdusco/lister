import AppKit

/// Actions a pane can perform on an item, shared by the context menu, the
/// toolbar and keyboard shortcuts so behaviour cannot drift between them.
enum PaneAction: Equatable {
    case open
    case openInNewTab
    case openWith
    case openWithApp(URL)
    /// Opens the chooser for a new default app for the files' type.
    case chooseDefaultApp
    case setDefaultApp(URL)
    case revealInFinder
    case getInfo
    case rename
    case renameInline
    case duplicate
    /// Makes Finder aliases or symbolic links, here or in the other pane.
    case makeLink(symbolic: Bool, inOtherPane: Bool)
    /// Selects the original of an alias or symbolic link.
    case showOriginal
    case copy
    case cut
    case paste
    case pasteIntoFolder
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
    case attributes
    case tag(String)
    case clearTags
    case archive(ArchiveSupport.Format)
    case extractHere
    case extractToOtherPane
}

import ListerCore

/// Builds the item context menu. Kept in one place so details, list, icon and
/// empty-area menus all offer the same verbs.
enum ContextMenuBuilder {
    /// - Parameter folder: the folder shown, which tells a menu with nothing
    ///   selected whether it is on a server. With a selection the items tell.
    static func build(hasSelection: Bool, items: [FileItem] = [], folder: URL? = nil,
                      handler: @escaping (PaneAction) -> Void) -> NSMenu {
        // A server folder offers only what works there: no Finder, Terminal,
        // tags, attributes, links, archives, Open With or Trash.
        let onServer = items.contains { RemotePath.isRemote($0.url) } || folder.map(RemotePath.isRemote) == true
        let canEject = items.contains { VolumeEjector.ejectableVolume($0.url) != nil }
        let canExtract = !items.isEmpty && items.allSatisfy { !$0.isDirectory && ArchiveSupport.isArchive($0.url) }
        let menu = NSMenu()
        var destination = menu
        menu.autoenablesItems = false

        func add(_ title: String, _ action: PaneAction, enabled: Bool = true, key: String = "") {
            let item = NSMenuItem(title: title, action: #selector(MenuTarget.fire(_:)), keyEquivalent: key)
            item.target = MenuTarget.shared
            item.isEnabled = enabled
            item.representedObject = ActionBox(action: action, handler: handler)
            destination.addItem(item)
        }

        func submenu(_ title: String, populate: () -> Void) {
            let parent = destination
            let child = NSMenu(title: title)
            child.autoenablesItems = false
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.submenu = child
            parent.addItem(item)
            destination = child
            populate()
            destination = parent
        }
        let canPaste = NSPasteboard.general.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
            || NSPasteboard.general.data(forType: FileClipboard.remoteItemsType) != nil

        func appItem(_ title: String, _ app: URL?, _ action: PaneAction) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: #selector(MenuTarget.fire(_:)), keyEquivalent: "")
            item.target = MenuTarget.shared
            item.representedObject = ActionBox(action: action, handler: handler)
            if let app { item.image = OpenWithApps.icon(app) }
            return item
        }

        // Open With lists the apps for the files; holding Option turns it into
        // Open by Default With, which changes the app for the whole file type.
        func addOpenWith(_ urls: [URL]) {
            let apps = OpenWithApps.applications(for: urls)
            let preferred = OpenWithApps.defaultApplication(for: urls)?.standardizedFileURL
            let open = NSMenu(title: "Open With")
            open.autoenablesItems = false
            for (index, app) in apps.enumerated() {
                let isDefault = app.standardizedFileURL == preferred
                open.addItem(appItem(OpenWithApps.displayName(app) + (isDefault ? " (default)" : ""), app, .openWithApp(app)))
                if index == 0 && isDefault && apps.count > 1 { open.addItem(.separator()) }
            }
            if !apps.isEmpty { open.addItem(.separator()) }
            open.addItem(appItem("Other…", nil, .openWith))
            let openItem = NSMenuItem(title: "Open With", action: nil, keyEquivalent: "")
            openItem.submenu = open
            destination.addItem(openItem)

            guard let type = OpenWithApps.commonType(of: urls) else { return }
            let always = NSMenu(title: "Open by Default With")
            always.autoenablesItems = false
            let note = NSMenuItem(title: "For all \(OpenWithApps.typeName(type)) files", action: nil, keyEquivalent: "")
            note.isEnabled = false
            always.addItem(note)
            for app in apps {
                let item = appItem(OpenWithApps.displayName(app), app, .setDefaultApp(app))
                item.state = app.standardizedFileURL == preferred ? .on : .off
                always.addItem(item)
            }
            always.addItem(.separator())
            always.addItem(appItem("Other…", nil, .chooseDefaultApp))
            let alwaysItem = NSMenuItem(title: "Open by Default With", action: nil, keyEquivalent: "")
            alwaysItem.submenu = always
            alwaysItem.isAlternate = true
            alwaysItem.keyEquivalentModifierMask = .option
            destination.addItem(alwaysItem)
        }

        func addTags() {
            let sets = items.map { Set($0.tags.map { $0.lowercased() }) }
            let names = FinderTags.standard.map(\.name)
            let states: [TagPillsView.State] = names.map { name in
                let have = sets.filter { $0.contains(name.lowercased()) }.count
                return have == 0 ? .none : (have == sets.count ? .all : .some)
            }
            let pills = TagPillsView(names: names, states: states,
                                     canClear: items.contains { !$0.tags.isEmpty }) { name in
                DispatchQueue.main.async { handler(name.map { .tag($0) } ?? .clearTags) }
            }
            let tagItem = NSMenuItem(title: "Tags", action: nil, keyEquivalent: "")
            tagItem.view = pills
            menu.addItem(tagItem)
        }

        func addLinks() {
            submenu("Make Link") {
                add("Make Alias", .makeLink(symbolic: false, inOtherPane: false))
                add("Make Symbolic Link", .makeLink(symbolic: true, inOtherPane: false))
                destination.addItem(.separator())
                add("Make Alias in Other Pane", .makeLink(symbolic: false, inOtherPane: true))
                add("Make Symbolic Link in Other Pane", .makeLink(symbolic: true, inOtherPane: true))
            }
        }

        func addArchive() {
            let archive = NSMenuItem(title: "Add to Archive", action: nil, keyEquivalent: "")
            let archiveMenu = NSMenu()
            for format in ArchiveSupport.Format.allCases {
                let entry = NSMenuItem(title: format.displayName, action: #selector(MenuTarget.fire(_:)), keyEquivalent: "")
                entry.target = MenuTarget.shared
                entry.representedObject = ActionBox(action: .archive(format), handler: handler)
                archiveMenu.addItem(entry)
            }
            archive.submenu = archiveMenu
            menu.addItem(archive)
        }

        if hasSelection {
            add("Open", .open)
            if !items.isEmpty && items.allSatisfy(\.isDirectory) {
                add("Open in New Tab", .openInNewTab)
            }
            if !onServer, items.contains(where: { !$0.isDirectory }) { addOpenWith(items.map(\.url)) }
            menu.addItem(.separator())
            if !onServer {
                add("Get Info", .getInfo)
                add("Change Attributes…", .attributes)
                addTags()
            }
            add(items.count > 1 ? "Batch Rename…" : "Rename…", .rename, key: "")
            if items.count > 1 { add("Batch Inline Rename…", .renameInline) }
            add("Duplicate", .duplicate)
            if !onServer {
                addLinks()
                if items.count == 1, items[0].isSymlink || items[0].isAlias {
                    add("Show Original", .showOriginal)
                }
            }
            add("Copy Path", .copyPath)
            if !onServer {
                add("Reveal in Finder", .revealInFinder)
                add("Open in Terminal", .openInTerminal)
            }
            menu.addItem(.separator())
            add("Copy", .copy, key: "c")
            add("Cut", .cut, key: "x")
            add("Paste", .paste, enabled: canPaste, key: "v")
            if items.count == 1, items[0].isDirectory {
                add("Paste Into Folder", .pasteIntoFolder, enabled: canPaste)
            }
            add("Move to Folder…", .moveToFolder)
            add("Copy to Other Pane", .copyToOtherPane)
            add("Move to Other Pane", .moveToOtherPane)
            menu.addItem(.separator())
            if !onServer {
                if canExtract {
                    add("Extract Here", .extractHere)
                    add("Extract to Other Pane", .extractToOtherPane)
                }
                addArchive()
                menu.addItem(.separator())
                if canEject {
                    add("Eject", .eject)
                    menu.addItem(.separator())
                }
                add("Move to Trash", .trash)
                add("Delete Immediately…", .delete)
            } else {
                // The server has no Trash: this deletes for good, after asking.
                add("Delete…", .delete)
            }
        } else {
            add("New Folder", .newFolder)
            add("Paste", .paste)
            menu.items.last?.isEnabled = canPaste
            menu.addItem(.separator())
            submenu("View") {
                for mode in ViewMode.allCases { add(mode.displayName, .changeView(mode)) }
            }
            submenu("Sort By") {
                for key in SortKey.allCases { add(key.displayName, .sortBy(key)) }
            }
            menu.addItem(.separator())
            add("Select All", .selectAll)
            add("Invert Selection", .invertSelection)
            menu.addItem(.separator())
            add("Refresh", .refresh)
            menu.addItem(.separator())
            add("Copy Folder Path", .copyPath)
            if !onServer {
                add("Reveal in Finder", .revealInFinder)
                add("Open in Terminal", .openInTerminal)
            }
        }

        MenuIcons.apply(to: menu)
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
