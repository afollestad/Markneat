import MarkneatKit

/// Offsets in a block's text as find and VoiceOver count them, to its summary's length (`DocumentText`); in its content,
/// where a document position counts (`MarkdownDocument.content(at:)`); and as the block's view shows it, where a
/// selection or caret counts. The view's differ where a block shows more than its model holds: a composition not
/// committed yet, and blanks Markdown can't hold at a line's ends that a save left out of the session's document, which
/// the views, and renders made before the save (`renderCache`), keep showing. Commits take those back into the model
/// (`takeModelText(into:)`) up to a bound; past it, the model lacks them (`BlockListEngine.reconcile`). The summary's
/// differ from the content's where the parser measured a leaf otherwise (`InlineMeasure`'s estimate).
extension BlockListEngine {
    /// `position`, an offset in what its block's view shows, as an offset in the model's text as find and VoiceOver
    /// count it (`DocumentText`, as long as the leaf's summary).
    package func modelPosition(ofShown position: DocumentPosition) -> DocumentPosition {
        guard let drift = shownDrift(ofLeaf: position.index) else {
            return position
        }
        return DocumentPosition(index: position.index, offset: drift.fewerOffset(ofMore: position.offset))
    }

    /// `position`, an offset in the model's text, as an offset in what its block's view shows: where the text after it
    /// shows, or for a range's end (`endingRange`), just past where the text before it shows, so a range takes in no
    /// space the view shows beyond its ends.
    package func shownPosition(ofModel position: DocumentPosition, endingRange: Bool = false) -> DocumentPosition {
        guard let drift = shownDrift(ofLeaf: position.index) else {
            return position
        }
        return DocumentPosition(index: position.index, offset: drift.moreOffset(ofFewer: position.offset, endingRange: endingRange))
    }

    /// `position`, an offset in what its block's view shows, as an offset in its leaf's content
    /// (`MarkdownDocument.content(at:)`), where a document position counts. Reads the content: for a place carried once
    /// (⌘/, a reload), not per keystroke.
    package func contentPosition(ofShown position: DocumentPosition) -> DocumentPosition {
        guard let drift = contentDrift(ofLeaf: position.index) else {
            return position
        }
        return DocumentPosition(index: position.index, offset: drift.fewerOffset(ofMore: position.offset))
    }

    /// `position`, an offset in its leaf's content, as an offset in what its block's view shows
    /// (`contentPosition(ofShown:)`), a range's end as `shownPosition(ofModel:endingRange:)` places one.
    package func shownPosition(ofContent position: DocumentPosition, endingRange: Bool = false) -> DocumentPosition {
        guard let drift = contentDrift(ofLeaf: position.index) else {
            return position
        }
        return DocumentPosition(index: position.index, offset: drift.moreOffset(ofFewer: position.offset, endingRange: endingRange))
    }

    /// Where leaf `leafIndex`'s text ends as its view shows it: past spaces a save dropped, so a selection ending there
    /// takes in all it shows (the model's length where the view shows no more, or isn't mounted).
    package func shownLength(ofLeaf leafIndex: Int) -> Int {
        shownPosition(ofModel: DocumentPosition(index: leafIndex, offset: length(ofLeaf: leafIndex))).offset
    }

    /// The places in leaf `leafIndex`'s mounted `view` that count in what it shows (`HeldPlaces`), as offsets in the
    /// model's text, before the block is shown afresh (a new theme or text size, an image loaded): a render from the
    /// model shows none of the spaces a save dropped that the view showed, so they're placed again in what it shows then
    /// (`placeHeld(_:inLeaf:in:)`).
    func heldPlaces(inLeaf leafIndex: Int, of view: any BlockTextHosting) -> HeldPlaces? {
        guard let storage = view.blockStorage, modelOffset(storage.length, in: view) > length(ofLeaf: leafIndex) else {
            return nil
        }
        func model(_ offset: Int) -> Int {
            modelPosition(ofShown: DocumentPosition(index: leafIndex, offset: modelOffset(offset, in: view))).offset
        }
        var held = HeldPlaces(shown: storage.string)
        if let selection = selection, selection.anchor.index == leafIndex || selection.focus.index == leafIndex {
            let inModel = { (position: DocumentPosition) in position.index == leafIndex ? self.modelPosition(ofShown: position) : position }
            held.selection = DocumentSelection(anchor: inModel(selection.anchor), focus: inModel(selection.focus))
        }
        // A composition's text is no more the model's than the spaces: the block keeps it as it is.
        if host.hasKeyboard(view) || keyboardBlock === view, !view.hasMarkedText() {
            let range = view.textSelection
            let anchor = view.anchorLocation
            held.own = (anchor: model(anchor), focus: model(anchor == range.location ? NSMaxRange(range) : range.location))
        }
        return held.selection == nil && held.own == nil ? nil : held
    }

