import Foundation
import Security
import UniformTypeIdentifiers

/// Servers browsed inside Lister itself, rather than mounted by macOS.
/// SMB and WebDAV over `http(s)://` are mounted by the system (see the app's
/// `NetworkMounts`), so they are plain folders by the time the core sees them.
/// `dav://` and `davs://` are WebDAV spoken by Lister's own client, which
/// lists a folder in one request instead of one per file.
public enum RemoteProtocol: String, CaseIterable, Sendable {
    case sftp, ftp, ftps, dav, davs

    public var defaultPort: Int {
        switch self {
        case .sftp: return 22
        case .ftp, .ftps: return 21
        case .dav: return 80
        case .davs: return 443
        }
    }

    public var title: String {
        switch self {
        case .sftp: return "SFTP"
        case .ftp: return "FTP"
        case .ftps: return "FTP with TLS"
        case .dav: return "WebDAV"
        case .davs: return "WebDAV with TLS"
        }
    }
}

/// How an SFTP connection signs in. FTP only uses a password (or none).
public enum RemoteAuth: String, CaseIterable, Sendable {
    /// A password, typed in or from the keychain.
    case password
    /// A private key file, with an optional passphrase.
    case publicKey
    /// Whatever `~/.ssh/config` and the SSH agent provide for the host.
    case sshConfig

    public var title: String {
        switch self {
        case .password: return "Password"
        case .publicKey: return "Public Key"
        case .sshConfig: return "SSH Config / Agent"
        }
    }
}

/// The server part of a remote URL: protocol, user, host and port.
public struct RemoteEndpoint: Hashable, Sendable {
    public let scheme: RemoteProtocol
    public let user: String?
    public let host: String
    public let port: Int?

    public init(scheme: RemoteProtocol, user: String?, host: String, port: Int?) {
        self.scheme = scheme
        self.user = user.flatMap { $0.isEmpty ? nil : $0 }
        self.host = host
        self.port = port == scheme.defaultPort ? nil : port
    }

    public init?(url: URL) {
        guard let scheme = url.scheme.flatMap({ RemoteProtocol(rawValue: $0.lowercased()) }),
              let host = url.host, !host.isEmpty else { return nil }
        self.init(scheme: scheme, user: url.user, host: host, port: url.port)
    }

    /// The URL of `path` on this server. An empty path means the server's
    /// starting folder, which is looked up when connecting.
    public func url(path: String) -> URL {
        var components = URLComponents()
        components.scheme = scheme.rawValue
        components.user = user
        components.host = host
        components.port = port
        components.path = path
        return components.url ?? URL(string: "\(scheme.rawValue)://\(host)/")!
    }

    /// Identifies the server, for sessions and the keychain.
    public var key: String { url(path: "/").absoluteString }

    public var displayName: String { (user.map { "\($0)@" } ?? "") + host }
}

public enum RemotePath {
    public static func isRemote(_ url: URL) -> Bool { RemoteEndpoint(url: url) != nil }

    /// The path on the server; empty for the server's starting folder.
    public static func path(of url: URL) -> String { url.path }

    /// Resolves `.` and `..` and drops trailing slashes.
    public static func normalize(_ path: String) -> String {
        guard !path.isEmpty else { return "" }
        var parts: [String] = []
        for part in path.split(separator: "/", omittingEmptySubsequences: true) {
            if part == "." { continue }
            if part == ".." { _ = parts.popLast(); continue }
            parts.append(String(part))
        }
        return "/" + parts.joined(separator: "/")
    }

    public static func normalize(_ url: URL) -> URL {
        guard let endpoint = RemoteEndpoint(url: url) else { return url }
        return endpoint.url(path: normalize(url.path))
    }

    /// The `http(s)://` address of an item on a WebDAV server (`dav(s)://`), for
    /// apps that take a URL, such as a player or a browser. Nil for anything
    /// else. The password is never part of it: it would end up in clipboards,
    /// shell history and logs.
    public static func webURL(for url: URL) -> URL? {
        guard let endpoint = RemoteEndpoint(url: url), endpoint.scheme == .dav || endpoint.scheme == .davs,
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        components.scheme = endpoint.scheme == .davs ? "https" : "http"
        components.password = nil
        return components.url
    }

