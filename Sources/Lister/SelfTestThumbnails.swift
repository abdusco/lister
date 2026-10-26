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
            try Data("text".utf8).write(to: root.appendingPathComponent("notes.txt"))
        } catch {
            check(false, "thumbnails fixture: \(error.localizedDescription)")
            exit(1)
        }
        defer { try? fm.removeItem(at: root) }

        let pane = controller.activePaneRef
        pane.navigate(to: root)
        settle()
        ThumbnailZoom.set(ThumbnailSize.standard)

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

        ThumbnailZoom.set(ThumbnailSize.standard)
        pane.setViewMode(.details)
        if failed { exit(1) }
    }
}
