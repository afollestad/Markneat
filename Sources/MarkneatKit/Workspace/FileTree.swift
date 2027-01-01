import Foundation

/// A file or folder in a workspace's sidebar.
public struct FileTreeNode: Hashable, Sendable, Identifiable {
    public enum Kind: Hashable, Sendable {
        case folder
        case markdown
        /// Any other file, which shows (dimmed) only with Show All Files on.
        case other
    }

    /// The node's location as reached from the workspace root, through any symlinks on the way.
    public let url: URL
    /// The path below the workspace root, such as `Trips/Japan.md`.
    public let relativePath: String
    public let kind: Kind
    public let isSymbolicLink: Bool
    /// A folder whose symlink leads back to itself or a folder above it; expanding it would recurse forever.
    public let isCycle: Bool
    /// The canonical path of what the node really is, as `FileTreeLister.realPath(of:)` gives it.
    let realPath: String

    public var id: String { relativePath }
    public var name: String { url.lastPathComponent }
    public var isExpandable: Bool { kind == .folder && !isCycle }

    /// A Markdown file named by its path from the root, as `WorkspaceFileIndex` lists them: one under no symlinked folder,
    /// which the index never follows. A symlinked file keeps the link's path as its real one, which the tree resolves.
    public static func markdownFile(_ relativePath: String, root: URL, rootRealPath: String) -> FileTreeNode {
        FileTreeNode(
            url: WorkspacePaths.url(of: relativePath, in: root),
            relativePath: relativePath,
            kind: .markdown,
            isSymbolicLink: false,
            isCycle: false,
            realPath: (rootRealPath as NSString).appendingPathComponent(relativePath)
        )
    }
}

/// One folder's entries as listed from disk: everything but dotfiles, folders first, then by name as Finder sorts.
public struct FileTreeListing: Sendable {
    /// The folder's relative path, `""` for the workspace root.
    public let folder: String
    /// The real paths of the root and every folder down to this one, which the symlink-cycle guard checks against.
    let ancestry: [String]
    let entries: [FileTreeNode]
}

/// A workspace's folders, listed lazily: only folders someone expanded are read, so opening a huge folder costs one
/// directory listing, not a crawl.
///
/// Listing touches the disk, so a caller on the main actor lists with `FileTreeLister.listInBackground(_:)` and
/// `insert`s the result; `load` does both synchronously.
public struct FileTree: Sendable {
    public let root: URL
    /// Whether files other than Markdown show. Dotfiles never do.
    public var showsAllFiles: Bool
    private var listings: [String: FileTreeListing] = [:]
    private let onlyFile: String?
    public let rootRealPath: String

    /// With `onlyFile`, the tree lists that file and never reads `root`, which is out of reach (`WorkspaceRef.file`).
    public init(root: URL, onlyFile: String? = nil, showsAllFiles: Bool = false) {
        self.root = root
        self.onlyFile = onlyFile
        self.showsAllFiles = showsAllFiles
        // The real path of a folder out of reach reads only through its file's.
        rootRealPath = onlyFile.map { file in
            (FileTreeLister.realPath(of: root.appendingPathComponent(file)) as NSString).deletingLastPathComponent
        } ?? FileTreeLister.realPath(of: root)
    }

    /// `folder`'s visible children, or `nil` until it's loaded.
    public func children(of folder: String) -> [FileTreeNode]? {
        listings[folder]?.entries.filter { showsAllFiles || $0.kind != .other }
    }

    public func isLoaded(_ folder: String) -> Bool {
        listings[folder] != nil
    }

    /// What listing `folder` needs, or `nil` when it can't be listed yet: its parent isn't loaded, or it isn't an
    /// expandable folder there.
    public func request(for folder: String) -> FileTreeLister.Request? {
        if folder.isEmpty {
            return FileTreeLister.Request(folder: "", url: root, ancestry: [rootRealPath], onlyFile: onlyFile)
        }
        let parent = (folder as NSString).deletingLastPathComponent
        guard let listing = listings[parent], let node = listing.entries.first(where: { $0.relativePath == folder }), node.isExpandable else {
            return nil
        }
        return FileTreeLister.Request(folder: folder, url: node.url, ancestry: listing.ancestry + [node.realPath])
    }

    /// Stores a listing, dropping cached listings below it whose folders are gone or now lead somewhere else.
    public mutating func insert(_ listing: FileTreeListing) {
        listings[listing.folder] = listing
        let folders = Dictionary(listing.entries.filter(\.isExpandable).map { ($0.relativePath, $0.realPath) }) { first, _ in first }
        let prefix = listing.folder.isEmpty ? "" : listing.folder + "/"
        // Every listing below records, at this depth of its ancestry, the real path of the child it was reached through.
        let depth = listing.ancestry.count
        for (key, nested) in listings where key.hasPrefix(prefix) && key != listing.folder {
            let child = prefix + String(key.dropFirst(prefix.count).prefix { $0 != "/" })
            let reachedThrough = nested.ancestry.count > depth ? nested.ancestry[depth] : nil
            if folders[child] == nil || folders[child] != reachedThrough {
                listings[key] = nil
            }
        }
    }

