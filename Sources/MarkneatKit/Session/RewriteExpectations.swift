import Foundation
import Synchronization

/// Rewrites Markneat makes of notes on disk outside their editors, such as their links following what they point at,
/// each by the digests (`MarkdownFileStore.digest(ofText:)`) of the text it rewrote and of what it writes, with the text
/// it rewrote. A session with unsaved edits that sees one land over the text its document was built from merges it
/// into them rather than holding a conflict (`DocumentSession`), as the person's typing and the rewrite touch different
/// lines. Writers expect a rewrite before writing it.
public final class RewriteExpectations: Sendable {
    private struct Key: Hashable {
        let base: Data
        let rewritten: Data
    }

    private struct Entry {
        let text: [UInt8]
        let isLocked: Bool
        /// When it came, last.
        var order: Int
        /// How many notes it's expected for, as two holding the same text are rewritten the same way.
        var count: Int
    }

    private struct Entries {
        var bases: [Key: Entry] = [:]
        /// The rewrites in the order they came, the ones before `start` let go of; one taken, or expected again since,
        /// is let go of already (its order isn't the kept one's).
        var order: [(key: Key, order: Int)] = []
        var start = 0
        var next = 0
        var total = 0
    }

    /// What rewrites did to notes' links, until sync follows them.
    private struct Renamed {
        /// By `place(of:)`, each note's in order.
        var notes: [String: [RenamedLinks]] = [:]
        var count = 0
    }

    /// How much text it keeps: one no open session ever takes (a note no window shows) is let go of once newer ones come.
    private let byteLimit: Int
    private let entries = Mutex(Entries())
    private let renamed = Mutex(Renamed())
    /// What opens the locked notes among those rewritten; one it can't open is left as it is.
    let keys: NoteKeyring?

    public init(byteLimit: Int = 64_000_000, keys: NoteKeyring? = nil) {
        self.byteLimit = byteLimit
        self.keys = keys
    }

    /// Takes what rewrites did to the links of the note at `url`, read as the text whose digest is `digest`: all since the
    /// last call, but for any not written yet as it was read. A locked note's stay past its key: they never leave memory.
    func takeLinkRenames(of url: URL, asOf digest: Data) -> LinkRenames {
        renamed.withLock { renamed in
            let place = Self.place(of: url)
            let all = renamed.notes[place] ?? []
            let count = all.firstIndex { $0.base == digest } ?? all.count
            renamed.notes[place] = count == all.count ? nil : Array(all[count...])
            return all[..<count].reduce(into: LinkRenames()) { $0.add($1.renames) }
        }
    }

    /// How many rewrites of links it was told of, for `forgetLinkRenames(in:before:except:)`.
    var linkRenameCount: Int {
        renamed.withLock { $0.count }
    }

    /// Lets go of what the first `count` rewrites did to the links of notes in `folder`, but for `notes`. A note that goes
    /// leaves its own for whatever takes its place, and one rewritten and put back is never read again.
    func forgetLinkRenames(in folder: URL, before count: Int, except notes: [URL]) {
        let (within, kept) = (Self.place(of: folder) + "/", Set(notes.map(Self.place)))
        renamed.withLock { renamed in
            for (place, all) in renamed.notes where place.hasPrefix(within) && !kept.contains(place) {
                let newer = all.filter { $0.order >= count }
                renamed.notes[place] = newer.isEmpty ? nil : newer
            }
        }
    }

    /// The same whichever way a workspace's folder is reached.
    private static func place(of url: URL) -> String {
        SharedMedia.key(url.resolvingSymlinksInPath().path)
    }

    /// Notes that `rewritten`, about to be written to the note at `url`, rewrote `base`, a locked note's text or not
    /// (`forgetLocked()`), with what that does to its links.
    public func expect(
        rewriting base: [UInt8],
        into rewritten: [UInt8],
        at url: URL,
        renames: [MarkdownReferences.Rename],
        isLocked: Bool
    ) {
        let key = Key(base: MarkdownFileStore.digest(ofText: base), rewritten: MarkdownFileStore.digest(ofText: rewritten))
        if !renames.isEmpty {
            renamed.withLock { renamed in
                let links = RenamedLinks(base: key.base, renames: LinkRenames(renames), order: renamed.count)
                renamed.notes[Self.place(of: url), default: []].append(links)
                renamed.count += 1
            }
        }
        entries.withLock { entries in
            if var entry = entries.bases[key] {
                entry.order = entries.next
                entry.count += 1
                entries.bases[key] = entry
            } else {
                entries.bases[key] = Entry(text: base, isLocked: isLocked, order: entries.next, count: 1)
                entries.total += base.count
            }
            entries.order.append((key, entries.next))
            entries.next += 1
            while entries.total > byteLimit, entries.bases.count > 1, entries.start < entries.order.count {
                let oldest = entries.order[entries.start]
                entries.start += 1
                if entries.bases[oldest.key]?.order == oldest.order {
                    entries.total -= entries.bases.removeValue(forKey: oldest.key)?.text.count ?? 0
                }
            }
            // Slots let go of are dropped once they're most of the list.
            if entries.order.count > 1024, entries.order.count > 2 * entries.bases.count {
                entries.order = entries.order[entries.start...].filter { entries.bases[$0.key]?.order == $0.order }
                entries.start = 0
            }
        }
    }

    /// Lets go of locked notes' texts, as their keys go.
    func forgetLocked() {
        entries.withLock { entries in
            entries.bases = entries.bases.filter { !$0.value.isLocked }
            entries.total = entries.bases.values.reduce(0) { $0 + $1.text.count }
        }
    }

    /// The text the rewrite written as `digest` rewrote, if it's expected over the text whose digest is `base`.
    func base(of digest: Data, over base: Data) -> [UInt8]? {
        entries.withLock { $0.bases[Key(base: base, rewritten: digest)]?.text }
    }

    /// Takes the rewrite written as `digest` over `base` for one note, letting it go once every note it was expected
    /// for took it.
    func take(_ digest: Data, over base: Data) {
        let key = Key(base: base, rewritten: digest)
        entries.withLock { entries in
            guard var entry = entries.bases[key] else {
                return
            }
            entry.count -= 1
            if entry.count > 0 {
                entries.bases[key] = entry
            } else {
                entries.bases[key] = nil
                entries.total -= entry.text.count
            }
        }
    }
}

/// What one rewrite did to a note's links.
private struct RenamedLinks {
    /// The digest of the text it was made from.
    let base: Data
    let renames: LinkRenames
    /// How many came before it.
    let order: Int
}
