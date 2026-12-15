import Foundation
import MarkneatKit

/// Find and Replace over the rendered text, in find's offsets (`DocumentText`); Replace All undoes as one step.
extension BlockListEngine {
    // MARK: - Selecting matches

    /// The selection, or the caret, in find's offsets: what VoiceOver reads as selected, and where Find Next looks from.
    /// With neither (the find bar has the keyboard), `orLastCaret` takes where the person last was
    /// (`lastSelectedRange()`, or `keptPlace` once that block's view is pooled), which a search goes on from rather than
    /// the top.
    package func findSelectedRange(orLastCaret: Bool = false) -> NSRange {
        let last = { self.lastSelectedRange() ?? self.keptSelection().map { ($0.start, $0.end) } }
        guard let document, let range = selectedRange() ?? (orLastCaret ? last() : nil) else {
            return NSRange(location: 0, length: 0)
        }
        let text = DocumentText(document)
        // In its block's text as find reads it, the model's: a row selected whole can end past it, at the end its view
        // shows.
        func found(_ position: DocumentPosition) -> Int {
            let model = modelPosition(ofShown: position)
            return text.offset(of: DocumentPosition(index: model.index, offset: min(model.offset, length(ofLeaf: model.index))))
        }
        let start = found(range.start)
        return NSRange(location: start, length: found(range.end) - start)
    }

    /// Selects a match (`showFound`). What's typed or changed there next (the spelling panel's Change) is a step of its
    /// own to undo, as after a click, not part of typing before.
    package func selectFound(_ range: NSRange) {
        history.breakTypingRun()
        guard let document, let first = DocumentText(document).position(at: range.location),
              var last = DocumentText(document).position(at: NSMaxRange(range)) else {
            return
        }
        if frontMatterHeaderHasKeyboard {
            // What's typed in the header commits as the match takes the keyboard, changing the front matter's text, or
            // making it, a leaf before every other: a match there, or anywhere once it's made, is from the text before,
            // which the commit told the finder changed, so its next action finds it afresh.
            finishFrontMatterEditing(discarding: false)
            guard let now = self.document?.leaves, now.count == document.leaves.count,
                  first.index > 0 || now.isIdentical(to: document.leaves) else {
                return
            }
        }
        if last.index != first.index {
            last = DocumentPosition(index: first.index, offset: length(ofLeaf: first.index))
        }
        // A match in a rendered block shows in its source, where it can be selected as it is, in a read-only file too (where
        // the block would be selected whole, which Find Next would go on from the end of).
        revealSource(ofLeaf: first.index, forFind: true)
        // Mounted first, so the match is selected in its block, which keeps the keyboard in text, where the view shows
        // it: a space or two along from the model's text, when it shows spaces a save dropped.
        let item = foundItem(at: first.offset, inLeaf: first.index)
        if mounted[item] == nil {
            reveal(item)
        }
        let start = shownPosition(ofModel: first)
        // Empty in the block (a match from its end on, past the break after it), it's empty where it shows: a range's end
        // maps before spaces the view shows past the text, its start after them.
        let end = range.length == 0 || last == first ? start : shownPosition(ofModel: last, endingRange: true)
        showFound(from: start, to: end)
        // The block that showed its source for another match shows rendered again, now that any keyboard it had has left
        // it: while the find bar keeps the keyboard, no block takes it to say so. The match's block stays where it shows,
        // which the host scrolls to only when it's out of sight.
        concealSource(unlessShowing: first.index, keepingStill: mounted[item]?.view)
    }

    /// Selects from `start` to `end` (where they show): in the block while the document has the keyboard, or as the
    /// list's selection while the find bar does, which keeps typing in its field.
    private func showFound(from start: DocumentPosition, to end: DocumentPosition) {
        // Placed, not moved up or down: the next ↑ or ↓ starts from here.
        stickyX = nil
        if host.textHasKeyboard {
            select(anchor: start, focus: end)
        } else {
            blockSelection = nil
            selection = DocumentSelection(anchor: start, focus: end)
            collapseBlockSelections()
        }
    }

    package func revealFound(_ range: NSRange) {
        guard let document, let (leafIndex, start) = DocumentText(document).leaf(containing: range.location) else {
            return
        }
        let item = foundItem(at: range.location - start, inLeaf: leafIndex)
        // Scrolled the least distance where its view is mounted: revealing a block taller than the view would scroll to
        // its top, past a match already in sight.
        if let view = mounted[item]?.view, let local = shownFoundRange(range, from: start, item: item, ofLeaf: leafIndex, in: view) {
            view.scrollListToShow(local)
        } else {
            reveal(item)
            if let view = mounted[item]?.view, let local = shownFoundRange(range, from: start, item: item, ofLeaf: leafIndex, in: view) {
                view.scrollListToShow(local)
            }
        }
        host.updateSelectionOverlay()
    }

