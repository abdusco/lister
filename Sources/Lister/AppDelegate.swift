import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var windowControllers: [MainWindowController] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppMenu.install()
        newWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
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
        let controller = MainWindowController()
        windowControllers.append(controller)
        controller.showWindow(nil)
        controller.didShowWindow()

        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification,
                                              object: controller.window,
                                              queue: .main) { [weak self] note in
            guard let window = note.object as? NSWindow else { return }
            self?.windowControllers.removeAll { $0.window === window }
        }
    }

    private func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
    }
}
