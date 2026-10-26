import Foundation
import NetFS
import ListerCore

/// SMB and WebDAV shares, mounted by macOS the way Finder's Connect to Server
/// does it. Once mounted they are ordinary folders under /Volumes, so every
/// command works on them.
enum NetworkMounts {
    /// Schemes the system mounts. `webdav`/`davs` are accepted as spellings
    /// of `http`/`https`.
    static let schemes: Set<String> = ["smb", "afp", "nfs", "http", "https", "webdav", "davs"]

    static func isMountable(_ url: URL) -> Bool {
        url.scheme.map { schemes.contains($0.lowercased()) } == true
    }

    /// The URL NetFS understands, and the folders to open below the mount.
    static func mountRequest(for url: URL) -> (url: URL, below: [String]) {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return (url, []) }
        switch components.scheme?.lowercased() {
        case "webdav": components.scheme = "http"
        case "davs": components.scheme = "https"
        default: break
        }
        let scheme = components.scheme?.lowercased()
        let parts = url.path.split(separator: "/").map(String.init)
        if scheme == "smb" || scheme == "afp", parts.count > 1 {
            // Mount the share itself, then go down to the folder asked for.
            components.path = "/" + parts[0]
            return (components.url ?? url, Array(parts.dropFirst()))
        }
        return (components.url ?? url, [])
    }

    /// Mounts a share off the main thread; `completion` runs on the main
    /// thread with the folder to show, or the reason it failed. Without a
    /// user name macOS asks for one itself (and offers the keychain), unless
    /// `allowUI` is false; if that fails, a guest sign-in is tried, which is
    /// what open WebDAV servers need.
    static func mount(_ url: URL, user: String? = nil, password: String? = nil, allowUI: Bool = true,
                      completion: @escaping @MainActor (Result<URL, Error>) -> Void) {
        let request = mountRequest(for: url)
        let user = user.flatMap { $0.isEmpty ? nil : $0 }
        func deliver(_ outcome: Result<URL, Error>) {
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(outcome) } }
        }
        func success(_ path: String) -> Result<URL, Error> {
            .success(request.below.reduce(URL(fileURLWithPath: path, isDirectory: true)) { $0.appendingPathComponent($1) })
        }
        DispatchQueue.global(qos: .userInitiated).async {
            func attempt(guest: Bool) -> (status: Int32, points: [String]) {
                DebugLog.shared.debug("Mount", "Mounting \(request.url.absoluteString)" + (guest ? " as guest" : user.map { " as \($0)" } ?? ""))
                let open = NSMutableDictionary()
                open[kNAUIOptionKey] = allowUI ? kNAUIOptionAllowUI : kNAUIOptionNoUI
                if guest { open[kNetFSUseGuestKey] = true }
                var mountpoints: Unmanaged<CFArray>?
                let status = NetFSMountURLSync(request.url as CFURL, nil, user as CFString?,
                                               password.flatMap { $0.isEmpty ? nil : $0 as CFString },
                                               open as CFMutableDictionary, nil, &mountpoints)
                return (status, (mountpoints?.takeRetainedValue() as? [String]) ?? [])
            }
            var (status, points) = attempt(guest: false)
            if points.isEmpty, status != EEXIST, status != ECANCELED, user == nil {
                DebugLog.shared.debug("Mount", "Signing in failed (status \(status)); trying as guest")
                (status, points) = attempt(guest: true)
            }
            if let first = points.first ?? (status == EEXIST ? existingMount(for: request.url)?.path : nil) {
                DebugLog.shared.info("Mount", "\(request.url.absoluteString) is mounted at \(first)"
                                     + (points.isEmpty ? " (already mounted)" : ""))
                deliver(success(first))
            } else {
                let error = MountError(status: status, url: request.url)
                DebugLog.shared.error("Mount", "Could not mount \(request.url.absoluteString): \(error.localizedDescription) (status \(status))")
                deliver(.failure(error))
            }
        }
    }

    /// A volume already mounted from the same server and share, found by
    /// what each mount says it came from (`//user@host/share` for SMB, the
    /// URL for WebDAV).
    static func existingMount(for url: URL) -> URL? {
        var mounts: UnsafeMutablePointer<statfs>?
        let count = Int(getmntinfo(&mounts, MNT_NOWAIT))
        guard let mounts, count > 0 else { return nil }
        let trim = CharacterSet(charactersIn: "/")
        let wanted = url.path.trimmingCharacters(in: trim).lowercased()
        for index in 0..<count {
            var entry = mounts[index]
            let from = withUnsafeBytes(of: &entry.f_mntfromname) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
            let on = withUnsafeBytes(of: &entry.f_mntonname) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
            let source = from.hasPrefix("//") ? URL(string: "smb:" + from) : URL(string: from)
            guard let source, source.host?.lowercased() == url.host?.lowercased(),
                  url.port == nil || source.port == url.port,
                  source.path.trimmingCharacters(in: trim).lowercased() == wanted else { continue }
            return URL(fileURLWithPath: on, isDirectory: true)
        }
        return nil
    }

    struct MountError: LocalizedError {
        let status: Int32
        let url: URL

        var errorDescription: String? {
            switch status {
            case Int32(ECANCELED), -128: return "Connecting was cancelled."
            case Int32(EAUTH), Int32(EACCES), Int32(EPERM): return "The user name or password was not accepted."
            case Int32(ENOENT): return "The share “\(url.lastPathComponent)” was not found on \(url.host ?? "the server")."
            case Int32(ETIMEDOUT), Int32(EHOSTUNREACH), Int32(ENETUNREACH), Int32(ECONNREFUSED):
                return "\(url.host ?? "The server") could not be reached."
            default:
                let reason = String(cString: strerror(status))
                return "\(url.absoluteString) could not be mounted (\(reason))."
            }
        }
    }
}
