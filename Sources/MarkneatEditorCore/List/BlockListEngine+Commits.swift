import MarkneatKit

/// Commits for edits that change more than the leaves from one place on: structural steps of their own, scattered
/// leaves changed in place (Replace All), and leaves changed anywhere, found by comparing documents (a list restyled
/// whole, front matter put first).
extension BlockListEngine {
    /// Commits a structural edit (a split, a join, a new block) as an undo step of its own, recorded only once the app
    /// took the edit. Returns whether it did and the edit is still shown: false after a reload that lands as views are
    /// pooled, whose caret callers leave be. `span`, the leaves the edit changes when the caller knows them, is shown
    /// afresh, doing it and undoing it: a delete from one leaf to another can change the last as well as the first,
    /// where showing the leaves from `start` stops at the first one that's still the same block. `changesFile` is false
    /// for an edit the file holds nothing of, from `start` on (`addPlaceholder(inLastBlock:named:)`), which is committed
    /// touching its leaves, as putting it back is. `refused` runs only when the app didn't take the edit, not when it
    /// did and a reload replaced it: the file may hold it. `changed`, the leaves an edit that changes leaves in place
    /// changed, is read again once it's made (a variable the change sets, non-nil before it runs, which picks this
    /// path), which can find it changed none: nothing is recorded then, and false returned.
    @discardableResult
    package func commitStructural(
        touching start: Int,
        named name: String = "Typing",
        selection: DocumentSelection? = nil,
        blocks: BlockSelection? = nil,
        changing changed: @autoclosure () -> [Int]? = nil,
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
        snapshot.diffs = diffing || known != nil
        snapshot.changesFile = changesFile
        assert(changesFile || (changed() == nil && !snapshot.diffs), "Only an edit committed `touching` its leaves can change nothing the file holds")
        let committed: MarkdownDocument?
        if snapshot.diffs {
            let result = commitEdit(diffing: change, span: known)
            committed = result?.document
            // Undoing it shows the same leaves afresh, as they stand in the document it made.
            snapshot.span = result.map { Self.mirrored($0.span, by: $0.document.leaves.count - document.leaves.count) }
        } else if changed() != nil {
            committed = commitEdit(changing: changed() ?? [], change)
            snapshot.touched = changed()
        } else {
            committed = commitEdit(touching: start, changesFile: changesFile, change)
        }
        guard let committed else {
            refused?()
            return false
        }
        // A reload that landed as the edit was shown (`apply`) forgot undo, and the step would put back what it replaced.
        guard self.document?.leaves.isIdentical(to: committed.leaves) == true, snapshot.touched?.isEmpty != true else {
            return false
        }
        history.recordStructural(snapshot, named: name)
        return true
    }

    /// `commitEdit` for an edit that changes scattered leaves in place, adding or removing none (Replace All, and undoing
    /// it): each of `changed`, read once the edit's made, is shown afresh, and nothing far between them is touched. An
    /// edit that changed none (and took no blanks back, `takeModelText(into:)`) doesn't change the file.
    @discardableResult
    package func commitEdit(changing changed: @autoclosure () -> [Int], _ change: (inout MarkdownDocument) -> Void) -> MarkdownDocument? {
        guard let old = document else {
            return nil
        }
        writingTools.personWillEdit()
        let new: MarkdownDocument
        if let commit = host.commitHandler {
            var took = false
            guard let committed = commit({ took = takeModelText(into: &$0); change(&$0) }, { took || !changed().isEmpty }) else {
                return nil
            }
            new = committed
        } else {
            var copy = old
            change(&copy)
            new = copy
        }
        if new.leaves.count == old.leaves.count {
            let changed = changed()
            // From the last, so each run's items are where `old` put them; each pass shows one run of neighboring leaves
            // afresh, and the list tiles once, after the last: a tile each would take seconds over thousands of runs.
            var shown = old
            let shownLeaves = Set(mounted.values.map(\.leaf))
            let runs = Self.joined(
                Self.widened(Self.runs(of: changed).filter { $0.upperBound <= new.leaves.count }, from: old, to: new),
                across: { !$0.contains(where: shownLeaves.contains) }
            )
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
            if runs.isEmpty, document?.leaves.isIdentical(to: old.leaves) == true {
                // Nothing to show afresh: blanks taken back show as they did (`takeModelText(into:)`).
                document = new
            }
            if document?.leaves.isIdentical(to: new.leaves) == true {
                tileBlocks(keeping: reshowRelinked(from: old, to: new, holding: anchor))
            }
        } else {
            setDocument(new)
        }
        editDidLand(from: old)
        return new
    }

    /// How many unchanged leaves at most, between two runs, `joined(_:across:)` shows afresh with them: one run costs as much as
    /// estimating about that many leaves' blocks, in paths of the height index copied and the mounted views rekeyed.
    package static let joinedGap = 8

    /// `runs`, in order, with any two at most `joinedGap` leaves apart made one where the leaves between can be shown
    /// afresh unchanged (`across`): ⌘A then ⌘B, or Replace All in a block after every heading, changes thousands of runs a
    /// block or two apart, which shown one at a time took seconds. A mounted block between isn't, as its measured height
    /// would go back to an estimate where it may hold the top of what shows still.
    package static func joined(_ runs: [Range<Int>], across: (Range<Int>) -> Bool) -> [Range<Int>] {
        var joined: [Range<Int>] = []
        for run in runs {
            if let last = joined.last, run.lowerBound - last.upperBound <= joinedGap, across(last.upperBound..<run.lowerBound) {
                joined[joined.count - 1] = last.lowerBound..<max(last.upperBound, run.upperBound)
            } else {
                joined.append(run)
            }
        }
        return joined
    }

