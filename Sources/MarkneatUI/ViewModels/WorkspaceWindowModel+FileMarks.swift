import Darwin
import Foundation
import MarkneatKit

/// The marks this Mac keeps on files by path: web images allowed, and a name that follows the first line. Markneat's
/// own moves and deletes carry or forget them as they happen (`WorkspaceStateStore.itemMoved`, `itemRemoved`), and the
/// open file's session follows its file; a file gone without them (deleted or renamed in Finder, by another app, while
/// no window watched) loses them once the window sees it's gone, so a new file made where it was doesn't load web
/// images nobody allowed for it.
extension WorkspaceWindowModel {
    /// Where marked files are looked for, one check at a time, off Swift's shared threads: a volume that stops
    /// answering holds the thread that asks.
    private nonisolated static let markChecks = DispatchQueue(label: "Markneat file mark checks", qos: .utility)

    /// Looks for the workspace's marked files, and forgets the marks of those gone. Returns the check, for a test to
    /// wait on; it holds no reference to the window, which a volume that stops answering would keep alive.
    @discardableResult
    func checkMarkedFiles() -> Task<Void, Never>? {
        let workspace = workspace
        let marked = services.workspaceState.markedFiles(in: workspace)
        guard let root, !marked.isEmpty else {
            return nil
        }
        return Task { [weak self] in
            let gone = await Self.goneFiles(marked, under: root)
            self?.forgetMarks(of: gone, in: workspace, under: root)
        }
    }

    /// Forgets the marks of `gone` files, but not of those Markneat is moving right now (`renamingFrom`), which reach
    /// their new paths once the move ends, nor the open file's, which its session carries wherever the file goes.
    private func forgetMarks(of gone: Set<String>, in workspace: WorkspaceRef, under root: URL) {
        let forgotten = gone.filter { path in
            path != openFile && !renamingFrom.contains { path == $0 || path.hasPrefix($0 + "/") }
        }
        guard !forgotten.isEmpty, self.workspace == workspace, self.root == root else {
            return
        }
        services.workspaceState.forgetMarks(of: forgotten, in: workspace)
    }

    /// Those of `paths` that aren't there under `root`, unless `root` itself can't be reached (a drive unplugged), or
    /// stops being the folder it was as they're looked for (moved, ejected), which would make every one look gone.
    private nonisolated static func goneFiles(_ paths: Set<String>, under root: URL) async -> Set<String> {
        await withCheckedContinuation { continuation in
            markChecks.async {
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
    private nonisolated static func identity(of path: String) -> [UInt64]? {
        var info = stat()
        guard stat(path, &info) == 0 else {
            return nil
        }
        return [UInt64(UInt32(bitPattern: info.st_dev)), info.st_ino]
    }

    /// Whether nothing is at `path` and nothing stands for it: its first part that's missing (the file, or a folder above
    /// it) isn't a link to somewhere that can't be reached now, and only its absence, no other error, says so.
    private nonisolated static func isGone(_ path: String, under root: String) -> Bool {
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
