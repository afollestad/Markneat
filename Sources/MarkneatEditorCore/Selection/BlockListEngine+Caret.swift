import MarkneatKit

/// Where the caret and selection are, in the document and in the blocks' views, and which blocks take them.
extension BlockListEngine {
    /// Whether leaf `index`'s block shows its text as the model holds it, so a selection can start or end anywhere in it:
    /// an editable kind shown whole. A selection takes any other block whole.
    package func holdsCaret(_ leafIndex: Int) -> Bool {
        guard let document = document, leafIndex >= 0, leafIndex < document.leaves.count else {
            return false
        }
        let leaf = document.leaves[leafIndex]
        return BlockListEngine.isEditable(leaf.kind) && segmented[leaf.id] == nil && !showsRendered(leaf)
    }

    /// Whether a selection takes `leaf` whole or not at all, by the side of it an end is on, as its highlight shows:
    /// a rendered block, which shows other than its text, and a block too large to show whole, with no caret to end one
    /// inside it. Deleting from a block before to the start of one, which would join it, leaves it be.
    package func selectsWhole(_ leaf: Leaf) -> Bool {
        showsRendered(leaf) || segmented[leaf.id] != nil
    }

    /// Whether leaf `index`'s block can be given the caret: one that holds it, or a rendered block, which shows its source
    /// to take it (`placeCaret(at:)`, while the list is editable). A divider, a table's delimiter row, and a block too
    /// large to show whole take none; nor does the front matter header, whose YAML shows only when asked for.
    package func takesCaret(_ leafIndex: Int) -> Bool {
        guard let document = document, leafIndex >= 0, leafIndex < document.leaves.count else {
            return false
        }
        let leaf = document.leaves[leafIndex]
        return BlockListEngine.isEditable(leaf.kind) && segmented[leaf.id] == nil && !showsFrontMatterHeader(leaf)
    }

    /// The nearest leaf past `leafIndex` in the direction of `step` that `takesCaret`, found without showing anything:
    /// HTML shown as its source before an edit that's then refused would stay so with the caret elsewhere. Unless
    /// `crossingHuge`, a block too large to show whole ends the search, so a caret found never takes the view past one.
    package func caretLeaf(from leafIndex: Int, step: Int, crossingHuge: Bool = true) -> Int? {
        guard let document = document else {
            return nil
        }
        var candidate = leafIndex + step
        while candidate >= 0, candidate < document.leaves.count {
            if takesCaret(candidate) {
                return candidate
            }
            if !crossingHuge, segmented[document.leaves[candidate].id] != nil {
                return nil
            }
            candidate += step
        }
        return nil
    }

    /// Puts the caret at `position`, or, when its block takes none, beside it, at the near end of the nearest block that
    /// does: left with no caret, the canvas would keep the keyboard, and typing would go nowhere. Beside a block of no
    /// text (a divider), the side looked at first is before it when `backward`; beside a block too large to show whole,
    /// only the side of it `position` is at, its start or its end, and from inside it, none. No search goes past such a
    /// block: the caret never lands across one from where it was asked for, thousands of points away.
    package func placeCaret(nearest position: DocumentPosition, backward: Bool) {
        if takesCaret(position.index) {
            host.placeCaret(at: position)
            return
        }
        guard let document = document, position.index >= 0, position.index < document.leaves.count else {
            return
        }
        let steps: [Int]
        if segmented[document.leaves[position.index].id] != nil {
            if position.offset <= 0 {
                steps = [-1]
            } else if position.offset >= length(ofLeaf: position.index) {
                steps = [1]
            } else {
                return
            }
        } else {
            steps = backward ? [-1, 1] : [1, -1]
        }
        for step in steps {
            if let leaf = caretLeaf(from: position.index, step: step, crossingHuge: false) {
                host.placeCaret(at: DocumentPosition(index: leaf, offset: step < 0 ? Int.max : 0))
                return
            }
        }
    }

    /// `position` as a selection's end in a rendered block, which shows none of the source its offsets count in: at its
    /// start, or else its end, as `BlockListView.caretLine` draws it, so what Delete or Copy takes is what's highlighted.
    /// (An offset inside it comes from its source, shown while it was edited.) Other blocks that hold no caret keep
    /// theirs: a table row's or a segment's are in text they show, where Find steps on from a match.
    package func snapped(_ position: DocumentPosition) -> DocumentPosition {
        guard position.offset != 0, let document = document, position.index >= 0, position.index < document.leaves.count,
              showsRendered(document.leaves[position.index]) else {
            return position
        }
        return DocumentPosition(index: position.index, offset: length(ofLeaf: position.index))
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

    /// A model offset as a location in `view`, where an empty block's placeholder is no text.
    package static func viewLocation(_ offset: Int, in view: any BlockTextHosting) -> Int {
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
        return DocumentPosition(index: index.leaf(ofItem: item), offset: Self.modelOffset(view.anchorLocation, in: view))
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
            DocumentPosition(index: leafIndex, offset: Self.modelOffset(range.location, in: view)),
            DocumentPosition(index: leafIndex, offset: Self.modelOffset(NSMaxRange(range), in: view))
        )
    }

    /// Where the caret is, as a leaf and an offset in what its block shows, when a block has it.
    package func caretPosition() -> DocumentPosition? {
        host.keyboardView.flatMap { caretPosition(in: $0) }
    }

    package func caretPosition(in view: any BlockTextHosting) -> DocumentPosition? {
        item(of: view).map { item in
            DocumentPosition(index: index.leaf(ofItem: item), offset: Self.modelOffset(view.textSelection.location, in: view))
        }
    }

    /// A caret offset in `view` as an offset in its leaf's content: an empty block's placeholder isn't content, nor is a
    /// table row's last cell's break.
    package static func modelOffset(_ offset: Int, in view: any BlockTextHosting) -> Int {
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
            anchor: DocumentPosition(index: leafIndex, offset: Self.modelOffset(anchor, in: view)),
            focus: DocumentPosition(index: leafIndex, offset: Self.modelOffset(focus, in: view))
        )
    }

    package func keyboardBlockSelection() -> DocumentSelection? {
        host.keyboardView.flatMap(ownSelection(in:))
    }
}
