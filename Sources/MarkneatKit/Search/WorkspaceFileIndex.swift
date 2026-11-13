import Foundation

/// A workspace's Markdown files, as Quick Open lists them and workspace search reads them: every one below the root,
/// except inside dotfile folders and `node_modules`, which hold tools' files rather than notes. Symlinked folders aren't
/// followed, so a link back up the tree can't make the crawl endless.
///
/// It's crawled off the main actor (`crawl(_:)`), then kept current from the FSEvents the window already watches
/// (`updated(for:)`), which relists only what changed.
public struct WorkspaceFileIndex: Sendable, Equatable {
    public let root: URL
    /// The root's real path, as FSEvents reports paths under it.
    let rootRealPath: String
    /// Paths below the root, such as `Trips/Japan.md`, in Finder's order.
    public private(set) var files: [String]

    /// Every Markdown file below `root`.
    @concurrent
    public static func crawl(_ root: URL) async -> WorkspaceFileIndex {
        let real = FileTreeLister.realPath(of: root)
        return WorkspaceFileIndex(root: root, rootRealPath: real, files: Self.sorted(files(below: URL(fileURLWithPath: real), prefix: "")))
    }

    /// The index after `events`: files created, removed, or renamed come and go, a folder that appeared is crawled, and
    /// events FSEvents coalesced or dropped crawl everything again.
    @concurrent
    public func updated(for events: [WorkspaceFileEvent]) async -> WorkspaceFileIndex {
        if events.contains(where: { !$0.flags.isDisjoint(with: [.mustRescan, .rootChanged]) }) {
            return await Self.crawl(root)
        }
        var files = Set(self.files)
        var changed = false
        for event in events where event.changesListing {
            guard let relative = relativePath(of: event.path), !relative.isEmpty, !Self.isSkipped(relative) else {
                continue
            }
            var isDirectory: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: event.path, isDirectory: &isDirectory)
            if !exists || isDirectory.boolValue {
                // Gone, or a folder: whatever was listed below it goes, and a folder's contents come back from a crawl.
                let below = relative + "/"
                let removed = files.filter { $0 == relative || $0.hasPrefix(below) }
                files.subtract(removed)
                changed = changed || !removed.isEmpty
                if exists {
                    let found = Self.files(below: URL(fileURLWithPath: event.path), prefix: below)
                    files.formUnion(found)
                    changed = changed || !found.isEmpty
                }
            } else if Self.isMarkdownFile(at: URL(fileURLWithPath: event.path)) {
                changed = files.insert(relative).inserted || changed
            } else {
                changed = files.remove(relative) != nil || changed
            }
        }
        guard changed else {
            return self
        }
        return WorkspaceFileIndex(root: root, rootRealPath: rootRealPath, files: Self.sorted(Array(files)))
    }

    /// Whether a path below the root is one the index leaves out: inside a dotfile or `node_modules` folder, or a
    /// dotfile itself.
    public static func isSkipped(_ relativePath: String) -> Bool {
        relativePath.split(separator: "/").contains { $0.hasPrefix(".") || $0 == "node_modules" }
    }

    private func relativePath(of realPath: String) -> String? {
        if realPath == rootRealPath {
            return ""
        }
        let prefix = rootRealPath.hasSuffix("/") ? rootRealPath : rootRealPath + "/"
        return realPath.hasPrefix(prefix) ? String(realPath.dropFirst(prefix.count)) : nil
    }

    /// The Markdown files below `folder`, named from the root by `prefix`.
    private static func files(below folder: URL, prefix: String) -> [String] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey]
        guard let enumerator = FileManager.default.enumerator(
            at: folder,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else {
            return []
        }
        let base = folder.standardizedFileURL.pathComponents.count
        var found: [String] = []
        var visited = 0
        for case let url as URL in enumerator {
            // A window that closed, or moved to another folder, stops its crawl.
            visited += 1
            if visited.isMultiple(of: 256), Task.isCancelled {
                break
            }
            let values = try? url.resourceValues(forKeys: Set(keys))
            if values?.isDirectory == true {
                if url.lastPathComponent == "node_modules" {
                    enumerator.skipDescendants()
                }
                continue
            }
            if values?.isSymbolicLink == true ? isMarkdownFile(at: url) : MarkdownFileTypes.isMarkdown(url) {
                found.append(prefix + url.standardizedFileURL.pathComponents.dropFirst(base).joined(separator: "/"))
            }
        }
        return found
    }

    /// Whether `url` is a Markdown file, following a symlink to what it names: a broken link, or one to a folder, isn't.
    private static func isMarkdownFile(at url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return MarkdownFileTypes.isMarkdown(url) && FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
            && !isDirectory.boolValue
    }

    private static func sorted(_ files: [String]) -> [String] {
        files.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}
