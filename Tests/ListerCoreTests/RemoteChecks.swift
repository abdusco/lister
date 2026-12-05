import Foundation

/// A small WebDAV server over a folder. It counts the requests it gets.
final class TestDAVServer {
    let root: URL
    private(set) var port = 0
    /// "user:password" required as Basic credentials, or nil for an open server.
    var requiredLogin: String?
    /// Whether COPY is understood; some servers answer 501.
    var allowsCopy = true
    private var listener: Int32 = -1
    private let lock = NSLock()
    private var log: [String] = []

    init(root: URL) {
        self.root = root
        signal(SIGPIPE, SIG_IGN)
        listener = socket(AF_INET, SOCK_STREAM, 0)
        var yes: Int32 = 1
        setsockopt(listener, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { _ = bind(listener, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        var bound = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        withUnsafeMutablePointer(to: &bound) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { _ = getsockname(listener, $0, &length) }
        }
        port = Int(UInt16(bigEndian: bound.sin_port))
        _ = listen(listener, 16)
        Thread.detachNewThread { [self] in
            while true {
                let connection = accept(listener, nil, nil)
                if connection < 0 { break }
                Thread.detachNewThread { self.handle(connection) }
            }
        }
    }

    func stop() {
        shutdown(listener, SHUT_RDWR)
        close(listener)
    }

    /// "METHOD /path" for every request so far.
    var requests: [String] {
        lock.lock(); defer { lock.unlock() }
        return log
    }

    func count(_ method: String) -> Int { requests.filter { $0.hasPrefix(method + " ") }.count }

    private struct Request {
        var method: String
        var path: String
        var headers: [String: String]
        var body: Data
    }

    private func readRequest(_ connection: Int32) -> Request? {
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 65536)
        var headerEnd: Range<Data.Index>?
        while headerEnd == nil {
            let count = read(connection, &chunk, chunk.count)
            if count <= 0 { return nil }
            buffer.append(chunk, count: count)
            headerEnd = buffer.range(of: Data("\r\n\r\n".utf8))
        }
        guard let end = headerEnd else { return nil }
        var lines = String(decoding: buffer[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let first = lines.removeFirst().split(separator: " ")
        guard first.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        var body = Data(buffer[end.upperBound...])
        let wanted = Int(headers["content-length"] ?? "0") ?? 0
        while body.count < wanted {
            let count = read(connection, &chunk, chunk.count)
            if count <= 0 { return nil }
            body.append(chunk, count: count)
        }
        return Request(method: String(first[0]), path: String(first[1]), headers: headers, body: body)
    }

    private func send(_ connection: Int32, _ status: Int, _ reason: String, headers: [String: String] = [:], body: Data = Data()) {
        var head = "HTTP/1.1 \(status) \(reason)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n"
        for (name, value) in headers { head += "\(name): \(value)\r\n" }
        var out = Data((head + "\r\n").utf8)
        out.append(body)
        out.withUnsafeBytes { raw in
            var sent = 0
            while sent < raw.count {
                let count = write(connection, raw.baseAddress! + sent, raw.count - sent)
                if count <= 0 { break }
                sent += count
            }
        }
        close(connection)
    }

    private static let httpDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        return formatter
    }()

    private func xml(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
    }

    private func response(href: String, url: URL) -> String {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey])
        let isDirectory = values?.isDirectory == true
        let modified = values?.contentModificationDate.map { Self.httpDate.string(from: $0) } ?? ""
        return """
        <D:response><D:href>\(xml(href))</D:href><D:propstat><D:prop>
        <D:resourcetype>\(isDirectory ? "<D:collection/>" : "")</D:resourcetype>
        \(isDirectory ? "" : "<D:getcontentlength>\(values?.fileSize ?? 0)</D:getcontentlength>")
        <D:getlastmodified>\(modified)</D:getlastmodified>
        </D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response>
        """
    }