    /// `range` of find's string as a range of the text `view` shows of item `item`, leaf `leafIndex`'s, whose text starts
    /// at `start`; `nil` where the block shows other than its text (rendered), so it's shown whole.
    package func shownFoundRange(_ range: NSRange, from start: Int, item: Int, ofLeaf leafIndex: Int, in view: any BlockTextHosting) -> NSRange? {
        if holdsCaret(leafIndex) {
            return localFoundRange(range, from: start, ofLeaf: leafIndex, in: view)
        }
        guard let document, segmented[document.leaves[leafIndex].id] != nil else {
            return nil
        }
        // A segment shows its text as the model holds it, from where the segment starts.
        let length = (view.string as NSString).length
        let location = min(max(range.location - start - segmentStart(ofItem: item, inLeaf: leafIndex), 0), length)
        return NSRange(location: location, length: min(range.length, length - location))
    }

    /// The item showing `offset` of leaf `leafIndex`'s text: the segment holding it, where the leaf shows in segments.
    package func foundItem(at offset: Int, inLeaf leafIndex: Int) -> Int {
        let first = index.firstItem(ofLeaf: leafIndex)
        guard let document, let segments = segmented[document.leaves[leafIndex].id] else {
            return first
        }
        // Halved: a 100 MB block shows in thousands of segments.
        var low = 0
        var high = segments.segmentCount - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if segments.utf16Offset(ofSegment: middle) <= offset {
                low = middle
            } else {
                high = middle - 1
            }
        }
        return first + low
    }

    /// Where `range` of find's string shows in a long block's segment, in the canvas: its lines, or the whole segment
    /// while it isn't mounted; `nil` for a leaf shown whole.
    package func segmentFoundRects(_ range: NSRange, from start: Int, ofLeaf leafIndex: Int) -> [CGRect]? {
        guard let document, segmented[document.leaves[leafIndex].id] != nil else {
            return nil
        }
        let item = foundItem(at: range.location - start, inLeaf: leafIndex)
        let geometry = columnGeometry()
        guard let view = mounted[item]?.view, let local = shownFoundRange(range, from: start, item: item, ofLeaf: leafIndex, in: view) else {
            let top = geometry.top + CGFloat(index.y(ofItem: item) + index.gap(ofItem: item))
            let bottom = geometry.top + CGFloat(index.y(ofItem: item) + index.height(ofItem: item))
            return [CGRect(x: geometry.leading, y: top, width: geometry.width, height: bottom - top)]
        }
        return SelectionOverlay.textRects(
            from: caretLine(at: local.location, in: view),
            to: caretLine(at: NSMaxRange(local), in: view),
            leading: geometry.leading,
            trailing: geometry.leading + geometry.width
        )
    }

    /// The offset of find's string `text` at `point` in the canvas, in a long block's mounted segment; `nil` elsewhere.
    package func segmentFindOffset(at point: CGPoint, _ text: DocumentText) -> Int? {
        let offsetY = Double(point.y - columnGeometry().top)
        guard let document, offsetY >= 0, offsetY < index.totalHeight else {
            return nil
        }
        let item = index.item(at: offsetY)
        let leafIndex = index.leaf(ofItem: item)
        guard segmented[document.leaves[leafIndex].id] != nil, let view = mounted[item]?.view else {
            return nil
        }
        let location = view.insertionIndex(at: view.viewPoint(fromCanvas: point))
        return text.start(ofLeaf: leafIndex) + segmentStart(ofItem: item, inLeaf: leafIndex) + location
    }

    // MARK: - Showing matches

    /// The blocks showing in `rect` of the canvas, as one range of find's string. A long block shown in segments counts
    /// from its first segment there to its last, not whole: a 100 MB code block's whole text would take VoiceOver a few
    /// hundred milliseconds to fetch.
    package func findRange(showingIn rect: CGRect) -> NSRange? {
        guard let document, index.count > 0 else {
            return nil
        }
        let geometry = columnGeometry()
        let firstItem = index.item(at: Double(rect.minY - geometry.top))
        let lastItem = index.item(at: Double(rect.maxY - geometry.top))
        let first = index.leaf(ofItem: firstItem)
        let last = index.leaf(ofItem: lastItem)
        let text = DocumentText(document)
        let start = text.start(ofLeaf: first) + segmentStart(ofItem: firstItem, inLeaf: first)
        let end = text.start(ofLeaf: last) + segmentStart(ofItem: lastItem + 1, inLeaf: last)
        return NSRange(location: start, length: end - start)
    }

    /// The `matches` (sorted) that reach into `range`, found by halving: a 100 MB file can match a million times.
    package static func matches(_ matches: [NSRange], within range: NSRange) -> ArraySlice<NSRange> {
        var low = 0
        var high = matches.count
        while low < high {
            let middle = (low + high) / 2
            if NSMaxRange(matches[middle]) <= range.location {
                low = middle + 1
            } else {
                high = middle
            }
        }
        var end = low
        while end < matches.count, matches[end].location < NSMaxRange(range) {
            end += 1
        }
        return matches[low..<end]
    }

    /// `range` of find's string as a range of the text `view` shows of leaf `leafIndex`, whose text starts at `start`.
    package func localFoundRange(_ range: NSRange, from start: Int, ofLeaf leafIndex: Int, in view: any BlockTextHosting) -> NSRange {
        let length = (view.string as NSString).length
        let lower = shownPosition(ofModel: DocumentPosition(index: leafIndex, offset: range.location - start)).offset
        let upper = range.length == 0 ? lower
            : shownPosition(ofModel: DocumentPosition(index: leafIndex, offset: NSMaxRange(range) - start), endingRange: true).offset
        let location = min(max(lower, 0), length)
        return NSRange(location: location, length: min(max(upper - location, 0), length - location))
    }

    // MARK: - Replacing

    /// Whether a match can be replaced: within one block (one cell of a row) that has text, and not in a block too large to
    /// show whole (`segmented`), which an edit would have laid out at once.
    package func canReplace(_ range: NSRange) -> Bool {
        guard isEditable, let document, let (leafIndex, local) = Self.found(range, in: document),
              segmented[document.leaves[leafIndex].id] == nil else {
            return false
        }
        return document.canReplaceText(in: local, ofLeaf: leafIndex)
    }

    /// Makes `replacements` that can be made (`canReplace(_:)`), each in its block, the last first, so each one's
    /// offsets hold until it's made, as one edit and one undo step named `name`.
    ///
    /// The offsets are the model's, as find searched it, so the model's text is what's replaced, never the view's: a
    /// save can leave a block showing a space its re-read model lacks, which would shift them.
    package func replaceFound(_ replacements: [(range: NSRange, string: String)], named name: String) {
        guard isEditable, let document else {
            return
        }
        let found = replacements.compactMap { replacement in
            Self.found(replacement.range, in: document).map { FoundEdit(leaf: $0.leaf, range: $0.local, string: replacement.string) }
        }
        // Each block's, in the order of its matches, read once for all of them.
        let matched = Dictionary(grouping: found, by: \.leaf).filter { segmented[document.leaves[$0.key].id] == nil }
        var edits: [FoundEdit] = []
        for (leaf, matches) in matched {
            let replaceable = document.canReplaceText(in: matches.map(\.range), ofLeaf: leaf)
            edits += zip(matches, replaceable).filter(\.1).map(\.0)
        }
        edits.sort { ($0.leaf, $0.range.lowerBound) > ($1.leaf, $1.range.lowerBound) }
        guard let first = edits.last?.leaf else {
            return
        }
        var leaves: [Int] = []
        var byLeaf: [(leaf: Int, edits: [(range: Range<Int>, string: String)])] = []
        for edit in edits {
            if byLeaf.last?.leaf == edit.leaf {
                byLeaf[byLeaf.count - 1].edits.append((edit.range, edit.string))
            } else {
                byLeaf.append((edit.leaf, [(edit.range, edit.string)]))
            }
        }
        for edit in edits.reversed() where leaves.last != edit.leaf {
            leaves.append(edit.leaf)
        }
        let blocks = blockSelection
        let held = blocks == nil ? heldSelection() : nil
        // Carried by `held`, which `putBack` selects in its place: kept, its offsets would be the text's before this.
        keptPlace = nil
        // Where the view was, with HTML find showed the source of as tall as it shows: the commit may show it rendered.
        let revealed = revealedBlock.map { (block: $0, place: captureAnchor(columnGeometry())) }
        let count = document.leaves.count
        let committed = commitStructural(touching: first, named: name, selection: selection, blocks: blocks, changing: leaves) { document in
            // The blocks replaced in, with the text find read, which the document the change lands in can lack blanks of
            // (`takeModelText(ofLeaves:into:)`).
            takeModelText(ofLeaves: leaves, into: &document)
            document.readingDefinitionsOnce { document in
                for block in byLeaf {
                    document.replaceText(block.edits, ofLeaf: block.leaf)
                }
            }
        }
        // Showing its blocks afresh took the selection away; it comes back unless the commit came back with other blocks.
        if committed, self.document?.leaves.count == count {
            let new = self.document ?? document
            // Most Replaces change no definition: there each block reads as its edits leave it.
            let relinks = !ChangedLabels(new.references, from: document.references).isEmpty
            putBack(held, blocks: blocks, revealed: revealed, through: edits) { relinks ? edits.carry($0, from: document, to: new) : $0 }
        }
    }

    /// Selects again, after `edits` (find's, each in its block), what was selected before them, in HTML's source when
    /// find had `revealed` it (with the view where it was then): blocks selected whole stay so. The match selected,
    /// replaced, is a caret after what replaced it, as a text view leaves it (one that was only a caret too, AppKit's
    /// Replace putting text in there); a selection or caret anywhere else stays on its text, where a text view would move
    /// it after the replacement, which Replace All may make far away.
    ///
    /// `carry` takes a place past the edits to the same text where its block also reads otherwise for definitions they
    /// changed (`[FoundEdit].carry(_:from:to:)`): its view shown afresh, it's selected again there too.
    private func putBack(
        _ held: DocumentSelection?,
        blocks: BlockSelection?,
        revealed: (block: BlockID, place: Anchor?)?,
        through edits: [FoundEdit],
        carrying carry: (DocumentPosition) -> DocumentPosition
    ) {
        if let blocks {
            selection = nil
            blockSelection = blocks
            collapseBlockSelections()
            host.updateSelectionOverlay()
            return
        }
        guard let held else {
            return
        }
        let (start, end) = (held.start, held.end)
        let replaced = edits.first { $0.leaf == start.index && start.index == end.index && $0.range == start.offset..<end.offset }
        let caret = replaced.map { edit in
            let lowerBound = edits.position(DocumentPosition(index: edit.leaf, offset: edit.range.lowerBound))
            return DocumentPosition(index: edit.leaf, offset: lowerBound.offset + edit.string.utf16.count)
        }
        let anchor = carry(caret ?? edits.position(held.anchor))
        let focus = caret != nil || held.focus == held.anchor ? anchor : carry(edits.position(held.focus))
        // Untouched, in the view that still has the keyboard, it's there as it was: selected again, a composition's
        // clause would go to its end and a caret at a wrapped line's end to the next line's start. Not where its text
        // changed with definitions the edits changed, its view shown afresh.
        if held.anchor.index == held.focus.index, !edits.contains(where: { $0.leaf == held.anchor.index }),
           anchor == held.anchor, focus == held.focus,
           let view = host.keyboardView, let item = item(of: view),
           index.leaf(ofItem: item) == held.anchor.index {
            return
        }
        // HTML find showed the source of, which the commit showed rendered again as it took the block's view away: shown
        // again, with the view where it was over it, which the rendered block, shorter, couldn't hold.
        if let revealed, revealedBlock != revealed.block, let document, document.leaves[anchor.index].id == revealed.block {
            revealSource(ofLeaf: anchor.index, forFind: true)
            tileBlocks(keeping: revealed.place)
        }
        // Mounted in place first: the commit pooled the blocks it showed afresh, and one scrolled away would take no caret.
        mountingInPlace(ofLeaf: anchor.index) {
            mountingInPlace(ofLeaf: focus.index) {
                showFound(
                    from: shownPosition(ofModel: anchor, endingRange: anchor != focus && focus < anchor),
                    to: shownPosition(ofModel: focus, endingRange: anchor != focus && anchor < focus)
                )
            }
        }
    }

    /// The selection or caret a replacement carries, in the model's text: the list's, or the one in the block that last
    /// had the keyboard, its anchor where the person started it, kept once that block's view was pooled (`keptPlace`):
    /// what AppKit's Replace replaces with nothing found, which then leaves a caret after the replacement, as for a
    /// selection that still shows, rather than the kept range over text that's no longer what it held.
    private func heldSelection() -> DocumentSelection? {
        if let selection {
            return DocumentSelection(anchor: modelPosition(ofShown: selection.anchor), focus: modelPosition(ofShown: selection.focus))
        }
        guard let (start, end) = selectedRange() ?? lastSelectedRange() else {
            return keptSelection().map {
                DocumentSelection(anchor: modelPosition(ofShown: $0.anchor), focus: modelPosition(ofShown: $0.focus))
            }
        }
        let backward = keyboardBlock.map { $0.textSelection.length > 0 && $0.anchorLocation == NSMaxRange($0.textSelection) } ?? false
        let (anchor, focus) = backward ? (end, start) : (start, end)
        return DocumentSelection(anchor: modelPosition(ofShown: anchor), focus: modelPosition(ofShown: focus))
    }

    /// `range` of find's string as the leaf holding its start and a range of that leaf's text, ending at most at the
    /// text's end: a match can run on over the break after it.
    private static func found(_ range: NSRange, in document: MarkdownDocument) -> (leaf: Int, local: Range<Int>)? {
        guard let (leafIndex, start) = DocumentText(document).leaf(containing: range.location) else {
            return nil
        }
        let length = document.leaves[leafIndex].summary.displayLength
        return (leafIndex, min(range.location - start, length)..<min(NSMaxRange(range) - start, length))
    }
}
