import Foundation
import MarkneatKit

/// The marks this Mac keeps on files by path (`WorkspaceStateStore.markedFiles(in:)`). Markneat's own moves and deletes
/// carry or forget them as they happen (`WorkspaceStateStore.itemMoved`, `itemRemoved`), and the open file's session
/// follows its file; a file gone without them (deleted or renamed in Finder, by another app, while no window watched)
/// loses them once the window sees it's gone, so a new file made where it was doesn't load web images nobody allowed
/// for it.
extension WorkspaceWindowModel {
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
            let gone = await GoneFiles.among(marked, under: root)
            self?.forgetMarks(of: gone, in: workspace, under: root)
        }
    }

    /// Forgets the marks of `gone` files, but not of those Markneat is moving right now (`renamingFrom`), which reach
    /// their new paths once the move ends, nor the open file's, which its session carries wherever the file goes.
    private func forgetMarks(of gone: Set<String>, in workspace: WorkspaceRef, under root: URL) {
        // A window still closing may be ending a move.
        let closing = services.windows.closingModels(for: workspace).compactMap { $0 as? WorkspaceWindowModel }
        let moving = closing.reduce(renamingFrom) { $0.union($1.renamingFrom) }
        let forgotten = gone.filter { path in
            path != openFile && !moving.contains { path == $0 || path.hasPrefix($0 + "/") }
        }
        guard !forgotten.isEmpty, self.workspace == workspace, self.root == root else {
            return
        }
        services.workspaceState.forgetMarks(of: forgotten, in: workspace)
    }
}