    public static func join(_ folder: String, _ name: String) -> String {
        folder.hasSuffix("/") ? folder + name : folder + "/" + name
    }

    public static func parent(_ path: String) -> String {
        let normalized = normalize(path)
        guard normalized != "/", !normalized.isEmpty else { return "/" }
        return (normalized as NSString).deletingLastPathComponent
    }
}

/// One item in a remote folder.
public struct RemoteEntry: Sendable, Equatable {
    public var name: String
    public var isDirectory: Bool
    public var isSymlink: Bool
    public var size: Int64
    public var modified: Date?
    public var permissions: UInt32?

    public init(name: String, isDirectory: Bool, isSymlink: Bool = false, size: Int64 = 0,
                modified: Date? = nil, permissions: UInt32? = nil) {
        self.name = name
        self.isDirectory = isDirectory
        self.isSymlink = isSymlink
        self.size = size
        self.modified = modified
        self.permissions = permissions
    }
}

public enum RemoteError: LocalizedError, Equatable {
    case connection(String)
    case noSuchFile(String)
    case permissionDenied(String)
    case failure(String)
    case disconnected
    case cancelled
    case unsupported(String)

    public var errorDescription: String? {
        switch self {
        case .connection(let message): return message.isEmpty ? "Could not connect to the server." : message
        case .noSuchFile(let path): return "“\(path)” does not exist on the server."
        case .permissionDenied(let path): return "Permission denied for “\(path)”."
        case .failure(let message): return message
        case .disconnected: return "The connection to the server was lost."
        case .cancelled: return "Cancelled."
        case .unsupported(let what): return "\(what) is not supported on remote servers."
        }
    }
}

/// A connection to one server. Calls are made from one thread at a time.
public protocol RemoteFileSystem: AnyObject {
    /// The folder a session starts in (the user's home on SFTP).
    func home() throws -> String
    func list(_ path: String) throws -> [RemoteEntry]
    /// The item at `path`, or nil when nothing is there.
    func stat(_ path: String) throws -> RemoteEntry?
    /// `progress` receives bytes written since the last call and returns
    /// false to stop. A stopped download leaves no file behind.
    func download(_ path: String, to local: URL, progress: (Int64) -> Bool) throws
    func upload(_ local: URL, to path: String, progress: (Int64) -> Bool) throws
    func makeDirectory(_ path: String) throws
    func removeFile(_ path: String) throws
    func removeDirectory(_ path: String) throws
    func rename(_ path: String, to newPath: String) throws
    func close()
    /// Deletes a folder and everything in it in one step on the server.
    /// False when the server can't, so the caller does it item by item.
    func removeTreeOnServer(_ path: String) throws -> Bool
    /// Copies a file or folder within the server without downloading it.
    /// False when the server can't.
    func copyOnServer(_ path: String, to newPath: String) throws -> Bool
}

public extension RemoteFileSystem {
    func removeTreeOnServer(_ path: String) throws -> Bool { false }
    func copyOnServer(_ path: String, to newPath: String) throws -> Bool { false }
}

public extension RemoteFileSystem {
    /// Downloads a file or a whole folder.
    func downloadItem(_ path: String, isDirectory: Bool, to local: URL, progress: (Int64) -> Bool) throws {
        guard isDirectory else { return try download(path, to: local, progress: progress) }
        try FileManager.default.createDirectory(at: local, withIntermediateDirectories: false)
        for entry in try list(path) {
            guard progress(0) else { throw RemoteError.cancelled }
            try downloadItem(RemotePath.join(path, entry.name), isDirectory: entry.isDirectory && !entry.isSymlink,
                             to: local.appendingPathComponent(entry.name), progress: progress)
        }
    }

