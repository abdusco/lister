import Foundation

/// A WebDAV client over `URLSession`.
///
/// A folder is listed with one `PROPFIND` that asks for every child's type,
/// size and date, so a folder of thousands costs one round trip. Mounting the
/// share through macOS answers the same question with a request per file.
final class WebDAVClient: NSObject, RemoteFileSystem, URLSessionDataDelegate {
    private let endpoint: RemoteEndpoint
    private let credentials: RemoteCredentials
    private lazy var session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)

    init(endpoint: RemoteEndpoint, credentials: RemoteCredentials) {
        self.endpoint = endpoint
        self.credentials = credentials
    }

    func close() { session.finishTasksAndInvalidate() }

    // MARK: - Requests

    /// What a `PROPFIND` asks for. Everything else a server knows about a
    /// resource is left out to keep a large listing small.
    private static let propfindBody = Data("""
        <?xml version="1.0" encoding="utf-8"?>
        <propfind xmlns="DAV:"><prop><resourcetype/><getcontentlength/><getlastmodified/></prop></propfind>
        """.utf8)

    private func request(_ method: String, _ path: String, directory: Bool = false) -> URLRequest {
        var components = URLComponents()
        components.scheme = endpoint.scheme == .davs ? "https" : "http"
        components.host = endpoint.host
        components.port = endpoint.port
        var encoded = path.addingPathEncoding
        if directory, !encoded.hasSuffix("/") { encoded += "/" }
        components.percentEncodedPath = encoded.isEmpty ? "/" : encoded
        var request = URLRequest(url: components.url ?? URL(string: "http://invalid/")!)
        request.httpMethod = method
        request.timeoutInterval = 30
        return request
    }

    private final class Outcome: @unchecked Sendable {
        var result: Result<(HTTPURLResponse, Data), Error> = .failure(RemoteError.disconnected)
    }

    /// Sends a request and waits for the whole answer. Calls are made from a
    /// background queue, one at a time, as the protocol promises.
    private func send(_ request: URLRequest, path: String) throws -> (response: HTTPURLResponse, body: Data) {
        let outcome = Outcome()
        let done = DispatchSemaphore(value: 0)
        session.dataTask(with: request) { data, response, error in
            if let response = response as? HTTPURLResponse {
                outcome.result = .success((response, data ?? Data()))
            } else if let error {
                outcome.result = .failure(error)
            }
            done.signal()
        }.resume()
        done.wait()
        do {
            return try outcome.result.get()
        } catch {
            throw Self.remoteError(error, path: path)
        }
    }

    private static func remoteError(_ error: Error, path: String) -> RemoteError {
        guard let error = error as? URLError else { return .failure(error.localizedDescription) }
        switch error.code {
        case .cancelled: return .cancelled
        case .userCancelledAuthentication: return .permissionDenied(path)
        case .networkConnectionLost, .notConnectedToInternet: return .disconnected
        default: return .connection(error.localizedDescription)
        }
    }

    /// Maps an HTTP status the server should not have sent to an error.
    private func failure(_ status: Int, path: String) -> RemoteError {
        switch status {
        case 401, 403: return .permissionDenied(path)
        case 404, 410: return .noSuchFile(path)
        // WebDAV answers 409 when the folder a new item goes into is missing.
        case 409: return .noSuchFile(RemotePath.parent(path))
        case 405, 412: return .failure("“\((path as NSString).lastPathComponent)” already exists.")
        case 423: return .failure("“\((path as NSString).lastPathComponent)” is locked on the server.")
        case 507: return .failure("The server is out of space.")
        default: return .failure("The server answered HTTP \(status).")
        }
    }

    // MARK: - Transfers

    /// A download or upload in flight. The session delegate fills it in on the
    /// session's queue while the calling thread waits on `done`.
    private final class Transfer: @unchecked Sendable {
        /// Receives bytes moved since the last call; false stops the transfer.
        let onBytes: (Int64) -> Bool
        /// Where a download's body goes.
        var handle: FileHandle?
        var response: HTTPURLResponse?
        /// What the session or a failed write reported.
        var error: Error?
        /// `onBytes` asked to stop.
        var stopped = false
        let done = DispatchSemaphore(value: 0)

        init(onBytes: @escaping (Int64) -> Bool) { self.onBytes = onBytes }
    }

    private let transferLock = NSLock()
    private var transfers: [Int: Transfer] = [:]

    private func transfer(for task: URLSessionTask) -> Transfer? {
        transferLock.lock(); defer { transferLock.unlock() }
        return transfers[task.taskIdentifier]
    }

    /// Runs a task to the end and returns its answer, throwing for a stop, a
    /// network failure or a status that is not 2xx.
    @discardableResult
    private func run(_ task: URLSessionTask, _ transfer: Transfer, path: String) throws -> HTTPURLResponse {
        transferLock.lock(); transfers[task.taskIdentifier] = transfer; transferLock.unlock()
        task.resume()
        transfer.done.wait()
        transferLock.lock(); transfers[task.taskIdentifier] = nil; transferLock.unlock()
        if transfer.stopped { throw RemoteError.cancelled }
        if let error = transfer.error { throw Self.remoteError(error, path: path) }
        guard let response = transfer.response else { throw RemoteError.disconnected }
        guard (200..<300).contains(response.statusCode) else { throw failure(response.statusCode, path: path) }
        return response
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        transfer(for: dataTask)?.response = response as? HTTPURLResponse
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        // An error page is not the file, so only a successful answer is written.
        guard let transfer = transfer(for: dataTask), let handle = transfer.handle,
              transfer.response.map({ (200..<300).contains($0.statusCode) }) == true else { return }
        do { try handle.write(contentsOf: data) } catch {
            transfer.error = error
            dataTask.cancel()
            return
        }
        if !transfer.onBytes(Int64(data.count)) {
            transfer.stopped = true
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        guard let transfer = transfer(for: task) else { return }
        if !transfer.onBytes(bytesSent) {
            transfer.stopped = true
            task.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        // Plain requests report through their completion handler instead.
        guard let transfer = transfer(for: task) else { return }
        if transfer.error == nil { transfer.error = error }
        if transfer.response == nil { transfer.response = task.response as? HTTPURLResponse }
        transfer.done.signal()
    }

    private func propfind(_ path: String, depth: Int, directory: Bool) throws -> [Resource]? {
        var request = request("PROPFIND", path, directory: directory)
        request.setValue("\(depth)", forHTTPHeaderField: "Depth")
        request.setValue("application/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.propfindBody
        let (response, body) = try send(request, path: path)
        if response.statusCode == 404 { return nil }
        guard response.statusCode == 207 else { throw failure(response.statusCode, path: path) }
        guard let resources = Self.parseMultiStatus(body) else {
            throw RemoteError.failure("The server sent a listing that could not be read.")
        }
        return resources
    }

    // MARK: - RemoteFileSystem

    /// WebDAV has no home folder; a server opens at its root. Asking for it
    /// makes a request, so a wrong password shows when connecting rather than
    /// as an empty folder. Other answers are left for the listing to report: a
    /// share often forbids its root while the folder below it is fine.
    func home() throws -> String {
        var request = request("PROPFIND", "/", directory: true)
        request.setValue("0", forHTTPHeaderField: "Depth")
        request.setValue("application/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.propfindBody
        if try send(request, path: "/").response.statusCode == 401 {
            throw RemoteError.connection("The server did not accept the user name and password.")
        }
        return "/"
    }

    func list(_ path: String) throws -> [RemoteEntry] {
        let folder = RemotePath.normalize(path.isEmpty ? "/" : path)
        guard let resources = try propfind(folder, depth: 1, directory: true) else { throw RemoteError.noSuchFile(path) }
        // A depth 1 answer includes the folder itself, which is not one of its children.
        return resources.compactMap { resource in
            let child = RemotePath.normalize(resource.path)
            guard child != folder, child != "/" else { return nil }
            return Self.entry(resource, name: (child as NSString).lastPathComponent)
        }
    }

    func stat(_ path: String) throws -> RemoteEntry? {
        let target = RemotePath.normalize(path.isEmpty ? "/" : path)
        guard let resource = try propfind(target, depth: 0, directory: false)?.first else { return nil }
        return Self.entry(resource, name: (target as NSString).lastPathComponent)
    }

    func download(_ path: String, to local: URL, progress: (Int64) -> Bool) throws {
        let fileManager = FileManager.default
        guard fileManager.createFile(atPath: local.path, contents: nil),
              let handle = try? FileHandle(forWritingTo: local) else {
            throw RemoteError.failure("Cannot create “\(local.lastPathComponent)”.")
        }
        var finished = false
        defer {
            try? handle.close()
            if !finished { try? fileManager.removeItem(at: local) }
        }
        try withoutActuallyEscaping(progress) { onBytes in
            let transfer = Transfer(onBytes: onBytes)
            transfer.handle = handle
            _ = try run(session.dataTask(with: request("GET", path)), transfer, path: path)
        }
        finished = true
    }

    func upload(_ local: URL, to path: String, progress: (Int64) -> Bool) throws {
        try withoutActuallyEscaping(progress) { onBytes in
            _ = try run(session.uploadTask(with: request("PUT", path), fromFile: local), Transfer(onBytes: onBytes), path: path)
        }
    }

    /// Sends a request that has no interesting body and checks the status.
    private func perform(_ request: URLRequest, path: String) throws {
        try check(try send(request, path: path).response, path: path)
    }

    private func check(_ response: HTTPURLResponse, path: String) throws {
        // 207 on a DELETE or COPY means the server did some of it and listed what failed.
        if response.statusCode == 207 { throw RemoteError.failure("The server could not finish the operation on every item.") }
        guard (200..<300).contains(response.statusCode) else { throw failure(response.statusCode, path: path) }
    }

    /// The `Destination` header for a MOVE or COPY: an absolute URL.
    private func destination(_ path: String) -> String {
        request("MOVE", path).url?.absoluteString ?? path
    }

    func makeDirectory(_ path: String) throws {
        try perform(request("MKCOL", path, directory: true), path: path)
    }

    func removeFile(_ path: String) throws {
        try perform(request("DELETE", path), path: path)
    }

    func removeDirectory(_ path: String) throws {
        try perform(request("DELETE", path, directory: true), path: path)
    }

    /// A collection is deleted with everything in it by one DELETE.
    func removeTreeOnServer(_ path: String) throws -> Bool {
        try removeDirectory(path)
        return true
    }

    func rename(_ path: String, to newPath: String) throws {
        try perform(movingOrCopying("MOVE", path, to: newPath), path: newPath)
    }

    func copyOnServer(_ path: String, to newPath: String) throws -> Bool {
        let (response, _) = try send(movingOrCopying("COPY", path, to: newPath), path: newPath)
        // A server without COPY answers 501 or 405 (a name clash is 412); the
        // caller downloads and uploads instead.
        if response.statusCode == 501 || response.statusCode == 405 { return false }
        try check(response, path: newPath)
        return true
    }

    /// `Overwrite: F` makes the server refuse to replace something, the way
    /// Lister's other remote renames and copies do; a clash is settled before.
    private func movingOrCopying(_ method: String, _ path: String, to newPath: String) -> URLRequest {
        var request = request(method, path)
        request.setValue(destination(newPath), forHTTPHeaderField: "Destination")
        request.setValue("F", forHTTPHeaderField: "Overwrite")
        return request
    }

    private static func entry(_ resource: Resource, name: String) -> RemoteEntry {
        RemoteEntry(name: name, isDirectory: resource.isDirectory, size: resource.isDirectory ? 0 : resource.size,
                    modified: resource.modified)
    }

    // MARK: - Signing in

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let method = challenge.protectionSpace.authenticationMethod
        let password = method == NSURLAuthenticationMethodHTTPBasic || method == NSURLAuthenticationMethodHTTPDigest
            || method == NSURLAuthenticationMethodNTLM
        guard password else { return completionHandler(.performDefaultHandling, nil) }
        // A second challenge means the first answer was wrong. Answering with no
        // credential lets the 401 reach the caller; cancelling the challenge would
        // surface as a plain "cancelled" instead.
        guard challenge.previousFailureCount == 0, let user = endpoint.user else {
            return completionHandler(.performDefaultHandling, nil)
        }
        completionHandler(.useCredential, URLCredential(user: user, password: credentials.password ?? "", persistence: .none))
    }

    // MARK: - Multi-Status

    /// One `response` of a 207 answer.
    struct Resource: Equatable {
        /// The decoded path from the `href`.
        var path: String
        var isDirectory = false
        var size: Int64 = 0
        var modified: Date?
    }

    /// Reads a `207 Multi-Status` body, or nil when it is not XML. Prefixes do
    /// not matter: elements are matched by their `DAV:` namespace.
    static func parseMultiStatus(_ data: Data) -> [Resource]? {
        let reader = MultiStatusReader()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.delegate = reader
        guard parser.parse() else { return nil }
        return reader.resources
    }

    private final class MultiStatusReader: NSObject, XMLParserDelegate {
        var resources: [Resource] = []
        private var current: Resource?
        /// What the `propstat` being read says; applied only if its status is 2xx.
        private var found = Resource(path: "")
        private var foundSize: Int64?
        private var foundDate: Date?
        private var statusOK = true
        private var text = ""

        /// `getlastmodified` is an HTTP date; some servers send ISO 8601 instead.
        private let httpDates: [DateFormatter] = ["EEE, dd MMM yyyy HH:mm:ss zzz", "EEEE, dd-MMM-yy HH:mm:ss zzz",
                                                  "EEE MMM d HH:mm:ss yyyy"].map { format in
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(identifier: "GMT")
            formatter.dateFormat = format
            return formatter
        }
        private let iso = ISO8601DateFormatter()

        private func date(_ value: String) -> Date? {
            for formatter in httpDates { if let date = formatter.date(from: value) { return date } }
            return iso.date(from: value)
        }

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String: String]) {
            guard namespaceURI == "DAV:" else { return }
            text = ""
            switch name {
            case "response": current = Resource(path: "")
            case "propstat":
                found = Resource(path: "")
                foundSize = nil
                foundDate = nil
                statusOK = true
            case "collection": found.isDirectory = true
            default: break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            guard namespaceURI == "DAV:" else { return }
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            switch name {
            case "href":
                // Only the first href names the resource; later ones are a
                // `location` or a redirect target.
                if current?.path.isEmpty == true { current?.path = Self.path(fromHref: value) }
            case "getcontentlength": foundSize = Int64(value)
            case "getlastmodified": foundDate = date(value)
            case "status":
                // "HTTP/1.1 200 OK"; anything but 2xx means the properties are not real.
                let code = value.split(separator: " ").dropFirst().first.flatMap { Int($0) } ?? 200
                statusOK = (200..<300).contains(code)
            case "propstat":
                guard statusOK else { break }
                if found.isDirectory { current?.isDirectory = true }
                if let foundSize { current?.size = foundSize }
                if let foundDate { current?.modified = foundDate }
            case "response":
                if let finished = current, !finished.path.isEmpty { resources.append(finished) }
                current = nil
            default: break
            }
            text = ""
        }

        /// An `href` is an absolute URL or an absolute path, percent-encoded.
        private static func path(fromHref href: String) -> String {
            var path = href
            if href.contains("://"), let components = URLComponents(string: href) { path = components.percentEncodedPath }
            return path.removingPercentEncoding ?? path
        }
    }
}

private extension String {
    /// A path ready for a URL: spaces and other reserved characters escaped,
    /// slashes kept.
    var addingPathEncoding: String { addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? self }
}
