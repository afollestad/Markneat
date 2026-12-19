import Darwin
import Foundation

public enum GoneFiles {
    /// Where files are looked for, one check at a time, off Swift's shared threads: a volume that stops answering holds
    /// the thread that asks.
    private static let checks = DispatchQueue(label: "Markneat gone file checks", qos: .utility)

    /// Those of `paths` that aren't there under `root`, unless `root` itself can't be reached (a drive unplugged), or
    /// stops being the folder it was as they're looked for (moved, ejected), which would make every one look gone.
    public static func among(_ paths: Set<String>, under root: URL) async -> Set<String> {
        await withCheckedContinuation { continuation in
            checks.async {
                guard let before = identity(of: root.path) else {
                    continuation.resume(returning: [])
                    return
                }
                let gone = paths.filter { isGone(WorkspacePaths.url(of: $0, in: root).path, under: root.path) }
                continuation.resume(returning: identity(of: root.path) == before ? gone : [])
            }
        }
    }

    /// The volume and file numbers of what's at `path`, or `nil` when nothing can be found there.
    private static func identity(of path: String) -> [UInt64]? {
        var info = stat()
        guard stat(path, &info) == 0 else {
            return nil
        }
        return [UInt64(UInt32(bitPattern: info.st_dev)), info.st_ino]
    }

    /// Whether nothing is at `path` and nothing stands for it: its first part that's missing (the file, or a folder above
    /// it) isn't a link to somewhere that can't be reached now, and only its absence, no other error, says so.
    private static func isGone(_ path: String, under root: String) -> Bool {
        var info = stat()
        guard stat(path, &info) != 0, errno == ENOENT || errno == ENOTDIR else {
            return false
        }
        var missing = path
        while true {
            let parent = (missing as NSString).deletingLastPathComponent
            guard parent.count > root.count, stat(parent, &info) != 0 else {
                break
            }
            missing = parent
        }
        return lstat(missing, &info) != 0 && (errno == ENOENT || errno == ENOTDIR)
    }
}