    /// Lists `folder` now, on the calling thread.
    public mutating func load(_ folder: String) throws {
        guard let request = request(for: folder) else {
            return
        }
        insert(try FileTreeLister.list(request))
    }

    /// Forgets `folder`'s listing and every one below it, as when it collapses.
    public mutating func unload(_ folder: String) {
        let prefix = folder.isEmpty ? "" : folder + "/"
        for key in listings.keys where key == folder || key.hasPrefix(prefix) {
            listings[key] = nil
        }
    }

    /// Relists every loaded folder `events` may have changed, on the calling thread; one that no longer lists is
    /// forgotten.
    public mutating func refresh(for events: [WorkspaceFileEvent]) {
        for folder in foldersAffected(by: events) {
            guard let request = request(for: folder) else {
                continue
            }
            do {
                insert(try FileTreeLister.list(request))
            } catch {
                unload(folder)
            }
        }
    }

    /// The loaded folders whose listings `events` may have changed, parents before children. Content changes alone
    /// (a file saved in place) change no listing.
    public func foldersAffected(by events: [WorkspaceFileEvent]) -> [String] {
        let structural = events.filter(\.changesListing)
        guard !structural.isEmpty else {
            return []
        }
        if structural.contains(where: { $0.flags.contains(.rootChanged) }) {
            return listings.keys.sorted()
        }
        var parents: Set<String> = []
        var rescans: [String] = []
        for event in structural {
            if event.flags.contains(.mustRescan) {
                rescans.append(event.path.hasSuffix("/") ? event.path : event.path + "/")
            } else {
                parents.insert((event.path as NSString).deletingLastPathComponent)
                parents.insert(event.path)
            }
        }
        let affected = listings.values.filter { listing in
            guard let real = listing.ancestry.last else {
                return false
            }
            return parents.contains(real) || rescans.contains { (real + "/").hasPrefix($0) }
        }
        return affected.map(\.folder).sorted()
    }
}

/// Reads folders for a `FileTree`.
public enum FileTreeLister {
    public struct Request: Sendable {
        public let folder: String
        public let url: URL
        let ancestry: [String]
        var onlyFile: String?
    }

    @concurrent
    public static func listInBackground(_ request: Request) async throws -> FileTreeListing {
        try list(request)
    }

    public static func list(_ request: Request) throws -> FileTreeListing {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey]
        // Listed at its real location: FileManager won't list through a symlinked folder. Nodes still name the path the
        // sidebar reached them by.
        let folder = request.url.resolvingSymlinksInPath()
        let contents = try request.onlyFile.map { [folder.appendingPathComponent($0)] } ?? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: keys,
            options: []
        )
        let parentReal = request.ancestry.last ?? realPath(of: request.url)
        let prefix = request.folder.isEmpty ? "" : request.folder + "/"
        var entries: [FileTreeNode] = []
        for listed in contents where !listed.lastPathComponent.hasPrefix(".") {
            let name = listed.lastPathComponent
            let shown = request.url.appendingPathComponent(name)
            if let node = node(at: listed, shownAs: shown, relativePath: prefix + name, parentReal: parentReal, ancestry: request.ancestry) {
                entries.append(node)
            }
        }
        entries.sort { lhs, rhs in
            if (lhs.kind == .folder) != (rhs.kind == .folder) {
                return lhs.kind == .folder
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
        return FileTreeListing(folder: request.folder, ancestry: request.ancestry, entries: entries)
    }

    /// The canonical path of what `url` really is, with symlinks resolved. Unlike `URL.resolvingSymlinksInPath()`, it
    /// keeps `/private`, as every `WorkspaceChangeMonitor` reports paths.
    public static func realPath(of url: URL) -> String {
        (try? url.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath) ?? url.standardizedFileURL.path
    }

    /// A broken symlink is left out: there's nothing to open behind it.
    private static func node(at url: URL, shownAs shown: URL, relativePath: String, parentReal: String, ancestry: [String]) -> FileTreeNode? {
        guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey]) else {
            return nil
        }
        let isLink = values.isSymbolicLink == true
        var isFolder = values.isDirectory == true && values.isPackage != true
        let real: String
        if isLink {
            // `fileExists` follows the link; resource values and `resolvingSymlinksInPath()` quietly don't when it's broken.
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
                return nil
            }
            let target = url.resolvingSymlinksInPath()
            isFolder = isDirectory.boolValue && (try? target.resourceValues(forKeys: [.isPackageKey]))?.isPackage != true
            real = realPath(of: target)
        } else {
            real = (parentReal as NSString).appendingPathComponent(url.lastPathComponent)
        }
        let kind: FileTreeNode.Kind = isFolder ? .folder : (MarkdownFileTypes.isMarkdown(url) ? .markdown : .other)
        return FileTreeNode(
            url: shown,
            relativePath: relativePath,
            kind: kind,
            isSymbolicLink: isLink,
            isCycle: isFolder && isLink && ancestry.contains { contains(real, $0) },
            realPath: real
        )
    }

    /// Whether `ancestor` is `path` or a folder above it.
    private static func contains(_ ancestor: String, _ path: String) -> Bool {
        path == ancestor || path.hasPrefix(ancestor.hasSuffix("/") ? ancestor : ancestor + "/")
    }
}
