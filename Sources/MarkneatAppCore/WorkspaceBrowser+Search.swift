import Foundation
import MarkneatKit
import Observation

/// Search, and the tag filter: with tags picked and nothing searched, the notes carrying all of them, flat, in place of
/// the folders.
extension WorkspaceBrowser {
    /// The debounce before typing in the search field searches.
    static let searchDelay = Duration.milliseconds(200)

    // MARK: - Search

    /// Searches again a moment after typing pauses, dropping the search before; an empty field clears the results.
    func searchQueryChanged() {
        searching?.cancel()
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, let root else {
            searching = nil
            searchResults = []
            isSearching = false
            return
        }
        fileIndexQueue.load(root)
        isSearching = true
        let clock = services.clock
        searching = Task { [weak self] in
            do {
                try await clock.sleep(for: Self.searchDelay)
            } catch {
                return
            }
            let index = await self?.fileIndexQueue.settled()
            guard !Task.isCancelled else {
                return
            }
            guard let index, let files = await self?.searchedFiles(in: index), !Task.isCancelled else {
                if !Task.isCancelled {
                    self?.searchResults = []
                    self?.isSearching = false
                }
                return
            }
            var results: [WorkspaceSearchResult] = []
            self?.searchResults = []
            for await result in WorkspaceSearcher.search(query, in: files, root: index.root) {
                guard !Task.isCancelled else {
                    return
                }
                results.append(result)
                self?.searchResults = results
            }
            // A search typed over ends its stream too, and the one replacing it is under way.
            guard !Task.isCancelled else {
                return
            }
            self?.isSearching = false
        }
    }

    /// Drops what the results show of the notes at `paths`, just locked, under any name.
    func forgetSearchMatches(in paths: Set<String>) {
        guard !searchQuery.isEmpty else {
            return
        }
        dropSearchMatches(in: paths)
        if !isSearching {
            forgetLockedMatches(after: nil)
        }
    }

    /// Drops what the results show of notes another device locked, which `events` may tell of; `nil` checks every one.
    func forgetLockedMatches(after events: [WorkspaceFileEvent]?) {
        guard let root, !searchResults.isEmpty else {
            return
        }
        Task { [weak self, paths = searchResults.map(\.path)] in
            var outdated = await WorkspaceSearcher.outdated(among: paths, after: events, in: root)
            guard let self, self.root == root else {
                return
            }
            // Several notes locked at once each check: only the first crawls for one that's gone.
            outdated.gone.formIntersection(searchResults.map(\.path))
            let all = outdated.locked.union(outdated.gone)
            if !all.isEmpty {
                dropSearchMatches(in: all, searchesAgain: !outdated.gone.isEmpty)
            }
        }
    }

    /// A search under way, which may have read one before its lock, starts again. So does one that's done if it
    /// `searchesAgain`, for a note that's only renamed.
    private func dropSearchMatches(in paths: Set<String>, searchesAgain: Bool = false) {
        searchResults.removeAll { paths.contains($0.path) }
        if searchesAgain {
            fileIndexQueue.recrawl()
        }
        if isSearching || searchesAgain {
            searchQueryChanged()
        }
    }

    /// The files a search reads: the tag filters' notes once every file's tags are read, or every file.
    private func searchedFiles(in index: WorkspaceFileIndex) async -> [String]? {
        guard !tagFilters.isEmpty else {
            return index.files
        }
        for await isComplete in Observations({ [weak self] in self?.tagIndex?.isComplete }) {
            guard let isComplete, !Task.isCancelled else {
                return nil
            }
            if isComplete {
                return filteredFiles().map(\.relativePath)
            }
        }
        return nil
    }

    // MARK: - Tag filter

    /// Whether the folders show, rather than search results or the tag filter's notes.
    package var showsFolders: Bool {
        searchQuery.isEmpty && tagFilters.isEmpty
    }

    package func isFiltering(by tag: String) -> Bool {
        let key = FrontMatterFields.tagKey(tag)
        return tagFilters.contains { FrontMatterFields.tagKey($0) == key }
    }

    /// Lists only notes carrying `tag` as well, or no longer filters by it.
    package func setFiltering(_ isOn: Bool, by tag: String) {
        let key = FrontMatterFields.tagKey(tag)
        if isOn, !isFiltering(by: tag) {
            tagFilters.append(tag)
        } else if !isOn {
            tagFilters.removeAll { FrontMatterFields.tagKey($0) == key }
        }
        tagFiltersChanged()
    }

    package func clearTagFilters() {
        tagFilters = []
        tagFiltersChanged()
    }

    private func tagFiltersChanged() {
        services.workspaceState.update(workspace) { $0.tagFilters = tagFilters }
        if let root {
            fileIndexQueue.load(root)
        }
        if !searchQuery.isEmpty {
            searchQueryChanged()
        }
    }

    /// The notes carrying every tag filtered by, in Finder's order, once every file's tags are read: until then, the
    /// tags kept from the last launch may name notes gone since.
    package func filteredFiles() -> [FileTreeNode] {
        let keys = Set(tagFilters.map(FrontMatterFields.tagKey))
        let revision = tagIndex?.revision
        let isComplete = tagIndex?.isComplete == true
        guard let tagIndex, let revision, let root, !keys.isEmpty, isComplete else {
            return []
        }
        let key = BrowserFilteredFiles.Key(keys: keys, index: ObjectIdentifier(tagIndex), revision: revision, root: root)
        if let cached = filteredFilesCache, cached.key == key {
            return cached.files
        }
        let rootRealPath = FileTreeLister.realPath(of: root)
        let files = tagIndex.matchingFiles(keys).map { FileTreeNode.markdownFile($0, root: root, rootRealPath: rootRealPath) }
        filteredFilesCache = BrowserFilteredFiles(key: key, files: files)
        return files
    }

    /// Whether every file's tags are read, before which the filter lists nothing.
    package var hasReadTags: Bool {
        tagIndex?.isComplete == true
    }

    package func filterTags() -> [TagCount] {
        tagIndex?.catalog(including: tagFilters) ?? []
    }
}

/// The notes `WorkspaceBrowser.filteredFiles()` matched, and what they were matched from.
struct BrowserFilteredFiles {
    struct Key: Equatable {
        let keys: Set<String>
        let index: ObjectIdentifier
        let revision: Int
        let root: URL
    }

    let key: Key
    let files: [FileTreeNode]
}
