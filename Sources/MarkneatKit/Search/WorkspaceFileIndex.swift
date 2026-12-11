import Foundation

/// A workspace's Markdown files, as Quick Open lists them and workspace search reads them, and its folders, as Move To
/// and Copy To offer them: every one below the root, except inside dotfile folders and `node_modules`, which hold
/// tools' files rather than notes. Symlinked folders aren't followed, so a link back up the tree can't make the crawl
/// endless.
///
/// It's crawled off the main actor (`crawl(_:)`), then kept current from the change events the window already watches
/// (`updated(for:)`), which relists only what changed.
public struct WorkspaceFileIndex: Sendable, Equatable {
    public let root: URL
    /// The root's real path (`FileTreeLister.realPath(of:)`), as change events report paths under it.
    let rootRealPath: String
    /// Paths below the root, such as `Trips/Japan.md`, in Finder's order.
    public private(set) var files: [String]
    /// Folders below the root, such as `Trips/2026`, in the sidebar's order (`inTreeOrder`); symlinked ones, which the
    /// crawl doesn't follow, aren't among them.
    public private(set) var folders: [String]

    /// Every Markdown file and folder below `root`.
    @concurrent
    public static func crawl(_ root: URL) async -> WorkspaceFileIndex {
        let real = FileTreeLister.realPath(of: root)
        let found = items(below: URL(fileURLWithPath: real), prefix: "")
        return WorkspaceFileIndex(root: root, rootRealPath: real, files: Self.sorted(found.files), folders: found.folders.sorted(by: inTreeOrder))
    }

    /// The index after `events`: files created, removed, or renamed come and go, a folder that appeared is crawled, and
    /// events the monitor coalesced or dropped crawl everything again. Each path is listed as a crawl would list it
    /// (`listing(at:relative:unlisted:)`), so the two never disagree.
    @concurrent
    public func updated(for events: [WorkspaceFileEvent]) async -> WorkspaceFileIndex {
        if events.contains(where: { !$0.flags.isDisjoint(with: [.mustRescan, .rootChanged]) }) {
            return await Self.crawl(root)
        }
        var files = Set(self.files)
        var folders = Set(self.folders)
        var changed = false
        var unlisted: [String: Bool] = [:]
        for event in events where event.changesListing {
            guard let relative = relativePath(of: event.path), !relative.isEmpty, !Self.isSkipped(relative) else {
                continue
            }
            let listing = listing(at: event.path, relative: relative, unlisted: &unlisted)
            if listing == .folder || folders.contains(relative) {
                // A folder, or one no longer listed: whatever was listed below it goes, and a folder's contents come back
                // from a crawl.
                let below = relative + "/"
                let removed = files.filter { $0 == relative || $0.hasPrefix(below) }
                let removedFolders = folders.filter { $0 == relative || $0.hasPrefix(below) }
                files.subtract(removed)
                folders.subtract(removedFolders)
                changed = changed || !removed.isEmpty || !removedFolders.isEmpty
                if listing == .folder {
                    let found = Self.items(below: URL(fileURLWithPath: event.path), prefix: below)
                    files.formUnion(found.files)
                    folders.formUnion(found.folders)
                    changed = folders.insert(relative).inserted || !found.files.isEmpty || !found.folders.isEmpty || changed
                } else if listing == .file {
                    // A folder named like Markdown, replaced by a file.
                    changed = files.insert(relative).inserted || changed
                }
            } else if listing == .file {
                changed = files.insert(relative).inserted || changed
            } else {
                changed = files.remove(relative) != nil || changed
            }
        }
        guard changed else {
            return self
        }
        return WorkspaceFileIndex(
            root: root,
            rootRealPath: rootRealPath,
            files: Self.sorted(Array(files)),
            folders: folders.sorted(by: Self.inTreeOrder)
        )
    }

    /// Whether `lhs` comes before `rhs` as the sidebar lists folders: name by name in Finder's order, each folder just
    /// before what's inside it.
    public static func inTreeOrder(_ lhs: String, _ rhs: String) -> Bool {
        let left = lhs.split(separator: "/")
        let right = rhs.split(separator: "/")
        for (leftName, rightName) in zip(left, right) where leftName != rightName {
            // Names Finder's order ties (on a volume that tells case apart) still need an order, or sorting has none.
            let order = leftName.localizedStandardCompare(rightName)
            return order == .orderedSame ? leftName < rightName : order == .orderedAscending
        }
        return left.count < right.count
    }

