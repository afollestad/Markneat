import Foundation

/// Paths inside a workspace, relative to its root, as `WorkspaceViewState` and the sidebar name them.
public enum WorkspacePaths {
    /// `url`'s path below `root`, such as `Trips/Japan.md`; `""` for the root itself, and `nil` for anything outside it.
    /// Both sides are canonicalized, so a symlinked or `/private`-prefixed spelling of the same place still matches.
    public static func relativePath(of url: URL, in root: URL) -> String? {
        let base = root.canonicalFilePath
        let path = url.canonicalFilePath
        if path == base {
            return ""
        }
        let prefix = base.hasSuffix("/") ? base : base + "/"
        guard path.hasPrefix(prefix) else {
            return nil
        }
        return String(path.dropFirst(prefix.count))
    }

    /// The path below `root` of a folder reached through a symbolic link that leads out of it, as `folder` spells it;
    /// `nil` where it isn't spelled by way of `root`.
    public static func linkedPath(of folder: URL, in root: URL) -> String? {
        let base = root.canonicalFilePath
        var (above, names) = (folder.standardizedFileURL, [String]())
        while above.pathComponents.count > 1 {
            if above.canonicalFilePath == base {
                return names.reversed().joined(separator: "/")
            }
            names.append(above.lastPathComponent)
            above.deleteLastPathComponent()
        }
        return nil
    }

    /// `url`, where macOS says a file that was at `home` went, by way of the symbolic link `home` went through, if that leads
    /// there: it tells of another app's move by the real path.
    static func place(_ url: URL, reachedFrom home: URL) -> URL {
        let folder = url.deletingLastPathComponent()
        guard !folder.isThroughLink else {
            // As when the link itself moved.
            return url
        }
        var above = home.deletingLastPathComponent()
        while above.pathComponents.count > 1 {
            if (try? FileManager.default.destinationOfSymbolicLink(atPath: above.path)) != nil, let below = relativePath(of: folder, in: above) {
                return Self.url(of: below, in: above).appendingPathComponent(url.lastPathComponent)
            }
            above.deleteLastPathComponent()
        }
        return url
    }

    /// The URL of `relativePath` inside `root`.
    public static func url(of relativePath: String, in root: URL) -> URL {
        relativePath.isEmpty ? root : root.appendingPathComponent(relativePath)
    }

    /// The folder holding `relativePath`, `""` for an item at the root.
    public static func parent(of relativePath: String) -> String {
        (relativePath as NSString).deletingLastPathComponent
    }

    /// Every folder above `relativePath`, outermost first: `a/b/c.md` gives `a` and `a/b`.
    public static func ancestors(of relativePath: String) -> [String] {
        var folders: [String] = []
        var folder = parent(of: relativePath)
        while !folder.isEmpty {
            folders.insert(folder, at: 0)
            folder = parent(of: folder)
        }
        return folders
    }
}