    /// The places `held` holds (`heldPlaces(inLeaf:of:)`) put back in what leaf `leafIndex`'s `view` shows now, unless it
    /// shows what it did (a render kept from before the save, with the spaces), where they stay as they were.
    func placeHeld(_ held: HeldPlaces, inLeaf leafIndex: Int, in view: any BlockTextHosting) {
        guard view.string != held.shown else {
            return
        }
        func shown(_ offset: Int, isEnd: Bool) -> Int {
            shownPosition(ofModel: DocumentPosition(index: leafIndex, offset: offset), endingRange: isEnd).offset
        }
        if let kept = held.selection {
            let forward = kept.anchor <= kept.focus
            func placed(_ position: DocumentPosition, isEnd: Bool) -> DocumentPosition {
                guard position.index == leafIndex else {
                    return position
                }
                return DocumentPosition(index: leafIndex, offset: shown(position.offset, isEnd: isEnd && !kept.isEmpty))
            }
            selection = DocumentSelection(anchor: placed(kept.anchor, isEnd: !forward), focus: placed(kept.focus, isEnd: forward))
        }
        if let own = held.own, host.hasKeyboard(view) || keyboardBlock === view {
            let forward = own.anchor <= own.focus
            let anchor = viewLocation(shown(own.anchor, isEnd: !forward && own.anchor != own.focus), in: view)
            let focus = viewLocation(shown(own.focus, isEnd: forward && own.anchor != own.focus), in: view)
            view.selectText(NSRange(location: min(anchor, focus), length: abs(focus - anchor)))
            view.selectionAnchor = anchor
        }
    }

    /// Puts into `document`, the one a commit lands in (the session's), the list's model text for each block where both
    /// hold the same block and only this one has blanks Markdown can't hold at a line's ends; returns whether it put any.
    /// Until the list's next commit, its document is the one a save wrote from, which keeps those blanks (its blocks show
    /// them), while the session's was re-based on the file without them (`DocumentSession.applySaved`). Every commit made
    /// against the list's document takes them first (one putting a whole document back needn't), so the document it
    /// hands the list back keeps showing what the blocks show, and offsets read in the list's before the edit (a caret's,
    /// a selection's, find's, Writing Tools') count in the one the edit lands in. A block taken back is edited again, and
    /// written again at each save, which drops its blanks again for the next commit to take.
    ///
    /// The blocks are found where the two documents' lengths up to them part, by search over their summaries: none, as
    /// most often (the totals tell), costs nothing per keystroke. Bounded (`takesAtMost`, `takesWithin`), since each one
    /// taken is read now and written at every save: past those (a Replace All leaving blanks on thousands of lines, a
    /// paragraph of many kilobytes), a block shows blanks its model lacks, which the offsets here convert, and a commit
    /// lands in a document holding less than the list's: an edit at offsets read in the list's takes back the blocks it
    /// changes whatever the bounds (`takeModelText(ofLeaves:into:)`), counting from where they start there.
    @discardableResult
    package func takeModelText(into document: inout MarkdownDocument) -> Bool {
        guard let model = self.document, model.leaves.count == document.leaves.count else {
            return false
        }
        let count = model.leaves.count
        // How much longer the view's text is than the committed one's, up to leaf `index`: only ever growing, as each
        // block of the committed document holds no more than the view's.
        func excess(upTo index: Int) -> Int {
            model.leaves.prefixSummary(upTo: index).displayLength - document.leaves.prefixSummary(upTo: index).displayLength
        }
        var took = false
        var from = 0
        var known = 0
        var looked = 0
        while from < count, looked < Self.takesAtMost, excess(upTo: count) > known {
            // The first leaf past `from` whose text the committed document holds less of.
            var low = from + 1
            var high = count
            while low < high {
                let middle = (low + high) / 2
                if excess(upTo: middle) > known {
                    high = middle
                } else {
                    low = middle + 1
                }
            }
            let leafIndex = low - 1
            looked += 1
            let leaf = model.leaves[leafIndex]
            if leaf.summary.displayLength <= Self.takesWithin || segmented[leaf.id] != nil, take(leafIndex, of: model, into: &document) {
                took = true
            }
            // A block that differs otherwise, or is past the bounds, keeps the committed text, and what it lacks counts
            // from here on.
            known = excess(upTo: low)
            from = low
        }
        // Past `takesAtMost`, the blocks shown in segments still: few, found by their hints rather than searched for.
        if looked == Self.takesAtMost, excess(upTo: count) > known {
            let total = document.leaves.summary.displayLength
            takeModelText(ofLeaves: segmentedLeaves(in: model), into: &document)
            took = took || document.leaves.summary.displayLength != total
        }
        return took
    }

    /// `takeModelText(into:)` for `leaves` alone, whatever its bounds: the blocks an edit at offsets read in the list's
    /// document changes (find's Replace, Writing Tools' context), which it writes afresh anyway, and whose own offsets
    /// must count alike in both documents. Each is read once, however many edits land in it.
    package func takeModelText(ofLeaves leaves: some Sequence<Int>, into document: inout MarkdownDocument) {
        // Most often the two hold the same text, which their totals tell without a look at any block.
        guard let model = self.document, model.leaves.count == document.leaves.count,
              model.leaves.summary.displayLength != document.leaves.summary.displayLength else {
            return
        }
        for leafIndex in leaves where leafIndex >= 0 && leafIndex < model.leaves.count
            && model.leaves[leafIndex].summary.displayLength > document.leaves[leafIndex].summary.displayLength {
            _ = take(leafIndex, of: model, into: &document)
        }
    }