    /// Whether a path below the root is one the index leaves out: inside a dotfile or `node_modules` folder, or a
    /// dotfile itself.
    public static func isSkipped(_ relativePath: String) -> Bool {
        relativePath.split(separator: "/").contains { $0.hasPrefix(".") || $0 == "node_modules" }
    }

    /// `realPath`, as change events report it, from the root; `""` for the root, nil outside it.
    func relativePath(of realPath: String) -> String? {
        if realPath == rootRealPath {
            return ""
        }
        let prefix = rootRealPath.hasSuffix("/") ? rootRealPath : rootRealPath + "/"
        return realPath.hasPrefix(prefix) ? String(realPath.dropFirst(prefix.count)) : nil
    }

    /// What a crawl lists at `path` (`relative` below the root): nothing for an item not there by that spelling (a
    /// case-only rename leaves the old one finding the new where case is ignored), hidden by its flag, a package, or in
    /// a folder the crawl doesn't enter; a symlink only if it names a Markdown file, as the crawl follows no symlinked
    /// folder. `unlisted` keeps each folder's answer across a batch, whose events often share them.
    private func listing(at path: String, relative: String, unlisted: inout [String: Bool]) -> Listing {
        let url = URL(fileURLWithPath: path)
        let keys: Set<URLResourceKey> = [.nameKey, .isDirectoryKey, .isSymbolicLinkKey, .isPackageKey, .isHiddenKey]
        guard let values = try? url.resourceValues(forKeys: keys), values.name == url.lastPathComponent, values.isHidden != true,
              !isInUnlistedFolder(relative, unlisted: &unlisted) else {
            return .unlisted
        }
        if values.isSymbolicLink == true {
            return Self.isMarkdownFile(at: url) ? .file : .unlisted
        }
        if values.isDirectory == true {
            return values.isPackage == true ? .unlisted : .folder
        }
        return MarkdownFileTypes.isMarkdown(url) ? .file : .unlisted
    }

    /// Whether a folder above `relative` is one the crawl doesn't enter: a package, whose contents are the file's, a
    /// folder hidden by its flag, or one not there by that spelling (renamed in case only since the event).
    private func isInUnlistedFolder(_ relative: String, unlisted: inout [String: Bool]) -> Bool {
        var folder = rootRealPath.hasSuffix("/") ? String(rootRealPath.dropLast()) : rootRealPath
        for name in relative.split(separator: "/").dropLast() {
            folder += "/" + name
            if let known = unlisted[folder] {
                if known {
                    return true
                }
                continue
            }
            let values = try? URL(fileURLWithPath: folder).resourceValues(forKeys: [.nameKey, .isPackageKey, .isHiddenKey])
            let isUnlisted = values?.name != String(name) || values?.isPackage == true || values?.isHidden == true
            unlisted[folder] = isUnlisted
            if isUnlisted {
                return true
            }
        }
        return false
    }

    /// The Markdown files and folders below `folder`, named from the root by `prefix`.
    private static func items(below folder: URL, prefix: String) -> (files: [String], folders: [String]) {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey]
        guard let enumerator = FileManager.default.enumerator(
            at: folder,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else {
            return ([], [])
        }
        let base = folder.standardizedFileURL.pathComponents.count
        var found: [String] = []
        var folders: [String] = []
        var visited = 0
        for case let url as URL in enumerator {
            // A window that closed, or moved to another folder, stops its crawl.
            visited += 1
            if visited.isMultiple(of: 256), Task.isCancelled {
                break
            }
            let values = try? url.resourceValues(forKeys: Set(keys))
            func path() -> String {
                prefix + url.standardizedFileURL.pathComponents.dropFirst(base).joined(separator: "/")
            }
            if values?.isDirectory == true {
                if url.lastPathComponent == "node_modules" {
                    enumerator.skipDescendants()
                } else if values?.isPackage != true {
                    // A package, such as an app, is a file to the sidebar, which offers nothing inside it.
                    folders.append(path())
                }
                continue
            }
            if values?.isSymbolicLink == true ? isMarkdownFile(at: url) : MarkdownFileTypes.isMarkdown(url) {
                found.append(path())
            }
        }
        return (found, folders)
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

/// What the index lists at a path.
private enum Listing {
    case unlisted
    case file
    case folder
}
