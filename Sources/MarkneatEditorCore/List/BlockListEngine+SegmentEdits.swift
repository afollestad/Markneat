import MarkneatKit

/// An edit to a block shown in segments shows afresh only the segments whose text it changed
/// (`SegmentedText.following`): the others keep their views, renders, and measured heights, so a keystroke in a 100 MB
/// block lays out one segment, and the segments below don't jump as their estimates come back.
extension BlockListEngine {
    /// A leaf that showed in segments before an edit: the leaf as it was, its segments, and its items.
    struct SegmentedBefore {
        let leaf: Leaf
        let text: SegmentedText
        let items: Range<Int>
        let entries: [HeightEntry]
    }

    /// Typing in a segment's view, which changed `range` of its block's text (`block`), in UTF-16 units, to `length`
    /// units: what `apply` takes the change to be, rather than find it, as text around it that repeats leaves it
    /// unsure which side of a segment's end the view's change went.
    package struct SegmentTyping {
        let block: BlockID
        let range: Range<Int>
        let length: Int
        let segment: Int
    }

    /// Where each of a leaf's segments comes from after an edit.
    enum SegmentSource {
        /// The old item, which showed the same text.
        case kept(Int)
        case changed
    }

    /// The leaves of `old` in `leaves` that show in segments, read before the edit forgets them.
    func segmentedBefore(_ leaves: Range<Int>, of old: MarkdownDocument) -> [BlockID: SegmentedBefore] {
        var before: [BlockID: SegmentedBefore] = [:]
        for leafIndex in leaves {
            let leaf = old.leaves[leafIndex]
            guard let text = segmented[leaf.id] else {
                continue
            }
            let first = index.firstItem(ofLeaf: leafIndex)
            let items = first..<(first + text.segmentCount)
            before[leaf.id] = SegmentedBefore(leaf: leaf, text: text, items: items, entries: index.entries.elements(in: items))
        }
        return before
    }

    /// The entries of `new`'s leaves `leaves`, estimated, with each leaf's segments put in `segmented`; and the old items
    /// whose segments show what they did, which keep their entries, gaps and all, with where their entries are.
    func items(
        ofLeaves leaves: Range<Int>,
        in new: MarkdownDocument,
        before segmentedBefore: [BlockID: SegmentedBefore],
        keepingWhole whole: BlockID?,
        typed: SegmentTyping?
    ) -> (entries: [HeightEntry], kept: [Int: Int]) {
        var entries: [HeightEntry] = []
        var kept: [Int: Int] = [:]
        for leafIndex in leaves {
            let leaf = new.leaves[leafIndex]
            forget(leaf.id)
            let previous = leafIndex > 0 ? new.leaves[leafIndex - 1] : nil
            if leaf.id == whole {
                entries.append(BlockEstimator.entry(for: leaf, gap: previous.map { BlockEstimator.gapEm(after: $0, before: leaf) } ?? 0))
                segmented[leaf.id] = nil
            } else if let before = segmentedBefore[leaf.id],
                      let (text, sources) = segmentsAfterEdit(of: leaf, before: before, in: new, typed: typed?.block == leaf.id ? typed : nil) {
                let gap = previous.map { BlockEstimator.gapEm(after: $0, before: leaf) } ?? 0
                for (segment, source) in sources.enumerated() {
                    let segmentGap = segment == 0 ? gap : 0
                    switch source {
                    case .kept(let item) where before.entries[item - before.items.lowerBound].gap == segmentGap:
                        entries.append(before.entries[item - before.items.lowerBound])
                        kept[item] = entries.count - 1
                    case .kept, .changed:
                        entries.append(BlockEstimator.segmentEntry(of: leaf, text: text, segment: segment, gap: segmentGap))
                    }
                }
                segmented[leaf.id] = text
            } else {
                segmented[leaf.id] = BlockEstimator.appendItems(for: leaf, after: previous, in: new, to: &entries)
            }
            segmentedLeafHints[leaf.id] = segmented[leaf.id].map { _ in leafIndex }
        }
        return (entries, kept)
    }

    /// How `leaf`, in `new`, shows after an edit to its text, which showed in segments as `before`: in the segments that
    /// follow from them, where it still has several and is the same sort of block in the same containers, whose width its
    /// kept heights were measured at; `nil` where it's split afresh.
    func segmentsAfterEdit(
        of leaf: Leaf,
        before: SegmentedBefore,
        in new: MarkdownDocument,
        typed: SegmentTyping?
    ) -> (SegmentedText, [SegmentSource])? {
        guard Self.relabeled(before.leaf, leaf) else {
            return nil
        }
        let source = BlockRenderer.segmentSource(of: leaf, in: new)
        guard let change = typed.map({ (range: $0.range, length: $0.length) }) ?? before.text.change(to: source) else {
            return (before.text, before.items.map { .kept($0) })
        }
        let following = before.text.following(replacing: change.range, with: change.length, in: source, typedIn: typed?.segment)
        guard following.text.segmentCount > 1 else {
            return nil
        }
        let shift = following.old.upperBound - following.new.upperBound
        let sources = (0..<following.text.segmentCount).map { segment -> SegmentSource in
            if segment < following.new.lowerBound {
                return .kept(before.items.lowerBound + segment)
            }
            if segment >= following.new.upperBound {
                return .kept(before.items.lowerBound + segment + shift)
            }
            return .changed
        }
        return (following.text, sources)
    }

