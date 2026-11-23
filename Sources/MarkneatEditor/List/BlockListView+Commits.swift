import AppKit
import MarkneatKit

/// Commits for edits that change more than the leaves from one place on: structural steps of their own, scattered
/// leaves changed in place (Replace All), and leaves changed anywhere, found by comparing documents (a list restyled
/// whole, front matter put first).
extension BlockListView {
    /// Commits a structural edit (a split, a join, a new block) as an undo step of its own, recorded only once the app
    /// took the edit. Returns whether it did and the edit is still shown: false after a reload that lands as views are
    /// pooled, whose caret callers leave be. `span`, the leaves the edit changes when the caller knows them, is shown
    /// afresh, doing it and undoing it: a delete from one leaf to another can change the last as well as the first,
    /// where showing the leaves from `start` stops at the first one that's still the same block. `changesFile` is false
    /// for an edit the file holds nothing of, from `start` on (`addPlaceholder(inLastBlock:named:)`), which is committed
    /// touching its leaves, as putting it back is. `refused` runs only when the app didn't take the edit, not when it
    /// did and a reload replaced it: the file may hold it.
    @discardableResult
    func commitStructural(
        touching start: Int,
        named name: String = "Typing",
        selection: DocumentSelection? = nil,
        blocks: BlockSelection? = nil,
        changing changed: [Int]? = nil,
        diffing: Bool = false,
        span known: Range<Int>? = nil,
        changesFile: Bool = true,
        refused: (() -> Void)? = nil,
        _ change: (inout MarkdownDocument) -> Void
    ) -> Bool {
        guard let document else {
            refused?()
            return false
        }
        var snapshot = EditSnapshot(document: document, start: start, caret: caretPosition(), selection: selection, blocks: blocks)
        if selection == nil, blocks == nil {
            snapshot.ownSelection = keyboardBlockSelection()
        }
        snapshot.touched = changed
        snapshot.diffs = diffing || known != nil
        snapshot.changesFile = changesFile
        assert(changesFile || (changed == nil && !snapshot.diffs), "Only an edit committed `touching` its leaves can change nothing the file holds")
        let committed: MarkdownDocument?
        if snapshot.diffs {
            let result = commitEdit(diffing: change, span: known)
            committed = result?.document
            // Undoing it shows the same leaves afresh, as they stand in the document it made.
            snapshot.span = result.map { Self.mirrored($0.span, by: $0.document.leaves.count - document.leaves.count) }
        } else if let changed {
            committed = commitEdit(changing: changed, change)
        } else {
            committed = commitEdit(touching: start, changesFile: changesFile, change)
        }
        guard let committed else {
            refused?()
            return false
        }
        // A reload that landed as the edit was shown (`apply`) forgot undo, and the step would put back what it replaced.
        guard self.document?.leaves.isIdentical(to: committed.leaves) == true else {
            return false
        }
        history.recordStructural(snapshot, named: name)
        return true
    }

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
            guard let committed = commit({ takeModelText(into: &$0); change(&$0) }, { true }) else {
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
            // afresh, and the list tiles once, after the last: a tile each would take seconds over thousands of runs.
            var shown = old
            let runs = Self.widened(Self.runs(of: changed).filter { $0.upperBound <= new.leaves.count }, from: old, to: new)
            // Each pass after the first compares `new` with itself, which tells it no list changed.
            for run in runs {
                forgetListNumbers(from: old, to: new, start: run.lowerBound, oldEnd: run.upperBound, newCount: run.count)
            }
            var anchor = captureAnchor(columnGeometry())
            // Unless a reload lands as a run is shown (`apply`), leaving the rest nothing to show.
            for run in runs.reversed() where document?.leaves.isIdentical(to: shown.leaves) == true {
                anchor = apply(new, from: shown, start: run.lowerBound, through: run.upperBound, holding: .some(anchor))
                shown = new
            }
            if document?.leaves.isIdentical(to: new.leaves) == true {
                reshowRelinked(from: old, to: new)
                tileBlocks(keeping: anchor)
            }
        } else {
            setDocument(new)
        }
        controller?.onEdit?()
        return new
    }

    /// `runs`, in order, widened over the neighbors their edits changed too, as an emptied paragraph joins the lists around
    /// it (`settleLists`): those are shown afresh, and their lists' numbers forgotten, though nothing was edited in them.
    /// Each run but the first shown compares `new` with itself (`apply`), which would find none.
    ///
    /// No leaf is compared twice: a run within what the last one widened over is already in it, and a run walks back only
    /// as far as that reaches. A thousand matches in a renumbered list of thousands would otherwise take seconds.
    static func widened(_ runs: [Range<Int>], from old: MarkdownDocument, to new: MarkdownDocument) -> [Range<Int>] {
        var widened: [Range<Int>] = []
        for run in runs {
            let reached = widened.last?.upperBound ?? 0
            guard run.upperBound > reached else {
                continue
            }
            var lower = max(run.lowerBound, reached)
            var upper = run.upperBound
            while lower > reached, !unchanged(old.leaves[lower - 1], new.leaves[lower - 1]) {
                lower -= 1
            }
            while upper < new.leaves.count, !unchanged(old.leaves[upper], new.leaves[upper]) {
                upper += 1
            }
            if let last = widened.last, last.upperBound >= lower {
                widened[widened.count - 1] = last.lowerBound..<upper
            } else {
                widened.append(lower..<upper)
            }
        }
        return widened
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
                takeModelText(into: &document)
                base = document
                change(&document)
            }, { true }) else {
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

    /// `commitEdit` for an undo step from before a save read the file back as other blocks (`EditorController.rereads`),
    /// and its opposite: the documents' blocks needn't line up anywhere, so the one put back is shown afresh whole, keeping
    /// the place and the caret's block, as a reload is.
    @discardableResult
    func commitEdit(replacingWhole change: (inout MarkdownDocument) -> Void) -> MarkdownDocument? {
        guard let old = document else {
            return nil
        }
        writingTools.personWillEdit()
        let new: MarkdownDocument
        if let commit = controller?.commit {
            guard let committed = commit(change, { true }) else {
                return nil
            }
            new = committed
        } else {
            var copy = old
            change(&copy)
            new = copy
        }
        setDocument(new)
        controller?.onEdit?()
        return new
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
