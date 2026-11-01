import Foundation

/// A WebDAV client over `URLSession`.
///
/// A folder is listed with one `PROPFIND` that asks for every child's type,
/// size and date, so a folder of thousands costs one round trip. Mounting the
/// share through macOS answers the same question with a request per file.
final class WebDAVClient: NSObject, RemoteFileSystem, URLSessionTaskDelegate {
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
        } catch let error as URLError {
            switch error.code {
            case .cancelled: throw RemoteError.cancelled
            case .userCancelledAuthentication: throw RemoteError.permissionDenied(path)
            case .networkConnectionLost, .notConnectedToInternet: throw RemoteError.disconnected
            default: throw RemoteError.connection(error.localizedDescription)
            }
        }
    }

    /// Maps an HTTP status the server should not have sent to an error.
    private func failure(_ status: Int, path: String) -> RemoteError {
        switch status {
        case 401, 403: return .permissionDenied(path)
        case 404, 410: return .noSuchFile(path)
        default: return .failure("The server answered HTTP \(status).")
        }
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

    /// WebDAV has no home folder; a server opens at its root.
    func home() throws -> String { "/" }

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

    func download(_ path: String, to local: URL, progress: (Int64) -> Bool) throws { throw RemoteError.unsupported("Downloading over WebDAV") }
    func upload(_ local: URL, to path: String, progress: (Int64) -> Bool) throws { throw RemoteError.unsupported("Uploading over WebDAV") }
    func makeDirectory(_ path: String) throws { throw RemoteError.unsupported("Creating a folder over WebDAV") }
    func removeFile(_ path: String) throws { throw RemoteError.unsupported("Deleting over WebDAV") }
    func removeDirectory(_ path: String) throws { throw RemoteError.unsupported("Deleting over WebDAV") }
    func rename(_ path: String, to newPath: String) throws { throw RemoteError.unsupported("Renaming over WebDAV") }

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
        // A second challenge means the first answer was wrong; stop asking so the
        // 401 reaches the caller instead of looping.
        guard challenge.previousFailureCount == 0, let user = endpoint.user else {
            return completionHandler(.cancelAuthenticationChallenge, nil)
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
