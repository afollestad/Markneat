import Foundation

/// A file as its presenter was withdrawn, to find it again should it move meanwhile, unheard.
struct SuspendedFile {
    private let volume: fsid_t
    private let number: UInt64
    /// For a volume that can't look a file up by its number. Not first: it gives whatever file is at the path now.
    private let bookmark: Data?
    /// Where sync put it since, which finds one it also wrote anew.
    private(set) var movedTo: URL?

    init?(_ url: URL) {
        var (info, system) = (stat(), statfs())
        guard stat(url.path, &info) == 0, statfs(url.path, &system) == 0 else {
            return nil
        }
        (volume, number) = (system.f_fsid, info.st_ino)
        bookmark = try? url.bookmarkData()
    }

    mutating func moved(to url: URL) {
        movedTo = url
    }

    /// Where the file is now, or what's at its path should it be gone, as when another writer replaced it.
    var current: URL? {
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        var volume = volume
        if fsgetpath(&path, path.count, &volume, number) > 0 {
            return URL(fileURLWithFileSystemRepresentation: path, isDirectory: false, relativeTo: nil)
        }
        if let movedTo, FileManager.default.fileExists(atPath: movedTo.path) {
            return movedTo
        }
        var isStale = false
        return bookmark.flatMap { try? URL(resolvingBookmarkData: $0, options: [.withoutUI], bookmarkDataIsStale: &isStale) }
    }
}
