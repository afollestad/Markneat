import Foundation

/// Where a shared note's links to local files came from, as only media this person adds joins its share: anyone who may
/// edit the note can name a file of theirs.
struct SharedLinks: Codable, Equatable {
    enum Origin: String, Codable {
        /// Shown, and added on this Mac, which brings its file in.
        case here
        /// This person's, but not shown yet, as a plain link or in code, so someone else may be the one who shows it.
        case mention
        /// Shown, and added on another of this account's devices, which brings its file in.
        case elsewhere
        /// Someone else's, or maybe so.
        case arrived
    }

    /// Where a first share of the note stands as its links are followed.
    enum Sharing {
        case none
        /// The person just asked for it: what this account added anywhere is brought in, as they see it now.
        case begins
        /// The same, once it synced, which may have put other files where the links lead.
        case synced
    }

    /// What was settled of a file the note shows, whosever link leads to it since.
    struct File: Codable, Equatable {
        /// Whether it may join: `true` lasts while a link that let it in stays, `false` for good.
        var joins: Bool
        /// What it last held, which tells it once it's back from the Trash: that gives it another record.
        var digest: String?
    }

    /// What following a note's text found of its links, by name.
    struct Changes {
        /// Those this person added.
        var added: Set<String> = []
        /// Those Markneat wrote in place of others.
        var rewritten: Set<String> = []
    }

    /// By `SharedMedia.Link.name`, for those the note holds.
    var origins: [String: Origin] = [:]
    /// The record each shown link last led to, by the link's name, kept while its file is gone.
    var leads: [String: String] = [:]
    /// The note's folder when its links were last followed, which tells what a move of it wrote.
    var folder: String?
    /// By their records' names. Kept apart (`SyncBaseStore.KeptLinks.files`), as it holds nothing of the note's text.
    var files: [String: File] = [:]

    private enum CodingKeys: CodingKey {
        case origins, leads, folder
    }

    /// Whether the note moved to `folder` since its links were last followed.
    func isMoved(to folder: String) -> Bool {
        self.folder.map { $0 != folder } ?? false
    }

    /// Notes the links of a version that arrived; `isOwn` when this account added those new in it, but for its `renames`. One
    /// that's neither may have been written anew there in place of someone else's, should any of those be gone: even one whose
    /// file went too, as Markneat rewrites links that lead to nothing.
    mutating func take(arriving links: Set<SharedMedia.Link>, isOwn: Bool, renames: LinkRenames) -> Changes {
        let (names, shown) = (Set(links.map(\.name)), Self.shown(links))
        let rewritten = inherit(names, renames)
        let mayTakePlaces = origins.contains { $0.value == .arrived && !names.contains($0.key) && SharedMedia.isMedia($0.key) }
        for name in names where isNew(name, isShown: shown.contains(name)) {
            origins[name] = !isOwn || mayTakePlaces ? .arrived : shown.contains(name) ? .elsewhere : .mention
        }
        return Changes(rewritten: rewritten)
    }

    /// Follows the note's text as it is here, whose new links were added here unless it `isUnread` (`KeptLinks`), or are
    /// among `renames`. This Mac brings in what this account added anywhere once `sharing` begins here.
    mutating func follow(_ links: Set<SharedMedia.Link>, isUnread: Bool, sharing: Sharing, renames: LinkRenames) -> Changes {
        let (names, shown) = (Set(links.map(\.name)), Self.shown(links))
        var changes = Changes(rewritten: inherit(names, renames))
        let before = self
        origins = [:]
        for name in names {
            let isShown = shown.contains(name)
            let known = before.isNew(name, isShown: isShown) ? nil : before.origins[name]
            if known == nil, !isUnread {
                changes.added.insert(name)
            }
            let origin = known ?? (isUnread ? .arrived : .here)
            origins[name] = isShown || origin == .arrived ? origin : .mention
            if sharing == .begins, origins[name] == .elsewhere {
                origins[name] = .here
            }
        }
        lead(leads.filter { shown.contains($0.key) })
        // Someone else's link to a file that this person's let in doesn't keep it in once they all went.
        let left = before.leadsOfOwn.subtracting(leadsOfOwn)
        files = files.filter { !$0.value.joins || !left.contains($0.key) }
        return changes
    }

    /// Has each of `names` among `renames` stand as the one it was: as someone else's should any be, but for one to the same
    /// file as a link of this person's (`./map.png` beside `map.png`), which let it in. Returns those that do.
    private mutating func inherit(_ names: Set<String>, _ renames: LinkRenames) -> Set<String> {
        let before = self
        var inheriting: Set<String> = []
        for name in names {
            let former = (renames.former[name] ?? []).filter { before.origins[$0] != nil }.sorted()
            let theirs = former.filter { before.origins[$0] == .arrived }
            let own = former.first { name in
                !theirs.contains(name) && theirs.allSatisfy { before.leads[$0] != nil && before.leads[$0] == before.leads[name] }
            }
            if let known = own ?? theirs.first {
                (origins[name], leads[name]) = (before.origins[known], before.leads[known])
                inheriting.insert(name)
            }
        }
        return inheriting
    }

    /// Notes where the shown links lead now. A file none leads to any more is this person's alone again.
    mutating func lead(_ now: [String: String]) {
        let left = Set(leads.values).subtracting(now.values)
        files = files.filter { !$0.value.joins || !left.contains($0.key) }
        leads = now
    }

    /// Has the links that led to any of `freed` (`KeptLinks.freed`), with the note in `noteFolder` then, bring in nothing else.
    mutating func leave(_ freed: Set<String>, in noteFolder: String) {
        for (name, origin) in origins where [.here, .elsewhere].contains(origin) {
            var path: [Substring] = []
            for part in (noteFolder + "/" + name).split(separator: "/") where part != "." {
                if part == ".." {
                    _ = path.popLast()
                } else {
                    path.append(part)
                }
            }
            if freed.contains(SharedMedia.key(path.joined(separator: "/"))) || leads[name].map(freed.contains) == true {
                origins[name] = .arrived
            }
        }
    }

    /// The files this person's links lead to.
    private var leadsOfOwn: Set<String> {
        Set(leads.filter { origins[$0.key] != .arrived }.values)
    }

    private func isNew(_ name: String, isShown: Bool) -> Bool {
        origins[name] == nil || origins[name] == .mention && isShown
    }

    private static func shown(_ links: Set<SharedMedia.Link>) -> Set<String> {
        Set(links.filter(\.isShown).map(\.name))
    }
}
