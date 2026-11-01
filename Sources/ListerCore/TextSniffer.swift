import Foundation

/// Decides whether the start of a file is plain text, from its bytes rather
/// than its name, so source files with no registered type (`.go`, `.zig`,
/// Makefiles) still read as text.
public enum TextSniffer {

    /// How much of a file to look at.
    public static let prefixLength = 8192

    /// Control characters allowed before a prefix counts as binary, as a
    /// fraction of its bytes.
    private static let controlLimit = 0.01

    /// The prefix decoded as text, or nil when it looks binary. A multi-byte
    /// character cut off at the end of the prefix is not an error: the prefix
    /// is a slice of a longer file.
    public static func decode(prefix data: Data) -> String? {
        if data.isEmpty { return "" }
        let bytes = [UInt8](data)
        if let (encoding, skip, unit) = byteOrderMark(bytes) {
            // A prefix may end between the two or four bytes of a character.
            let body = bytes.dropFirst(skip)
            return String(bytes: body.dropLast(body.count % unit), encoding: encoding)
        }
        if bytes.contains(0) { return nil }
        guard let text = validUTF8(bytes) else { return nil }
        let controls = bytes.filter { $0 < 0x20 && ![0x09, 0x0A, 0x0C, 0x0D, 0x1B].contains($0) }.count
        return Double(controls) / Double(bytes.count) < controlLimit ? text : nil
    }

    public static func isText(prefix data: Data) -> Bool { decode(prefix: data) != nil }

    /// The encoding, the BOM's length and the size of one code unit.
    private static func byteOrderMark(_ b: [UInt8]) -> (String.Encoding, Int, Int)? {
        if b.starts(with: [0xEF, 0xBB, 0xBF]) { return (.utf8, 3, 1) }
        if b.starts(with: [0xFF, 0xFE, 0x00, 0x00]) { return (.utf32LittleEndian, 4, 4) }
        if b.starts(with: [0x00, 0x00, 0xFE, 0xFF]) { return (.utf32BigEndian, 4, 4) }
        if b.starts(with: [0xFF, 0xFE]) { return (.utf16LittleEndian, 2, 2) }
        if b.starts(with: [0xFE, 0xFF]) { return (.utf16BigEndian, 2, 2) }
        return nil
    }

    /// Strict UTF-8 decoding that forgives an incomplete character at the end.
    private static func validUTF8(_ bytes: [UInt8]) -> String? {
        if let text = String(bytes: bytes, encoding: .utf8) { return text }
        // Only a lead byte followed by too few continuation bytes at the very
        // end is a cut character; anything else is invalid.
        var start = bytes.count - 1
        while start > 0, bytes.count - start < 4, bytes[start] & 0xC0 == 0x80 { start -= 1 }
        let lead = bytes[start]
        let needed = lead >= 0xF0 ? 4 : lead >= 0xE0 ? 3 : lead >= 0xC0 ? 2 : 0
        guard needed > bytes.count - start else { return nil }
        return String(bytes: bytes.prefix(start), encoding: .utf8)
    }
}
