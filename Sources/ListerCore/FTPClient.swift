import Foundation

/// An FTP and FTPS client that drives the system `curl`.
///
/// Each request is its own curl run. Sign-in details go to curl on standard
/// input, so the password never appears in the process list.
final class FTPClient: RemoteFileSystem {
    private let endpoint: RemoteEndpoint
    private let credentials: RemoteCredentials
    private let curlPath: String
    /// Whether the server understands MLSD; nil until the first listing.
    private var machineListing: Bool?

    init(endpoint: RemoteEndpoint, credentials: RemoteCredentials, curlPath: String = "/usr/bin/curl") {
        self.endpoint = endpoint
        self.credentials = credentials
        self.curlPath = curlPath
    }

    func close() {}

    // MARK: - curl

    /// A URL for an absolute path: `%2F` makes curl start from the root
    /// rather than the login folder.
    func url(_ path: String, directory: Bool) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~!$&'()*+,=:@"))
        let parts = path.split(separator: "/").map { String($0).addingPercentEncoding(withAllowedCharacters: allowed) ?? String($0) }
        let host = endpoint.host.contains(":") ? "[\(endpoint.host)]" : endpoint.host
        return "ftp://\(host):\(endpoint.port ?? 21)/%2F" + parts.joined(separator: "/") + (directory ? "/" : "")
    }

    private var serverURL: String {
        let host = endpoint.host.contains(":") ? "[\(endpoint.host)]" : endpoint.host
        return "ftp://\(host):\(endpoint.port ?? 21)/"
    }

    private var config: String {
        func quoted(_ value: String) -> String {
            "\"" + value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
        }
        var lines = ["silent", "show-error", "connect-timeout = 15"]
        if endpoint.scheme == .ftps { lines.append("ssl-reqd") }
        if let user = endpoint.user {
            lines.append("user = " + quoted(user + ":" + (credentials.password ?? "")))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Runs curl and returns its output. `watch` is polled while it runs and
    /// returns false to stop it.
    @discardableResult
    private func curl(_ arguments: [String], watch: () -> Bool = { true }) throws -> (output: Data, errors: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: curlPath)
        process.arguments = ["-K", "-"] + arguments
        let stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr
        let output = LockedText(), errors = LockedText()
        let group = DispatchGroup()
        for (pipe, sink) in [(stdout, output), (stderr, errors)] {
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                sink.append(pipe.fileHandleForReading.readDataToEndOfFile())
                group.leave()
            }
        }
        do { try process.run() } catch {
            throw RemoteError.connection(error.localizedDescription)
        }
        try? stdin.fileHandleForWriting.write(contentsOf: Data(config.utf8))
        try? stdin.fileHandleForWriting.close()
        var stopped = false
        while process.isRunning {
            Thread.sleep(forTimeInterval: 0.05)
            if !watch() { stopped = true; process.terminate(); break }
        }
        process.waitUntilExit()
        group.wait()
        if stopped { throw RemoteError.cancelled }
        let message = errors.text
        guard process.terminationStatus == 0 else {
            let redacted = message.split(separator: "\n", omittingEmptySubsequences: false)
                .map { $0.contains("PASS ") ? "> PASS ••••" : String($0) }.joined(separator: "\n")
            DebugLog.shared.debug("Remote", "curl for \(endpoint.displayName) exited with status \(process.terminationStatus)",
                                  detail: "$ curl " + (process.arguments ?? []).joined(separator: " ") + "\n" + redacted)
            throw Self.error(status: process.terminationStatus, message: message)
        }
        return (output.raw, message)
    }

    private static func error(status: Int32, message: String) -> RemoteError {
        let line = message.split(whereSeparator: \.isNewline).last(where: { $0.hasPrefix("curl:") }).map(String.init) ?? message
        let reason = line.replacingOccurrences(of: #"^curl: \(\d+\) "#, with: "", options: .regularExpression)
        switch status {
        case 6, 7, 28, 35, 60, 64: return .connection(reason)
        case 9: return .noSuchFile(reason)
        case 67: return .connection("Sign-in failed: \(reason)")
        default: return .failure(reason.isEmpty ? "The FTP request failed (\(status))." : reason)
        }
    }

    private func command(_ lines: [String]) throws {
        try curl(lines.flatMap { ["-Q", $0] } + ["-I", serverURL])
    }

    // MARK: - RemoteFileSystem

    func home() throws -> String {
        let result = try curl(["-v", "-I", serverURL])
        for line in result.errors.split(whereSeparator: \.isNewline) where line.contains("< 257 \"") {
            let parts = line.split(separator: "\"", maxSplits: 2, omittingEmptySubsequences: false)
            if parts.count >= 2, parts[1].hasPrefix("/") { return String(parts[1]) }
        }
        return "/"
    }

    func list(_ path: String) throws -> [RemoteEntry] {
        if machineListing != false {
            do {
                let result = try curl(["-X", "MLSD", url(path, directory: true)])
                let entries = Self.parseMachineListing(String(decoding: result.output, as: UTF8.self))
                machineListing = true
                return entries
            } catch let error as RemoteError {
                if machineListing == true { throw error }
                machineListing = false
                if case .connection = error { machineListing = nil; throw error }
            }
        }
        let result = try curl([url(path, directory: true)])
        return Self.parseList(String(decoding: result.output, as: UTF8.self))
    }

    func stat(_ path: String) throws -> RemoteEntry? {
        let normalized = RemotePath.normalize(path)
        if normalized == "/" { return RemoteEntry(name: "/", isDirectory: true) }
        let name = (normalized as NSString).lastPathComponent
        do {
            return try list(RemotePath.parent(normalized)).first { $0.name == name }
        } catch RemoteError.noSuchFile {
            return nil
        }
    }

    func download(_ path: String, to local: URL, progress: (Int64) -> Bool) throws {
        var reported: Int64 = 0
        func report() -> Bool {
            let size = ((try? FileManager.default.attributesOfItem(atPath: local.path))?[.size] as? NSNumber)?.int64Value ?? 0
            defer { reported = max(reported, size) }
            return progress(max(0, size - reported))
        }
        do {
            try curl(["-R", "-o", local.path, url(path, directory: false)], watch: report)
            _ = report()
        } catch {
            try? FileManager.default.removeItem(at: local)
            throw error
        }
    }

    func upload(_ local: URL, to path: String, progress: (Int64) -> Bool) throws {
        do {
            try curl(["-T", local.path, url(path, directory: false)], watch: { progress(0) })
        } catch {
            if case RemoteError.cancelled = error { try? removeFile(path) }
            throw error
        }
        let size = ((try? FileManager.default.attributesOfItem(atPath: local.path))?[.size] as? NSNumber)?.int64Value ?? 0
        _ = progress(size)
    }

    func makeDirectory(_ path: String) throws { try command(["MKD \(path)"]) }
    func removeFile(_ path: String) throws { try command(["DELE \(path)"]) }
    func removeDirectory(_ path: String) throws { try command(["RMD \(path)"]) }
    func rename(_ path: String, to newPath: String) throws { try command(["RNFR \(path)", "RNTO \(newPath)"]) }

    // MARK: - Listings

    /// Parses an MLSD reply: `type=file;size=12;modify=20240101120000; name`.
    static func parseMachineListing(_ text: String) -> [RemoteEntry] {
        var entries: [RemoteEntry] = []
        for line in text.split(whereSeparator: \.isNewline) {
            guard let space = line.firstIndex(of: " ") else { continue }
            let name = String(line[line.index(after: space)...])
            var facts: [String: String] = [:]
            for fact in line[..<space].split(separator: ";") {
                let pair = fact.split(separator: "=", maxSplits: 1)
                if pair.count == 2 { facts[pair[0].lowercased()] = String(pair[1]) }
            }
            let type = facts["type"]?.lowercased() ?? "file"
            guard type != "cdir", type != "pdir", name != ".", name != ".." else { continue }
            let link = type.hasPrefix("os.unix=symlink") || type.hasPrefix("os.unix=slink")
            var modified: Date?
            if let stamp = facts["modify"] { modified = parseStamp(stamp) }
            let mode = facts["unix.mode"].flatMap { UInt32($0, radix: 8) }
            entries.append(RemoteEntry(name: name, isDirectory: type == "dir", isSymlink: link,
                                       size: Int64(facts["size"] ?? "") ?? 0, modified: modified, permissions: mode))
        }
        return entries
    }

    private static func parseStamp(_ stamp: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMddHHmmss"
        return formatter.date(from: String(stamp.prefix(14)))
    }

    /// Parses a LIST reply in the Unix `ls -l` style or the Windows style.
    static func parseList(_ text: String, now: Date = Date()) -> [RemoteEntry] {
        var entries: [RemoteEntry] = []
        let posix = Locale(identifier: "en_US_POSIX")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = String(raw)
            let fields = line.split(separator: " ", omittingEmptySubsequences: true)
            if let first = fields.first?.first, "-dlbcps".contains(first), fields.count >= 9 {
                // perms links owner group size month day time-or-year name…
                var cursor = line.startIndex
                for _ in 0..<8 {
                    while cursor < line.endIndex, line[cursor] == " " { cursor = line.index(after: cursor) }
                    while cursor < line.endIndex, line[cursor] != " " { cursor = line.index(after: cursor) }
                }
                guard cursor < line.endIndex else { continue }
                var name = String(line[line.index(after: cursor)...])
                let isLink = first == "l"
                if isLink, let arrow = name.range(of: " -> ") { name = String(name[..<arrow.lowerBound]) }
                guard name != ".", name != "..", !name.isEmpty else { continue }
                let formatter = DateFormatter()
                formatter.locale = posix
                formatter.timeZone = calendar.timeZone
                var modified: Date?
                let when = "\(fields[5]) \(fields[6]) \(fields[7])"
                if fields[7].contains(":") {
                    formatter.dateFormat = "MMM d HH:mm yyyy"
                    let year = calendar.component(.year, from: now)
                    modified = formatter.date(from: "\(when) \(year)")
                    if let date = modified, date > now.addingTimeInterval(86_400) {
                        modified = formatter.date(from: "\(when) \(year - 1)")
                    }
                } else {
                    formatter.dateFormat = "MMM d yyyy"
                    modified = formatter.date(from: when)
                }
                entries.append(RemoteEntry(name: name, isDirectory: first == "d", isSymlink: isLink,
                                           size: Int64(fields[4]) ?? 0, modified: modified,
                                           permissions: unixMode(String(fields[0]))))
            } else if fields.count >= 4, fields[0].contains("-"), fields[1].uppercased().hasSuffix("M") {
                // 01-31-24  09:15PM  <DIR>  name
                let isDirectory = fields[2] == "<DIR>"
                guard let nameStart = line.range(of: String(fields[2]))?.upperBound else { continue }
                let name = line[nameStart...].trimmingCharacters(in: .whitespaces)
                let formatter = DateFormatter()
                formatter.locale = posix
                formatter.timeZone = calendar.timeZone
                formatter.dateFormat = fields[0].count > 8 ? "MM-dd-yyyy hh:mma" : "MM-dd-yy hh:mma"
                entries.append(RemoteEntry(name: name, isDirectory: isDirectory,
                                           size: isDirectory ? 0 : Int64(fields[2]) ?? 0,
                                           modified: formatter.date(from: "\(fields[0]) \(fields[1])")))
            }
        }
        return entries
    }

    private static func unixMode(_ text: String) -> UInt32? {
        guard text.count >= 10 else { return nil }
        var mode: UInt32 = 0
        for (index, character) in text.dropFirst().prefix(9).enumerated() where character != "-" {
            mode |= 1 << (8 - index)
        }
        return mode
    }
}
