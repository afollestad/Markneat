import Foundation
import MarkneatKit

/// The sidebar's tag filter: with tags picked and nothing searched, it lists the notes carrying all of them, flat, in
/// place of the files.
extension WorkspaceWindowModel {
    /// Whether the sidebar shows the workspace's folders, which drags move items between, rather than a list of notes.
    package var showsTree: Bool {
        searchQuery.isEmpty && tagFilters.isEmpty
    }

    /// `tagFilters`' keys (`FrontMatterFields.tagKey(_:)`).
    package var tagFilterKeys: Set<String> {
        Set(tagFilters.map(FrontMatterFields.tagKey))
    }

    package func isFiltering(by tag: String) -> Bool {
        let key = FrontMatterFields.tagKey(tag)
        return tagFilters.contains { FrontMatterFields.tagKey($0) == key }
    }

    /// Lists only notes carrying `tag` as well, or no longer filters by it.
    package func setFiltering(_ isOn: Bool, by tag: String) {
        let key = FrontMatterFields.tagKey(tag)
        if isOn {
            if !isFiltering(by: tag) {
                tagFilters.append(tag)
            }
        } else {
            tagFilters.removeAll { FrontMatterFields.tagKey($0) == key }
        }
    }

    package func clearTagFilters() {
        tagFilters = []
    }

    /// Lists `path`, a note about to open, under the tag filters as `filteredFiles()` keeps the open note.
    func keepListed(_ path: String) {
        guard !tagFilters.isEmpty else {
            return
        }
        keptOpenFile = path
    }

    /// The open note moved to `path`, staying listed if it was.
    func moveOpenFile(to path: String) {
        if keptOpenFile == openFile {
            keptOpenFile = path
        }
        openFile = path
    }

    func tagFiltersChanged() {
        keptOpenFile = nil
        services.workspaceState.update(workspace) { $0.tagFilters = tagFilters }
        if !searchQuery.isEmpty {
            searchQueryChanged()
        }
    }

    /// The notes carrying every tag filtered by, in Finder's order. The open note stays while its tags are edited away,
    /// and one ⌘N made (`keepListed(_:)`), until the filters change or another note opens, and the note whose tags
    /// Tags… shows, until it closes: it would vanish from under the person typing.
    package func filteredFiles() -> [FileTreeNode] {
        // Every observable input is read before the cache, so a view reading the list still updates when any changes.
        let keys = tagFilterKeys
        let revision = tagIndex?.revision
        let open = openFile
        let editing = tagEditorPath
        // Until every file is checked, the files kept from the last launch may name notes gone since.
        let isComplete = tagIndex?.isComplete == true
        // Read so the list redraws as files come and go: a kept note's may go with no tag changing anywhere.
        _ = fileIndex
        guard let tagIndex, let revision, let root, let rootRealPath = tree?.rootRealPath, !keys.isEmpty, isComplete else {
            return []
        }
        let key = FilteredFiles.Key(keys: keys, index: ObjectIdentifier(tagIndex), revision: revision, root: root)
        let matching: FilteredFiles
        if let cached = filteredFilesCache, cached.key == key {
            matching = cached
        } else {
            let paths = tagIndex.matchingFiles(keys)
            let files = paths.map { FileTreeNode.markdownFile($0, root: root, rootRealPath: rootRealPath) }
            matching = FilteredFiles(key: key, paths: Set(paths), files: files)
            filteredFilesCache = matching
        }
        var kept = Set<String>()
        if let open, !matching.paths.contains(open) {
            if keptOpenFile == open {
                kept.insert(open)
            } else {
                keptOpenFile = nil
            }
        } else {
            keptOpenFile = open
        }
        if let editing, !matching.paths.contains(editing) {
            kept.insert(editing)
        }
        var files = matching.files
        // Left out while its file is gone, as a deleted note's session keeps its path; still kept for a move to carry.
        for path in kept.sorted() where FileManager.default.fileExists(atPath: WorkspacePaths.url(of: path, in: root).path) {
            // In its place in Finder's order, whether or not the index lists it yet.
            let place = files.firstIndex { $0.relativePath.localizedStandardCompare(path) == .orderedDescending } ?? files.endIndex
            files.insert(FileTreeNode.markdownFile(path, root: root, rootRealPath: rootRealPath), at: place)
        }
        return files
    }

    /// A note the tag filters list, which may be in a folder the tree hasn't listed.
    func filteredFile(at path: String) -> FileTreeNode? {
        tagFilters.isEmpty ? nil : filteredFiles().first { $0.relativePath == path }
    }

    package func filterTags() -> [TagCount] {
        tagIndex?.catalog(including: tagFilters) ?? []
    }
}

/// The notes `WorkspaceWindowModel.filteredFiles()` matched, and what they were matched from.
struct FilteredFiles {
    struct Key: Equatable {
        let keys: Set<String>
        let index: ObjectIdentifier
        let revision: Int
        let root: URL
    }

    let key: Key
    let paths: Set<String>
    let files: [FileTreeNode]
}
