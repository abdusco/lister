import Foundation

/// The file display's zoom steps: text, rows, icons and tiles scale together.
public enum DisplayZoom {
    public static let steps: [Double] = [0.75, 0.875, 1, 1.125, 1.25, 1.5, 1.75, 2]
    public static let standard = 1.0

    /// The nearest step to a stored value, so a hand-edited default still lands on one.
    public static func clamp(_ value: Double) -> Double {
        steps.min { abs($0 - value) < abs($1 - value) } ?? standard
    }

    public static func larger(than value: Double) -> Double {
        steps.first { $0 > clamp(value) } ?? steps[steps.count - 1]
    }

    public static func smaller(than value: Double) -> Double {
        steps.last { $0 < clamp(value) } ?? steps[0]
    }
}

/// The Thumbnails view's picture sizes, in points.
public enum ThumbnailSize {
    public static let steps = [64, 96, 128, 160, 192, 256]
    public static let standard = 128

    public static func clamp(_ value: Int) -> Int {
        steps.min { abs($0 - value) < abs($1 - value) } ?? standard
    }

    public static func larger(than value: Int) -> Int {
        steps.first { $0 > clamp(value) } ?? steps[steps.count - 1]
    }

    public static func smaller(than value: Int) -> Int {
        steps.last { $0 < clamp(value) } ?? steps[0]
    }
}