    /// Uploads a file or a whole folder. Symbolic links are skipped, since
    /// neither FTP nor this SFTP client recreate them.
    func uploadItem(_ local: URL, to path: String, progress: (Int64) -> Bool) throws {
        let values = try local.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        if values.isSymbolicLink == true { return }
        guard values.isDirectory == true else { return try upload(local, to: path, progress: progress) }
        try makeDirectory(path)
        let children = try FileManager.default.contentsOfDirectory(at: local, includingPropertiesForKeys: nil)
        for child in children {
            guard progress(0) else { throw RemoteError.cancelled }
            try uploadItem(child, to: RemotePath.join(path, child.lastPathComponent), progress: progress)
        }
    }

    /// Deletes a file, or a folder with everything inside it.
    func removeItem(_ path: String) throws {
        guard let entry = try stat(path) else { throw RemoteError.noSuchFile(path) }
        guard entry.isDirectory && !entry.isSymlink else { return try removeFile(path) }
        if try removeTreeOnServer(path) { return }
        for child in try list(path) {
            try removeItem(RemotePath.join(path, child.name))
        }
        try removeDirectory(path)
    }
}

public extension FileItem {
    /// An item in a remote listing.
    init(remote entry: RemoteEntry, url: URL) {
        let ext = (entry.name as NSString).pathExtension.lowercased()
        let type = entry.isDirectory ? UTType.folder : UTType(filenameExtension: ext)
        self.init(url: url, name: entry.name, isDirectory: entry.isDirectory, isSymlink: entry.isSymlink,
                  isHidden: entry.name.hasPrefix("."),
                  isReadable: entry.permissions.map { $0 & 0o444 != 0 } ?? true,
                  isWritable: entry.permissions.map { $0 & 0o222 != 0 } ?? true,
                  size: entry.isDirectory ? 0 : entry.size, modified: entry.modified,
                  kind: entry.isDirectory ? "Folder" : (type?.localizedDescription ?? "Document"),
                  contentType: type?.identifier)
    }
}

/// How to sign in to a server, for this run of the app.
public struct RemoteCredentials: Sendable, Equatable {
    public var auth: RemoteAuth
    /// The password, or the key's passphrase for public key sign-in.
    public var password: String?
    /// The private key file for public key sign-in.
    public var identityFile: String?

    public init(auth: RemoteAuth, password: String? = nil, identityFile: String? = nil) {
        self.auth = auth
        self.password = password
        self.identityFile = identityFile
    }
}

/// Passwords for remote servers, kept in the login keychain.
public enum RemoteKeychain {
    private static func query(_ endpoint: RemoteEndpoint) -> [String: Any] {
        let proto: CFString
        switch endpoint.scheme {
        case .sftp: proto = kSecAttrProtocolSSH
        case .ftp: proto = kSecAttrProtocolFTP
        case .ftps: proto = kSecAttrProtocolFTPS
        case .dav: proto = kSecAttrProtocolHTTP
        case .davs: proto = kSecAttrProtocolHTTPS
        }
        return [kSecClass as String: kSecClassInternetPassword,
                kSecAttrServer as String: endpoint.host,
                kSecAttrAccount as String: endpoint.user ?? "",
                kSecAttrPort as String: endpoint.port ?? endpoint.scheme.defaultPort,
                kSecAttrProtocol as String: proto]
    }

    public static func password(for endpoint: RemoteEndpoint) -> String? {
        var query = query(endpoint)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public static func save(_ password: String, for endpoint: RemoteEndpoint) {
        let query = query(endpoint)
        SecItemDelete(query as CFDictionary)
        var item = query
        item[kSecValueData as String] = Data(password.utf8)
        item[kSecAttrLabel as String] = "Lister: \(endpoint.displayName)"
        SecItemAdd(item as CFDictionary, nil)
    }
}

/// Connections and sign-in details for remote servers.
///
/// Listings share one connection per server, used one request at a time.
/// File operations open their own, so a long copy does not hold up browsing.
public final class RemoteSessions: @unchecked Sendable {
    public static let shared = RemoteSessions()