    /// `runs`, in order, widened over the neighbors their edits changed too, as an emptied paragraph joins the lists around
    /// it (`settleLists`): those are shown afresh, and their lists' numbers forgotten, though nothing was edited in them.
    /// Each run but the first shown compares `new` with itself (`apply`), which would find none.
    ///
    /// No leaf is compared twice: a run within what the last one widened over is already in it, and a run walks back only
    /// as far as that reaches. A thousand matches in a renumbered list of thousands would otherwise take seconds.
    package static func widened(_ runs: [Range<Int>], from old: MarkdownDocument, to new: MarkdownDocument) -> [Range<Int>] {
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
    /// most, which shows nothing new: `unchanged`), so the span fits the view's document too. Undo and redo pass the
    /// span the edit had (`known`, in the view's document) rather than compare theirs, the view's own from before a
    /// save, against the saved one. Returns the document and the span shown afresh.
    @discardableResult
    package func commitEdit(
        diffing change: (inout MarkdownDocument) -> Void,
        span known: Range<Int>? = nil
    ) -> (document: MarkdownDocument, span: Range<Int>)? {
        guard let old = document else {
            return nil
        }
        writingTools.personWillEdit()
        let new: MarkdownDocument
        var base = old
        if let commit = host.commitHandler {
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
        editDidLand(from: old)
        return (new, span)
    }

    /// `commitEdit` for an undo step from before a save read the file back as other blocks (`EditorController.rereads`),
    /// and its opposite: the documents' blocks needn't line up anywhere, so the one put back is shown afresh whole, keeping
    /// the place and the caret's block, as a reload is.
    @discardableResult
    package func commitEdit(replacingWhole change: (inout MarkdownDocument) -> Void) -> MarkdownDocument? {
        guard let old = document else {
            return nil
        }
        writingTools.personWillEdit()
        let new: MarkdownDocument
        if let commit = host.commitHandler {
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
        editDidLand(from: old)
        return new
    }

    /// `span` of a document's leaves, in the document an edit made of it, whose leaf count differs by `delta`: what
    /// undoing the edit shows afresh.
    package static func mirrored(_ span: Range<Int>, by delta: Int) -> Range<Int> {
        span.lowerBound..<max(span.upperBound + delta, span.lowerBound)
    }

    /// The leaves of `old` that `new` changed (their identity, kind, containers, or content), as one span from the first
    /// to the last: `new` holds others in their place, as many as the leaf counts differ by. `nil` when none changed.
    ///
    /// Leaves the two documents share unchanged (`new` made from `old`) aren't compared one by one: a command near the
    /// top of a 100 MB file compared every leaf to the end, ~0.2 s.
    package static func changedSpan(from old: MarkdownDocument, to new: MarkdownDocument) -> Range<Int>? {
        let start = old.leaves.commonPrefixCount(with: new.leaves, where: same)
        let delta = new.leaves.count - old.leaves.count
        guard start < max(old.leaves.count, new.leaves.count) else {
            return nil
        }
        // The last leaf of `old` that doesn't match its counterpart in `new`, counting from the same end, among those
        // from `start` on in both.
        let after = max(old.leaves.count - max(start, start - delta), 0)
        let end = old.leaves.count - old.leaves.commonSuffixCount(with: new.leaves, limit: after, where: same)
        return start..<max(end, min(start + max(-delta, 0) + (delta == 0 ? 1 : 0), old.leaves.count))
    }

    package static func same(_ old: Leaf, _ new: Leaf) -> Bool {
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

/// What the history remembers about an edit. One that changed scattered leaves in place (Replace All) lists them in
/// `touched`, so putting it back refreshes those alone.
package struct EditSnapshot {
    package let document: MarkdownDocument
    package let start: Int
    package let caret: DocumentPosition?
    /// The list's selection.
    package var selection: DocumentSelection?
    /// The selection in the text view of the block that had the keyboard, where the list had none.
    package var ownSelection: DocumentSelection?
    package var blocks: BlockSelection?
    package var touched: [Int]?
    /// Whether the edit could change leaves anywhere, so putting it back finds them by comparing documents
    /// (`BlockListEngine.commitEdit(diffing:)`).
    package var diffs = false
    /// For an edit that `diffs`, the leaves putting it back shows afresh, in the document it's put back over: found once,
    /// as the edit was made, since a save in between would make comparing the documents find every leaf changed.
    package var span: Range<Int>?
    /// `EditorController.rereads` when the step was recorded (`EditorController.takeUndo(from:to:reread:)`).
    package var rereads = 0
    /// Whether putting the step back shows the document afresh whole: the opposite of one that was.
    package var showsWhole = false
    /// Whether the edit changed what the file holds: putting back one that didn't
    /// (`BlockListEngine.addPlaceholder(inLastBlock:named:)`), or its opposite, doesn't either, so the file isn't marked
    /// edited for it (`EditorController.commit`).
    package var changesFile = true

    package init(
        document: MarkdownDocument,
        start: Int,
        caret: DocumentPosition?,
        selection: DocumentSelection? = nil,
        ownSelection: DocumentSelection? = nil,
        blocks: BlockSelection? = nil,
        touched: [Int]? = nil
    ) {
        self.document = document
        self.start = start
        self.caret = caret
        self.selection = selection
        self.ownSelection = ownSelection
        self.blocks = blocks
        self.touched = touched
    }
}
