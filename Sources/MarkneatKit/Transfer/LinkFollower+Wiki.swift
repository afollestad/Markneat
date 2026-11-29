import Foundation

/// Obsidian's wiki links following a move (`MarkdownReferences+Wiki.swift`). Obsidian finds a link's file by its path
/// from the vault's root first, then by the end of its path anywhere in the vault, in any case and a note's `.md` left
/// off (`[[Japan]]`, `[[Trips/Japan]]`), or from the note's folder for one opening `./` or `../`. A link that led to the
/// item alone, and no longer does, leads to it again by the shortest end of its new path, no shorter than it was
/// written, that leads only there (its whole path, at worst); one that may have led to another file of its name is
/// left, and its note reported.
extension LinkFollower {
    /// A wiki link's target that can't be written (`MarkdownReferences.isWikiTarget`): what a link becomes when where it
    /// should lead can't be told (it may have led to the item among others, the item takes it from another file, or one
    /// an earlier follow found taken may lead amiss now: `Move.says(taken:earlier:read:)`), so the rewrite leaves it and
    /// reports it, as for any it refuses, and only where a block reads it (not in code).
    static let ambiguousTarget = "[ambiguous]"

    /// What a follow found of a note's wiki links by name, so a later follow of the same item undoes or carries on only
    /// what this one did: the next name an auto-named note takes, an undo's follow back, or a redo's follow after its
    /// undo (`follow(…leaving:)`).
    public struct WikiHistory: Sendable, Equatable {
        /// Targets that led elsewhere and lead to the item now, alone or among others, or that may have led to it among
        /// others, left as they were: another file's, so a later follow of the item leaves them as written, while the note
        /// reads them, saying them where they may lead amiss. Each with how many links the note read by it (look-alikes in
        /// code left out), so one written since, which may be the item's, is told apart.
        var taken: [String: Int] = [:]
        /// Of `taken`, those that may have led to the item among others: one of them may be the item's.
        var ambiguous: Set<String> = []
        /// Targets it wrote, to lead to the item.
        var written: Set<String> = []

        var isEmpty: Bool {
            taken.isEmpty && written.isEmpty
        }
    }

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
        /// follow, or one it doesn't list), a link naming its old name or its new one is reported rather than followed.
        private var placed: Bool
        /// The root as the workspace spells it, which notes' folders are given under.
        private let spelled: String
        /// Whether the item is a folder, which links name by their folders, not their file's name.
        let isFolder: Bool
        private let isCaseSensitive: Bool
        private var listed: WikiListing?
        /// Targets by name that led elsewhere and lead to the item once it moved, alone or among others, or that may have
        /// led to it among others (`ambiguous` too).
        private(set) var taken: Set<String> = []
        private(set) var ambiguous: Set<String> = []
        /// What each target written by name becomes, worked out once a follow.
        private var named: [String: String?] = [:]

        /// The item's paths, `old` and `new`, are taken as the workspace reaches them (through a folder linked into it
        /// too), or resolved like the root, which is listed from where it really is.
        init(root: URL, old: URL, new: URL, isFolder: Bool, isCaseSensitive: Bool) {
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
            self.isFolder = isFolder
            self.isCaseSensitive = isCaseSensitive
        }

        /// Whether the item's paths are in the workspace as it lists them (`placed`), once it's listed.
        var isPlaced: Bool {
            _ = list()
            return placed
        }

        /// `folder`'s path in the workspace as the listing walks it, by the rule the item's paths are placed by
        /// (`walkedPath`): as the workspace spells it, or its real place under the root.
        func place(of folder: URL) -> [String]? {
            let written = folder.standardizedFileURL.path
            if written == spelled || written == root.path {
                return []
            }
            let resolved = LinkFollower.canonical(folder)
            let inside = written.hasPrefix(spelled + "/") ? written.dropFirst(spelled.count + 1)
                : resolved.hasPrefix(root.path + "/") ? resolved.dropFirst(root.path.count + 1) : nil
            guard let path = inside.map({ $0.split(separator: "/").map(String.init) }) else {
                return nil
            }
            // A folder's place is its own, not its parent's: the walk lists the folders it entered.
            return walkedPath(path + ["x"], folder.appendingPathComponent("x")).map { Array($0.dropLast()) }
        }