    private func handle(_ connection: Int32) {
        guard let request = readRequest(connection) else {
            close(connection)
            return
        }
        lock.lock(); log.append(request.method + " " + request.path); lock.unlock()
        if let login = requiredLogin, request.headers["authorization"] != "Basic " + Data(login.utf8).base64EncodedString() {
            return send(connection, 401, "Unauthorized", headers: ["WWW-Authenticate": "Basic realm=\"test\""])
        }
        let fm = FileManager.default
        let path = request.path.removingPercentEncoding ?? request.path
        let url = URL(fileURLWithPath: root.path + path)
        var isDirectory: ObjCBool = false
        let exists = fm.fileExists(atPath: url.path, isDirectory: &isDirectory)
        switch request.method {
        case "PROPFIND":
            guard exists else { return send(connection, 404, "Not Found") }
            var parts = [response(href: request.path, url: url)]
            if isDirectory.boolValue, request.headers["depth"] != "0" {
                let base = request.path.hasSuffix("/") ? request.path : request.path + "/"
                for name in (try? fm.contentsOfDirectory(atPath: url.path)) ?? [] {
                    let child = url.appendingPathComponent(name)
                    let encoded = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name
                    let childIsDirectory = (try? child.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
                    parts.append(response(href: base + encoded + (childIsDirectory ? "/" : ""), url: child))
                }
            }
            let body = "<?xml version=\"1.0\" encoding=\"utf-8\"?><D:multistatus xmlns:D=\"DAV:\">" + parts.joined() + "</D:multistatus>"
            send(connection, 207, "Multi-Status", headers: ["Content-Type": "application/xml"], body: Data(body.utf8))
        case "GET":
            guard exists, !isDirectory.boolValue, let data = fm.contents(atPath: url.path) else {
                return send(connection, exists ? 405 : 404, exists ? "Method Not Allowed" : "Not Found")
            }
            send(connection, 200, "OK", body: data)
        case "PUT":
            guard fm.fileExists(atPath: url.deletingLastPathComponent().path) else { return send(connection, 409, "Conflict") }
            fm.createFile(atPath: url.path, contents: request.body)
            send(connection, exists ? 204 : 201, exists ? "No Content" : "Created")
        case "MKCOL":
            guard !exists else { return send(connection, 405, "Method Not Allowed") }
            guard fm.fileExists(atPath: url.deletingLastPathComponent().path) else { return send(connection, 409, "Conflict") }
            try? fm.createDirectory(at: url, withIntermediateDirectories: false)
            send(connection, 201, "Created")
        case "DELETE":
            guard exists else { return send(connection, 404, "Not Found") }
            try? fm.removeItem(at: url)
            send(connection, 204, "No Content")
        case "MOVE", "COPY":
            guard request.method == "MOVE" || allowsCopy else { return send(connection, 501, "Not Implemented") }
            guard exists else { return send(connection, 404, "Not Found") }
            guard let header = request.headers["destination"], let target = URL(string: header) else {
                return send(connection, 400, "Bad Request")
            }
            let to = URL(fileURLWithPath: root.path + target.path)
            let toExists = fm.fileExists(atPath: to.path)
            if toExists, request.headers["overwrite"] == "F" { return send(connection, 412, "Precondition Failed") }
            guard fm.fileExists(atPath: to.deletingLastPathComponent().path) else { return send(connection, 409, "Conflict") }
            if toExists { try? fm.removeItem(at: to) }
            if request.method == "MOVE" { try? fm.moveItem(at: url, to: to) } else { try? fm.copyItem(at: url, to: to) }
            send(connection, toExists ? 204 : 201, toExists ? "No Content" : "Created")
        default:
            send(connection, 501, "Not Implemented")
        }
    }
}

func waitForPort(_ port: Int, timeout: TimeInterval = 5) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = UInt16(port).bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
            }
        }
        close(descriptor)
        if connected { return true }
        Thread.sleep(forTimeInterval: 0.02)
    }
    return false
}

