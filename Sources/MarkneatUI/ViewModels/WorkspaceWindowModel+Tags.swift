import Foundation
import MarkneatKit

/// The tags of the workspace's notes (`WorkspaceTagIndex`), which their rows show.
extension WorkspaceWindowModel {
    /// A Markdown file's tags, for its row.
    package func tags(for node: FileTreeNode) -> FileTags? {
        node.kind == .markdown ? tagIndex?.tags(for: node.relativePath) : nil
    }

    /// The workspace's tags, most used first, for the editor to suggest.
    func tagsByUse() -> [String] {
        // The catalog comes sorted by name, which a stable sort keeps among tags used as often.
        (tagIndex?.catalog ?? []).sorted { $0.count > $1.count }.map(\.name)
    }

    /// The open file's editor reports its tags as they're typed, which its file on disk lags.
    func followTags(of document: OpenDocument) {
        document.onTagsChange = { [weak self, weak document] tags in
            guard let self, let document, self.document === document, let openFile else {
                return
            }
            tagIndex?.setLiveTags(tags, for: openFile)
        }
    }

    /// The open file's tags are read from disk again, once its editor has let go of it, saved.
    func releaseOpenFileTags() {
        if let openFile {
            tagIndex?.setLiveTags(nil, for: openFile)
        }
    }

    /// Indexes the tags under `root` afresh, or none without one. Returns the index it replaces, stopped, for the new one
    /// to wait on its writing.
    func replaceTagIndex() -> WorkspaceTagIndex? {
        let previous = tagIndex
        previous?.stop()
        tagIndex = root.map { services.tagIndex(of: workspace, at: $0) }
        return previous
    }

    /// Stops indexing the workspace, which is gone, writing nothing more: its index lets go, and with it the write it had
    /// waiting.
    package func dropTags() {
        tagIndex?.stop()
        tagIndex = nil
    }

    package func notesLocked(at urls: [URL]) {
        let paths = urls.compactMap(itemPath)
        guard !paths.isEmpty else {
            return
        }
        tagIndex?.notesLocked(paths)
        if !searchQuery.isEmpty {
            searchQueryChanged()
        }
    }

    /// Writes the tags read so far, as the app quits.
    func flushTags() async {
        await tagIndex?.flush()
    }

    package func forgetChangedTags() async {
        await tagIndex?.forgetChangedTags()
    }

    /// Carries a folder workspace's tag cache to where it's kept for the folder's new location.
    func moveTagCache(from old: WorkspaceRef, to new: WorkspaceRef) {
        let source = services.profile.tagIndexURL(for: old)
        let destination = services.profile.tagIndexURL(for: new)
        guard FileManager.default.fileExists(atPath: source.path) else {
            return
        }
        // One left from an earlier stay at the new location is older.
        try? FileManager.default.removeItem(at: destination)
        try? FileManager.default.moveItem(at: source, to: destination)
    }
}