    private let lock = NSLock()
    private var credentials: [String: RemoteCredentials] = [:]
    private var browsing: [String: RemoteFileSystem] = [:]
    private var browseLocks: [String: NSLock] = [:]
    private var homes: [String: String] = [:]

    /// Extra `ssh` options for every SFTP connection (tests use these to keep
    /// a throwaway host key out of `known_hosts`).
    public var sshOptions: [String] = []

    /// Builds a connection; replaced by tests.
    public lazy var connector: (RemoteEndpoint, RemoteCredentials) throws -> RemoteFileSystem = { [unowned self] endpoint, credentials in
        switch endpoint.scheme {
        case .sftp: return try SFTPClient(endpoint: endpoint, credentials: credentials, extraOptions: self.sshOptions)
        case .ftp, .ftps: return FTPClient(endpoint: endpoint, credentials: credentials)
        case .dav, .davs: return WebDAVClient(endpoint: endpoint, credentials: credentials)
        }
    }

    public init() {}

    /// Remembers how to sign in to `endpoint` and drops any open connection,
    /// so the next request uses the new details.
    public func setCredentials(_ value: RemoteCredentials, for endpoint: RemoteEndpoint) {
        lock.lock()
        credentials[endpoint.key] = value
        let old = browsing.removeValue(forKey: endpoint.key)
        lock.unlock()
        old?.close()
    }

    /// The sign-in details given this run, else a keychain password, else
    /// the SSH config (SFTP) or an anonymous login (FTP).
    public func credentials(for endpoint: RemoteEndpoint) -> RemoteCredentials {
        lock.lock()
        let known = credentials[endpoint.key]
        lock.unlock()
        if let known { return known }
        if let password = RemoteKeychain.password(for: endpoint) {
            return RemoteCredentials(auth: .password, password: password)
        }
        return RemoteCredentials(auth: endpoint.scheme == .sftp ? .sshConfig : .password)
    }

    public func makeConnection(_ endpoint: RemoteEndpoint) throws -> RemoteFileSystem {
        let credentials = credentials(for: endpoint)
        DebugLog.shared.debug("Remote", "Connecting to \(endpoint.key) with \(credentials.auth.title)")
        do {
            let connection = try connector(endpoint, credentials)
            DebugLog.shared.info("Remote", "Connected to \(endpoint.key)")
            return connection
        } catch {
            DebugLog.shared.error("Remote", "Could not connect to \(endpoint.key): \(error.localizedDescription)")
            throw error
        }
    }

    /// Runs `body` on the shared browsing connection, reconnecting once when
    /// the old connection has dropped.
    public func withConnection<T>(_ endpoint: RemoteEndpoint, _ body: (RemoteFileSystem) throws -> T) throws -> T {
        lock.lock()
        let gate = browseLocks[endpoint.key] ?? NSLock()
        browseLocks[endpoint.key] = gate
        lock.unlock()
        gate.lock()
        defer { gate.unlock() }
        for attempt in 0..<2 {
            lock.lock()
            let existing = browsing[endpoint.key]
            lock.unlock()
            let connection = try existing ?? makeConnection(endpoint)
            if existing == nil {
                lock.lock(); browsing[endpoint.key] = connection; lock.unlock()
            }
            do {
                let result = try body(connection)
                markConnected(endpoint)
                return result
            } catch RemoteError.disconnected where attempt == 0 && existing != nil {
                DebugLog.shared.warning("Remote", "Lost the connection to \(endpoint.key); reconnecting")
                lock.lock(); browsing[endpoint.key] = nil; lock.unlock()
                connection.close()
            } catch RemoteError.cancelled {
                throw RemoteError.cancelled
            } catch {
                var level = LogLevel.error
                if case RemoteError.noSuchFile = error { level = .info }
                DebugLog.shared.log(level, "Remote", "\(endpoint.key): \(error.localizedDescription)")
                throw error
            }
        }
        throw RemoteError.disconnected
    }

    // MARK: - Connected servers

    /// A server in use this session, for the sidebar.
    public struct ConnectedServer: Sendable {
        public let endpoint: RemoteEndpoint
        /// Where the server opens: its starting folder when known, else `/`.
        public let url: URL
    }

