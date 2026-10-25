import AppKit
import ListerCore

/// What Connect to Server asks for.
struct ConnectRequest {
    enum Kind: Int, CaseIterable {
        case sftp, ftp, ftps, smb, webdav, webdavs

        var title: String {
            switch self {
            case .sftp: return "SFTP"
            case .ftp: return "FTP"
            case .ftps: return "FTP with TLS"
            case .smb: return "SMB"
            case .webdav: return "WebDAV (HTTP)"
            case .webdavs: return "WebDAV (HTTPS)"
            }
        }

        var scheme: String {
            switch self {
            case .sftp: return "sftp"
            case .ftp: return "ftp"
            case .ftps: return "ftps"
            case .smb: return "smb"
            case .webdav: return "http"
            case .webdavs: return "https"
            }
        }

        var defaultPort: Int {
            switch self {
            case .sftp: return 22
            case .ftp, .ftps: return 21
            case .smb: return 445
            case .webdav: return 80
            case .webdavs: return 443
            }
        }

        /// Mounted by macOS rather than browsed inside Lister.
        var isMounted: Bool { self == .smb || self == .webdav || self == .webdavs }

        init?(scheme: String) {
            switch scheme.lowercased() {
            case "sftp": self = .sftp
            case "ftp": self = .ftp
            case "ftps": self = .ftps
            case "smb": self = .smb
            case "http", "webdav": self = .webdav
            case "https", "davs": self = .webdavs
            default: return nil
            }
        }
    }

    var kind: Kind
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
        components.scheme = kind.scheme
        components.host = host
        components.port = port
        components.user = user.isEmpty ? nil : user
        let trimmed = path.trimmingCharacters(in: .whitespaces)
        components.path = trimmed.isEmpty ? "" : (trimmed.hasPrefix("/") ? trimmed : "/" + trimmed)
        return components.url
    }
}

/// Connect to Server: SFTP and FTP are browsed in the pane; SMB and WebDAV
/// shares are mounted by macOS and opened as folders.
final class ConnectDialog: NSObject, NSWindowDelegate {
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
    private let passwordLabel = NSTextField(labelWithString: "Password:")
    private let chooseKey = NSButton(title: "Choose…", target: nil, action: nil)
    private var authRow: NSGridRow?
    private var keyRow: NSGridRow?
    private var panel: NSPanel?
    private let recents = Preferences.shared.recentServers

    func makeWindow() -> NSPanel {
        if let panel { return panel }
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 480, height: 330),
                            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        panel.title = "Connect to Server"
        panel.isReleasedWhenClosed = false
        panel.delegate = self

        recentPopup.addItem(withTitle: recents.isEmpty ? "No Recent Servers" : "Recent Servers")
        for server in recents { recentPopup.addItem(withTitle: server.address) }
        recentPopup.isEnabled = !recents.isEmpty
        recentPopup.target = self
        recentPopup.action = #selector(recentChosen)
        for kind in ConnectRequest.Kind.allCases { kindPopup.addItem(withTitle: kind.title) }
        kindPopup.target = self
        kindPopup.action = #selector(updateFields)
        for auth in RemoteAuth.allCases { authPopup.addItem(withTitle: auth.title) }
        authPopup.target = self
        authPopup.action = #selector(updateFields)
        hostField.placeholderString = "server.example.com or an ~/.ssh/config host"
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
        authRow = grid.row(at: 5)
        keyRow = grid.row(at: 6)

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
        FormKeyLoop.install(in: content, order: [hostField, recentPopup, kindPopup, portField, userField, authPopup,
                                                 keyField, chooseKey, passwordField, rememberCheck, pathField,
                                                 cancel, connect])
        updateFields()
        panel.center()
        self.panel = panel
        return panel
    }

    var kind: ConnectRequest.Kind { ConnectRequest.Kind(rawValue: kindPopup.indexOfSelectedItem) ?? .sftp }
    var auth: RemoteAuth { RemoteAuth.allCases[max(0, authPopup.indexOfSelectedItem)] }

    /// Test hooks: which optional rows show.
    var showsSignInMethod: Bool { authRow?.isHidden == false }
    var showsKeyFile: Bool { keyRow?.isHidden == false }

    /// Shows only what the chosen protocol and sign-in method use.
    @objc func updateFields() {
        let sftp = kind == .sftp
        authRow?.isHidden = !sftp
        keyRow?.isHidden = !(sftp && auth == .publicKey)
        portField.placeholderString = String(kind.defaultPort)
        passwordLabel.stringValue = sftp && auth == .publicKey ? "Passphrase:" : "Password:"
        let usesSecret = !(sftp && auth == .sshConfig)
        passwordField.isEnabled = usesSecret
        passwordField.placeholderString = sftp && auth == .publicKey ? "If the key has one" : (kind.isMounted ? "Asked for when needed" : "")
        rememberCheck.isEnabled = usesSecret && !kind.isMounted && !(sftp && auth == .publicKey)
        if !rememberCheck.isEnabled { rememberCheck.state = .off }
    }

    @objc private func recentChosen() {
        let index = recentPopup.indexOfSelectedItem - 1
        guard recents.indices.contains(index) else { return }
        fill(from: recents[index])
        recentPopup.selectItem(at: 0)
    }

    /// Fills the form from a saved server.
    func fill(from server: RecentServer) {
        guard let url = URL(string: server.address), let kind = url.scheme.flatMap(ConnectRequest.Kind.init(scheme:)) else { return }
        kindPopup.selectItem(at: kind.rawValue)
        hostField.stringValue = url.host ?? ""
        portField.stringValue = url.port.map(String.init) ?? ""
        userField.stringValue = url.user ?? ""
        pathField.stringValue = url.path
        authPopup.selectItem(at: RemoteAuth.allCases.firstIndex(of: server.auth) ?? 0)
        keyField.stringValue = server.identityFile ?? ""
        passwordField.stringValue = ""
        updateFields()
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
            return ConnectRequest(kind: kind, host: url.host ?? "", port: url.port, user: url.user ?? userField.stringValue,
                                  path: url.path, auth: kind == .sftp ? auth : .password, password: url.password ?? passwordField.stringValue,
                                  identityFile: keyField.stringValue, remember: rememberCheck.state == .on)
        }
        return ConnectRequest(kind: kind, host: host, port: Int(portField.stringValue.trimmingCharacters(in: .whitespaces)),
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
    /// Closes the active pane's server connection and goes home. Other panes
    /// and tabs on the same server reconnect when they next list.
    @objc func disconnectFromServer(_ sender: Any?) {
        guard let endpoint = RemoteEndpoint(url: activePaneRef.directoryURL) else { return }
        RemoteSessions.shared.disconnect(endpoint)
        activePaneRef.navigate(to: URL(fileURLWithPath: NSHomeDirectory()))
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
