import AppKit
import MarkneatKit

/// Commits for edits that change more than the leaves from one place on: scattered leaves changed in place (Replace
/// All), and leaves changed anywhere, found by comparing documents (a list restyled whole, front matter put first).
extension BlockListView {
    /// `commitEdit` for an edit that changes scattered leaves in place, adding or removing none (Replace All, and undoing
    /// it): each of `changed` is shown afresh, and nothing between them is touched.
    @discardableResult
    func commitEdit(changing changed: [Int], _ change: (inout MarkdownDocument) -> Void) -> MarkdownDocument? {
        guard let old = document else {
            return nil
        }
        writingTools.personWillEdit()
        let new: MarkdownDocument
        if let commit = controller?.commit {
            guard let committed = commit(change) else {
                return nil
            }
            new = committed
        } else {
            var copy = old
            change(&copy)
            new = copy
        }
        if new.leaves.count == old.leaves.count {
            // From the last, so each run's items are where `old` put them; each pass shows one run of neighboring leaves
            // afresh.
            var shown = old
            let runs = Self.runs(of: changed).filter { $0.upperBound <= new.leaves.count }
            // Each pass after the first compares `new` with itself, which tells it no list changed.
            for run in runs {
                forgetListNumbers(from: old, to: new, start: run.lowerBound, oldEnd: run.upperBound, newCount: run.count)
            }
            for run in runs.reversed() {
                apply(new, from: shown, start: run.lowerBound, through: run.upperBound)
                shown = new
            }
        } else {
            setDocument(new)
        }
        controller?.onEdit?()
        return new
    }

    /// `commitEdit` for an edit that can change leaves anywhere (a list restyled whole, front matter put first, a block
    /// style over blocks it leaves alone between ones it changes): the leaves it changed are found by comparing the two
    /// documents, one pass over each, and shown afresh.
    ///
    /// The documents compared are the one the change was made to and the one it made: after a save, the view's still has
    /// the leaves the save wrote, which the saved one holds as source, and every leaf from the first edited to the end
    /// would compare as changed. A save keeps leaves' identities, kinds, and count (renumbering a list's items, at
    /// most, which `apply` shows afresh past the span), so the span fits the view's document too. Undo and redo pass the
    /// span the edit had (`known`, in the view's document) rather than compare theirs, the view's own from before a
    /// save, against the saved one. Returns the document and the span shown afresh.
    @discardableResult
    func commitEdit(
        diffing change: (inout MarkdownDocument) -> Void,
        span known: Range<Int>? = nil
    ) -> (document: MarkdownDocument, span: Range<Int>)? {
        guard let old = document else {
            return nil
        }
        writingTools.personWillEdit()
        let new: MarkdownDocument
        var base = old
        if let commit = controller?.commit {
            guard let committed = commit({ document in
                base = document
                change(&document)
            }) else {
                return nil
            }
            new = committed
        } else {
            var copy = old
            change(&copy)
            new = copy
        }
        let found = known ?? Self.changedSpan(from: base, to: new) ?? (0..<min(1, old.leaves.count))
        let span = found.clamped(to: 0..<old.leaves.count)
        apply(new, from: old, start: span.lowerBound, through: span.upperBound)
        controller?.onEdit?()
        return (new, span)
    }

    /// `span` of a document's leaves, in the document an edit made of it, whose leaf count differs by `delta`: what
    /// undoing the edit shows afresh.
    static func mirrored(_ span: Range<Int>, by delta: Int) -> Range<Int> {
        span.lowerBound..<max(span.upperBound + delta, span.lowerBound)
    }

    /// The leaves of `old` that `new` changed (their identity, kind, containers, or content), as one span from the first
    /// to the last: `new` holds others in their place, as many as the leaf counts differ by. `nil` when none changed.
    static func changedSpan(from old: MarkdownDocument, to new: MarkdownDocument) -> Range<Int>? {
        var start = 0
        for (before, after) in zip(old.leaves, new.leaves) {
            guard same(before, after) else {
                break
            }
            start += 1
        }
        let delta = new.leaves.count - old.leaves.count
        guard start < max(old.leaves.count, new.leaves.count) else {
            return nil
        }
        // The last leaf of `old` that doesn't match its counterpart in `new`, counting from the same end.
        var end = start
        var index = max(start, start - delta)
        for (before, after) in zip(old.leaves.dropFirst(index), new.leaves.dropFirst(index + delta)) {
            if !same(before, after) {
                end = index + 1
            }
            index += 1
        }
        return start..<max(end, min(start + max(-delta, 0) + (delta == 0 ? 1 : 0), old.leaves.count))
    }

    private static func same(_ old: Leaf, _ new: Leaf) -> Bool {
        guard unchanged(old, new) else {
            return false
        }
        switch (old.body, new.body) {
        case let (.source(lhs), .source(rhs)):
            return lhs == rhs
        case let (.moved(lhs, lhsPrefixes), .moved(rhs, rhsPrefixes)):
            return lhs == rhs && lhsPrefixes == rhsPrefixes
        case let (.edited(lhs), .edited(rhs)):
            return lhs === rhs
        default:
            return false
        }
    }
}