func runRemoteChecks() {
    // MARK: - Remote locations

    if want("Remote locations") {
        let url = URL(string: "sftp://me@example.com:2222/home/me/../me/docs/")!
        let endpoint = RemoteEndpoint(url: url)
        checkEqual(endpoint?.host, "example.com", "remote: the host comes from the URL")
        checkEqual(endpoint?.port, 2222, "remote: a non-default port is kept")
        checkEqual(RemoteEndpoint(url: URL(string: "sftp://h:22/")!)?.port, nil, "remote: the default port is dropped")
        checkEqual(PathUtil.normalize(url).absoluteString, "sftp://me@example.com:2222/home/me/docs", "remote: paths normalize")
        checkEqual(PathUtil.parent(of: PathUtil.normalize(url))?.absoluteString, "sftp://me@example.com:2222/home/me", "remote: parent folder")
        checkEqual(PathUtil.parent(of: URL(string: "sftp://h/")!), nil, "remote: the root has no parent")
        checkEqual(PathUtil.breadcrumbs(for: PathUtil.normalize(url)).map(\.title), ["me@example.com", "home", "me", "docs"],
                   "remote: breadcrumbs start at the server")
        checkEqual(PathUtil.normalize(path: "ftp://h/pub/").absoluteString, "ftp://h/pub", "remote: typed server URLs are kept")
        let savedDav = URL(string: "davs://ann@dav.example.com/files/_raw/prt")!
        checkEqual(PathUtil.normalize(path: PathUtil.identity(savedDav)), savedDav, "remote: a saved server folder restores to the same address")
        check(!RemotePath.isRemote(URL(fileURLWithPath: "/tmp")), "remote: local paths are not remote")
        let item = FileItem(remote: RemoteEntry(name: ".notes.txt", isDirectory: false, size: 12, permissions: 0o100444),
                            url: URL(string: "sftp://h/.notes.txt")!)
        check(item.isHidden && !item.isWritable && item.size == 12 && item.extensionName == "txt", "remote: entries become items")

        let mlsd = "type=cdir;modify=20240101000000; .\r\ntype=dir;modify=20240102030405;unix.mode=0755; pub\r\ntype=file;size=42;modify=20240101120000; read me.txt\r\n"
        let parsed = FTPClient.parseMachineListing(mlsd)
        checkEqual(parsed.map(\.name), ["pub", "read me.txt"], "ftp: MLSD names, with spaces")
        check(parsed[0].isDirectory && parsed[1].size == 42 && parsed[0].permissions == 0o755, "ftp: MLSD facts")
        let list = """
        drwxr-xr-x    2 ftp      ftp          4096 Mar 05  2023 old dir
        -rw-r--r--    1 ftp      ftp           120 Jan 10 09:30 file.txt
        lrwxrwxrwx    1 ftp      ftp             7 Jan 10 09:30 link -> file.txt
        01-31-24  09:15PM       <DIR>          Windows Folder
        01-31-24  09:15PM                  999 win.txt
        """
        let rows = FTPClient.parseList(list, now: ISO8601DateFormatter().date(from: "2024-06-01T00:00:00Z")!)
        checkEqual(rows.map(\.name), ["old dir", "file.txt", "link", "Windows Folder", "win.txt"], "ftp: LIST names")
        check(rows[0].isDirectory && rows[1].size == 120 && rows[2].isSymlink && rows[3].isDirectory && rows[4].size == 999,
              "ftp: LIST types and sizes")
        checkEqual(rows[1].modified.map { Calendar(identifier: .gregorian).component(.year, from: $0) }, 2024, "ftp: LIST times get this year")
    }

    // MARK: - WebDAV listings

    if want("WebDAV listings") {
        checkEqual(RemoteEndpoint(url: URL(string: "davs://me@example.com/files/")!)?.scheme, .davs, "webdav: davs:// is a remote server")
        checkEqual(RemoteEndpoint(url: URL(string: "davs://example.com:443/")!)?.port, nil, "webdav: the https port is the default")
        checkEqual(RemoteEndpoint(url: URL(string: "dav://example.com:8080/")!)?.port, 8080, "webdav: another port is kept")
        check(RemoteEndpoint(url: URL(string: "https://example.com/")!) == nil, "webdav: https:// is left to the system mount")

        checkEqual(RemotePath.webURL(for: URL(string: "davs://me:secret@example.com:8443/my%20files/a%20b.mp4")!)?.absoluteString,
                   "https://me@example.com:8443/my%20files/a%20b.mp4", "webdav: the web address is https, keeps the user and drops the password")
        checkEqual(RemotePath.webURL(for: URL(string: "dav://example.com/a.mp4")!)?.absoluteString, "http://example.com/a.mp4",
                   "webdav: dav:// gives an http address")
        check(RemotePath.webURL(for: URL(string: "sftp://example.com/a.mp4")!) == nil
              && RemotePath.webURL(for: URL(fileURLWithPath: "/tmp/a.mp4")) == nil, "webdav: only WebDAV items have a web address")

        // Prefixes differ between servers; one 404 propstat must not leak its values.
        let body = """
        <?xml version="1.0" encoding="utf-8"?>
        <D:multistatus xmlns:D="DAV:">
          <D:response>
            <D:href>/files/my%20docs/</D:href>
            <D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat>
          </D:response>
          <D:response>
            <D:href>https://example.com/files/my%20docs/read%20me.txt</D:href>
            <D:propstat>
              <D:prop><D:resourcetype/><D:getcontentlength>42</D:getcontentlength>
                <D:getlastmodified>Sun, 06 Nov 1994 08:49:37 GMT</D:getlastmodified></D:prop>
              <D:status>HTTP/1.1 200 OK</D:status>
            </D:propstat>
            <D:propstat><D:prop><D:creationdate/></D:prop><D:status>HTTP/1.1 404 Not Found</D:status></D:propstat>
          </D:response>
          <D:response>
            <D:href>/files/my%20docs/sub/</D:href>
            <D:propstat>
              <D:prop><D:resourcetype><D:collection/></D:resourcetype><D:getlastmodified>2024-03-05T10:20:30Z</D:getlastmodified></D:prop>
              <D:status>HTTP/1.1 200 OK</D:status>
            </D:propstat>
          </D:response>
        </D:multistatus>
        """
        let resources = WebDAVClient.parseMultiStatus(Data(body.utf8))
        checkEqual(resources?.map(\.path), ["/files/my docs/", "/files/my docs/read me.txt", "/files/my docs/sub/"],
                   "webdav: hrefs are decoded, absolute URLs reduced to paths")
        check(resources?[0].isDirectory == true && resources?[1].isDirectory == false && resources?[2].isDirectory == true,
              "webdav: collections are folders")
        checkEqual(resources?[1].size, 42, "webdav: the content length is the size")
        checkEqual(resources?[1].modified, Date(timeIntervalSince1970: 784111777), "webdav: HTTP dates are read")
        checkEqual(resources?[2].modified, ISO8601DateFormatter().date(from: "2024-03-05T10:20:30Z"), "webdav: ISO dates are read too")

        // A different prefix and no namespace declaration on the root.
        let other = "<multistatus xmlns=\"DAV:\"><response><href>/a</href><propstat><prop><getcontentlength>7</getcontentlength></prop><status>HTTP/1.1 200 OK</status></propstat></response></multistatus>"
        checkEqual(WebDAVClient.parseMultiStatus(Data(other.utf8))?.first?.size, 7, "webdav: a default namespace reads the same")
        check(WebDAVClient.parseMultiStatus(Data("<html><body>nope".utf8)) == nil, "webdav: a non-XML answer is rejected")
        checkEqual(WebDAVClient.parseMultiStatus(Data("<multistatus xmlns=\"DAV:\"/>".utf8))?.count, 0, "webdav: an empty answer lists nothing")
    }

    // MARK: - WebDAV against a private server


    if want("WebDAV against a private server", slow: true) {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("dav-\(UUID().uuidString)")
        try? fm.createDirectory(at: root.appendingPathComponent("my docs/sub"), withIntermediateDirectories: true)
        try? Data("hello".utf8).write(to: root.appendingPathComponent("a.txt"))
        try? Data("notes".utf8).write(to: root.appendingPathComponent("my docs/read me.txt"))
        let server = TestDAVServer(root: root)
        let endpoint = RemoteEndpoint(scheme: .dav, user: nil, host: "127.0.0.1", port: server.port)
        let client = WebDAVClient(endpoint: endpoint, credentials: RemoteCredentials(auth: .password))

        let top = (try? client.list("/")) ?? []
        checkEqual(top.map(\.name).sorted(), ["a.txt", "my docs"], "webdav: the server's top folder lists")
        check(top.first { $0.name == "my docs" }?.isDirectory == true && top.first { $0.name == "a.txt" }?.size == 5,
              "webdav: listed types and sizes")
        check(top.first { $0.name == "a.txt" }?.modified.map { abs($0.timeIntervalSinceNow) < 60 } == true, "webdav: listed times")
        checkEqual(((try? client.list("/my docs")) ?? []).map(\.name).sorted(), ["read me.txt", "sub"], "webdav: a folder with a space lists")
        check((try? client.stat("/a.txt"))??.size == 5, "webdav: stat gives the size")
        check((try? client.stat("/my docs"))??.isDirectory == true, "webdav: stat knows a folder")
        check((try? client.stat("/nope")) == .some(nil), "webdav: stat of a missing item is nil")
        do { _ = try client.list("/nope"); check(false, "webdav: listing a missing folder fails") } catch {
            checkEqual(error as? RemoteError, .noSuchFile("/nope"), "webdav: listing a missing folder says so")
        }

        // The point of the client: a big folder costs one request, however many files it holds.
        let big = root.appendingPathComponent("big")
        try? fm.createDirectory(at: big, withIntermediateDirectories: true)
        for index in 0..<2000 { fm.createFile(atPath: big.appendingPathComponent("file \(index).dat").path, contents: Data([1])) }
        let before = server.count("PROPFIND")
        checkEqual(((try? client.list("/big")) ?? []).count, 2000, "webdav: a folder of 2000 files lists")
        checkEqual(server.count("PROPFIND") - before, 1, "webdav: listing 2000 files takes one request")

        let payload = Data((0..<300_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        let source = fm.temporaryDirectory.appendingPathComponent("dav-src-\(UUID().uuidString).bin")
        try? payload.write(to: source)
        var sent: Int64 = 0
        do { try client.upload(source, to: "/up.bin") { sent += $0; return true } } catch { check(false, "webdav: upload failed: \(error)") }
        checkEqual(fm.contents(atPath: root.path + "/up.bin"), payload, "webdav: an upload arrives intact")
        checkEqual(sent, Int64(payload.count), "webdav: upload reports every byte")
        do { try client.upload(source, to: "/up.bin") { _ in true } } catch { check(false, "webdav: overwriting failed: \(error)") }
        do { try client.upload(source, to: "/missing/up.bin") { _ in true }; check(false, "webdav: upload into a missing folder fails") } catch {
            checkEqual(error as? RemoteError, .noSuchFile("/missing"), "webdav: upload into a missing folder names the folder")
        }
        do { try client.upload(source, to: "/stopped.bin") { _ in false }; check(false, "webdav: a stopped upload fails") } catch {
            checkEqual(error as? RemoteError, .cancelled, "webdav: a stopped upload is cancelled")
        }

        let back = fm.temporaryDirectory.appendingPathComponent("dav-back-\(UUID().uuidString).bin")
        var received: Int64 = 0
        do { try client.download("/up.bin", to: back) { received += $0; return true } } catch { check(false, "webdav: download failed: \(error)") }
        checkEqual(fm.contents(atPath: back.path), payload, "webdav: a download arrives intact")
        checkEqual(received, Int64(payload.count), "webdav: download reports every byte")
        let stopped = fm.temporaryDirectory.appendingPathComponent("dav-stop-\(UUID().uuidString).bin")
        do { try client.download("/up.bin", to: stopped) { _ in false }; check(false, "webdav: a stopped download fails") } catch {
            checkEqual(error as? RemoteError, .cancelled, "webdav: a stopped download is cancelled")
        }
        check(!fm.fileExists(atPath: stopped.path), "webdav: a stopped download leaves nothing behind")
        let absent = fm.temporaryDirectory.appendingPathComponent("dav-absent-\(UUID().uuidString).bin")
        do { try client.download("/nope.bin", to: absent) { _ in true }; check(false, "webdav: downloading a missing file fails") } catch {
            checkEqual(error as? RemoteError, .noSuchFile("/nope.bin"), "webdav: downloading a missing file says so")
        }
        check(!fm.fileExists(atPath: absent.path), "webdav: a failed download leaves nothing behind")

        // Changing things on the server.
        do {
            try client.makeDirectory("/new dir")
            var made: ObjCBool = false
            check(fm.fileExists(atPath: root.path + "/new dir", isDirectory: &made) && made.boolValue, "webdav: a folder is created")
            do { try client.makeDirectory("/new dir"); check(false, "webdav: creating a folder that exists fails") } catch {
                check(error as? RemoteError != .noSuchFile("/new dir") && error is RemoteError, "webdav: creating a folder that exists fails")
            }
            do { try client.makeDirectory("/missing/inner"); check(false, "webdav: a folder in a missing folder fails") } catch {
                checkEqual(error as? RemoteError, .noSuchFile("/missing"), "webdav: a folder in a missing folder names the parent")
            }

            try client.rename("/up.bin", to: "/renamed.bin")
            check(!fm.fileExists(atPath: root.path + "/up.bin") && fm.contents(atPath: root.path + "/renamed.bin") == payload,
                  "webdav: a rename moves the file")
            try client.rename("/my docs/read me.txt", to: "/my docs/read renamed.txt")
            check(fm.fileExists(atPath: root.path + "/my docs/read renamed.txt"), "webdav: names with spaces rename")
            do { try client.rename("/renamed.bin", to: "/a.txt"); check(false, "webdav: a rename never replaces a file") } catch {
                check(error is RemoteError, "webdav: a rename never replaces a file")
            }
            check(fm.contents(atPath: root.path + "/a.txt") == Data("hello".utf8), "webdav: the refused rename left the target alone")

            check(try client.copyOnServer("/renamed.bin", to: "/copy.bin"), "webdav: a file is copied on the server")
            check(fm.contents(atPath: root.path + "/copy.bin") == payload && fm.fileExists(atPath: root.path + "/renamed.bin"),
                  "webdav: a server-side copy keeps the original")
            check(try client.copyOnServer("/my docs", to: "/docs copy"), "webdav: a folder is copied on the server")
            check(fm.fileExists(atPath: root.path + "/docs copy/read renamed.txt"), "webdav: a server-side folder copy has everything")
            do { _ = try client.copyOnServer("/copy.bin", to: "/a.txt"); check(false, "webdav: a copy never replaces a file") } catch {
                check(error is RemoteError, "webdav: a copy never replaces a file")
            }
            server.allowsCopy = false
            check(try !client.copyOnServer("/copy.bin", to: "/copy 2.bin"), "webdav: a server without COPY says so")
            check(!fm.fileExists(atPath: root.path + "/copy 2.bin"), "webdav: nothing was copied without COPY")
            server.allowsCopy = true

            try client.removeFile("/copy.bin")
            check(!fm.fileExists(atPath: root.path + "/copy.bin"), "webdav: a file is deleted")
            do { try client.removeFile("/copy.bin"); check(false, "webdav: deleting a missing file fails") } catch {
                checkEqual(error as? RemoteError, .noSuchFile("/copy.bin"), "webdav: deleting a missing file says so")
            }
            let deletes = server.count("DELETE")
            try client.removeItem("/docs copy")
            check(!fm.fileExists(atPath: root.path + "/docs copy"), "webdav: a folder is deleted with its contents")
            checkEqual(server.count("DELETE") - deletes, 1, "webdav: a folder is deleted in one request")

            // Through the pane model and the file operations, the way the app uses it.
            let names = DirectoryModel.read(url: endpoint.url(path: "/my docs"), order: .default,
                                            filter: FileFilter(pattern: "", showHidden: true)).allItems.map(\.name).sorted()
            checkEqual(names, ["read renamed.txt", "sub"], "webdav: a remote folder lists in the pane model")
            // A live update of a server folder (a file changed elsewhere reloads the pane
            // in place) must list it again, not fail on the local file APIs.
            let docs = endpoint.url(path: "/my docs")
            let anyFile = FileFilter(pattern: "", showHidden: true)
            let shown = DirectoryModel.read(url: docs, order: .default, filter: anyFile)
            let refreshed = DirectoryModel.refresh(url: docs, order: .default, filter: anyFile, previous: shown.allItems)
            checkEqual(refreshed.error, nil, "webdav: refreshing a server folder in place does not fail")
            checkEqual(refreshed.allItems.map(\.name), shown.allItems.map(\.name), "webdav: refreshing a server folder in place lists it")
            let ops = FileOperations()
            let toServer = ops.perform(FileOperationRequest(kind: .copy, sources: [source], destination: endpoint.url(path: "/new dir")))
            check(toServer.failures.isEmpty && fm.contents(atPath: root.path + "/new dir/" + source.lastPathComponent) == payload,
                  "webdav: copying to the server")
            let downloads = fm.temporaryDirectory.appendingPathComponent("dav-down-\(UUID().uuidString)")
            try fm.createDirectory(at: downloads, withIntermediateDirectories: true)
            let fromServer = ops.perform(FileOperationRequest(kind: .copy, sources: [endpoint.url(path: "/my docs")], destination: downloads))
            check(fromServer.failures.isEmpty && fm.fileExists(atPath: downloads.path + "/my docs/read renamed.txt"), "webdav: copying a folder from the server")
            let renamed = ops.perform(FileOperationRequest(kind: .rename, sources: [endpoint.url(path: "/new dir")], newName: "newer dir"))
            check(renamed.failures.isEmpty && fm.fileExists(atPath: root.path + "/newer dir"), "webdav: rename on the server")
            let trashed = ops.perform(FileOperationRequest(kind: .trash, sources: [endpoint.url(path: "/newer dir")]))
            check(trashed.failures.isEmpty && !fm.fileExists(atPath: root.path + "/newer dir"), "webdav: deleting on the server")
            try? fm.removeItem(at: downloads)
        } catch {
            check(false, "webdav: \(error.localizedDescription)")
        }
        client.close()

        // Sign-in: Basic, answered on challenge, never retried with the same wrong password.
        server.requiredLogin = "me:secret"
        func open(user: String?, password: String?) -> WebDAVClient {
            WebDAVClient(endpoint: RemoteEndpoint(scheme: .dav, user: user, host: "127.0.0.1", port: server.port),
                         credentials: RemoteCredentials(auth: .password, password: password))
        }
        let good = open(user: "me", password: "secret")
        checkEqual(((try? good.list("/")) ?? []).count, 5, "webdav: the right password signs in")
        checkEqual(try? good.home(), "/", "webdav: a server opens at its root")
        good.close()
        let wrong = open(user: "me", password: "wrong")
        do { _ = try wrong.home(); check(false, "webdav: connecting with a wrong password fails") } catch {
            checkEqual(error as? RemoteError, .connection("The server did not accept the user name and password."),
                       "webdav: connecting with a wrong password says so")
        }
        do { _ = try wrong.list("/"); check(false, "webdav: a wrong password fails") } catch {
            checkEqual(error as? RemoteError, .permissionDenied("/"), "webdav: a wrong password is refused")
        }
        wrong.close()
        let anonymous = open(user: nil, password: nil)
        do { _ = try anonymous.list("/"); check(false, "webdav: no password fails") } catch {
            checkEqual(error as? RemoteError, .permissionDenied("/"), "webdav: no password is refused")
        }
        anonymous.close()

        server.stop()
        try? fm.removeItem(at: root)
        for file in [source, back] { try? fm.removeItem(at: file) }
    }

    // MARK: - SFTP against a private sshd

    if want("SFTP against a private sshd", slow: true) {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("sftp-\(UUID().uuidString)")
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        func run(_ tool: String, _ arguments: [String]) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tool)
            process.arguments = arguments
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try? process.run()
            process.waitUntilExit()
        }
        let key = { (name: String) in root.appendingPathComponent(name).path }
        run("/usr/bin/ssh-keygen", ["-q", "-t", "ed25519", "-N", "", "-f", key("host")])
        run("/usr/bin/ssh-keygen", ["-q", "-t", "ed25519", "-N", "", "-f", key("client")])
        run("/usr/bin/ssh-keygen", ["-q", "-t", "ed25519", "-N", "open sesame", "-f", key("locked")])
        run("/usr/bin/ssh-keygen", ["-q", "-t", "ed25519", "-N", "", "-f", key("stranger")])
        run("/usr/bin/ssh-keygen", ["-q", "-t", "ed25519", "-N", "", "-f", key("sftponly")])
        let authorized = [key("client"), key("locked")].compactMap { try? String(contentsOfFile: $0 + ".pub", encoding: .utf8) }.joined()
            + ((try? String(contentsOfFile: key("sftponly") + ".pub", encoding: .utf8)).map { "restrict,command=\"internal-sftp\" " + $0 } ?? "")
        try? authorized.write(toFile: key("authorized_keys"), atomically: true, encoding: .utf8)
        let port = 22000 + Int.random(in: 0..<2000)
        let config = """
        Port \(port)
        ListenAddress 127.0.0.1
        HostKey \(key("host"))
        AuthorizedKeysFile \(key("authorized_keys"))
        UsePAM no
        StrictModes no
        PasswordAuthentication no
        PidFile \(key("pid"))
        Subsystem sftp /usr/libexec/sftp-server
        """
        try? config.write(toFile: key("sshd_config"), atomically: true, encoding: .utf8)
        let server = Process()
        server.executableURL = URL(fileURLWithPath: "/usr/sbin/sshd")
        server.arguments = ["-D", "-e", "-f", key("sshd_config")]
        server.standardError = FileHandle.nullDevice
        try? server.run()
        defer { server.terminate() }
        _ = waitForPort(port)

        let quiet = ["-o", "UserKnownHostsFile=/dev/null", "-o", "StrictHostKeyChecking=no"]
        let endpoint = RemoteEndpoint(scheme: .sftp, user: NSUserName(), host: "127.0.0.1", port: port)
        let sessions = RemoteSessions.shared
        sessions.sshOptions = quiet
        sessions.setCredentials(RemoteCredentials(auth: .publicKey, identityFile: key("client")), for: endpoint)

        if server.isRunning {
            do {
                let client = try sessions.makeConnection(endpoint)
                defer { client.close() }
                checkEqual(try client.home(), NSHomeDirectory(), "sftp: the session starts in the home folder")
                let base = root.appendingPathComponent("remote").path
                try client.makeDirectory(base)
                let payload = Data((0..<(1 << 20) + 777).map { UInt8($0 % 251) })
                let local = root.appendingPathComponent("payload.bin")
                try payload.write(to: local)
                var sent: Int64 = 0
                try client.upload(local, to: base + "/up.bin") { sent += $0; return true }
                checkEqual(sent, Int64(payload.count), "sftp: upload reports every byte")
                checkEqual(fm.contents(atPath: base + "/up.bin"), payload, "sftp: an upload arrives intact")
                let back = root.appendingPathComponent("back.bin")
                try client.download(base + "/up.bin", to: back) { _ in true }
                checkEqual(fm.contents(atPath: back.path), payload, "sftp: a download arrives intact")
                let stopped = root.appendingPathComponent("stopped.bin")
                check((try? client.download(base + "/up.bin", to: stopped) { _ in false }) == nil && !fm.fileExists(atPath: stopped.path),
                      "sftp: a stopped download leaves nothing behind")
                try client.rename(base + "/up.bin", to: base + "/renamed.bin")
                let names = try client.list(base).map(\.name)
                checkEqual(names, ["renamed.bin"], "sftp: listing after a rename")
                checkEqual(try client.stat(base + "/renamed.bin")?.size, Int64(payload.count), "sftp: stat gives the size")
                checkEqual(try client.stat(base + "/missing"), nil, "sftp: stat of a missing item is nil")
                check((try? client.removeDirectory(base + "/nope")) == nil, "sftp: errors are reported")

                let tree = root.appendingPathComponent("tree")
                try fm.createDirectory(at: tree.appendingPathComponent("inner"), withIntermediateDirectories: true)
                try Data("deep".utf8).write(to: tree.appendingPathComponent("inner/deep.txt"))
                try client.uploadItem(tree, to: base + "/tree") { _ in true }
                check(fm.fileExists(atPath: base + "/tree/inner/deep.txt"), "sftp: folders upload with their contents")
                try client.downloadItem(base + "/tree", isDirectory: true, to: root.appendingPathComponent("tree-back")) { _ in true }
                check(fm.fileExists(atPath: root.appendingPathComponent("tree-back/inner/deep.txt").path), "sftp: folders download with their contents")
                try client.removeItem(base + "/tree")
                check(!fm.fileExists(atPath: base + "/tree"), "sftp: folders are deleted with their contents")

                let remoteBase = endpoint.url(path: base)
                let listing = DirectoryModel.read(url: remoteBase, order: .default, filter: FileFilter(pattern: "", showHidden: true))
                checkEqual(listing.allItems.map(\.name), ["renamed.bin"], "sftp: a remote folder lists in the pane model")
                checkEqual(listing.allItems.first?.url, endpoint.url(path: base + "/renamed.bin"), "sftp: listed items have remote URLs")

                let ops = FileOperations()
                var updates: [FileOperationProgress] = []
                let copyUp = ops.perform(FileOperationRequest(kind: .copy, sources: [local, tree], destination: remoteBase), progress: { updates.append($0) })
                check(copyUp.failures.isEmpty && fm.fileExists(atPath: base + "/payload.bin") && fm.fileExists(atPath: base + "/tree/inner/deep.txt"),
                      "sftp: copying to the server")
                check(updates.contains { $0.bytesCompleted >= Int64(payload.count) }, "sftp: copies report bytes")
                let conflict = FileOperationRequest(kind: .copy, sources: [local], destination: remoteBase)
                checkEqual(conflict.conflicts.map(\.existing.lastPathComponent), ["payload.bin"], "sftp: clashing names are found on the server")
                let keepBoth = ops.perform(FileOperationRequest(kind: .copy, sources: [local], destination: remoteBase, policy: .keepBoth))
                checkEqual(keepBoth.succeeded.map(\.lastPathComponent), ["payload 2.bin"], "sftp: keep both picks a free name")
                let downloads = root.appendingPathComponent("downloads")
                try fm.createDirectory(at: downloads, withIntermediateDirectories: true)
                let copyDown = ops.perform(FileOperationRequest(kind: .copy, sources: [remoteBase.appendingPathComponent("tree")], destination: downloads))
                check(copyDown.failures.isEmpty && fm.fileExists(atPath: downloads.appendingPathComponent("tree/inner/deep.txt").path),
                      "sftp: copying from the server")
                let move = ops.perform(FileOperationRequest(kind: .move, sources: [remoteBase.appendingPathComponent("payload 2.bin")],
                                                            destination: remoteBase.appendingPathComponent("tree")))
                check(move.failures.isEmpty && fm.fileExists(atPath: base + "/tree/payload 2.bin"), "sftp: moving on the server renames")
                let folder = ops.perform(FileOperationRequest(kind: .newFolder, sources: [], destination: remoteBase, newName: "made"))
                check(folder.failures.isEmpty && fm.fileExists(atPath: base + "/made"), "sftp: new folder on the server")
                let rename = ops.perform(FileOperationRequest(kind: .rename, sources: [remoteBase.appendingPathComponent("made")], newName: "renamed"))
                check(rename.failures.isEmpty && fm.fileExists(atPath: base + "/renamed"), "sftp: rename on the server")
                let delete = ops.perform(FileOperationRequest(kind: .trash, sources: [remoteBase.appendingPathComponent("tree"),
                                                                                      remoteBase.appendingPathComponent("renamed")]))
                check(delete.failures.isEmpty && !fm.fileExists(atPath: base + "/tree"), "sftp: deleting on the server")

                checkEqual(SFTPClient.shellQuote("it's"), "'it'\\''s'", "sftp: paths are quoted for the shell")
                let savedPreferences = Preferences.shared
                let suite = "lister-tests-\(UUID().uuidString)"
                Preferences.shared = Preferences(defaults: UserDefaults(suiteName: suite)!)
                defer { Preferences.shared = savedPreferences; UserDefaults().removePersistentDomain(forName: suite) }
                let odd = base + "/it's a $dir"
                try client.uploadItem(tree, to: odd) { _ in true }
                check(!Preferences.shared.serverCommands, "sftp: server commands are off by default")
                check(try !client.removeTreeOnServer(odd) && fm.fileExists(atPath: odd),
                      "sftp: with server commands off, nothing runs on the server")
                check(try !client.copyOnServer(odd, to: base + "/copied") && !fm.fileExists(atPath: base + "/copied"),
                      "sftp: with server commands off, nothing is copied on the server")
                Preferences.shared.serverCommands = true
                check(try client.copyOnServer(odd, to: base + "/copied"), "sftp: folders are copied on the server")
                check(fm.fileExists(atPath: base + "/copied/inner/deep.txt"), "sftp: a server-side copy has everything")
                let sameServer = ops.perform(FileOperationRequest(kind: .copy, sources: [endpoint.url(path: odd)],
                                                                  destination: remoteBase.appendingPathComponent("copied")))
                check(sameServer.failures.isEmpty && fm.fileExists(atPath: base + "/copied/it's a $dir/inner/deep.txt"),
                      "sftp: copying within a server works")
                check(try client.removeTreeOnServer(odd), "sftp: folders are deleted on the server in one step")
                check(!fm.fileExists(atPath: odd), "sftp: a server-side delete removes everything")

                sessions.setCredentials(RemoteCredentials(auth: .publicKey, identityFile: key("sftponly")), for: endpoint)
                let limited = try sessions.makeConnection(endpoint)
                defer { limited.close() }
                check(try !limited.removeTreeOnServer(base + "/copied"), "sftp: an SFTP-only account can't run commands")
                try limited.removeItem(base + "/copied")
                check(!fm.fileExists(atPath: base + "/copied"), "sftp: without commands, folders are deleted item by item")
                sessions.setCredentials(RemoteCredentials(auth: .publicKey, identityFile: key("client")), for: endpoint)
            } catch {
                check(false, "sftp: \(error.localizedDescription)")
            }

            sessions.setCredentials(RemoteCredentials(auth: .publicKey, password: "open sesame", identityFile: key("locked")), for: endpoint)
            check((try? sessions.makeConnection(endpoint).home()) != nil, "sftp: a key passphrase is given through askpass")
            sessions.setCredentials(RemoteCredentials(auth: .publicKey, identityFile: key("stranger")), for: endpoint)
            do {
                _ = try sessions.makeConnection(endpoint)
                check(false, "sftp: an unknown key is refused")
            } catch {
                check(error.localizedDescription.contains("Permission denied"), "sftp: an unknown key is refused with ssh's reason")
            }
        } else {
            print("skipped: sshd could not start")
        }
        sessions.sshOptions = []
    }

}