        /// `path`, the workspace's spelling of `url`, as the listing walks it: one in a folder reached through a link it
        /// skips (inside the vault) is the folder's real place instead, which links name it by; `nil` neither way.
        private func walkedPath(_ path: [String], _ url: URL) -> [String]? {
            let walked = list().walked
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

        /// Records `written`, a target by name, as one the item took, or, `ambiguous`, one that may have led to it among
        /// others (`LinkFollower.WikiHistory.taken`).
        func take(_ written: String, ambiguous: Bool = false) {
            taken.insert(written)
            if ambiguous {
                self.ambiguous.insert(written)
            }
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
            let walk = LinkFollower.listing(of: root)
            let (found, folders) = (walk.files, walk.folders)
            listing.walked = Set(folders.map(key)).union([""])
            listed = listing
            // Each of the item's paths as the listing walks it (`walkedPath`); one placed neither way can't be, and is
            // reported, though the other still matches what it can.
            if placed {
                let oldWalked = walkedPath(old, oldURL)
                let newWalked = walkedPath(new, newURL)
                old = oldWalked ?? old
                new = newWalked ?? new
                placed = oldWalked != nil && newWalked != nil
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

    /// Whether the folder at path `ancestor` holds `path`, `/` all of them.
    static func isAncestor(_ ancestor: String, of path: String) -> Bool {
        path.hasPrefix(ancestor.hasSuffix("/") ? ancestor : ancestor + "/")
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

    /// Whether `written`, a wiki link's target by name, is one the item took (`WikiIndex.take`), as its destination was
    /// found.
    func wikiTakes(_ written: String) -> Bool {
        wiki?.taken.contains(written) == true
    }

    /// Of those the item took (`wikiTakes`), whether `written` may have led to it among others.
    func wikiTakesAsAmbiguous(_ written: String) -> Bool {
        wiki?.ambiguous.contains(written) == true
    }

    /// Whether `target`, a wiki link's, leads to the item where it is now, alone, as Obsidian reads it: by name, or
    /// opening `./` or `../`, which leads to a file by its path, as written.
    func wikiLeadsToItem(_ target: String) -> Bool {
        guard wiki != nil else {
            return true
        }
        let written = target.trimmingCharacters(in: .whitespaces)
        guard !written.hasPrefix("./"), !written.hasPrefix("../") else {
            return true
        }
        return wikiReach(of: written, before: false) == .alone
    }

    /// How a wiki link's target by name reaches the item, as Obsidian reads it.
    enum WikiReach {
        case none
        case amongOthers
        case alone
    }

    /// How `written`, a wiki link's target by name, reaches the item `before` the move or now; `nil` where the workspace
    /// can't place it (`WikiIndex.isPlaced`).
    func wikiReach(of written: String, before: Bool) -> WikiReach? {
        guard let index = wiki, index.isPlaced else {
            return nil
        }
        let fromRoot = written.hasPrefix("/")
        let parts = written.split(separator: "/").map(String.init)
        let found = index.files(named: parts, before: before).filter { !fromRoot || $0.count == parts.count }
        guard found.contains(where: before ? index.isItemBefore : index.isItemAfter) else {
            return WikiReach.none
        }
        return found.count == 1 ? .alone : .amongOthers
    }

    /// Whether this follow says a link by `written`, which the `earlier` follow of the item found taken and the note
    /// reads `read` of now, rather than leaving it unsaid. It does where a link may lead amiss once the item moves: to
    /// the item alone now, as it didn't; away from it, where one of its links may have been the item's (the earlier
    /// follow wrote it, more are read than were taken, or it may have led there among others); or to it among others,
    /// having led there alone or among others too, where one of its links is the item's (written, or more read), as a
    /// follow without a history says such a link. Not where the name never reached the item, so a link said once isn't
    /// said again at each name an auto-named note takes; nor where it comes to reach the item only among others; nor
    /// where it reaches the item as it did, alone, or among others with none of its links the item's.
    func says(taken written: String, earlier: LinkFollower.WikiHistory, read: Int) -> Bool {
        let isItems = earlier.written.contains(written) || read > earlier.taken[written, default: 0]
        guard let before = wikiReach(of: written, before: true), let now = wikiReach(of: written, before: false) else {
            // Where the item can't be placed, said where one of them may be the item's.
            return isItems || earlier.ambiguous.contains(written)
        }
        switch (before, now) {
        case (.none, .alone), (.amongOthers, .alone):
            return true
        case (.alone, .none), (.amongOthers, .none):
            return isItems || earlier.ambiguous.contains(written)
        case (.alone, .amongOthers), (.amongOthers, .amongOthers):
            return isItems
        default:
            return false
        }
    }

    private func namedWikiDestination(_ written: String, index: LinkFollower.WikiIndex) -> String? {
        // A leading `/` names a path from the root alone, and keeps it.
        let fromRoot = written.hasPrefix("/")
        let parts = written.split(separator: "/").map(String.init)
        guard !parts.isEmpty else {
            return nil
        }
        // One naming the item by neither its old name nor its new one leads where it did, and the workspace isn't listed
        // for it (a look-alike in code, say): a folder is named by a link's folders (`[[Japan/Kyoto]]`, or `[[Sub/Kyoto]]`
        // reaching into it by one inside, which `Japan` renamed `Sub` gives another file), a file by its file part.
        let names = LinkFollower.names(of: index.old.last ?? "") + LinkFollower.names(of: index.new.last ?? "")
        let naming = index.isFolder ? parts.dropLast() : parts.suffix(1)
        guard naming.contains(where: { names.contains(LinkFollower.folded($0)) }) else {
            return nil
        }
        // An item the listing doesn't reach: a link naming its old name or its new one may lead there, so it's reported.
        guard index.isPlaced else {
            return LinkFollower.ambiguousTarget
        }
        let files = { (before: Bool) in index.files(named: parts, before: before).filter { !fromRoot || $0.count == parts.count } }
        let led = files(true)
        guard let reached = led.first(where: index.isItemBefore) else {
            let now = files(false)
            // Another file's, taken; one that led nowhere is the item's now, mended, and follows it on.
            if !led.isEmpty, now.contains(where: index.isItemAfter) {
                index.take(written)
            }
            // It led elsewhere, and leads to the item alone now (a note renamed to a name a path from the root, or the only
            // file, now gives it): it's said, not rewritten. One that led nowhere and leads somewhere now is mended; one
            // the rename only makes ambiguous isn't the item's to say.
            return !led.isEmpty && now != led && now.count == 1 && now.allSatisfy(index.isItemAfter) ? LinkFollower.ambiguousTarget : nil
        }
        guard led.count == 1 else {
            // It may have led to the item among others: left as it is, and so by a later follow of the item.
            index.take(written, ambiguous: true)
            return LinkFollower.ambiguousTarget
        }
        let landed = index.new + reached.dropFirst(index.old.count)
        // Written so it still leads there alone (a move that kept the name), it stays as written.
        if files(false) == [landed] {
            return nil
        }
        return Self.newTarget(for: landed, written: written, parts: parts, fromRoot: fromRoot, index: index)
    }

    /// What a link written `written` (`parts`) that led to the item becomes for its file now at `landed`: its path from
    /// the root for one opening `/`; otherwise the shortest end of it, no shorter than written, that leads only there,
    /// its `.md` kept or left off as it was.
    private static func newTarget(
        for landed: [String],
        written: String,
        parts: [String],
        fromRoot: Bool,
        index: LinkFollower.WikiIndex
    ) -> String {
        let keepsExtension = written.lowercased().hasSuffix(".md")
        func spelled(_ path: [String]) -> [String] {
            guard !keepsExtension, let last = path.last, last.lowercased().hasSuffix(".md") else {
                return path
            }
            return Array(path.dropLast()) + [String(last.dropLast(3))]
        }
        if fromRoot {
            return "/" + spelled(landed).joined(separator: "/")
        }
        for count in parts.count...max(parts.count, landed.count) {
            let suffix = spelled(Array(landed.suffix(count)))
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
    /// The folders walked, folded as `files` is, the root as `""`.
    var walked: Set<String> = []
    /// Every file's path, folded for case where the volume ignores it, for `isFile`.
    var files: Set<String> = []
    /// Each file's index in both, by its folded name, and by it without `.md`.
    var byName: [String: [Int]] = [:]
}
