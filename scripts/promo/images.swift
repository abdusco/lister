import AppKit

/// Draws the pictures the promo shots show as thumbnails.
///
/// They are generated rather than committed, so the repository stays text and
/// the pictures can follow a new palette without hunting for assets. Each one is
/// a few gradients and shapes that still read as a picture at thumbnail size.
///
///     swift scripts/promo/images.swift OUTDIR

let folder = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

/// One picture: a size and the drawing that fills it.
struct Picture {
    let name: String
    let width: Int
    let height: Int
    let draw: (CGSize) -> Void
}

extension NSColor {
    static func hex(_ value: UInt32, alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
                green: CGFloat((value >> 8) & 0xFF) / 255,
                blue: CGFloat(value & 0xFF) / 255,
                alpha: alpha)
    }
}

/// Fills the whole picture with a two-colour gradient.
func fill(_ size: CGSize, _ from: NSColor, _ to: NSColor, angle: CGFloat = 90) {
    NSGradient(starting: from, ending: to)?.draw(in: NSRect(origin: .zero, size: size), angle: angle)
}

func rounded(_ rect: NSRect, radius: CGFloat, _ color: NSColor) {
    color.setFill()
    NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
}

func circle(_ center: NSPoint, _ radius: CGFloat, _ color: NSColor) {
    color.setFill()
    NSBezierPath(ovalIn: NSRect(x: center.x - radius, y: center.y - radius,
                                width: radius * 2, height: radius * 2)).fill()
}

let pictures: [Picture] = [
    // A exported design file: a page with a header, text bars and an image box.
    Picture(name: "Homepage mockup.png", width: 1600, height: 1000) { size in
        fill(size, .hex(0xEFEAE3), .hex(0xE3DCD2), angle: 60)
        let page = NSRect(x: 160, y: 90, width: 1280, height: 820)
        rounded(page.offsetBy(dx: 6, dy: -14), radius: 32, .hex(0x1F2933, alpha: 0.12))
        rounded(page, radius: 32, .hex(0xFFFDFA))
        rounded(NSRect(x: 216, y: 800, width: 180, height: 44), radius: 12, .hex(0x1F2933))
        for (index, width) in [520, 400, 300].enumerated() {
            rounded(NSRect(x: 216, y: 700 - CGFloat(index) * 64, width: CGFloat(width), height: 28),
                    radius: 14, .hex(0x1F2933, alpha: index == 0 ? 0.85 : 0.25))
        }
        let box = NSRect(x: 216, y: 140, width: 700, height: 430)
        NSGradient(starting: .hex(0x6C8CFF), ending: .hex(0xB98CFF))?.draw(in: box, angle: 45)
        circle(NSPoint(x: box.maxX - 140, y: box.maxY - 110), 46, .hex(0xFFFFFF, alpha: 0.55))
        for index in 0..<3 {
            rounded(NSRect(x: 970, y: 470 - CGFloat(index) * 120, width: 420, height: 92),
                    radius: 18, .hex(0xF3EFE8))
        }
    },

    // An app icon export: a rounded square with a glyph.
    Picture(name: "App Icon.png", width: 1024, height: 1024) { size in
        let tile = NSRect(x: 92, y: 92, width: 840, height: 840)
        NSGradient(starting: .hex(0x3D6BFF), ending: .hex(0x8E4DFF))?.draw(in: NSBezierPath(roundedRect: tile, xRadius: 190, yRadius: 190), angle: 60)
        rounded(NSRect(x: 300, y: 356, width: 424, height: 312), radius: 54, .hex(0xFFFFFF, alpha: 0.92))
        rounded(NSRect(x: 316, y: 372, width: 392, height: 280), radius: 44, .hex(0x2A2F45))
        circle(NSPoint(x: 512, y: 512), 58, .hex(0xFFFFFF, alpha: 0.85))
    },

    // A photograph-sized gradient with soft shapes.
    Picture(name: "Team offsite.jpg", width: 1600, height: 1067) { size in
        fill(size, .hex(0xFFC38A), .hex(0xE86C82), angle: 35)
        circle(NSPoint(x: 1240, y: 800), 260, .hex(0xFFFFFF, alpha: 0.22))
        circle(NSPoint(x: 320, y: 260), 330, .hex(0x7A3E9D, alpha: 0.28))
        circle(NSPoint(x: 860, y: 540), 150, .hex(0xFFFFFF, alpha: 0.14))
    },

    // A collage of colour swatches, the way a moodboard looks as a thumbnail.
    Picture(name: "Moodboard.jpg", width: 1600, height: 1200) { size in
        fill(size, .hex(0xF5F1EA), .hex(0xE8E1D6))
        let swatches: [UInt32] = [0xE86C82, 0x6C8CFF, 0xFFC38A, 0x2E7D8A, 0x7A3E9D, 0x9FE7E0]
        for (index, colour) in swatches.enumerated() {
            let column = CGFloat(index % 3), row = CGFloat(index / 3)
            rounded(NSRect(x: 110 + column * 470, y: 610 - row * 520, width: 420, height: 440),
                    radius: 28, .hex(colour))
        }
    },

    // A sheet of icon exports on one page.
    Picture(name: "Icon grid.png", width: 1400, height: 1000) { size in
        fill(size, .hex(0xF7F5F1), .hex(0xEBE7DF))
        let colours: [UInt32] = [0x3D6BFF, 0x8E4DFF, 0xE86C82, 0x2E7D8A, 0xFFC38A, 0x7A3E9D,
                                 0x9FE7E0, 0x1F2933]
        for (index, colour) in colours.enumerated() {
            let column = CGFloat(index % 4), row = CGFloat(index / 4)
            let tile = NSRect(x: 130 + column * 300, y: 520 - row * 300, width: 240, height: 240)
            rounded(tile, radius: 56, .hex(colour))
            circle(NSPoint(x: tile.midX, y: tile.midY), 44, .hex(0xFFFFFF, alpha: 0.7))
        }
    },

    // A wide hero image, darker so it contrasts with the icon exports.
    Picture(name: "Hero image.jpg", width: 1920, height: 1200) { size in
        fill(size, .hex(0x0F2A43), .hex(0x2E7D8A), angle: 70)
        for index in 0..<5 {
            let inset = CGFloat(index) * 90
            NSColor.hex(0x9FE7E0, alpha: 0.16).setStroke()
            let path = NSBezierPath(ovalIn: NSRect(x: 400 + inset, y: -300 + inset * 0.4,
                                                   width: 1200, height: 1200))
            path.lineWidth = 6
            path.stroke()
        }
        circle(NSPoint(x: 1560, y: 940), 120, .hex(0xFFD9A0, alpha: 0.75))
    },
]

