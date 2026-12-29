import MarkneatKit

/// Where the caret and selection are, in the document and in the blocks' views, and which blocks take them.
extension BlockListEngine {
    /// Whether leaf `index`'s block shows its text as the model holds it, so a selection can start or end anywhere in it:
    /// an editable kind not shown rendered. A selection takes any other block whole.
    package func holdsCaret(_ leafIndex: Int) -> Bool {
        guard let document = document, leafIndex >= 0, leafIndex < document.leaves.count else {
            return false
        }
        let leaf = document.leaves[leafIndex]
        return BlockListEngine.isEditable(leaf.kind) && !showsRendered(leaf)
    }

    /// Whether a selection takes `leaf` whole or not at all, by the side of it an end is on, as its highlight shows:
    /// a rendered block, which shows other than its text.
    package func selectsWhole(_ leaf: Leaf) -> Bool {
        showsRendered(leaf)
    }

    /// Whether leaf `index`'s block can be given the caret: one that holds it, or a rendered block, which shows its source
    /// to take it (`placeCaret(at:)`, while the list is editable). A divider and a table's delimiter row take none; nor
    /// does the front matter header, whose YAML shows only when asked for.
    package func takesCaret(_ leafIndex: Int) -> Bool {
        guard let document = document, leafIndex >= 0, leafIndex < document.leaves.count else {
            return false
        }
        let leaf = document.leaves[leafIndex]
        return BlockListEngine.isEditable(leaf.kind) && !showsFrontMatterHeader(leaf)
    }

    /// The nearest leaf past `leafIndex` in the direction of `step` that `takesCaret`, found without showing anything:
    /// HTML shown as its source before an edit that's then refused would stay so with the caret elsewhere.
    package func caretLeaf(from leafIndex: Int, step: Int) -> Int? {
        guard let document = document else {
            return nil
        }
        var candidate = leafIndex + step
        while candidate >= 0, candidate < document.leaves.count {
            if takesCaret(candidate) {
                return candidate
            }
            candidate += step
        }
        return nil
    }

    /// Puts the caret at `position`, or, when its block takes none, beside it, at the near end of the nearest block that
    /// does: left with no caret, the canvas would keep the keyboard, and typing would go nowhere. Beside a block of no
    /// text (a divider), the side looked at first is before it when `backward`.
    package func placeCaret(nearest position: DocumentPosition, backward: Bool) {
        if takesCaret(position.index) {
            placeCaret(at: position)
            return
        }
        guard let document = document, position.index >= 0, position.index < document.leaves.count else {
            return
        }
        for step in backward ? [-1, 1] : [1, -1] {
            if let leaf = caretLeaf(from: position.index, step: step) {
                placeCaret(at: DocumentPosition(index: leaf, offset: step < 0 ? Int.max : 0))
                return
            }
        }
    }

    /// `position` as a selection's end in a rendered block, which shows none of the source its offsets count in: at its
    /// start, or else its end, as `caretLine` draws it, so what Delete or Copy takes is what's highlighted.
    /// (An offset inside it comes from its source, shown while it was edited.) Other blocks that hold no caret keep
    /// theirs: a table row's are in text it shows, where Find steps on from a match.
    package func snapped(_ position: DocumentPosition) -> DocumentPosition {
        guard position.offset != 0, let document = document, position.index >= 0, position.index < document.leaves.count,
              showsRendered(document.leaves[position.index]) else {
            return position
        }
        return DocumentPosition(index: position.index, offset: length(ofLeaf: position.index))
    }

    /// A selection's ends, the earlier one moved off a table's delimiter row to the header's end: a delete from that row
    /// puts it back, as the header needs one, with the caret on it, where typing goes nowhere. The later one stays, or UIKit,
    /// which extends a selection a position at a time, would never get past the row.
    func startingAboveDelimiter(
        anchor: DocumentPosition, focus: DocumentPosition
    ) -> (anchor: DocumentPosition, focus: DocumentPosition) {
        let start = min(anchor, focus)
        guard let document, start.index > 0, start.index < document.leaves.count,
              case .tableRow(let row) = document.leaves[start.index].kind, row.role == .delimiter else {
            return (anchor, focus)
        }
        let header = DocumentPosition(index: start.index - 1, offset: shownLength(ofLeaf: start.index - 1))
        return (anchor == start ? header : anchor, focus == start ? header : focus)
    }

    /// A selection's ends as the list holds it across blocks: an end in a table row takes the row whole, from its start
    /// where the selection starts there and to its end where it ends there, as the highlight shows it and Delete and Copy
    /// take it. (Within one row, the selection is the row's own text view's, cell text and all.)
    package func rowsWhole(anchor: DocumentPosition, focus: DocumentPosition) -> (anchor: DocumentPosition, focus: DocumentPosition) {
        guard let document = document, anchor.index != focus.index else {
            return (anchor, focus)
        }
        func whole(_ position: DocumentPosition, atStart: Bool) -> DocumentPosition {
            guard position.index < document.leaves.count, BlockListEngine.isTableRow(document.leaves[position.index].kind) else {
                return position
            }
            // The end as the row shows it: a save can read a cell back without spaces at its ends that the view keeps.
            let shown = mounted[index.firstItem(ofLeaf: position.index)]?.view.blockStorage.map { max($0.length - 1, 0) } ?? 0
            return DocumentPosition(index: position.index, offset: atStart ? 0 : max(length(ofLeaf: position.index), shown))
        }
        let forward = anchor < focus
        return (whole(anchor, atStart: forward), whole(focus, atStart: !forward))
    }

    /// The length of leaf `index`'s text, without reading it.
    package func length(ofLeaf leafIndex: Int) -> Int {
        document?.leaves[leafIndex].summary.displayLength ?? 0
    }

