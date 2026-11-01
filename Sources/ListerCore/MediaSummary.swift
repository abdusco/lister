import Foundation

/// A short description of an audio or video file, from `ffprobe -print_format json
/// -show_format -show_streams`. The viewer pane shows it for formats Quick Look
/// can't preview.
public enum MediaSummary {
    private static let maxStreamLines = 10

    /// One line for the container (name, duration, bit rate), then one per
    /// video, audio and subtitle stream. Empty when the data isn't ffprobe's
    /// output or lists nothing.
    public static func lines(fromFFProbe data: Data) -> [String] {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return [] }
        let streams = (root["streams"] as? [[String: Any]]) ?? []
        var lines: [String] = []

        if let format = root["format"] as? [String: Any] {
            var parts: [String] = []
            if let name = (format["format_long_name"] ?? format["format_name"]) as? String { parts.append(name) }
            if let seconds = number(format["duration"]) { parts.append(duration(seconds)) }
            if let rate = number(format["bit_rate"]), rate > 0 { parts.append(bitRate(rate)) }
            if !parts.isEmpty { lines.append(parts.joined(separator: " · ")) }
        }

        var streamLines: [String] = []
        for stream in streams {
            let codec = (stream["codec_name"] as? String) ?? "unknown"
            let language = ((stream["tags"] as? [String: Any])?["language"] as? String)
                .flatMap { $0 == "und" ? nil : $0 }
            var parts = [codec]
            switch stream["codec_type"] as? String {
            case "video":
                // Cover art is a "video" stream too; it has no frame rate worth showing.
                if let width = number(stream["width"]), let height = number(stream["height"]) {
                    parts.append("\(Int(width)) × \(Int(height))")
                }
                if let fps = frameRate(stream["avg_frame_rate"]) { parts.append("\(fps) fps") }
                streamLines.append("Video: " + parts.joined(separator: ", "))
            case "audio":
                if let channels = number(stream["channels"]) { parts.append(channelName(Int(channels))) }
                if let hertz = number(stream["sample_rate"]), hertz > 0 {
                    parts.append("\(trimmed(hertz / 1000)) kHz")
                }
                if let language { parts.append(language) }
                streamLines.append("Audio: " + parts.joined(separator: ", "))
            case "subtitle":
                if let language { parts.append(language) }
                streamLines.append("Subtitles: " + parts.joined(separator: ", "))
            default:
                break
            }
        }
        lines += streamLines.prefix(maxStreamLines)
        if streamLines.count > maxStreamLines { lines.append("… and \(streamLines.count - maxStreamLines) more streams") }
        return lines
    }

    /// ffprobe prints most numbers as strings.
    private static func number(_ value: Any?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue }
        if let text = value as? String { return Double(text) }
        return nil
    }

    private static func duration(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        let hours = total / 3600, minutes = total % 3600 / 60, secs = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, secs)
            : String(format: "%d:%02d", minutes, secs)
    }

    private static func bitRate(_ bitsPerSecond: Double) -> String {
        bitsPerSecond >= 1_000_000
            ? "\(trimmed(bitsPerSecond / 1_000_000, places: 1)) Mb/s"
            : "\(Int((bitsPerSecond / 1000).rounded())) kb/s"
    }

    /// "24000/1001" -> "23.98". Nil for "0/0", which ffprobe gives for stills.
    private static func frameRate(_ value: Any?) -> String? {
        guard let text = value as? String else { return nil }
        let parts = text.split(separator: "/").compactMap { Double($0) }
        guard parts.count == 2, parts[1] != 0, parts[0] > 0 else { return nil }
        return trimmed(parts[0] / parts[1])
    }

    private static func channelName(_ count: Int) -> String {
        switch count {
        case 1: return "mono"
        case 2: return "stereo"
        default: return "\(count) channels"
        }
    }

    /// 48 -> "48", 23.976 -> "23.98", with no trailing zeros.
    private static func trimmed(_ value: Double, places: Int = 2) -> String {
        var text = String(format: "%.\(places)f", value)
        while text.contains("."), text.hasSuffix("0") || text.hasSuffix(".") { text.removeLast() }
        return text
    }
}