// A folder's worth of photos from one afternoon: the same composition in
// different light, which is what a grid of thumbnails is there to show.
let palettes: [(UInt32, UInt32, UInt32)] = [
    (0xF7C88B, 0xD4567B, 0x3E2B4D), (0x8FD3C7, 0x2E7D8A, 0x0F2A43),
    (0xFFE3B8, 0xE08E45, 0x4A2B1F), (0xC9B6F2, 0x6C4BB6, 0x221A3A),
    (0xFFB3A7, 0xC1544B, 0x3B1C1C), (0xA8D8F0, 0x3D6BFF, 0x101B44),
]

let photos: [Picture] = palettes.enumerated().map { index, palette in
    Picture(name: String(format: "Offsite %02d.jpg", index + 1), width: 1200, height: 800) { size in
        fill(size, .hex(palette.0), .hex(palette.1), angle: 60 + CGFloat(index) * 25)
        // A horizon, a sun and two guests standing about: enough to read as a
        // photograph at thumbnail size without pretending to be a real one.
        rounded(NSRect(x: 0, y: 0, width: size.width, height: size.height * 0.32),
                radius: 0, .hex(palette.2, alpha: 0.55))
        circle(NSPoint(x: 300 + CGFloat(index) * 120, y: 600), 90, .hex(palette.0, alpha: 0.85))
        for guest in 0..<2 {
            let x = 520 + CGFloat(guest) * 260 + CGFloat(index) * 60
            circle(NSPoint(x: x, y: 300), 46, .hex(palette.2, alpha: 0.75))
            rounded(NSRect(x: x - 62, y: 110, width: 124, height: 160), radius: 58, .hex(palette.2, alpha: 0.75))
        }
    }
}

for picture in pictures + photos {
    guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: picture.width,
                                        pixelsHigh: picture.height, bitsPerSample: 8, samplesPerPixel: 4,
                                        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                        bytesPerRow: 0, bitsPerPixel: 0),
          let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
        FileHandle.standardError.write(Data("images: could not draw \(picture.name)\n".utf8))
        exit(1)
    }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    picture.draw(NSSize(width: picture.width, height: picture.height))
    NSGraphicsContext.restoreGraphicsState()

    let isJPEG = picture.name.hasSuffix(".jpg")
    let data = isJPEG
        ? bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.9])
        : bitmap.representation(using: .png, properties: [:])
    do {
        try data?.write(to: folder.appendingPathComponent(picture.name))
    } catch {
        FileHandle.standardError.write(Data("images: \(picture.name): \(error)\n".utf8))
        exit(1)
    }
}
print("images\t\(folder.path)\t\(pictures.count)")
