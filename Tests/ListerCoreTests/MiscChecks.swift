import Foundation

// Debug log, script files, text sniffing, file info, SQLite signature and media summary.
// Moved out of main.swift unchanged; main.swift calls runMiscChecks().

func runMiscChecks() {
    // MARK: - Debug log
    if want("Debug log") {
        let log = DebugLog(capacity: 3)
        let start = Date(timeIntervalSince1970: 0)
        for index in 1...4 {
            log.log(index == 4 ? .error : .info, "Remote", "event \(index)", date: start)
        }
        checkEqual(log.entries.map(\.message), ["event 2", "event 3", "event 4"], "debug log: keeps only the newest entries")
        checkEqual(log.entries.map(\.id), [2, 3, 4], "debug log: ids keep counting past dropped entries")
        let entry = log.log(.warning, "Function", "Go nowhere", detail: "  line one\nline two\n")
        checkEqual(entry.detail, "line one\nline two", "debug log: detail is trimmed")
        check(entry.text.hasSuffix("[Warning] Function: Go nowhere\n    line one\n    line two"), "debug log: copied text indents detail")
        check(entry.matches(minimum: .warning), "debug log: a warning passes a warning filter")
        check(!entry.matches(minimum: .error), "debug log: a warning fails an error filter")
        check(entry.matches(minimum: .debug, search: "LINE TWO"), "debug log: search looks in detail, ignoring case")
        check(!entry.matches(minimum: .debug, category: "Remote"), "debug log: category filter")
        check(log.log(.info, "X", "y", detail: "  ").detail == nil, "debug log: blank detail is dropped")
        log.clear()
        check(log.entries.isEmpty, "debug log: clear empties it")

        let sessions = RemoteSessions()
        sessions.connector = { _, _ in throw RemoteError.connection("Connection refused") }
        let endpoint = RemoteEndpoint(scheme: .ftp, user: "me", host: "debuglog.invalid", port: nil)
        _ = try? sessions.withConnection(endpoint) { _ in true }
        let logged = DebugLog.shared.entries.last
        checkEqual(logged?.level, .error, "debug log: a failed connection is logged as an error")
        check(logged?.message.contains("me@debuglog.invalid") == true && logged?.message.contains("Connection refused") == true,
              "debug log: the failed connection names the server and reason")
    }

    // MARK: - Script files
    if want("Script files") {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("lister-scriptfiles-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: root.appendingPathComponent("b/c"), withIntermediateDirectories: true)
        try? Data("hello".utf8).write(to: root.appendingPathComponent("a.txt"))
        try? Data().write(to: root.appendingPathComponent("b/c/d.txt"))
        try? Data().write(to: root.appendingPathComponent(".hidden"))
        defer { try? FileManager.default.removeItem(at: root) }

        checkEqual(try? ScriptFiles.hash(root.appendingPathComponent("a.txt"), algorithm: "SHA-256"),
                   "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824", "script files: sha256 of a file")
        check((try? ScriptFiles.hash(root.appendingPathComponent("a.txt"), algorithm: "crc")) == nil, "script files: unknown hash throws")
        let all = (try? ScriptFiles.Walk().run(root)) ?? []
        checkEqual(all.map(\.relativePath), ["a.txt", "b", "b/c", "b/c/d.txt"], "script files: walk is depth first in name order")
        checkEqual(all.map(\.depth), [1, 1, 2, 3], "script files: walk records depth")
        checkEqual(((try? ScriptFiles.Walk(maxDepth: 2).run(root)) ?? []).count, 3, "script files: walk stops at maxDepth")
        check(((try? ScriptFiles.Walk(hidden: true).run(root)) ?? []).contains { $0.relativePath == ".hidden" },
              "script files: walk includes hidden files when asked")
        check((try? ScriptFiles.Walk(limit: 3).run(root)) == nil, "script files: walk throws past its limit")
    }

    // MARK: - Text sniffing
    if want("Text sniffing") {
        func sniff(_ bytes: [UInt8]) -> String? { TextSniffer.decode(prefix: Data(bytes)) }
        func sniff(_ text: String) -> String? { sniff(Array(text.utf8)) }

        checkEqual(sniff([]), "", "sniff: an empty file is text")
        checkEqual(sniff("package main\n\nfunc main() {}\n"), "package main\n\nfunc main() {}\n", "sniff: source code is text")
        checkEqual(sniff("naïve – 日本語 🙂\n"), "naïve – 日本語 🙂\n", "sniff: multi-byte UTF-8 is text")
        checkEqual(sniff("tab\tand\u{1B}[0m escape\r\n"), "tab\tand\u{1B}[0m escape\r\n", "sniff: tabs, CRLF and escapes are allowed")
        // A prefix cuts a file anywhere, including inside a character.
        let cut = Array("日本".utf8).dropLast(1)
        checkEqual(sniff(Array("ok ".utf8) + cut), "ok 日", "sniff: a character cut at the end is forgiven")
        check(sniff([0x6F, 0x6B, 0x80, 0x6F]) == nil, "sniff: invalid UTF-8 in the middle is binary")
        check(sniff([0x61, 0x00, 0x62]) == nil, "sniff: a NUL byte is binary")
        check(sniff([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) == nil, "sniff: a PNG header is binary")
        check(sniff(Array(repeating: 0x01, count: 20) + Array("text".utf8)) == nil, "sniff: mostly control bytes are binary")
        checkEqual(sniff([0xEF, 0xBB, 0xBF] + Array("hi".utf8)), "hi", "sniff: a UTF-8 BOM is dropped")
        checkEqual(sniff([0xFF, 0xFE, 0x68, 0x00, 0x69, 0x00]), "hi", "sniff: UTF-16 with a BOM is text")
        checkEqual(sniff([0xFF, 0xFE, 0x68, 0x00, 0x69]), "h", "sniff: a UTF-16 prefix cut mid-unit is text")

        func route(_ name: String) -> FileTypes.PreviewRoute {
            FileTypes.previewRoute(of: FileItem(url: URL(fileURLWithPath: "/r/\(name)"), name: name, isDirectory: false, kind: "File"))
        }
        checkEqual(route("main.swift"), .text, "route: Swift source is shown as text")
        checkEqual(route("photo.png"), .quickLook, "route: images go to Quick Look")
        checkEqual(route("doc.pdf"), .quickLook, "route: PDFs go to Quick Look")
        checkEqual(route("config.yaml"), .text, "route: YAML is shown as text")
        checkEqual(route("data.json"), .text, "route: JSON is shown as text")
        checkEqual(route("go.mod"), .sniff, "route: go.mod (a tracker-music extension) is sniffed")
        checkEqual(route("app.ts"), .sniff, "route: app.ts (a video extension) is sniffed")
        checkEqual(route("clip.mp4"), .sniff, "route: video is sniffed, then goes to Quick Look")
        checkEqual(route("logo.svg"), .quickLook, "route: SVG is drawn by Quick Look")
        checkEqual(route("notes.txt"), .quickLook, "route: plain text stays with Quick Look")
        func textRoute(_ name: String) -> FileTypes.PreviewRoute {
            FileTypes.previewRoute(of: FileItem(url: URL(fileURLWithPath: "/r/\(name)"), name: name, isDirectory: false, kind: "File"),
                                   plainTextAsText: true)
        }
        checkEqual(textRoute("notes.txt"), .text, "route: plain text goes to the text view when asked")
        checkEqual(textRoute("server.log"), .text, "route: a log goes to the text view when asked")
        checkEqual(textRoute("doc.rtf"), .quickLook, "route: RTF still goes to Quick Look when plain text is asked for")
        checkEqual(textRoute("photo.png"), .quickLook, "route: images are unaffected by the plain text option")
        checkEqual(route("doc.rtf"), .quickLook, "route: RTF stays with Quick Look")
        checkEqual(route("page.html"), .quickLook, "route: HTML stays with Quick Look")
        checkEqual(route("Makefile"), .sniff, "route: a file with no extension is sniffed")
        checkEqual(route("file.lister-no-such-type"), .sniff, "route: an unknown extension is sniffed")
    }

    // MARK: - File info line
    if want("File info line") {
        func item(kind: String, size: Int64, modified: Date?) -> FileItem {
            FileItem(url: URL(fileURLWithPath: "/r/a.png"), name: "a.png", isDirectory: false,
                     size: size, modified: modified, kind: kind)
        }
        let when = Date(timeIntervalSince1970: 1_700_000_000)
        let full = FileInfoLine.details(for: item(kind: "PNG image", size: 2048, modified: when), pixels: (640, 480))
        check(full.hasPrefix("PNG image · "), "info line: starts with the kind")
        check(full.contains("640 × 480"), "info line: shows the pixel size")
        check(full.hasSuffix(Format.date(when)), "info line: ends with the modified date")
        let bare = FileInfoLine.details(for: item(kind: "", size: 0, modified: nil))
        checkEqual(bare, "0 bytes", "info line: leaves out an empty kind, pixels and date")
    }

    // MARK: - SQLite signature
    if want("SQLite signature") {
        let header = Array("SQLite format 3\0".utf8)
        check(SQLiteSignature.matches(prefix: Data(header + [0x10, 0x00, 0x01])), "sqlite: the header is recognised")
        check(!SQLiteSignature.matches(prefix: Data(header.dropLast())), "sqlite: a cut header is not")
        check(!SQLiteSignature.matches(prefix: Data("SQLite format 4\0".utf8)), "sqlite: another version is not")
        check(!SQLiteSignature.matches(prefix: Data()), "sqlite: empty data is not")
        // Data slices keep their original indices; the check must not depend on them.
        let slice = Data([0xFF] + header + [0x01]).dropFirst()
        check(SQLiteSignature.matches(prefix: slice), "sqlite: a slice is recognised")
    }

    // MARK: - Media summary
    if want("Media summary") {
        let json = """
        {"streams": [
          {"codec_type": "video", "codec_name": "h264", "width": 1920, "height": 1080, "avg_frame_rate": "24000/1001"},
          {"codec_type": "audio", "codec_name": "aac", "channels": 2, "sample_rate": "48000", "tags": {"language": "eng"}},
          {"codec_type": "audio", "codec_name": "ac3", "channels": 6, "sample_rate": "44100", "tags": {"language": "und"}},
          {"codec_type": "subtitle", "codec_name": "subrip", "tags": {"language": "ger"}},
          {"codec_type": "attachment", "codec_name": "ttf"}
        ],
        "format": {"format_long_name": "Matroska / WebM", "duration": "3723.4", "bit_rate": "4200000"}}
        """
        let lines = MediaSummary.lines(fromFFProbe: Data(json.utf8))
        checkEqual(lines, [
            "Matroska / WebM · 1:02:03 · 4.2 Mb/s",
            "Video: h264, 1920 × 1080, 23.98 fps",
            "Audio: aac, stereo, 48 kHz, eng",
            "Audio: ac3, 6 channels, 44.1 kHz",
            "Subtitles: subrip, ger",
        ], "media summary: container, video, audio and subtitle lines")
        checkEqual(MediaSummary.lines(fromFFProbe: Data("not json".utf8)), [], "media summary: garbage gives no lines")
        let still = #"{"streams": [{"codec_type": "video", "codec_name": "mjpeg", "width": 8, "height": 8, "avg_frame_rate": "0/0"}]}"#
        checkEqual(MediaSummary.lines(fromFFProbe: Data(still.utf8)), ["Video: mjpeg, 8 × 8"],
                   "media summary: a still has no frame rate")
        let many = #"{"streams": ["# + Array(repeating: #"{"codec_type": "subtitle", "codec_name": "srt"}"#, count: 12)
            .joined(separator: ",") + "]}"
        let capped = MediaSummary.lines(fromFFProbe: Data(many.utf8))
        check(capped.count == 11 && capped.last == "… and 2 more streams", "media summary: long stream lists are cut")
    }

}
