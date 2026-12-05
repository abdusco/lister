import Foundation
import ListerCore
import UniformTypeIdentifiers

/// Describes a file the viewer pane can't preview, using tools already on the
/// Mac: `ffprobe` (when installed) for audio and video, and `file` for the rest.
enum FileSummary {
    private static let timeout: TimeInterval = 5
    private static let ffprobe = ["/opt/homebrew/bin/ffprobe", "/usr/local/bin/ffprobe"]
        .first { FileManager.default.isExecutableFile(atPath: $0) }
    private static let mediaExtensions: Set<String> = [
        "mkv", "webm", "avi", "flv", "wmv", "m2ts", "mts", "vob", "mpg", "mpeg",
        "mp4", "m4v", "mov", "ogv", "3gp", "rmvb", "asf", "divx", "f4v",
        "flac", "ogg", "opus", "wma", "ape", "wv", "mka", "mp3", "m4a", "aac", "wav", "aif", "aiff", "ac3", "dts",
    ]

    private static func isLikelyMedia(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if mediaExtensions.contains(ext) { return true }
        if !ext.isEmpty, let type = UTType(filenameExtension: ext), type.conforms(to: .audiovisualContent) {
            return true
        }
        return false
    }

    /// Runs the tools, so call it off the main thread. Empty when neither helps.
    static func lines(for url: URL, onProcess: (@Sendable (Process) -> Void)? = nil) -> [String] {
        if let ffprobe, isLikelyMedia(url),
           let output = run(ffprobe, ["-v", "quiet", "-print_format", "json",
                                      "-show_format", "-show_streams", url.path], onProcess: onProcess) {
            let lines = MediaSummary.lines(fromFFProbe: output)
            if !lines.isEmpty { return lines }
        }
        guard let output = run("/usr/bin/file", ["-b", url.path], onProcess: onProcess),
              let text = String(data: output, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return [] }
        return [text]
    }

    /// Standard output of a finished tool, or nil if it failed or ran too long.
    private static func run(_ path: String, _ arguments: [String], onProcess: (@Sendable (Process) -> Void)?) -> Data? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        onProcess?(process)
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
            if process.isRunning { process.terminate() }
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 ? data : nil
    }
}
