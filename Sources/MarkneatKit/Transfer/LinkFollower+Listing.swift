import Foundation

/// A workspace's files as Obsidian lists a vault (`listing(of:)`), which wiki links are found by and a moving note's
/// images are judged against (`AssetAwareMover.unshared`).
extension LinkFollower {
    /// A workspace as `listing(of:)` walks it.
    struct Listing {
        /// Every file, by its path from the root.
        let files: [[String]]
        /// Every folder walked.
        let folders: [[String]]
        /// Whether every folder could be listed.
        let isComplete: Bool
    }

    /// Every file in `root`, by its path from it, as Obsidian lists a vault: hidden ones and packages' contents left out,
    /// an alias note (a symbolic link) as its note, and a folder linked in as its contents, each real folder once; and
    /// every folder it walked. Folders named in `skipping` aren't entered. `hidden` takes in hidden ones too, but no word
    /// of one it can't read, such as those macOS keeps on a drive; not `~/Library`, which macOS asks the person about.
    static func listing(of root: URL, skipping: Set<String> = [], hidden: Bool = false) -> Listing {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .isDirectoryKey, .isPackageKey]
        var found: [[String]] = []
        var folders: [[String]] = []
        var pending: [(folder: URL, path: [String])] = [(root, [])]
        var visited: [String] = [root.canonicalFilePath]
        let failures = ListingFailures()
        while let (folder, path) = pending.popLast() {
            let enumerator = enumerator(of: folder, keys: keys, hidden: hidden, failures: failures)
            let base = folder.standardizedFileURL.path
            while let url = enumerator?.nextObject() as? URL {
                if skipping.contains(url.lastPathComponent) || hidden && isLibrary(url) {
                    enumerator?.skipInsides(of: url)
                    continue
                }
                let full = url.standardizedFileURL.path
                guard full.hasPrefix(base + "/"), let values = try? url.resourceValues(forKeys: keys) else {
                    continue
                }
                let place = path + full.dropFirst(base.count + 1).split(separator: "/").map(String.init)
                if values.isRegularFile == true {
                    found.append(place)
                } else if values.isDirectory == true, values.isPackage != true, values.isSymbolicLink != true {
                    folders.append(place)
                } else if values.isSymbolicLink == true {
                    let target = url.resolvingSymlinksInPath()
                    let resolved = try? target.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey])
                    if resolved?.isRegularFile == true {
                        found.append(place)
                    } else if resolved?.isDirectory == true {
                        // A folder already listed, or one holding one (a link out to `~`, or to the vault's own
                        // folders), isn't walked again.
                        let real = target.canonicalFilePath
                        guard !visited.contains(where: { $0 == real || isAncestor(real, of: $0) || isAncestor($0, of: real) }) else {
                            continue
                        }
                        visited.append(real)
                        folders.append(place)
                        pending.append((target, place))
                    }
                }
            }
        }
        return Listing(files: found, folders: folders, isComplete: failures.count == 0)
    }

    private static func isLibrary(_ url: URL) -> Bool {
        url.lastPathComponent == "Library"
            && url.canonicalFilePath == FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first?.canonicalFilePath
    }

    /// Whether `url` or a folder it's in, below `folder`, is hidden, by a leading dot or its flag.
    private static func isHidden(_ url: URL, below folder: URL) -> Bool {
        var url = url
        while url.pathComponents.count > folder.pathComponents.count {
            if (try? url.resourceValues(forKeys: [.isHiddenKey]))?.isHidden ?? url.lastPathComponent.hasPrefix(".") {
                return true
            }
            url.deleteLastPathComponent()
        }
        return false
    }

    /// An enumerator of `folder` as `listing` walks it, each folder it can't read, itself included, counted in `failures`.
    private static func enumerator(
        of folder: URL,
        keys: Set<URLResourceKey>,
        hidden: Bool,
        failures: ListingFailures
    ) -> FileManager.DirectoryEnumerator? {
        let enumerator = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: Array(keys),
            options: hidden ? .skipsPackageDescendants : [.skipsHiddenFiles, .skipsPackageDescendants]
        ) { url, _ in
            if !isHidden(url, below: folder) {
                failures.count += 1
            }
            return true
        }
        if enumerator == nil {
            failures.count += 1
        }
        return enumerator
    }
}

/// The folders a listing couldn't read (`LinkFollower.listing`), counted as its enumerators come on them.
private final class ListingFailures {
    var count = 0
}
