import Foundation

/// Obsidian's wiki links following a move (`MarkdownReferences+Wiki.swift`). Obsidian finds a link's file by its path
/// from the vault's root first, then by the end of its path anywhere in the vault, in any case and a note's `.md` left
/// off (`[[Japan]]`, `[[Trips/Japan]]`), or from the note's folder for one opening `./` or `../`. A link that led to the
/// item alone, and no longer does, leads to it again by the shortest end of its new path, no shorter than it was
/// written, that leads only there (its whole path, at worst); one that may have led to another file of its name is
/// left, and its note reported.
extension LinkFollower {
    /// A wiki link's target that can't be written (`MarkdownReferences.isWikiTarget`): what a link that may have led to
    /// the item among others becomes, so the rewrite leaves it and reports it, as for any it refuses, and only where a
    /// block reads it (not in code).
    static let ambiguousTarget = "[ambiguous]"

    /// The workspace's files by their paths in it: as they are, and as they were before the move, for what a link led to
    /// then. Listed the first time a note holds a wiki link, each file under its folded name, with and without `.md`.
    final class WikiIndex {
        let root: URL
        /// The item's path in the workspace, before and after, as the listing walks it (`list`).
        private(set) var old: [String]
        private(set) var new: [String]
        /// The item's paths as given, for one the listing reaches by its real place.
        private let oldURL: URL
        private let newURL: URL
        /// Whether the item's paths are in the workspace as it lists them; when not (reached by a way the listing can't
        /// follow, or one it doesn't list), a link naming its old name is reported rather than followed.
        private var placed: Bool
        /// The root as the workspace spells it, which notes' folders are given under.
        private let spelled: String
        private let isCaseSensitive: Bool
        private var listed: WikiListing?
        /// What each target written by name becomes, worked out once a follow.
        private var named: [String: String?] = [:]

        /// The item's paths, `old` and `new`, are taken as the workspace reaches them (through a folder linked into it
        /// too), or resolved like the root, which is listed from where it really is.
        init(root: URL, old: URL, new: URL, isCaseSensitive: Bool) {
            let spelled = root.standardizedFileURL.path
            let base = root.canonicalFilePath
            func path(_ url: URL) -> [String]? {
                let written = url.standardizedFileURL.path
                let resolved = LinkFollower.canonical(url)
                let inside = written.hasPrefix(spelled + "/") ? written.dropFirst(spelled.count + 1)
                    : resolved.hasPrefix(base + "/") ? resolved.dropFirst(base.count + 1) : nil
                return inside.map { $0.split(separator: "/").map(String.init) }
            }
            self.root = URL(fileURLWithPath: base)
            self.spelled = spelled
            oldURL = old
            newURL = new
            let oldPath = path(old)
            let newPath = path(new)
            self.old = oldPath ?? [old.lastPathComponent]
            self.new = newPath ?? [new.lastPathComponent]
            placed = oldPath != nil && newPath != nil
            self.isCaseSensitive = isCaseSensitive
        }

        /// Whether the item's paths are in the workspace as it lists them (`placed`), once it's listed.
        var isPlaced: Bool {
            _ = list()
            return placed
        }

        /// `folder`'s path in the workspace, as the workspace spells it, or resolved like the root.
        func place(of folder: URL) -> [String]? {
            let written = folder.standardizedFileURL.path
            if written == spelled || written == root.path {
                return []
            }
            let resolved = LinkFollower.canonical(folder)
            let inside = written.hasPrefix(spelled + "/") ? written.dropFirst(spelled.count + 1)
                : resolved.hasPrefix(root.path + "/") ? resolved.dropFirst(root.path.count + 1) : nil
            return inside.map { $0.split(separator: "/").map(String.init) }
        }

        /// Whether `path`, in the workspace, is a file there as it's listed (an alias note's included), not a folder: what
        /// the listing says, not the disk later, which another rename may have changed meanwhile.
        func isFile(_ path: [String]) -> Bool {
            list().files.contains(key(path))
        }

