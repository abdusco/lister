import AppKit
import ListerCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var windowControllers: [MainWindowController] = []
    /// Folders and files handed over before launch finished, e.g. when Lister
    /// is started by opening a folder in it.
    private var pendingOpen: [URL] = []
    private var launched = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        launched = true
        // Lister has its own folder-tab strip. AppKit's automatic window tab
        // bar adds a "Show Tab Bar" command that has nothing to do with those
        // tabs and only confuses the Window menu.
        NSWindow.allowsAutomaticWindowTabbing = false
        FileIconProvider.resetCachesOnSystemChanges()
        // A self-test run drives itself and exits; it must not install menus or
        // show a window on screen.
        if let options = SelfTest.options(from: CommandLine.arguments) {
            SelfTest.run(options, delegate: self)
        }

        AppMenu.install()
        NSApp.servicesProvider = self
        if pendingOpen.isEmpty {
            if let name = Preferences.shared.defaultWorkspace,
               let workspace = Preferences.shared.workspaces.first(where: { $0.name == name }) {
                openWorkspace(workspace)
            } else {
                newWindow(nil)
            }
        } else {
            let request = ExternalOpenRequest(urls: pendingOpen, isDirectory: isDirectory)
            pendingOpen = []
            show(request, in: openWindow(restoringSavedPaths: false), firstInPlace: true)
        }
        NSApp.activate(ignoringOtherApps: true)
        FullDiskAccess.offerIfNeeded()
        // Defer dynamic services registration and script loading until after the
        // first window is presented so launch reaches an interactive frame fast.
        DispatchQueue.main.async {
            NSUpdateDynamicServices()
            if Preferences.shared.scriptsLoadAtStartup {
                ScriptLibrary.shared.load()
                ScriptEngine.emitToAll("appStart")
            } else {
                // Only the menu, so Reload Scripts can load them later.
                ScriptLibrary.shared.installMenu()
            }
        }
    }

    @objc func showFullDiskAccess(_ sender: Any?) {
        FullDiskAccess.present()
    }

    @objc func showDebugLog(_ sender: Any?) {
        DebugLogWindow.present()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !Preferences.shared.keepRunningWithoutWindows
    }

    /// Clicking the Dock icon with no Lister open brings one back, as Finder does.
    ///
    /// A window in another Space counts as visible, so the app can be activated
    /// with nothing in front of the user. With the matching setting on, that
    /// opens a window where they are instead of doing nothing.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if windowControllers.isEmpty {
            openWindow(on: Self.screenUnderPointer)
        } else if Preferences.shared.newWindowWhenActivatedWithoutActiveSpace && !hasWindowOnActiveSpace {
            // Activation may still switch to the Space that holds the window,
            // so look again once it has settled. A Lister that did come
            // forward here cancels the new window.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                guard let self, NSApp.isActive, !self.hasWindowOnActiveSpace else { return }
                self.openWindow(on: Self.screenUnderPointer)
            }
        } else if !flag {
            windowControllers.last?.showWindow(nil)
        }
        return true
    }

    /// Whether any Lister is showing in the Space the user is looking at. An
    /// offscreen window reports the Space it would appear in when ordered on
    /// screen, so a minimized Lister in this Space counts as here.
    private var hasWindowOnActiveSpace: Bool {
        windowControllers.contains { $0.window?.isOnActiveSpace ?? false }
    }

    /// The display the pointer is on, where a Lister opened by activation
    /// belongs: the saved frame alone would always put it on one display.
    private static var screenUnderPointer: NSScreen? {
        let pointer = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) }
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        let new = NSMenuItem(title: "New Lister", action: #selector(newWindow(_:)), keyEquivalent: "")
        new.target = self
        menu.addItem(new)
        let home = NSMenuItem(title: "Home", action: #selector(openDockFolder(_:)), keyEquivalent: "")
        home.target = self
        home.representedObject = FileManager.default.homeDirectoryForCurrentUser.path
        menu.addItem(home)
        let recent = Preferences.shared.recentFolders.prefix(10)
        if !recent.isEmpty {
            menu.addItem(.separator())
            for path in recent {
                let item = NSMenuItem(title: (path as NSString).lastPathComponent, action: #selector(openDockFolder(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = path
                item.toolTip = path
                item.image = NSWorkspace.shared.icon(forFile: path)
                item.image?.size = NSSize(width: 16, height: 16)
                menu.addItem(item)
            }
        }
        return menu
    }

    @objc private func openDockFolder(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        openExternal([URL(fileURLWithPath: path)])
    }

    // MARK: Services

    /// Services ▸ Open in Lister: folders open, files are revealed.
    @objc func openInLister(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let urls = Self.fileURLs(on: pasteboard)
        guard !urls.isEmpty else {
            error.pointee = "No files or folders were passed to Lister." as NSString
            return
        }
        openExternal(urls)
    }

    /// Services ▸ New Lister Window Here.
    @objc func openInNewListerWindow(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let urls = Self.fileURLs(on: pasteboard)
        guard !urls.isEmpty else {
            error.pointee = "No folders were passed to Lister." as NSString
            return
        }
        let request = ExternalOpenRequest(urls: urls, isDirectory: isDirectory)
        let controller = openWindow(restoringSavedPaths: false)
        show(request, in: controller, firstInPlace: true)
        NSApp.activate(ignoringOtherApps: true)
    }

    static func fileURLs(on pasteboard: NSPasteboard) -> [URL] {
        (pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard launched else {
            pendingOpen.append(contentsOf: urls)
            return
        }
        openExternal(urls)
    }

    /// Shows folders and files handed over by Finder, the Dock, `open` or a
    /// `lister://` link, following the "open folders from other apps in" setting.
    @discardableResult
    func openExternal(_ urls: [URL]) -> MainWindowController? {
        let request = ExternalOpenRequest(urls: urls, isDirectory: isDirectory)
        guard !request.destinations.isEmpty else { return nil }
        let controller: MainWindowController
        let firstInPlace: Bool
        if let front = frontController, Preferences.shared.externalOpenTarget != .newWindow {
            controller = front
            firstInPlace = Preferences.shared.externalOpenTarget == .currentTab
        } else {
            controller = openWindow(restoringSavedPaths: false)
            firstInPlace = true
        }
        show(request, in: controller, firstInPlace: firstInPlace)
        controller.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        return controller
    }

    private func show(_ request: ExternalOpenRequest, in controller: MainWindowController, firstInPlace: Bool) {
        for (index, destination) in request.destinations.enumerated() {
            if index == 0 && firstInPlace {
                controller.activePaneRef.show(destination.folder, selecting: destination.selection)
            } else {
                controller.openInNewTab(url: destination.folder, selecting: destination.selection)
            }
        }
    }

    private var frontController: MainWindowController? {
        for window in [NSApp.keyWindow, NSApp.mainWindow] {
            if let controller = window?.windowController as? MainWindowController { return controller }
        }
        return windowControllers.last { $0.window?.isVisible ?? false } ?? windowControllers.last
    }

    @objc func newWindow(_ sender: Any?) {
        openWindow()
    }

    func openWorkspace(_ workspace: Workspace) {
        let controller = openWindow(restoringSavedPaths: false)
        controller.restoreWorkspace(workspace)
        controller.window?.makeKeyAndOrderFront(nil)
    }

    /// Opens a Lister and returns its controller, so a caller can steer it.
    @discardableResult
    func openWindow(restoringSavedPaths: Bool = true, on screen: NSScreen? = nil) -> MainWindowController {
        let controller = MainWindowController(restoringSavedPaths: restoringSavedPaths)
        if let screen { controller.place(on: screen) }
        windowControllers.append(controller)
        controller.showWindow(nil)
        controller.didShowWindow()

        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification,
                                              object: controller.window,
                                              queue: .main) { [weak self] note in
            guard let window = note.object as? NSWindow else { return }
            self?.windowControllers.removeAll { $0.window === window }
        }
        return controller
    }

    /// Packages such as apps count as files, so they are revealed, not entered.
    private func isDirectory(_ url: URL) -> Bool {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        return (values?.isDirectory ?? false) && !(values?.isPackage ?? false)
    }
}