    /// A model offset as a location in `view`, which counts from its segment's start where its block shows in segments
    /// (`segmentBase(of:)`).
    package func viewLocation(_ offset: Int, in view: any BlockTextHosting) -> Int {
        Self.viewLocation(offset - segmentBase(of: view), in: view)
    }

    /// A location in `view` as an offset in its leaf's content (`viewLocation(_:in:)`'s converse).
    package func modelOffset(_ location: Int, in view: any BlockTextHosting) -> Int {
        Self.modelOffset(location, in: view) + segmentBase(of: view)
    }

    /// The item showing `position`: its leaf's, or the segment holding its offset where the leaf shows in segments, the
    /// one before where a paragraph's segments meet when `upstream` (`SegmentedText.segment(at:upstream:)`).
    package func item(holding position: DocumentPosition, upstream: Bool = false) -> Int {
        let first = index.firstItem(ofLeaf: position.index)
        guard let document, position.index < document.leaves.count, let segments = segmented[document.leaves[position.index].id] else {
            return first
        }
        return first + segments.segment(at: position.offset, upstream: upstream)
    }

    /// Where the text `view` shows starts in its leaf's: its segment's start, or 0 for a block shown whole. Past a
    /// composition in an earlier segment, as it will once that lands: the segments learn of it only then, and a place
    /// found meanwhile (a click, which commits it) would land short by its length.
    package func segmentBase(of view: any BlockTextHosting) -> Int {
        guard !segmented.isEmpty, let document, let item = item(of: view) else {
            return 0
        }
        let leafIndex = index.leaf(ofItem: item)
        guard let segments = segmented[document.leaves[leafIndex].id] else {
            return 0
        }
        let first = index.firstItem(ofLeaf: leafIndex)
        var base = segments.utf16Offset(ofSegment: item - first)
        if let composing = keyboardBlock, composing.hasMarkedText(), let composed = self.item(of: composing), composed >= first, composed < item {
            base += (composing.string as NSString).length - segments.shownUTF16Count(ofSegment: composed - first)
        }
        return base
    }

    /// A model offset as a location in a view showing its block whole, where an empty block's placeholder is no text.
    private static func viewLocation(_ offset: Int, in view: any BlockTextHosting) -> Int {
        let length = (view.string as NSString).length
        if view.tableLook != nil {
            return min(max(offset, 0), max(length - 1, 0))
        }
        guard modelOffset(length, in: view) == length else {
            return 0
        }
        return min(max(offset, 0), length)
    }

    /// Where the selection being made started: the list's anchor, or the anchor of the selection or caret in the block
    /// with the keyboard.
    package func selectionAnchorPosition() -> DocumentPosition? {
        if let selection = selection {
            return selection.anchor
        }
        guard let view = host.keyboardView, let item = item(of: view) else {
            return nil
        }
        return DocumentPosition(index: index.leaf(ofItem: item), offset: modelOffset(view.anchorLocation, in: view))
    }

    /// The selected range of the document, or the caret's: what Copy, Find, and Paste act on.
    package func selectedRange() -> (start: DocumentPosition, end: DocumentPosition)? {
        if let selection = selection {
            return (selection.start, selection.end)
        }
        return host.keyboardView.flatMap(selectedRange(in:))
    }

    /// The selection or caret in `view`, a mounted block's.
    package func selectedRange(in view: any BlockTextHosting) -> (start: DocumentPosition, end: DocumentPosition)? {
        guard let item = item(of: view) else {
            return nil
        }
        let leafIndex = index.leaf(ofItem: item)
        let range = view.textSelection
        return (
            DocumentPosition(index: leafIndex, offset: modelOffset(range.location, in: view)),
            DocumentPosition(index: leafIndex, offset: modelOffset(NSMaxRange(range), in: view))
        )
    }

    /// Where the caret is, as a leaf and an offset in what its block shows, when a block has it.
    package func caretPosition() -> DocumentPosition? {
        host.keyboardView.flatMap { caretPosition(in: $0) }
    }

    package func caretPosition(in view: any BlockTextHosting) -> DocumentPosition? {
        item(of: view).map { item in
            DocumentPosition(index: index.leaf(ofItem: item), offset: modelOffset(view.textSelection.location, in: view))
        }
    }

    /// A caret offset in a view showing its block whole as an offset in its leaf's content: an empty block's placeholder
    /// isn't content, nor is a table row's last cell's break.
    private static func modelOffset(_ offset: Int, in view: any BlockTextHosting) -> Int {
        if view.tableLook != nil, let storage = view.blockStorage {
            return min(max(offset, 0), max(storage.length - 1, 0))
        }
        guard let storage = view.blockStorage, storage.length > 0,
              storage.attribute(SemanticAttributes.placeholder, at: 0, effectiveRange: nil) != nil else {
            return offset
        }
        return 0
    }

    /// `view`'s own selection, when it has one rather than a caret, as places in the list: what undoing an edit that
    /// replaces it selects again.
    package func ownSelection(in view: any BlockTextHosting) -> DocumentSelection? {
        let range = view.textSelection
        guard range.length > 0, let item = item(of: view) else {
            return nil
        }
        let leafIndex = index.leaf(ofItem: item)
        let anchor = view.anchorLocation == NSMaxRange(range) ? NSMaxRange(range) : range.location
        let focus = anchor == range.location ? NSMaxRange(range) : range.location
        return DocumentSelection(
            anchor: DocumentPosition(index: leafIndex, offset: modelOffset(anchor, in: view)),
            focus: DocumentPosition(index: leafIndex, offset: modelOffset(focus, in: view))
        )
    }

    package func keyboardBlockSelection() -> DocumentSelection? {
        host.keyboardView.flatMap(ownSelection(in:))
    }
}
