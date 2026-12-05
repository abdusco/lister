import AppKit
import ListerCore

/// Ejecting volumes, the way Finder does it.
enum VolumeEjector {
    private static var cachedEjectablePaths: Set<String>?
    private static var observingMounts = false

    private static func installObserversIfNeeded() {
        guard !observingMounts else { return }
        observingMounts = true
        let ws = NSWorkspace.shared.notificationCenter
        let invalidate: (Notification) -> Void = { _ in
            DispatchQueue.main.async { cachedEjectablePaths = nil }
        }
        ws.addObserver(forName: NSWorkspace.didMountNotification, object: nil, queue: .main, using: invalidate)
        ws.addObserver(forName: NSWorkspace.didUnmountNotification, object: nil, queue: .main, using: invalidate)
        ws.addObserver(forName: NSWorkspace.didRenameVolumeNotification, object: nil, queue: .main, using: invalidate)
    }

    private static func ejectablePaths() -> Set<String> {
        installObserversIfNeeded()
        if let cachedEjectablePaths { return cachedEjectablePaths }
        let keys: [URLResourceKey] = [.volumeIsRootFileSystemKey, .volumeIsEjectableKey,
                                      .volumeIsRemovableKey, .volumeIsLocalKey, .volumeIsInternalKey]
        let keySet = Set(keys)
        let mounts = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: []) ?? []
        var paths = Set<String>()
        for mount in mounts {
            guard let values = try? mount.resourceValues(forKeys: keySet) else { continue }
            if values.volumeIsRootFileSystem == true { continue }
            let external = values.volumeIsEjectable == true || values.volumeIsRemovable == true
                || values.volumeIsLocal == false || values.volumeIsInternal == false
            if external {
                paths.insert(mount.standardizedFileURL.path)
            }
        }
        cachedEjectablePaths = paths
        return paths
    }

    /// The volume's root when `url` is the mount point of an ejectable volume
    /// (an external disk, a disk image or a network share), otherwise nil.
    static func ejectableVolume(_ url: URL) -> URL? {
        guard url.isFileURL else { return nil }
        let path = url.standardizedFileURL.path
        return ejectablePaths().contains(path) ? url : nil
    }

    static func eject(_ url: URL, completion: ((Bool) -> Void)? = nil) {
        DispatchQueue.global().async {
            var failure: Error?
            do { try NSWorkspace.shared.unmountAndEjectDevice(at: url) } catch { failure = error }
            let error = failure
            DispatchQueue.main.async {
                if let error {
                    let alert = NSAlert(error: error)
                    alert.messageText = "“\(url.lastPathComponent)” could not be ejected"
                    alert.runModal()
                }
                completion?(error == nil)
            }
        }
    }
}

/// The small eject button at the end of a volume's sidebar row.
final class EjectButton: NSButton {
    var volume: URL?
    var server: RemoteEndpoint?
}

extension Notification.Name {
    /// A volume was mounted or unmounted.
    static let volumesChanged = Notification.Name("lister.volumesChanged")
}