    private var connectedOrder: [RemoteEndpoint] = []

    /// Servers connected to and not disconnected, oldest first.
    public var connectedServers: [ConnectedServer] {
        lock.lock(); defer { lock.unlock() }
        return connectedOrder.map { endpoint in
            ConnectedServer(endpoint: endpoint, url: endpoint.url(path: RemotePath.normalize(homes[endpoint.key] ?? "/")))
        }
    }

    private func markConnected(_ endpoint: RemoteEndpoint) {
        lock.lock()
        let isNew = !connectedOrder.contains(endpoint)
        if isNew { connectedOrder.append(endpoint) }
        lock.unlock()
        if isNew { NotificationCenter.default.post(name: .remoteServersChanged, object: nil) }
    }

    /// Fills in the starting folder for a URL without a path.
    public func resolve(_ url: URL) throws -> URL {
        guard let endpoint = RemoteEndpoint(url: url) else { return url }
        let path = RemotePath.path(of: url)
        if !path.isEmpty {
            // Connect now, so sign-in problems show up before browsing.
            _ = try withConnection(endpoint) { _ in true }
            return endpoint.url(path: RemotePath.normalize(path))
        }
        lock.lock()
        let cached = homes[endpoint.key]
        lock.unlock()
        let home = try cached ?? withConnection(endpoint) { try $0.home() }
        lock.lock(); homes[endpoint.key] = home; lock.unlock()
        if cached == nil { NotificationCenter.default.post(name: .remoteServersChanged, object: nil) }
        return endpoint.url(path: RemotePath.normalize(home))
    }

    /// Closes the connection to `endpoint` and drops it from the connected
    /// servers. Panes showing it are told through `remoteServerDisconnected`.
    public func disconnect(_ endpoint: RemoteEndpoint) {
        DebugLog.shared.info("Remote", "Disconnected from \(endpoint.key)")
        lock.lock()
        let old = browsing.removeValue(forKey: endpoint.key)
        connectedOrder.removeAll { $0 == endpoint }
        lock.unlock()
        old?.close()
        NotificationCenter.default.post(name: .remoteServerDisconnected, object: nil, userInfo: ["endpoint": endpoint.key])
        NotificationCenter.default.post(name: .remoteServersChanged, object: nil)
    }
}

public extension Notification.Name {
    /// The list of connected servers changed. May be posted off the main thread.
    static let remoteServersChanged = Notification.Name("lister.remoteServersChanged")
    /// A server was disconnected; `userInfo["endpoint"]` is its `RemoteEndpoint.key`.
    static let remoteServerDisconnected = Notification.Name("lister.remoteServerDisconnected")
}

/// A server from Connect to Server's history.
public struct RecentServer: Equatable, Sendable {
    /// The server's URL, such as `sftp://me@host/home/me` or `smb://nas/share`.
    public var address: String
    public var auth: RemoteAuth
    public var identityFile: String?

    public init(address: String, auth: RemoteAuth = .password, identityFile: String? = nil) {
        self.address = address
        self.auth = auth
        self.identityFile = identityFile
    }

    init?(dictionary: [String: String]) {
        guard let address = dictionary["address"] else { return nil }
        self.init(address: address, auth: dictionary["auth"].flatMap(RemoteAuth.init(rawValue:)) ?? .password,
                  identityFile: dictionary["identityFile"])
    }

    var dictionary: [String: String] {
        var result = ["address": address, "auth": auth.rawValue]
        result["identityFile"] = identityFile
        return result
    }
}

/// Whether something exists at a local or remote URL. A remote item that
/// can't be checked counts as missing.
public func itemExists(at url: URL) -> Bool {
    guard let endpoint = RemoteEndpoint(url: url) else { return FileManager.default.fileExists(atPath: url.path) }
    let entry: RemoteEntry?? = try? RemoteSessions.shared.withConnection(endpoint) { try $0.stat(RemotePath.path(of: url)) }
    return (entry ?? nil) != nil
}
