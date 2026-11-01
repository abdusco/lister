import AppKit
import ListerCore

extension SelfTest {
    /// Remote folders over SFTP, against the private sshd that
    /// `run-ui-checks.sh` starts. Its port, client key and a served folder
    /// come from `LISTER_TEST_SFTP_PORT`, `LISTER_TEST_SFTP_KEY` and
    /// `LISTER_TEST_SFTP_DIR`. Run in a folder with `up.txt`.
    static func verifyRemote(_ controller: MainWindowController) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
        var failed = false
        func check(_ condition: Bool, _ message: String) {
            print("\(condition ? "ok" : "FAIL")\t\(message)")
            if !condition { failed = true }
        }
        func wait(_ seconds: TimeInterval = 8, until done: () -> Bool) {
            let deadline = Date(timeIntervalSinceNow: seconds)
            while !done() && Date() < deadline { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) }
        }

        // The dialog first: it needs no server.
        let dialog = ConnectDialog()
        let window = dialog.makeWindow()
        check(window.initialFirstResponder === dialog.hostField, "the Connect to Server dialog starts in the server field")
        check(dialog.showsSignInMethod && !dialog.showsKeyFile, "SFTP offers a sign-in method")
        dialog.authPopup.selectItem(at: RemoteAuth.allCases.firstIndex(of: .publicKey)!)
        dialog.updateFields()
        check(dialog.showsKeyFile, "public key sign-in asks for a key file")
        dialog.kindPopup.selectItem(at: ConnectRequest.Kind.smb.rawValue)
        dialog.updateFields()
        check(!dialog.showsSignInMethod && !dialog.showsKeyFile, "SMB hides the SSH sign-in options")
        dialog.hostField.stringValue = "sftp://me@example.com:2200/srv/www"
        let typed = dialog.request()
        check(typed?.kind == .sftp && typed?.port == 2200 && typed?.user == "me" && typed?.path == "/srv/www",
              "a full address typed as the server is understood")
        dialog.fillFromAddress("https://ann:p%40ss@dav.example.com:8443/files/team")
        check(dialog.kind == .webdav && dialog.secure && dialog.showsHTTPS
              && dialog.hostField.stringValue == "dav.example.com" && dialog.portField.stringValue == "8443"
              && dialog.userField.stringValue == "ann" && dialog.passwordField.stringValue == "p@ss"
              && dialog.pathField.stringValue == "/files/team",
              "a pasted address fills in the form")
        dialog.fillFromAddress("https://dav.example.com/files/team/report.final.pdf")
        let folderKept = dialog.pathField.stringValue == "/files/team"
        dialog.fillFromAddress("https://dav.example.com/files/v1.2/")
        let dottedFolder = dialog.pathField.stringValue == "/files/v1.2/"
        dialog.fillFromAddress("sftp://h/home/me/.config")
        check(folderKept && dottedFolder && dialog.pathField.stringValue == "/home/me/.config",
              "a pasted link to a file opens its folder")
        dialog.fillFromAddress("http://dav.example.com/files")
        check(dialog.kind == .webdav && !dialog.secure && dialog.request()?.url?.scheme == "http",
              "one WebDAV option covers HTTP and HTTPS")
        dialog.fillFromAddress("davs://ann@dav.example.com:8443/files/team")
        check(dialog.kind == .dav && dialog.secure && dialog.showsHTTPS && !dialog.kind.isMounted
              && dialog.request()?.url?.absoluteString == "davs://ann@dav.example.com:8443/files/team",
              "davs:// is WebDAV browsed in the pane, not mounted")
        dialog.fillFromAddress("dav://dav.example.com/files")
        check(dialog.kind == .dav && !dialog.secure && dialog.request()?.url?.scheme == "dav"
              && dialog.rememberCheck.isEnabled && dialog.portField.placeholderString == "80",
              "dav:// is plain HTTP, and its password can be remembered")
        check(!NetworkMounts.isMountable(URL(string: "dav://h/")!) && !NetworkMounts.isMountable(URL(string: "davs://h/")!)
              && NetworkMounts.isMountable(URL(string: "https://h/")!),
              "only https:// and http:// WebDAV addresses are mounted")
        let serverFile = FileItem(remote: RemoteEntry(name: "a.txt", isDirectory: false, size: 1),
                                  url: URL(string: "davs://h/files/a.txt")!)
        let serverTitles = ContextMenuBuilder.build(hasSelection: true, items: [serverFile], folder: serverFile.url.deletingLastPathComponent(),
                                                    handler: { _ in }).items.map(\.title)
        let emptyTitles = ContextMenuBuilder.build(hasSelection: false, folder: URL(string: "davs://h/files/")!, handler: { _ in }).items.map(\.title)
        let hidden = ["Open With", "Get Info", "Change Attributes…", "Tags", "Make Link", "Reveal in Finder",
                      "Open in Terminal", "Add to Archive", "Move to Trash", "Delete Immediately…"]
        check(hidden.allSatisfy { !serverTitles.contains($0) && !emptyTitles.contains($0) }
              && serverTitles.contains("Delete…") && serverTitles.contains("Rename…") && serverTitles.contains("Copy"),
              "a server's context menu leaves out what cannot work there")
        let savedPaths = (Preferences.shared.lastLeftPath, Preferences.shared.lastRightPath)
        Preferences.shared.lastLeftPath = "/Volumes/no-such-share/folder"
        Preferences.shared.lastRightPath = "davs://dav.example.com/files/_raw"
        let restoredWindow = MainWindowController(restoringSavedPaths: true)
        check(restoredWindow.leftPane.currentURL == PathUtil.normalize(URL(fileURLWithPath: NSHomeDirectory()))
              && restoredWindow.rightPane.currentURL.absoluteString == "davs://dav.example.com/files/_raw",
              "a vanished saved folder opens home, a saved server folder keeps its address")
        Preferences.shared.lastLeftPath = savedPaths.0
        Preferences.shared.lastRightPath = savedPaths.1
        check(NetworkMounts.mountRequest(for: URL(string: "smb://nas/share/a/b")!).below == ["a", "b"],
              "SMB opens the share, then the folder inside it")
        Preferences.shared.recordRecentServer(RecentServer(address: "sftp://one.example"))
        Preferences.shared.recordRecentServer(RecentServer(address: "ftp://two.example"))
        let history = ConnectDialog()
        _ = history.makeWindow()
        let removeTwo = NSMenuItem()
        removeTwo.tag = history.recentAddressesForTesting.firstIndex(of: "ftp://two.example") ?? -1
        history.removeRecent(removeTwo)
        check(history.recentAddressesForTesting == ["sftp://one.example"]
              && Preferences.shared.recentServers.map(\.address) == ["sftp://one.example"],
              "a recent server can be removed")
        history.clearRecents()
        check(history.recentAddressesForTesting.isEmpty && Preferences.shared.recentServers.isEmpty
              && !history.recentPopup.isEnabled, "recent servers can be cleared")

        let environment = ProcessInfo.processInfo.environment
        do {
            let pane = controller.activePaneRef
            let start = pane.currentURL
            pane.volumeDidUnmount(URL(fileURLWithPath: "/Volumes/not-this-one"))
            check(pane.currentURL == start, "unmounting another volume leaves the pane alone")
            pane.volumeDidUnmount(start.deletingLastPathComponent())
            wait { pane.currentURL != start }
            check(pane.currentURL.path == NSHomeDirectory(), "a pane on an unmounted volume goes home")
            pane.navigate(to: start)
            wait { pane.currentURL == start }
        }
        guard let portText = environment["LISTER_TEST_SFTP_PORT"], let port = Int(portText),
              let key = environment["LISTER_TEST_SFTP_KEY"], let served = environment["LISTER_TEST_SFTP_DIR"] else {
            print("note\tno test sshd; remote browsing not checked")
            if failed { exit(1) }
            return
        }
        RemoteSessions.shared.sshOptions = ["-o", "UserKnownHostsFile=/dev/null", "-o", "StrictHostKeyChecking=no"]
        let endpoint = RemoteEndpoint(scheme: .sftp, user: NSUserName(), host: "127.0.0.1", port: port)
        let pane = controller.activePaneRef
        let home = pane.currentURL
        let manager = FileManager.default

        // Refused sign-in: the pane stays where it was and says why.
        RemoteSessions.shared.setCredentials(RemoteCredentials(auth: .password, password: "wrong"), for: endpoint)
        pane.navigate(to: endpoint.url(path: served))
        wait { pane.connectionFailure != nil }
        check(pane.connectionFailure?.contains("Permission denied") == true && pane.currentURL == home,
              "a refused sign-in is reported and the pane stays put")

        RemoteSessions.shared.setCredentials(RemoteCredentials(auth: .publicKey, identityFile: key), for: endpoint)
        let remoteFolder = endpoint.url(path: served)
        OpusRunner(controller: controller).run("Go \(remoteFolder.absoluteString)")
        wait { pane.allItems.contains { $0.name == "remote.txt" } }
        check(pane.currentURL == remoteFolder && pane.allItems.contains { $0.name == "remote.txt" },
              "Go opens a folder on an SFTP server")
        wait { controller.sidebarController.sectionsForTesting.contains { $0.title == "Servers" } }
        check(controller.sidebarController.sectionsForTesting.first { $0.title == "Servers" }?.entries == [endpoint.displayName],
              "a connected server shows in the sidebar")
        check(pane.allItems.first { $0.name == "inner" }?.isDirectory == true, "remote folders are listed as folders")
        if let inner = pane.allItems.first(where: { $0.name == "inner" }) {
            let folder = NSWorkspace.shared.icon(for: .folder)
            folder.size = NSSize(width: 16, height: 16)
            check(FileIconProvider.icon(for: inner, size: 16)?.tiffRepresentation == folder.tiffRepresentation,
                  "remote folders get the folder icon")
        }
        check(pane.pathBar.crumbTitles.first == endpoint.displayName && pane.pathBar.crumbTitles.last == (served as NSString).lastPathComponent,
              "the path bar starts at the server")

        var done = false
        _ = JobQueue.shared.enqueue(FileOperationRequest(kind: .copy, sources: [home.appendingPathComponent("up.txt")],
                                                         destination: remoteFolder)) { _ in done = true }
        wait { done }
        pane.reload()
        wait { pane.allItems.contains { $0.name == "up.txt" } }
        check(manager.fileExists(atPath: served + "/up.txt") && pane.allItems.contains { $0.name == "up.txt" },
              "a file copied to the server shows in its listing")

        done = false
        let downloads = home.appendingPathComponent("downloads")
        try? manager.createDirectory(at: downloads, withIntermediateDirectories: true)
        _ = JobQueue.shared.enqueue(FileOperationRequest(kind: .copy, sources: [remoteFolder.appendingPathComponent("inner")],
                                                         destination: downloads)) { _ in done = true }
        wait { done }
        check(manager.fileExists(atPath: downloads.appendingPathComponent("inner/deep.txt").path),
              "a remote folder copies down with its contents")

        done = false
        _ = JobQueue.shared.enqueue(FileOperationRequest(kind: .trash, sources: [remoteFolder.appendingPathComponent("up.txt")])) { _ in done = true }
        wait { done }
        pane.reload()
        wait { !pane.allItems.contains { $0.name == "up.txt" } }
        check(!manager.fileExists(atPath: served + "/up.txt") && !pane.allItems.contains { $0.name == "up.txt" },
              "deleting on the server removes the item")

        pane.navigate(to: remoteFolder.appendingPathComponent("inner"))
        wait { pane.allItems.contains { $0.name == "deep.txt" } }
        pane.goUp()
        wait { pane.currentURL == remoteFolder && pane.allItems.contains { $0.name == "remote.txt" } }
        check(pane.currentURL == remoteFolder, "going up stays on the server")

        controller.disconnectFromServer(nil)
        wait { pane.currentURL.isFileURL }
        check(pane.currentURL.isFileURL, "disconnecting returns to a local folder")
        wait { !controller.sidebarController.sectionsForTesting.contains { $0.title == "Servers" } }
        check(!controller.sidebarController.sectionsForTesting.contains { $0.title == "Servers" },
              "a disconnected server leaves the sidebar")
        if failed { exit(1) }
    }
}