        private func key(_ path: [String]) -> String {
            let joined = path.joined(separator: "/")
            return isCaseSensitive ? joined : joined.lowercased()
        }

        /// The files `parts` names, as Obsidian finds one, before the move or after.
        func files(named parts: [String], before: Bool) -> [[String]] {
            let listing = list()
            guard let last = parts.last else {
                return []
            }
            let paths = before ? listing.before : listing.after
            let found = (listing.byName[LinkFollower.folded(last)] ?? []).map { paths[$0] }.filter { LinkFollower.ends($0, with: parts) }
            // A path from the root is that file, though others end with it.
            let exact = found.filter { $0.count == parts.count }
            return exact.count == 1 ? exact : found
        }

        /// What `written`, a target by name, becomes, from `work` once a follow.
        func named(_ written: String, _ work: () -> String?) -> String? {
            if let known = named[written] {
                return known
            }
            let result = work()
            named[written] = result
            return result
        }

        /// Whether `path` is the item's old one, or inside it.
        func isItemBefore(_ path: [String]) -> Bool {
            _ = list()
            return starts(path, with: old)
        }

        /// Whether `path` is the item's new one, or inside it.
        func isItemAfter(_ path: [String]) -> Bool {
            _ = list()
            return starts(path, with: new)
        }

        /// Every file in the workspace, as Obsidian lists a vault: its hidden ones and packages' contents left out.
        private func list() -> WikiListing {
            if let listed {
                return listed
            }
            var listing = WikiListing()
            let (found, folders) = LinkFollower.listing(of: root)
            // Each of the item's paths as the listing walks it: one in a folder reached through a link it skips (inside
            // the vault) is the folder's real place instead, which links name it by; one neither way can't be placed.
            let walked = Set(folders.map(key)).union([""])
            func walkedPath(_ path: [String], _ url: URL) -> [String]? {
                if walked.contains(key(Array(path.dropLast()))) {
                    return path
                }
                let resolved = LinkFollower.canonical(url)
                guard resolved.hasPrefix(root.path + "/") else {
                    return nil
                }
                let real = resolved.dropFirst(root.path.count + 1).split(separator: "/").map(String.init)
                return walked.contains(key(Array(real.dropLast()))) ? real : nil
            }
            if placed, let oldWalked = walkedPath(old, oldURL), let newWalked = walkedPath(new, newURL) {
                old = oldWalked
                new = newWalked
            } else {
                placed = false
            }
            // One the listing doesn't reach where the workspace does (linked in twice) can't be placed either; a folder
            // it walked, though empty, can.
            if !found.contains(where: { starts($0, with: new) }), !folders.contains(where: { $0.count == new.count && starts($0, with: new) }) {
                placed = false
            }
            for after in found {
                listing.files.insert(key(after))
                let before = starts(after, with: new) ? old + after.dropFirst(new.count) : after
                for name in Set([after.last, before.last].compactMap { $0 }.flatMap { LinkFollower.names(of: $0) }) {
                    listing.byName[name, default: []].append(listing.after.count)
                }
                listing.after.append(after)
                listing.before.append(before)
            }
            listed = listing
            return listing
        }

        private func starts(_ path: [String], with prefix: [String]) -> Bool {
            path.count >= prefix.count && zip(path, prefix).allSatisfy { isCaseSensitive ? $0 == $1 : $0.lowercased() == $1.lowercased() }
        }
    }

