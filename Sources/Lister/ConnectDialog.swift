import AppKit
import ListerCore

/// What Connect to Server asks for.
struct ConnectRequest {
    enum Kind: Int, CaseIterable {
        /// `webdav` is mounted by macOS (`http(s)://`); `dav` is Lister's own
        /// client (`dav(s)://`), which lists a big folder far faster.
        case sftp, ftp, ftps, smb, webdav, dav

        var title: String {
            switch self {
            case .sftp: return "SFTP"
            case .ftp: return "FTP"
            case .ftps: return "FTP with TLS"
            case .smb: return "SMB"
            case .webdav: return "WebDAV (mounted)"
            case .dav: return "WebDAV (in pane)"
            }
        }

        func scheme(secure: Bool) -> String {
            switch self {
            case .sftp: return "sftp"
            case .ftp: return "ftp"
            case .ftps: return "ftps"
            case .smb: return "smb"
            case .webdav: return secure ? "https" : "http"
            case .dav: return secure ? "davs" : "dav"
            }
        }

        func defaultPort(secure: Bool) -> Int {
            switch self {
            case .sftp: return 22
            case .ftp, .ftps: return 21
            case .smb: return 445
            case .webdav, .dav: return secure ? 443 : 80
            }
        }

        /// Mounted by macOS rather than browsed inside Lister.
        var isMounted: Bool { self == .smb || self == .webdav }

        /// Offers HTTP or HTTPS.
        var hasSecureOption: Bool { self == .webdav || self == .dav }

        init?(scheme: String) {
            switch scheme.lowercased() {
            case "sftp": self = .sftp
            case "ftp": self = .ftp
            case "ftps": self = .ftps
            case "smb": self = .smb
            case "http", "https", "webdav": self = .webdav
            case "dav", "davs": self = .dav
            default: return nil
            }
        }

        /// Whether a scheme means a TLS connection (`https`, `davs`).
        static func isSecure(scheme: String) -> Bool { ["https", "davs"].contains(scheme.lowercased()) }
    }

    var kind: Kind
    /// HTTPS rather than HTTP, for WebDAV.
    var secure: Bool = true
    var host: String
    var port: Int?
    var user: String
    var path: String
    var auth: RemoteAuth
    var password: String
    var identityFile: String
    var remember: Bool

    /// The address, without the password.
    var url: URL? {
        var components = URLComponents()
        components.scheme = kind.scheme(secure: secure)
        components.host = host
        components.port = port
        components.user = user.isEmpty ? nil : user
        let trimmed = path.trimmingCharacters(in: .whitespaces)
        components.path = trimmed.isEmpty ? "" : (trimmed.hasPrefix("/") ? trimmed : "/" + trimmed)
        return components.url
    }
}

/// Connect to Server: SFTP, FTP and WebDAV (in pane) are browsed in the pane;
/// SMB and mounted WebDAV shares are mounted by macOS and opened as folders.
final class ConnectDialog: NSObject, NSWindowDelegate, NSTextFieldDelegate {
    let recentPopup = NSPopUpButton()
    let kindPopup = NSPopUpButton()
    let hostField = NSTextField()
    let portField = NSTextField()
    let userField = NSTextField()
    let pathField = NSTextField()
    let authPopup = NSPopUpButton()
    let passwordField = NSSecureTextField()
    let keyField = NSTextField()
    let rememberCheck = NSButton(checkboxWithTitle: "Remember password in the keychain", target: nil, action: nil)
    let secureCheck = NSButton(checkboxWithTitle: "Use HTTPS", target: nil, action: nil)
    private var secureRow: NSGridRow?
    private let passwordLabel = NSTextField(labelWithString: "Password:")
    private let chooseKey = NSButton(title: "Choose…", target: nil, action: nil)
    private var authRow: NSGridRow?
    private var keyRow: NSGridRow?
    private var panel: NSPanel?
    private var recents = Preferences.shared.recentServers

    func makeWindow() -> NSPanel {
        if let panel { return panel }
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 480, height: 330),
                            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        panel.title = "Connect to Server"
        panel.isReleasedWhenClosed = false
        panel.delegate = self

