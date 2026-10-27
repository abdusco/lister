import Foundation

/// Runs a program for a script, like Python's `subprocess.run`: arguments are
/// an array (no shell), output is captured, and a timeout kills the process.
final class ScriptProcess {
    struct Options {
        var cwd: URL?
        var env: [String: String] = [:]
        var input: String?
        var timeout: TimeInterval
    }

    struct Result {
        var code: Int32
        var stdout: String
        var stderr: String
        var timedOut: Bool
        var signal: Int32?

        var dictionary: [String: Any] {
            var value: [String: Any] = ["code": code, "stdout": stdout, "stderr": stderr, "timedOut": timedOut,
                                        "ok": code == 0 && !timedOut && signal == nil]
            value["signal"] = signal.map { NSNumber(value: $0) } ?? NSNull()
            return value
        }
    }

    enum Failure: Error, CustomStringConvertible {
        case noProgram, notFound(String), launch(String)
        var description: String {
            switch self {
            case .noProgram: return "exec needs a non-empty array of arguments"
            case .notFound(let name): return "\(name): command not found"
            case .launch(let message): return message
            }
        }
    }

    /// Apps started from the Dock get a bare PATH; include the usual tool folders.
    static let extraPaths = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]

    static func locate(_ name: String, path: String?) -> URL? {
        if name.contains("/") {
            return FileManager.default.isExecutableFile(atPath: name) ? URL(fileURLWithPath: name) : nil
        }
        let folders = (path ?? "").split(separator: ":").map(String.init) + extraPaths
        return folders.lazy.map { URL(fileURLWithPath: $0).appendingPathComponent(name) }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    /// Starts the process; `completion` runs on the main queue.
    static func start(_ arguments: [String], options: Options, queue: DispatchQueue = .main,
                      completion: @escaping (Result) -> Void) throws {
        guard let name = arguments.first, !name.isEmpty else { throw Failure.noProgram }
        var environment = ProcessInfo.processInfo.environment
        environment.merge(options.env) { _, new in new }
        guard let executable = locate(name, path: environment["PATH"]) else { throw Failure.notFound(name) }

        let process = Process()
        process.executableURL = executable
        process.arguments = Array(arguments.dropFirst())
        process.environment = environment
        if let cwd = options.cwd { process.currentDirectoryURL = cwd }
        let out = Pipe(), err = Pipe(), input = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = options.input == nil ? FileHandle.nullDevice : input

        let group = DispatchGroup()
        var stdout = Data(), stderr = Data()
        // Read on background queues so a chatty process never fills a pipe and stalls.
        for (pipe, isOut) in [(out, true), (err, false)] {
            group.enter()
            DispatchQueue.global().async {
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                if isOut { stdout = data } else { stderr = data }
                group.leave()
            }
        }
        group.enter()
        process.terminationHandler = { _ in group.leave() }

        do { try process.run() } catch { throw Failure.launch("\(name): \(error.localizedDescription)") }
        if let text = options.input {
            DispatchQueue.global().async {
                input.fileHandleForWriting.write(Data(text.utf8))
                try? input.fileHandleForWriting.close()
            }
        }

        var timedOut = false
        let timer = DispatchWorkItem {
            guard process.isRunning else { return }
            timedOut = true
            process.terminate()
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
                if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + options.timeout, execute: timer)

        group.notify(queue: queue) {
            timer.cancel()
            let signaled = process.terminationReason == .uncaughtSignal
            completion(Result(code: signaled ? -1 : process.terminationStatus,
                              stdout: String(decoding: stdout, as: UTF8.self),
                              stderr: String(decoding: stderr, as: UTF8.self),
                              timedOut: timedOut,
                              signal: signaled ? process.terminationStatus : nil))
        }
    }

    /// Blocks the caller until the process ends. Nothing else runs meanwhile,
    /// so no other script code can interleave with a synchronous call.
    static func run(_ arguments: [String], options: Options) throws -> Result {
        var result: Result?
        let done = DispatchSemaphore(value: 0)
        try start(arguments, options: options, queue: .global()) { result = $0; done.signal() }
        done.wait()
        return result!
    }
}