    /// Every file in `root`, by its path from it, as Obsidian lists a vault: hidden ones and packages' contents left out,
    /// an alias note (a symbolic link) as its note, and a folder linked in as its contents, each real folder once; and
    /// every folder it walked.
    static func listing(of root: URL) -> (files: [[String]], folders: [[String]]) {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .isDirectoryKey, .isPackageKey]
        var found: [[String]] = []
        var folders: [[String]] = []
        var pending: [(folder: URL, path: [String])] = [(root, [])]
        var visited: [String] = [root.canonicalFilePath]
        while let (folder, path) = pending.popLast() {
            let enumerator = FileManager.default.enumerator(
                at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles, .skipsPackageDescendants]
            )
            let base = folder.standardizedFileURL.path
            while let url = enumerator?.nextObject() as? URL {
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
                        guard !visited.contains(where: { $0 == real || $0.hasPrefix(real + "/") || real.hasPrefix($0 + "/") }) else {
                            continue
                        }
                        visited.append(real)
                        folders.append(place)
                        pending.append((target, place))
                    }
                }
            }
        }
        return (found, folders)
    }

    /// Whether `path` ends with `parts`, as Obsidian matches a link: in any case, a note's `.md` left off or not.
    static func ends(_ path: [String], with parts: [String]) -> Bool {
        guard path.count >= parts.count, let last = parts.last, let file = path.last else {
            return false
        }
        let folders = zip(path.dropLast().suffix(parts.count - 1), parts.dropLast())
        return folders.allSatisfy { folded($0) == folded($1) } && names(of: file).contains(folded(last))
    }

    /// The names a link may give `file` by: its own, folded, and a note's without `.md`.
    static func names(of file: String) -> [String] {
        let name = folded(file)
        return name.hasSuffix(".md") ? [name, String(name.dropLast(3))] : [name]
    }

    /// `link`, a path opening `./` or `../`, from `folder`, both in the workspace; `nil` if it climbs out of it.
    static func resolved(_ link: String, from folder: [String]) -> [String]? {
        var path = folder
        for part in link.split(separator: "/") {
            if part == ".." {
                guard !path.isEmpty else {
                    return nil
                }
                path.removeLast()
            } else if part != "." {
                path.append(String(part))
            }
        }
        return path
    }

    /// `path` from `folder`, both in the workspace, as a relative path.
    static func relative(_ path: [String], from folder: [String]) -> String {
        let shared = zip(path, folder).prefix { $0 == $1 }.count
        return (Array(repeating: "..", count: folder.count - shared) + path.dropFirst(shared)).joined(separator: "/")
    }

    static func folded(_ name: String) -> String {
        name.precomposedStringWithCanonicalMapping.lowercased()
    }
}

extension LinkFollower.Move {
    /// What a wiki link's `target`, written in a note in `folder`, becomes: `nil` unless it led to the item, or into
    /// it, and no longer does (`LinkFollower+Wiki.swift`); `byName` only leaves ones opening `./` or `../` alone.
    func wikiDestination(for target: String, in folder: URL, byNameOnly: Bool = false) -> String? {
        guard let index = wiki else {
            return nil
        }
        let isSpace = { (character: Character) in character.unicodeScalars.allSatisfy(CharacterSet.whitespaces.contains) }
        let leading = target.prefix(while: isSpace)
        let trailing = String(target.reversed().prefix(while: isSpace).reversed())
        let written = String(target.dropFirst(leading.count).dropLast(trailing.count))
        let isRelative = written.hasPrefix("./") || written.hasPrefix("../")
        guard !(isRelative && byNameOnly) else {
            return nil
        }
        let rewritten = isRelative
            ? relativeWikiDestination(written, in: folder) : index.named(written) { namedWikiDestination(written, index: index) }
        guard let rewritten, rewritten != LinkFollower.ambiguousTarget else {
            return rewritten
        }
        return leading + rewritten + trailing
    }

    /// Whether `target`, a wiki link's, leads to the item where it is now, alone, as Obsidian reads it: by name, or
    /// opening `./` or `../`, which leads to a file by its path, as written.
    func wikiLeadsToItem(_ target: String) -> Bool {
        guard let index = wiki else {
            return true
        }
        let written = target.trimmingCharacters(in: .whitespaces)
        guard !written.hasPrefix("./"), !written.hasPrefix("../") else {
            return true
        }
        let fromRoot = written.hasPrefix("/")
        let parts = written.split(separator: "/").map(String.init)
        let found = index.files(named: parts, before: false).filter { !fromRoot || $0.count == parts.count }
        return index.isPlaced && found.count == 1 && found.allSatisfy(index.isItemAfter)
    }

