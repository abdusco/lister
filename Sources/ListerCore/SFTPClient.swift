import Foundation

/// An SFTP (version 3) client that talks to `ssh -s … sftp`.
///
/// Running the system `ssh` means everything it supports just works:
/// `~/.ssh/config` host aliases, users, ports, ProxyJump, keys and the agent.
/// Passwords and key passphrases are handed over through `SSH_ASKPASS`.
final class SFTPClient: RemoteFileSystem {
    private let process = Process()
    private let input: FileHandle
    private let output: FileHandle
    private let errors = LockedText()
    private var nextID: UInt32 = 1
    private let lock = NSRecursiveLock()
    private let hostName: String
    private let commandSSHPath: String
    /// ssh's arguments up to and including the host, for running commands.
    private let commandArguments: [String]
    private let commandEnvironment: [String: String]
    /// False once the server has refused to run a command (SFTP-only accounts).
    private var canRunCommands = true

    private enum Packet: UInt8 {
        case initialize = 1, version = 2, open = 3, close = 4, read = 5, write = 6, lstat = 7, fstat = 8
        case fsetstat = 10, opendir = 11, readdir = 12, remove = 13, mkdir = 14, rmdir = 15
        case realpath = 16, stat = 17, rename = 18
        case status = 101, handle = 102, data = 103, name = 104, attrs = 105
    }

    private static let chunk = 32 * 1024
    private static let window = 32

