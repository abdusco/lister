import AppKit
import ListerCore

/// Ejecting volumes, the way Finder does it.
enum VolumeEjector {
    /// The volume's root when `url` is the mount point of an ejectable volume
    /// (an external disk, a disk image or a network share), otherwise nil.
    static func ejectableVolume(_ url: URL) -> URL? {
        let keys: Set<URLResourceKey> = [.volumeIsRootFileSystemKey, .volumeIsEjectableKey,
                                         .volumeIsRemovableKey, .volumeIsLocalKey, .volumeIsInternalKey]
        guard let values = try? url.resourceValues(forKeys: keys) else { return nil }
        if values.volumeIsRootFileSystem == true { return nil }
        let mounts = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: []) ?? []
        guard mounts.contains(where: { $0.standardizedFileURL.path == url.standardizedFileURL.path }) else { return nil }
        let external = values.volumeIsEjectable == true || values.volumeIsRemovable == true
            || values.volumeIsLocal == false || values.volumeIsInternal == false
        return external ? url : nil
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
