import AppKit
import ListerCore

extension SelfTest {
    /// View ▸ Thumbnails: its own view mode, large pictures, size steps, and
    /// Opus's `Set VIEW=Thumbnails`.
    static func verifyThumbnails(_ controller: MainWindowController) {
        var failed = false
        func check(_ value: Bool, _ message: String) {
            print("\(value ? "ok" : "FAIL")\t\(message)")
            if !value { failed = true }
        }
        func settle(_ seconds: TimeInterval = 0.5) {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
        }

        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("lister-thumbs-\(UUID().uuidString)")
        do {
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
            let image = NSImage(size: NSSize(width: 64, height: 48), flipped: false) { rect in
                NSColor.systemOrange.setFill()
                rect.fill()
                return true
            }
            let png = NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .png, properties: [:])!
            try png.write(to: root.appendingPathComponent("picture.png"))
            // Another format under a .jpeg name, as downloads often are.
            let bitmap = NSBitmapImageRep(data: png)!.cgImage!
            let mislabelled = root.appendingPathComponent("mislabelled.jpeg")
            for type in ["org.webmproject.webp", "public.heic"] {
                guard let destination = CGImageDestinationCreateWithURL(mislabelled as CFURL, type as CFString, 1, nil) else { continue }
                CGImageDestinationAddImage(destination, bitmap, nil)
                if CGImageDestinationFinalize(destination) { break }
            }
            try Data("text".utf8).write(to: root.appendingPathComponent("notes.txt"))
            for index in 1...12 {
                try Data("\(index)".utf8).write(to: root.appendingPathComponent(String(format: "z%02d.txt", index)))
            }
        } catch {
            check(false, "thumbnails fixture: \(error.localizedDescription)")
            exit(1)
        }
        defer { try? fm.removeItem(at: root) }

        let pane = controller.activePaneRef
        pane.navigate(to: root)
        settle()
        ThumbnailZoom.set(ThumbnailSize.standard)

        var mislabelledThumbnail: NSImage?
        var answered = false
        FileIconProvider.thumbnail(for: root.appendingPathComponent("mislabelled.jpeg"), size: 128) {
            mislabelledThumbnail = $0
            answered = true
        }
        let deadline = Date(timeIntervalSinceNow: 10)
        while !answered && Date() < deadline { settle(0.1) }
        check(mislabelledThumbnail != nil, "thumbnails: an image with the wrong extension still gets a picture")

        func firstCell() -> IconItem? {
            pane.iconsView.collectionView.layoutSubtreeIfNeeded()
            return pane.iconsView.collectionView.item(at: IndexPath(item: 0, section: 0)) as? IconItem
        }
        func itemWidth() -> CGFloat {
            (pane.iconsView.collectionView.collectionViewLayout as? NSCollectionViewFlowLayout)?.itemSize.width ?? 0
        }

        pane.setViewMode(.icons)
        settle(0.2)
        let iconSide = firstCell()?.iconSideForTesting ?? 0
        let iconWidth = itemWidth()

        controller.viewThumbnails(nil)
        settle()
        check(pane.viewMode == .thumbnails && !pane.iconsView.isHidden, "thumbnails: View ▸ Thumbnails switches the view")
        check(firstCell()?.iconSideForTesting == CGFloat(ThumbnailSize.standard) && iconSide < 128,
              "thumbnails: pictures are much larger than icons")
        check(itemWidth() > iconWidth, "thumbnails: the grid cells grow to fit")

        let larger = NSMenuItem(title: "", action: #selector(FileCommandActions.largerThumbnails(_:)), keyEquivalent: "")
        check(controller.validateMenuItem(larger), "thumbnails: Larger Thumbnails is available in the view")
        controller.largerThumbnails(nil)
        settle(0.2)
        check(Preferences.shared.thumbnailSize == 160 && firstCell()?.iconSideForTesting == 160,
              "thumbnails: Larger Thumbnails steps the size up")
        controller.smallerThumbnails(nil)
        controller.smallerThumbnails(nil)
        settle(0.2)
        check(firstCell()?.iconSideForTesting == 96, "thumbnails: Smaller Thumbnails steps the size down")

        pane.setViewMode(.icons)
        settle(0.2)
        check(firstCell()?.iconSideForTesting == iconSide, "thumbnails: Icons keeps its own size")
        check(!controller.validateMenuItem(larger), "thumbnails: the size commands are off outside Thumbnails")

        _ = OpusRunner(controller: controller).run("Set VIEW=Thumbnails")
        settle(0.2)
        check(pane.viewMode == .thumbnails, "thumbnails: Set VIEW=Thumbnails selects the view")
        check(controller.clickToolbarViewMode(.details) && controller.clickToolbarViewMode(.thumbnails)
              && pane.viewMode == .thumbnails, "thumbnails: the toolbar has a Thumbnails button")

        // Right at the end of a row carries on to the next row; Left comes back.
        let collection = pane.iconsView.collectionView
        collection.layoutSubtreeIfNeeded()
        func frame(_ index: Int) -> NSRect {
            collection.collectionViewLayout?.layoutAttributesForItem(at: IndexPath(item: index, section: 0))?.frame ?? .zero
        }
        let perRow = (0..<collection.numberOfItems(inSection: 0)).prefix { frame($0).minY == frame(0).minY }.count
        func press(_ key: Int, shift: Bool = false) {
            let characters = String(Character(UnicodeScalar(UInt16(key))!))
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero,
                                         modifierFlags: shift ? [.function, .shift] : [.function],
                                         timestamp: 0, windowNumber: controller.window?.windowNumber ?? 0, context: nil,
                                         characters: characters, charactersIgnoringModifiers: characters,
                                         isARepeat: false, keyCode: key == NSRightArrowFunctionKey ? 124 : 123)!
            collection.keyDown(with: event)
        }
        func selected() -> [Int] { collection.selectionIndexPaths.map(\.item).sorted() }
        check(perRow > 1 && collection.numberOfItems(inSection: 0) > perRow, "thumbnails: the fixture spans several rows")
        pane.selectRows(IndexSet(integer: perRow - 1))
        press(NSRightArrowFunctionKey)
        check(selected() == [perRow], "thumbnails: Right at the end of a row moves to the next row")
        press(NSLeftArrowFunctionKey)
        check(selected() == [perRow - 1], "thumbnails: Left at the start of a row moves to the previous row")
        press(NSRightArrowFunctionKey, shift: true)
        check(selected() == [perRow - 1, perRow], "thumbnails: Shift-Right extends across the row break")

        Preferences.shared.iconArrowsWrap = false
        pane.selectRows(IndexSet(integer: perRow - 1))
        press(NSRightArrowFunctionKey)
        check(selected() == [perRow - 1], "thumbnails: with wrapping off, Right stops at the row's edge")
        Preferences.shared.iconArrowsWrap = true

        ThumbnailZoom.set(ThumbnailSize.standard)
        pane.setViewMode(.details)
        if failed { exit(1) }
    }
}