        rebuildRecents()
        recentPopup.target = self
        recentPopup.action = #selector(recentChosen)
        for kind in ConnectRequest.Kind.allCases { kindPopup.addItem(withTitle: kind.title) }
        kindPopup.target = self
        kindPopup.action = #selector(updateFields)
        for auth in RemoteAuth.allCases { authPopup.addItem(withTitle: auth.title) }
        authPopup.target = self
        authPopup.action = #selector(updateFields)
        secureCheck.state = .on
        secureCheck.target = self
        secureCheck.action = #selector(updateFields)
        hostField.placeholderString = "server.example.com or an ~/.ssh/config host"
        hostField.delegate = self
        userField.placeholderString = "Optional"
        pathField.placeholderString = "Starting folder (optional)"
        keyField.placeholderString = "~/.ssh/id_ed25519"
        chooseKey.target = self
        chooseKey.action = #selector(chooseKeyFile)
        for field in [hostField, portField, userField, pathField, passwordField, keyField] {
            field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        }
        portField.widthAnchor.constraint(equalToConstant: 70).isActive = true

        let keyStack = NSStackView(views: [keyField, chooseKey])
        keyStack.spacing = 6
        let grid = NSGridView(views: [
            [NSTextField(labelWithString: "Recent:"), recentPopup],
            [NSTextField(labelWithString: "Protocol:"), kindPopup],
            [NSGridCell.emptyContentView, secureCheck],
            [NSTextField(labelWithString: "Server:"), hostField],
            [NSTextField(labelWithString: "Port:"), portField],
            [NSTextField(labelWithString: "User:"), userField],
            [NSTextField(labelWithString: "Sign in with:"), authPopup],
            [NSTextField(labelWithString: "Key file:"), keyStack],
            [passwordLabel, passwordField],
            [NSGridCell.emptyContentView, rememberCheck],
            [NSTextField(labelWithString: "Folder:"), pathField],
        ])
        grid.rowSpacing = 8
        grid.columnSpacing = 8
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        secureRow = grid.row(at: 2)
        authRow = grid.row(at: 6)
        keyRow = grid.row(at: 7)

        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancel))
        cancel.keyEquivalent = "\u{1b}"
        let connect = NSButton(title: "Connect", target: self, action: #selector(accept))
        connect.keyEquivalent = "\r"
        let buttons = NSStackView(views: [cancel, connect])
        buttons.spacing = 8
        let content = panel.contentView!
        for view in [grid, buttons] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            grid.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            grid.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            hostField.widthAnchor.constraint(greaterThanOrEqualToConstant: 300),
            grid.bottomAnchor.constraint(lessThanOrEqualTo: buttons.topAnchor, constant: -20),
            buttons.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            buttons.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20),
        ])
        panel.defaultButtonCell = connect.cell as? NSButtonCell
        panel.initialFirstResponder = hostField
        panel.autorecalculatesKeyViewLoop = false
        FormKeyLoop.install(in: content, order: [hostField, recentPopup, kindPopup, secureCheck, portField, userField, authPopup,
                                                 keyField, chooseKey, passwordField, rememberCheck, pathField,
                                                 cancel, connect])
        updateFields()
        panel.center()
        self.panel = panel
        return panel
    }

    var kind: ConnectRequest.Kind { ConnectRequest.Kind(rawValue: kindPopup.indexOfSelectedItem) ?? .sftp }
    var auth: RemoteAuth { RemoteAuth.allCases[max(0, authPopup.indexOfSelectedItem)] }
    var secure: Bool { secureCheck.state == .on }

    /// Test hooks: which optional rows show.
    var showsSignInMethod: Bool { authRow?.isHidden == false }
    var showsKeyFile: Bool { keyRow?.isHidden == false }
    var showsHTTPS: Bool { secureRow?.isHidden == false }

    /// Shows only what the chosen protocol and sign-in method use.
    @objc func updateFields() {
        let sftp = kind == .sftp
        secureRow?.isHidden = !kind.hasSecureOption
        authRow?.isHidden = !sftp
        keyRow?.isHidden = !(sftp && auth == .publicKey)
        portField.placeholderString = String(kind.defaultPort(secure: secure))
        passwordLabel.stringValue = sftp && auth == .publicKey ? "Passphrase:" : "Password:"
        let usesSecret = !(sftp && auth == .sshConfig)
        passwordField.isEnabled = usesSecret
        passwordField.placeholderString = sftp && auth == .publicKey ? "If the key has one" : (kind.isMounted ? "Asked for when needed" : "")
        rememberCheck.isEnabled = usesSecret && !kind.isMounted && !(sftp && auth == .publicKey)
        if !rememberCheck.isEnabled { rememberCheck.state = .off }
    }

    /// The Recent menu: each server, with a Remove alternate shown while
    /// Option is held, then Clear Recent Servers.
    private func rebuildRecents() {
        recentPopup.removeAllItems()
        recentPopup.addItem(withTitle: recents.isEmpty ? "No Recent Servers" : "Recent Servers")
        guard let menu = recentPopup.menu else { return }
        menu.autoenablesItems = false
        for (index, server) in recents.enumerated() {
            let item = NSMenuItem(title: server.address, action: #selector(recentChosen), keyEquivalent: "")
            item.target = self
            item.tag = index
            menu.addItem(item)
            let remove = NSMenuItem(title: "Remove \(server.address)", action: #selector(removeRecent(_:)), keyEquivalent: "")
            remove.target = self
            remove.tag = index
            remove.isAlternate = true
            remove.keyEquivalentModifierMask = .option
            menu.addItem(remove)
        }
        if !recents.isEmpty {
            menu.addItem(.separator())
            let clear = NSMenuItem(title: "Clear Recent Servers", action: #selector(clearRecents), keyEquivalent: "")
            clear.target = self
            menu.addItem(clear)
        }
        recentPopup.isEnabled = !recents.isEmpty
        recentPopup.selectItem(at: 0)
    }

    @objc func removeRecent(_ sender: NSMenuItem) {
        guard recents.indices.contains(sender.tag) else { return }
        let address = recents[sender.tag].address
        Preferences.shared.removeRecentServer(address)
        recents = Preferences.shared.recentServers
        rebuildRecents()
    }

    @objc func clearRecents() {
        Preferences.shared.recentServers = []
        recents = []
        rebuildRecents()
    }

    /// Test hook: the addresses in the Recent menu.
    var recentAddressesForTesting: [String] { recents.map(\.address) }

    @objc private func recentChosen() {
        let index = recentPopup.selectedItem?.tag ?? -1
        guard recentPopup.indexOfSelectedItem > 0, recents.indices.contains(index) else { return }
        fill(from: recents[index])
        recentPopup.selectItem(at: 0)
    }

    /// Fills the form from a saved server.
    func fill(from server: RecentServer) {
        guard let url = URL(string: server.address), let kind = url.scheme.flatMap(ConnectRequest.Kind.init(scheme:)) else { return }
        kindPopup.selectItem(at: kind.rawValue)
        secureCheck.state = ConnectRequest.Kind.isSecure(scheme: url.scheme ?? "") ? .on : .off
        hostField.stringValue = url.host ?? ""
        portField.stringValue = url.port.map(String.init) ?? ""
        userField.stringValue = url.user ?? ""
        pathField.stringValue = url.path
        authPopup.selectItem(at: RemoteAuth.allCases.firstIndex(of: server.auth) ?? 0)
        keyField.stringValue = server.identityFile ?? ""
        passwordField.stringValue = ""
        updateFields()
    }

    /// Spreads a full address typed or pasted into the Server field
    /// (`https://user:pass@server:port/path`) over the form's fields.
    @discardableResult
    func fillFromAddress(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.contains("://"), let components = URLComponents(string: trimmed),
              let kind = components.scheme.flatMap(ConnectRequest.Kind.init(scheme:)),
              let host = components.host, !host.isEmpty else { return false }
        kindPopup.selectItem(at: kind.rawValue)
        if kind.hasSecureOption { secureCheck.state = ConnectRequest.Kind.isSecure(scheme: components.scheme ?? "") ? .on : .off }
        hostField.stringValue = host
        portField.stringValue = components.port.map(String.init) ?? ""
        userField.stringValue = components.user ?? ""
        if let password = components.password {
            passwordField.stringValue = password
            if kind == .sftp { authPopup.selectItem(at: RemoteAuth.allCases.firstIndex(of: .password) ?? 0) }
        }
        pathField.stringValue = Self.folderPath(components.path)
        updateFields()
        return true
    }

    /// The folder part of a pasted path: a last part that looks like a file
    /// name (`report.pdf`, not `.config` or a path ending in `/`) is dropped.
    static func folderPath(_ path: String) -> String {
        guard !path.hasSuffix("/") else { return path }
        let last = (path as NSString).lastPathComponent
        let ext = (last as NSString).pathExtension
        guard !ext.isEmpty, !last.hasPrefix("."), ext.allSatisfy({ $0.isLetter || $0.isNumber }) else { return path }
        return (path as NSString).deletingLastPathComponent
    }

    func controlTextDidChange(_ notification: Notification) {
        guard (notification.object as? NSTextField) === hostField else { return }
        if fillFromAddress(hostField.stringValue), let editor = hostField.currentEditor() {
            editor.selectedRange = NSRange(location: hostField.stringValue.count, length: 0)
        }
    }

    @objc private func chooseKeyFile() {
        let open = NSOpenPanel()
        open.canChooseFiles = true
        open.canChooseDirectories = false
        open.showsHiddenFiles = true
        open.directoryURL = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".ssh")
        guard let panel, open.runModal() == .OK, let url = open.url else { return }
        keyField.stringValue = (url.path as NSString).abbreviatingWithTildeInPath
        panel.makeFirstResponder(passwordField)
    }

    /// The request the form describes, or nil without a server.
    func request() -> ConnectRequest? {
        let host = hostField.stringValue.trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty else { return nil }
        // A full address typed into the Server field wins over the popups.
        if host.contains("://"), let url = URL(string: host), let kind = url.scheme.flatMap(ConnectRequest.Kind.init(scheme:)) {
            return ConnectRequest(kind: kind, secure: ConnectRequest.Kind.isSecure(scheme: url.scheme ?? ""),
                                  host: url.host ?? "", port: url.port, user: url.user ?? userField.stringValue,
                                  path: Self.folderPath(URLComponents(string: host)?.path ?? url.path), auth: kind == .sftp ? auth : .password, password: url.password ?? passwordField.stringValue,
                                  identityFile: keyField.stringValue, remember: rememberCheck.state == .on)
        }
        return ConnectRequest(kind: kind, secure: secure, host: host,
                              port: Int(portField.stringValue.trimmingCharacters(in: .whitespaces)),
                              user: userField.stringValue.trimmingCharacters(in: .whitespaces),
                              path: pathField.stringValue, auth: kind == .sftp ? auth : .password,
                              password: passwordField.stringValue, identityFile: keyField.stringValue,
                              remember: rememberCheck.state == .on)
    }

    func run() -> ConnectRequest? {
        let panel = makeWindow()
        if let answer = Interaction.automaticAnswer { return answer ? request() : nil }
        panel.makeFirstResponder(hostField)
        let response = NSApp.runModal(for: panel)
        panel.orderOut(nil)
        guard response == .OK else { return nil }
        return request()
    }

    @objc private func accept() {
        guard request() != nil else { NSSound.beep(); return }
        panel?.makeFirstResponder(nil)
        NSApp.stopModal(withCode: .OK)
    }

    @objc private func cancel() { NSApp.stopModal(withCode: .cancel) }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if NSApp.modalWindow === sender { NSApp.stopModal(withCode: .cancel) }
        return true
    }
}