    private func namedWikiDestination(_ written: String, index: LinkFollower.WikiIndex) -> String? {
        // A leading `/` names a path from the root alone, and keeps it.
        let fromRoot = written.hasPrefix("/")
        let parts = written.split(separator: "/").map(String.init)
        guard !parts.isEmpty else {
            return nil
        }
        // An item the listing doesn't reach: a link naming its old name may lead there, so it's reported.
        guard index.isPlaced else {
            let names = LinkFollower.names(of: index.old.last ?? "")
            return parts.contains { names.contains(LinkFollower.folded($0)) } ? LinkFollower.ambiguousTarget : nil
        }
        let files = { (before: Bool) in index.files(named: parts, before: before).filter { !fromRoot || $0.count == parts.count } }
        let led = files(true)
        guard let reached = led.first(where: index.isItemBefore) else {
            return nil
        }
        guard led.count == 1 else {
            return LinkFollower.ambiguousTarget
        }
        let landed = index.new + reached.dropFirst(index.old.count)
        // Written so it still leads there alone (a move that kept the name), it stays as written.
        if files(false) == [landed] {
            return nil
        }
        let keepsExtension = written.lowercased().hasSuffix(".md")
        if fromRoot {
            var path = landed
            if !keepsExtension, let last = path.last, last.lowercased().hasSuffix(".md") {
                path[path.count - 1] = String(last.dropLast(3))
            }
            return "/" + path.joined(separator: "/")
        }
        for count in parts.count...max(parts.count, landed.count) {
            var suffix = Array(landed.suffix(count))
            if !keepsExtension, let last = suffix.last, last.lowercased().hasSuffix(".md") {
                suffix[suffix.count - 1] = String(last.dropLast(3))
            }
            if index.files(named: suffix, before: false) == [landed] {
                return suffix.joined(separator: "/")
            }
        }
        return LinkFollower.ambiguousTarget
    }

    /// A link opening `./` or `../`, from the note's folder, in the workspace's own paths, as Obsidian reads it within
    /// the vault (a folder linked in from elsewhere included), still opening `./` or `../`, so it isn't read by name
    /// instead. A name without `.md` is a note's first, as Obsidian reads it, and never a folder's, which Obsidian
    /// doesn't link (a folder beside its note, `Japan/` and `Japan.md`). One to an item the workspace can't place is
    /// reported.
    private func relativeWikiDestination(_ written: String, in folder: URL) -> String? {
        guard let index = wiki, let from = index.place(of: folder) else {
            return nil
        }
        let keepsExtension = written.lowercased().hasSuffix(".md")
        for candidate in keepsExtension ? [written] : [written + ".md", written] {
            let path = LinkFollower.resolved(candidate, from: from)
            guard let path, index.isItemBefore(path) else {
                // A note it names, still there, is what it leads to: not a file of its bare name beside it.
                if candidate != written, let path, index.isFile(path) {
                    return nil
                }
                continue
            }
            guard index.isPlaced else {
                return LinkFollower.ambiguousTarget
            }
            let landed = index.new + path.dropFirst(index.old.count)
            guard index.isFile(landed) else {
                continue
            }
            var relative = LinkFollower.relative(landed, from: from)
            if candidate != written, relative.lowercased().hasSuffix(".md") {
                relative = String(relative.dropLast(3))
            }
            return relative.hasPrefix("./") || relative.hasPrefix("../") ? relative : "./" + relative
        }
        return nil
    }
}

/// A workspace's files, as `LinkFollower.WikiIndex` lists them.
private struct WikiListing {
    var before: [[String]] = []
    var after: [[String]] = []
    /// Every file's path, folded for case where the volume ignores it, for `isFile`.
    var files: Set<String> = []
    /// Each file's index in both, by its folded name, and by it without `.md`.
    var byName: [String: [Int]] = [:]
}
