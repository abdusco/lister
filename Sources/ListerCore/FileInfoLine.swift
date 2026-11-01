import Foundation

/// The one-line summary shown above the viewer pane's preview.
public enum FileInfoLine {
    /// Kind, size, pixel size (for images) and modified date, joined by " · ".
    /// Parts that are unknown are left out.
    public static func details(for item: FileItem, pixels: (width: Int, height: Int)? = nil) -> String {
        var parts: [String] = []
        if !item.kind.isEmpty { parts.append(item.kind) }
        parts.append(Format.bytes(item.size))
        if let pixels { parts.append("\(pixels.width) × \(pixels.height)") }
        if item.modified != nil { parts.append(Format.date(item.modified)) }
        return parts.joined(separator: " · ")
    }
}
