import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var windowControllers: [MainWindowController] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Lister has its own folder-tab strip. AppKit's automatic window tab
        // bar adds a "Show Tab Bar" command that has nothing to do with those
        // tabs and only confuses the Window menu.
        NSWindow.allowsAutomaticWindowTabbing = false
        // A self-test run drives itself and exits; it must not install menus or
        // show a window on screen.
        if let options = SelfTest.options(from: CommandLine.arguments) {
            SelfTest.run(options, delegate: self)
        }

        AppMenu.install()
        newWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        FullDiskAccess.offerIfNeeded()
    }

    @objc func showFullDiskAccess(_ sender: Any?) {
        FullDiskAccess.present()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let directory = urls.first(where: { isDirectory($0) }) ?? urls.first else { return }
        if let controller = windowControllers.last {
            controller.root.activePane.navigate(to: directory)
            controller.showWindow(nil)
        } else {
            newWindow(nil)
        }
    }

    @objc func newWindow(_ sender: Any?) {
        openWindow()
    }

    /// Opens a Lister and returns its controller, so a caller can steer it.
    @discardableResult
    func openWindow(restoringSavedPaths: Bool = true) -> MainWindowController {
        let controller = MainWindowController(restoringSavedPaths: restoringSavedPaths)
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

    private func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
    }
}