    /// How many UTF-16 units `old` and `new` share at their start and their end, in whole characters; `nil` where
    /// they're the same.
    private static func sharedEnds(of old: NSString, and new: NSString) -> (prefix: Int, suffix: Int)? {
        guard !old.isEqual(to: new as String) else {
            return nil
        }
        let shorter = min(old.length, new.length)
        var prefix = 0
        while prefix < shorter, old.character(at: prefix) == new.character(at: prefix) {
            prefix += 1
        }
        var suffix = 0
        while suffix < shorter - prefix, old.character(at: old.length - 1 - suffix) == new.character(at: new.length - 1 - suffix) {
            suffix += 1
        }
        // Neither end inside a surrogate pair.
        if prefix > 0, prefix < old.length, UTF16.isTrailSurrogate(old.character(at: prefix)) {
            prefix -= 1
        }
        if suffix > 0, UTF16.isTrailSurrogate(old.character(at: old.length - suffix)) {
            suffix -= 1
        }
        return (prefix, suffix)
    }

    /// Commits what `view`, showing segment `segment` of leaf `leafIndex`'s `segments`, now holds: the part of its text
    /// that differs from the segment's, as an edit of the block's text there, so no more of the block is read than the
    /// segment. Where the edit leaves the view's item showing other text (an emptied segment gone, a long paste split),
    /// it's shown afresh, the caret where it was in the text.
    func typedInSegment(_ segment: Int, of segments: SegmentedText, leaf leafIndex: Int, in view: any BlockTextHosting) {
        guard let document else {
            return
        }
        let old = segments.segment(segment) as NSString
        let new = view.string as NSString
        guard let (prefix, suffix) = Self.sharedEnds(of: old, and: new) else {
            return
        }
        let base = segments.utf16Offset(ofSegment: segment)
        let range = (base + prefix)..<(base + old.length - suffix)
        let string = new.substring(with: NSRange(location: prefix, length: new.length - suffix - prefix))
        let caretAfter = base + view.textSelection.location
        let caret = caretBeforeEdit
        let selection = selectionBeforeEdit
        caretBeforeEdit = nil
        selectionBeforeEdit = nil
        let leaf = document.leaves[leafIndex]
        // A line break typed or pasted into a paragraph's plain segment is a hard break, as where it shows whole: as
        // text, it would save as `&#10;`.
        let breaks = Self.isInline(leaf.kind) && string.contains { $0 == "\n" || $0 == "\r" || $0 == "\r\n" || $0 == "\u{2028}" }
        let text = breaks ? string.split(omittingEmptySubsequences: false) { $0 == "\n" || $0 == "\r" || $0 == "\r\n" || $0 == "\u{2028}" }
            .joined(separator: "\u{2028}") : string
        let typed = SegmentTyping(block: leaf.id, range: range, length: (text as NSString).length, segment: segment)
        var landed = false
        let edit = { (document: inout MarkdownDocument) in
            let from = DocumentPosition(index: leafIndex, offset: range.lowerBound)
            // Refused inside raw HTML, where a break stays text, as where the paragraph shows whole: as long either way.
            landed = breaks && document.replaceText(from: from, to: DocumentPosition(index: leafIndex, offset: range.upperBound), with: text) != nil
            if !landed {
                landed = document.replaceText(in: range, ofLeaf: leafIndex, with: string)
            }
        }
        // Where the edit didn't land (its range past a text shorter than the segments'), the segments follow the text by
        // looking, rather than past its end.
        guard commitEdit(touching: leafIndex, keeping: view, typed: landed ? typed : nil, edit) != nil, let committed = self.document else {
            return
        }
        history.recordTyping(in: leaf.id, before: document, start: leafIndex, caret: caret, selection: selection)
        let item = item(of: view)
        let shown = item.map { item in
            let segment = item - index.firstItem(ofLeaf: leafIndex)
            return segmented[leaf.id].map { $0.segment(segment) } ?? BlockRenderer.segmentSource(of: committed.leaves[leafIndex], in: committed)
        }
        if let shown, (shown as NSString).isEqual(to: view.string) {
            return
        }
        if let item {
            mounted[item]?.generation = -1
        }
        tileBlocks()
        if committed.leaves.isIdentical(to: self.document?.leaves ?? committed.leaves) {
            placeCaret(at: DocumentPosition(index: leafIndex, offset: caretAfter))
        }
    }
}
