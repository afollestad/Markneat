import Foundation

/// A file as the disk knows it, past symbolic links, however a path spells it (in another case, or through a folder
/// linked in).
struct FileNode: Hashable {
    let device: Int32
    let number: UInt64

    /// Where the file is now, anywhere on its volume; `nil` when it's gone, or the volume can't say. The kernel finds the
    /// volume by its device number alone: its whole ID takes `statfs` or `getattrlist`, whose use the App Store wants a
    /// reason for, and none of Apple's fits.
    var url: URL? {
        var volume = fsid_t(val: (device, 0))
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fsgetpath(&path, path.count, &volume, number) > 0 else {
            return nil
        }
        return URL(fileURLWithFileSystemRepresentation: path, isDirectory: false, relativeTo: nil)
    }
}

extension FileNode {
    init?(of url: URL) {
        var info = stat()
        guard stat(url.path, &info) == 0 else {
            return nil
        }
        self.init(device: info.st_dev, number: info.st_ino)
    }
}
