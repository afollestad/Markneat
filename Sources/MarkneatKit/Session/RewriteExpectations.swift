import Foundation
import Synchronization

/// Rewrites Markneat makes of notes' links on disk as what they point at moves (`AssetAwareMover`, `LinkFollower`),
/// each by the digests (`MarkdownFileStore.digest(ofText:)`) of the text it rewrote and of what it writes, with the text
/// it rewrote. A session with unsaved edits that sees one land over the text its document was built from merges it
/// into them rather than holding a conflict (`DocumentSession`), as the person's typing and the rewrite touch different
/// lines. Writers expect a rewrite before writing it.
public final class RewriteExpectations: Sendable {
    private struct Key: Hashable {
        let base: Data
        let rewritten: Data
    }

    private struct Entries {
        /// Each kept rewrite's text, and when it came.
        var bases: [Key: (text: [UInt8], order: Int)] = [:]
        /// The rewrites in the order they came, the ones before `start` let go of; one taken, or expected again since,
        /// is let go of already (its order isn't the kept one's).
        var order: [(key: Key, order: Int)] = []
        var start = 0
        var next = 0
        var total = 0
    }

    /// How much text it keeps: one no open session ever takes (a note no window shows) is let go of once newer ones come.
    private let byteLimit: Int
    private let entries = Mutex(Entries())

    public init(byteLimit: Int = 64_000_000) {
        self.byteLimit = byteLimit
    }

    /// Notes that `rewritten`, about to be written, rewrote `base`.
    public func expect(rewriting base: [UInt8], into rewritten: [UInt8]) {
        let key = Key(base: MarkdownFileStore.digest(ofText: base), rewritten: MarkdownFileStore.digest(ofText: rewritten))
        entries.withLock { entries in
            entries.total -= entries.bases[key]?.text.count ?? 0
            entries.bases[key] = (base, entries.next)
            entries.order.append((key, entries.next))
            entries.next += 1
            entries.total += base.count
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

    /// The text the rewrite written as `digest` rewrote, if it's expected over the text whose digest is `base`.
    func base(of digest: Data, over base: Data) -> [UInt8]? {
        entries.withLock { $0.bases[Key(base: base, rewritten: digest)]?.text }
    }

    /// Lets go of the rewrite written as `digest` over `base`, once taken.
    func take(_ digest: Data, over base: Data) {
        entries.withLock { entries in
            entries.total -= entries.bases.removeValue(forKey: Key(base: base, rewritten: digest))?.text.count ?? 0
        }
    }
}