    init(endpoint: RemoteEndpoint, credentials: RemoteCredentials, sshPath: String = "/usr/bin/ssh",
         extraOptions: [String] = []) throws {
        signal(SIGPIPE, SIG_IGN)
        hostName = endpoint.host
        var arguments = ["-x", "-a", "-T", "-o", "LogLevel=ERROR", "-o", "ConnectTimeout=15",
                         "-o", "ServerAliveInterval=15", "-o", "StrictHostKeyChecking=accept-new"]
        var environment = ProcessInfo.processInfo.environment
        func askpass(_ secret: String) throws {
            environment["SSH_ASKPASS"] = try Self.askpassHelper().path
            environment["SSH_ASKPASS_REQUIRE"] = "force"
            environment["DISPLAY"] = environment["DISPLAY"] ?? ":0"
            environment["LISTER_SSH_SECRET"] = secret
        }
        switch credentials.auth {
        case .password:
            arguments += ["-o", "PreferredAuthentications=password,keyboard-interactive",
                          "-o", "PubkeyAuthentication=no", "-o", "NumberOfPasswordPrompts=1"]
            try askpass(credentials.password ?? "")
        case .publicKey:
            if let identity = credentials.identityFile, !identity.isEmpty {
                arguments += ["-i", (identity as NSString).expandingTildeInPath, "-o", "IdentitiesOnly=yes"]
            }
            arguments += ["-o", "PreferredAuthentications=publickey"]
            if let passphrase = credentials.password, !passphrase.isEmpty {
                arguments += ["-o", "NumberOfPasswordPrompts=1"]
                try askpass(passphrase)
            } else {
                arguments += ["-o", "BatchMode=yes"]
            }
        case .sshConfig:
            arguments += ["-o", "BatchMode=yes"]
        }
        arguments += extraOptions
        if let port = endpoint.port { arguments += ["-p", String(port)] }
        if let user = endpoint.user { arguments += ["-l", user] }
        commandSSHPath = sshPath
        commandArguments = arguments + ["--", endpoint.host]
        commandEnvironment = environment
        arguments += ["-s", "--", endpoint.host, "sftp"]

        let stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
        process.executableURL = URL(fileURLWithPath: sshPath)
        process.arguments = arguments
        process.environment = environment
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr
        input = stdin.fileHandleForWriting
        output = stdout.fileHandleForReading
        let errors = self.errors
        stderr.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil } else { errors.append(data) }
        }
        do { try process.run() } catch { throw RemoteError.connection(error.localizedDescription) }

        var hello = Buffer()
        hello.u8(Packet.initialize.rawValue)
        hello.u32(3)
        do {
            try sendRaw(hello.data)
            let (type, _) = try receivePacket()
            guard type == Packet.version.rawValue else { throw RemoteError.connection("The server did not start SFTP.") }
        } catch {
            close()
            throw connectionError()
        }
    }

    deinit { close() }

    func close() {
        if process.isRunning { process.terminate() }
        try? input.close()
    }

    /// The reason ssh gave for failing, once it has exited.
    private func connectionError() -> RemoteError {
        process.waitUntilExit()
        Thread.sleep(forTimeInterval: 0.05)
        let lines = errors.text.split(whereSeparator: \.isNewline).map(String.init)
            .filter { !$0.isEmpty && !$0.hasPrefix("Warning: Permanently added") }
        DebugLog.shared.debug("Remote", "ssh to \(hostName) exited with status \(process.terminationStatus)",
                              detail: "$ ssh " + (process.arguments ?? []).joined(separator: " ") + "\n" + errors.text)
        return .connection(lines.last ?? "Could not connect to \(hostName).")
    }

    /// A script that prints `LISTER_SSH_SECRET`, for `SSH_ASKPASS`.
    private static func askpassHelper() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lister-askpass-\(getuid()).sh")
        let script = "#!/bin/sh\nprintf '%s\\n' \"$LISTER_SSH_SECRET\"\n"
        if (try? String(contentsOf: url, encoding: .utf8)) != script {
            try? FileManager.default.removeItem(at: url)
            try script.write(to: url, atomically: true, encoding: .utf8)
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        return url
    }

    // MARK: - Wire format

    private struct Buffer {
        var data = Data()
        mutating func u8(_ value: UInt8) { data.append(value) }
        mutating func u32(_ value: UInt32) { withUnsafeBytes(of: value.bigEndian) { data.append(contentsOf: $0) } }
        mutating func u64(_ value: UInt64) { withUnsafeBytes(of: value.bigEndian) { data.append(contentsOf: $0) } }
        mutating func bytes(_ value: Data) { u32(UInt32(value.count)); data.append(value) }
        mutating func string(_ value: String) { bytes(Data(value.utf8)) }
    }

    private struct Reader {
        let data: [UInt8]
        var offset = 0
        init(_ data: Data) { self.data = [UInt8](data) }

        mutating func u8() throws -> UInt8 {
            guard offset < data.count else { throw RemoteError.disconnected }
            defer { offset += 1 }
            return data[offset]
        }
        mutating func u32() throws -> UInt32 {
            guard offset + 4 <= data.count else { throw RemoteError.disconnected }
            defer { offset += 4 }
            return data[offset..<offset + 4].reduce(0) { $0 << 8 | UInt32($1) }
        }
        mutating func u64() throws -> UInt64 {
            guard offset + 8 <= data.count else { throw RemoteError.disconnected }
            defer { offset += 8 }
            return data[offset..<offset + 8].reduce(0) { $0 << 8 | UInt64($1) }
        }
        mutating func bytes() throws -> Data {
            let count = Int(try u32())
            guard offset + count <= data.count else { throw RemoteError.disconnected }
            defer { offset += count }
            return Data(data[offset..<offset + count])
        }
        mutating func string() throws -> String {
            let raw = try bytes()
            return String(data: raw, encoding: .utf8) ?? String(decoding: raw, as: UTF8.self)
        }
    }

    private struct Attributes {
        var size: Int64?
        var permissions: UInt32?
        var modified: Date?
        var isDirectory: Bool { permissions.map { $0 & 0o170000 == 0o040000 } ?? false }
        var isSymlink: Bool { permissions.map { $0 & 0o170000 == 0o120000 } ?? false }
    }

    private func readAttributes(_ reader: inout Reader) throws -> Attributes {
        let flags = try reader.u32()
        var attributes = Attributes()
        if flags & 0x1 != 0 { attributes.size = Int64(bitPattern: try reader.u64()) }
        if flags & 0x2 != 0 { _ = try reader.u32(); _ = try reader.u32() }
        if flags & 0x4 != 0 { attributes.permissions = try reader.u32() }
        if flags & 0x8 != 0 {
            _ = try reader.u32()
            attributes.modified = Date(timeIntervalSince1970: TimeInterval(try reader.u32()))
        }
        if flags & 0x8000_0000 != 0 {
            for _ in 0..<(try reader.u32()) { _ = try reader.bytes(); _ = try reader.bytes() }
        }
        return attributes
    }

    private func sendRaw(_ payload: Data) throws {
        var packet = Buffer()
        packet.u32(UInt32(payload.count))
        packet.data.append(payload)
        do { try input.write(contentsOf: packet.data) } catch { throw RemoteError.disconnected }
    }

    private func readExactly(_ count: Int) throws -> Data {
        var result = Data()
        while result.count < count {
            guard let chunk = try? output.read(upToCount: count - result.count), !chunk.isEmpty else {
                throw RemoteError.disconnected
            }
            result.append(chunk)
        }
        return result
    }

    private func receivePacket() throws -> (UInt8, Reader) {
        var header = Reader(try readExactly(4))
        let length = Int(try header.u32())
        guard length > 0, length < 1 << 24 else { throw RemoteError.disconnected }
        var reader = Reader(try readExactly(length))
        return (try reader.u8(), reader)
    }

    /// Sends a request and returns its id.
    @discardableResult
    private func send(_ type: Packet, _ fill: (inout Buffer) -> Void) throws -> UInt32 {
        let id = nextID
        nextID &+= 1
        var payload = Buffer()
        payload.u8(type.rawValue)
        payload.u32(id)
        fill(&payload)
        try sendRaw(payload.data)
        return id
    }

    /// Reads the next response: its type, its id and the rest of it.
    private func receive() throws -> (UInt8, UInt32, Reader) {
        var (type, reader) = try receivePacket()
        let id = try reader.u32()
        return (type, id, reader)
    }

    private func request(_ type: Packet, _ fill: (inout Buffer) -> Void) throws -> (UInt8, Reader) {
        let id = try send(type, fill)
        while true {
            let (kind, answered, reader) = try receive()
            if answered == id { return (kind, reader) }
        }
    }

    /// Throws for a status reply other than OK; `path` names the item in errors.
    private func check(_ type: UInt8, _ reader: inout Reader, path: String) throws {
        guard type == Packet.status.rawValue else { throw RemoteError.failure("Unexpected reply from the server.") }
        let code = try reader.u32()
        let message = (try? reader.string()) ?? ""
        switch code {
        case 0: return
        case 1: throw RemoteError.failure("Unexpected end of file.")
        case 2: throw RemoteError.noSuchFile(path)
        case 3: throw RemoteError.permissionDenied(path)
        default: throw RemoteError.failure(message.isEmpty ? "The server could not do that for “\(path)”." : message)
        }
    }

    private func simple(_ type: Packet, path: String, _ fill: (inout Buffer) -> Void) throws {
        lock.lock(); defer { lock.unlock() }
        var (kind, reader) = try request(type, fill)
        try check(kind, &reader, path: path)
    }

    private func openHandle(_ type: Packet, path: String, _ fill: (inout Buffer) -> Void) throws -> Data {
        var (kind, reader) = try request(type, fill)
        if kind == Packet.handle.rawValue { return try reader.bytes() }
        try check(kind, &reader, path: path)
        throw RemoteError.failure("The server did not open “\(path)”.")
    }

    private func closeHandle(_ handle: Data) {
        _ = try? request(.close) { $0.bytes(handle) }
    }

    private func attributes(_ type: Packet, _ path: String) throws -> Attributes? {
        var (kind, reader) = try request(type) { $0.string(path) }
        if kind == Packet.attrs.rawValue { return try readAttributes(&reader) }
        do { try check(kind, &reader, path: path) } catch RemoteError.noSuchFile { return nil }
        return nil
    }

    // MARK: - RemoteFileSystem

    func home() throws -> String {
        lock.lock(); defer { lock.unlock() }
        var (kind, reader) = try request(.realpath) { $0.string(".") }
        guard kind == Packet.name.rawValue, try reader.u32() > 0 else {
            try check(kind, &reader, path: ".")
            return "/"
        }
        return try reader.string()
    }

    func list(_ path: String) throws -> [RemoteEntry] {
        lock.lock(); defer { lock.unlock() }
        let handle = try openHandle(.opendir, path: path) { $0.string(path) }
        defer { closeHandle(handle) }
        var entries: [RemoteEntry] = []
        while true {
            var (kind, reader) = try request(.readdir) { $0.bytes(handle) }
            if kind == Packet.status.rawValue {
                let code = try reader.u32()
                if code == 1 { break }
                throw code == 3 ? RemoteError.permissionDenied(path) : RemoteError.failure("Cannot read “\(path)”.")
            }
            guard kind == Packet.name.rawValue else { throw RemoteError.failure("Unexpected reply from the server.") }
            for _ in 0..<(try reader.u32()) {
                let name = try reader.string()
                _ = try reader.bytes()
                let attributes = try readAttributes(&reader)
                guard name != ".", name != ".." else { continue }
                var entry = RemoteEntry(name: name, isDirectory: attributes.isDirectory, isSymlink: attributes.isSymlink,
                                        size: attributes.size ?? 0, modified: attributes.modified,
                                        permissions: attributes.permissions)
                if entry.isSymlink, let target = try? self.attributes(.stat, RemotePath.join(path, name)) {
                    entry.isDirectory = target.isDirectory
                }
                entries.append(entry)
            }
        }
        return entries
    }

    func stat(_ path: String) throws -> RemoteEntry? {
        lock.lock(); defer { lock.unlock() }
        guard let attributes = try attributes(.lstat, path) else { return nil }
        var entry = RemoteEntry(name: (path as NSString).lastPathComponent, isDirectory: attributes.isDirectory,
                                isSymlink: attributes.isSymlink, size: attributes.size ?? 0,
                                modified: attributes.modified, permissions: attributes.permissions)
        if entry.isSymlink, let target = try? self.attributes(.stat, path) { entry.isDirectory = target.isDirectory }
        return entry
    }

    func download(_ path: String, to local: URL, progress: (Int64) -> Bool) throws {
        lock.lock(); defer { lock.unlock() }
        let handle = try openHandle(.open, path: path) { buffer in
            buffer.string(path); buffer.u32(0x1); buffer.u32(0)
        }
        defer { closeHandle(handle) }
        var size: Int64?
        var modified: Date?
        var (statKind, info) = try request(.fstat) { $0.bytes(handle) }
        if statKind == Packet.attrs.rawValue {
            let attributes = try readAttributes(&info)
            size = attributes.size
            modified = attributes.modified
        }

        guard FileManager.default.createFile(atPath: local.path, contents: nil),
              let file = try? FileHandle(forWritingTo: local) else {
            throw RemoteError.failure("Cannot create “\(local.lastPathComponent)”.")
        }
        var finished = false
        defer {
            try? file.close()
            if !finished { try? FileManager.default.removeItem(at: local) }
        }

        var pending: [UInt32: (offset: UInt64, length: Int)] = [:]
        var queue: [(offset: UInt64, length: Int)] = []
        var nextOffset: UInt64 = 0
        var reachedEnd = false
        var stopped = false
        var failure: Error?
        func issue(_ offset: UInt64, _ length: Int) throws {
            let id = try send(.read) { buffer in
                buffer.bytes(handle); buffer.u64(offset); buffer.u32(UInt32(length))
            }
            pending[id] = (offset, length)
        }
        func fill() throws {
            while pending.count < Self.window && !stopped && failure == nil {
                if let next = queue.popLast() {
                    try issue(next.offset, next.length)
                } else if !reachedEnd, size.map({ Int64(nextOffset) < $0 }) ?? true {
                    try issue(nextOffset, Self.chunk)
                    nextOffset += UInt64(Self.chunk)
                } else {
                    break
                }
            }
        }
        try fill()
        while !pending.isEmpty {
            var (kind, id, reader) = try receive()
            guard let request = pending.removeValue(forKey: id) else { continue }
            if kind == Packet.data.rawValue {
                let data = try reader.bytes()
                if failure == nil && !stopped {
                    do {
                        try file.seek(toOffset: request.offset)
                        try file.write(contentsOf: data)
                    } catch { failure = error }
                    if !progress(Int64(data.count)) { stopped = true }
                }
                if data.count < request.length, !data.isEmpty {
                    queue.append((request.offset + UInt64(data.count), request.length - data.count))
                }
            } else {
                var peek = reader
                if kind == Packet.status.rawValue, (try? peek.u32()) == 1 {
                    // End of file: nothing more to fetch past this offset.
                    reachedEnd = true
                } else {
                    do { try check(kind, &reader, path: path) } catch { if failure == nil { failure = error } }
                }
            }
            try fill()
        }
        if let failure { throw failure }
        if stopped { throw RemoteError.cancelled }
        finished = true
        if let modified { try? FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: local.path) }
    }

    func upload(_ local: URL, to path: String, progress: (Int64) -> Bool) throws {
        lock.lock(); defer { lock.unlock() }
        guard let file = try? FileHandle(forReadingFrom: local) else {
            throw RemoteError.failure("Cannot read “\(local.lastPathComponent)”.")
        }
        defer { try? file.close() }
        let handle = try openHandle(.open, path: path) { buffer in
            buffer.string(path); buffer.u32(0x02 | 0x08 | 0x10); buffer.u32(0)
        }
        var pending = Set<UInt32>()
        var offset: UInt64 = 0
        var done = false
        var stopped = false
        var failure: Error?
        while !pending.isEmpty || (!done && !stopped && failure == nil) {
            while pending.count < Self.window, !done, !stopped, failure == nil {
                let data = (try? file.read(upToCount: Self.chunk)) ?? nil
                guard let data, !data.isEmpty else { done = true; break }
                let at = offset
                pending.insert(try send(.write) { buffer in
                    buffer.bytes(handle); buffer.u64(at); buffer.bytes(data)
                })
                offset += UInt64(data.count)
                if !progress(Int64(data.count)) { stopped = true }
            }
            guard !pending.isEmpty else { break }
            var (kind, id, reader) = try receive()
            guard pending.remove(id) != nil else { continue }
            do { try check(kind, &reader, path: path) } catch { if failure == nil { failure = error } }
        }
        if failure == nil && !stopped, let modified = (try? local.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate {
            let seconds = UInt32(clamping: Int64(modified.timeIntervalSince1970))
            _ = try? request(.fsetstat) { buffer in
                buffer.bytes(handle); buffer.u32(0x8); buffer.u32(seconds); buffer.u32(seconds)
            }
        }
        closeHandle(handle)
        if failure != nil || stopped { _ = try? request(.remove) { $0.string(path) } }
        if let failure { throw failure }
        if stopped { throw RemoteError.cancelled }
    }

    func makeDirectory(_ path: String) throws {
        try simple(.mkdir, path: path) { buffer in buffer.string(path); buffer.u32(0) }
    }

    func removeFile(_ path: String) throws {
        try simple(.remove, path: path) { $0.string(path) }
    }

    func removeDirectory(_ path: String) throws {
        try simple(.rmdir, path: path) { $0.string(path) }
    }

    func rename(_ path: String, to newPath: String) throws {
        try simple(.rename, path: path) { buffer in buffer.string(path); buffer.string(newPath) }
    }

    // MARK: - Server-side commands

    /// Quotes a path for a POSIX shell.
    static func shellQuote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Runs a shell command on the server over the same sign-in. False when
    /// the server won't run it (SFTP-only accounts, no POSIX shell) or it fails.
    private func runCommand(_ command: String) -> Bool {
        guard canRunCommands, Preferences.shared.serverCommands else { return false }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: commandSSHPath)
        process.arguments = commandArguments + [command]
        process.environment = commandEnvironment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { canRunCommands = false; return false }
        process.waitUntilExit()
        // 126/127: no shell or command; 255: ssh itself failed. Don't retry.
        if [126, 127, 255].contains(process.terminationStatus) { canRunCommands = false }
        return process.terminationStatus == 0
    }

    func removeTreeOnServer(_ path: String) throws -> Bool {
        guard runCommand("rm -rf -- " + Self.shellQuote(path)) else { return false }
        return try stat(path) == nil
    }

    func copyOnServer(_ path: String, to newPath: String) throws -> Bool {
        guard try stat(newPath) == nil else { return false }
        if runCommand("cp -Rp -- \(Self.shellQuote(path)) \(Self.shellQuote(newPath))"), try stat(newPath) != nil { return true }
        // A failed copy may leave part of the target behind.
        if try stat(newPath) != nil { try removeItem(newPath) }
        return false
    }
}

/// Text collected from another thread.
final class LockedText: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    func append(_ chunk: Data) { lock.lock(); data.append(chunk); lock.unlock() }

    var raw: Data {
        lock.lock(); defer { lock.unlock() }
        return data
    }

    var text: String {
        lock.lock(); defer { lock.unlock() }
        return String(decoding: data, as: UTF8.self)
    }
}