extension MainWindowController {
    /// Disconnects the active pane's server. Every pane showing it goes home.
    @objc func disconnectFromServer(_ sender: Any?) {
        guard let endpoint = RemoteEndpoint(url: activePaneRef.directoryURL) else { return }
        RemoteSessions.shared.disconnect(endpoint)
    }

    @objc func connectToServer(_ sender: Any?) {
        guard let request = ConnectDialog().run() else { return }
        connect(request)
    }

    /// Signs in as asked and shows the server in the active pane.
    func connect(_ request: ConnectRequest) {
        guard let url = request.url else { return }
        let pane = activePaneRef
        let identity = request.auth == .publicKey && !request.identityFile.isEmpty ? request.identityFile : nil
        Preferences.shared.recordRecentServer(RecentServer(address: url.absoluteString, auth: request.auth, identityFile: identity))
        if request.kind.isMounted {
            NetworkMounts.mount(url, user: request.user, password: request.password,
                                allowUI: Interaction.automaticAnswer == nil) { result in
                switch result {
                case .success(let folder): pane.navigate(to: folder)
                case .failure(let error):
                    guard Interaction.automaticAnswer == nil else { return }
                    let alert = NSAlert()
                    alert.messageText = "Could not connect to “\(request.host)”"
                    alert.informativeText = error.localizedDescription
                    alert.runModal()
                }
            }
            return
        }
        guard let endpoint = RemoteEndpoint(url: url) else { return }
        let password = request.password.isEmpty ? nil : request.password
        if request.remember, request.auth == .password, let password {
            RemoteKeychain.save(password, for: endpoint)
        }
        RemoteSessions.shared.setCredentials(RemoteCredentials(auth: request.auth, password: password,
                                                               identityFile: identity), for: endpoint)
        pane.navigate(to: url)
    }
}