    /// Puts `model`'s text for leaf `leafIndex` into `document` where both hold the same block and `document`'s is
    /// `model`'s with blanks left out; returns whether it did.
    private func take(_ leafIndex: Int, of model: MarkdownDocument, into document: inout MarkdownDocument) -> Bool {
        guard model.leaves[leafIndex].id == document.leaves[leafIndex].id else {
            return false
        }
        let content = model.content(at: leafIndex)
        guard LeafTextDrift(fewer: document.content(at: leafIndex), more: content, onlyBlanks: true) != nil else {
            return false
        }
        document.replaceContent(at: leafIndex, with: content)
        return true
    }

    /// The most blocks one commit looks at to take their blanks back (`takeModelText(into:)`).
    package static let takesAtMost = 64
    /// The longest block whose blanks a commit takes back: a long paragraph edited is written afresh at every save. Not
    /// one shown in segments, which always are, whatever block the commit edits: once the list's document lacked them,
    /// its segments' text, which nothing converts offsets from, would show what the model doesn't.
    package static let takesWithin = 16 * 1024

    /// How leaf `leafIndex`'s view shows more text than its model holds (`LeafTextDrift`, the model's text the shorter);
    /// `nil` where it shows the same, or isn't mounted. A block can mount showing such spaces, from a render made before
    /// the save, so callers mount it before mapping.
    private func shownDrift(ofLeaf leafIndex: Int) -> LeafTextDrift? {
        guard let document = document, leafIndex >= 0, leafIndex < document.leaves.count, leafIndex < index.leafCount else {
            return nil
        }
        let leaf = document.leaves[leafIndex]
        guard segmented[leaf.id] == nil, let view = mounted[index.firstItem(ofLeaf: leafIndex)]?.view, view.isEditable,
              let storage = view.blockStorage,
              // Only text the model lacks shifts offsets, and the view's text is read only then.
              modelOffset(storage.length, in: view) > leaf.summary.displayLength else {
            return nil
        }
        // Worked out once for each text the view shows: highlighting find's matches asks for every one, on every scroll.
        if let known = shownDrifts[leaf.id], known.view === view, known.textVersion == view.textVersion {
            return known.drift
        }
        // The model's text as long as its summary, as find and VoiceOver count it (`DocumentText`).
        let drift = shownContent(of: view, kind: leaf.kind, storage: storage).flatMap { shown in
            LeafTextDrift(fewer: document.content(at: leafIndex), fewerLength: leaf.summary.displayLength, more: shown)
        }
        shownDrifts[leaf.id] = KnownDrift(view: view, textVersion: view.textVersion, drift: drift)
        return drift
    }
}

extension BlockListEngine {
    /// How leaf `leafIndex`'s view shows more than its leaf's content (`shownDrift(ofLeaf:)` without the summary's
    /// length); `nil` where it shows the same, or isn't mounted.
    private func contentDrift(ofLeaf leafIndex: Int) -> LeafTextDrift? {
        guard let document = document, leafIndex >= 0, leafIndex < document.leaves.count, leafIndex < index.leafCount else {
            return nil
        }
        let leaf = document.leaves[leafIndex]
        guard segmented[leaf.id] == nil, let view = mounted[index.firstItem(ofLeaf: leafIndex)]?.view, view.isEditable,
              let storage = view.blockStorage else {
            return nil
        }
        // Most often the view shows what the summary measures, which the content holds too: nothing read.
        let shownLength = modelOffset(storage.length, in: view)
        guard shownLength > leaf.summary.displayLength else {
            return nil
        }
        let content = document.content(at: leafIndex)
        guard shownLength > content.length else {
            return nil
        }
        return shownContent(of: view, kind: leaf.kind, storage: storage).flatMap { LeafTextDrift(fewer: content, more: $0) }
    }

    /// Leaf `leafIndex`'s content as its view shows it, where the view's offsets count (`reconcile`): a save can leave a
    /// block showing a space its model lacks.
    package func shownContent(of leafIndex: Int) -> LeafContent? {
        guard var shown = document, leafIndex >= 0, leafIndex < shown.leaves.count else {
            return nil
        }
        reconcile([leafIndex], in: &shown)
        return shown.content(at: leafIndex)
    }

    /// The inline text of leaf `leafIndex` that `range`, in its view's offsets, lies in (`MarkdownDocument.inlineText`),
    /// as the view shows it (`shownContent(of:)`).
    package func shownInlineText(of leafIndex: Int, covering range: Range<Int>) -> InlineText? {
        guard var shown = document, leafIndex >= 0, leafIndex < shown.leaves.count else {
            return nil
        }
        reconcile([leafIndex], in: &shown)
        return shown.inlineText(at: leafIndex, covering: range)
    }
}

/// How a mounted block's view lines up with the document, worked out for the text it showed then.
struct KnownDrift {
    weak var view: (any BlockTextHosting)?
    let textVersion: Int
    let drift: LeafTextDrift?
}
