import MarkneatKit

/// The list and quote keys: Return in an empty item or quote paragraph leaves it, Backspace at a list's first item's
/// or a quote's start takes its marker away, and Tab and ⇧Tab (Format ▸ Indent and Outdent) move an item in and out a
/// level; also the Markdown typed at a paragraph's start that turns it into another block, and task boxes clicked. Each
/// is a model edit (`DocumentEdit+ListItems.swift`, `DocumentEdit+Shortcuts.swift`) and an undo step of its own.
extension BlockListEngine {
    /// Handles a list key in `view`'s block, leaf `leafIndex`, with the view's selection and the caret's model offset.
    /// Returns whether it did; any other key, or one that changes nothing here, goes on to the block's own keys.
    package func performListKey(_ command: EditorCommand, leafIndex: Int, selection: NSRange, caret: Int) -> Bool {
        guard let document = document else {
            return false
        }
        let kind = document.leaves[leafIndex].kind
        let inItem = document.itemDepth(at: leafIndex) != nil
        switch command {
        case .newline, .newlineIgnoringFieldEditor:
            guard BlockListEngine.isInline(kind), selection.length == 0 else {
                return false
            }
            return restructure(at: leafIndex, from: leafIndex, caret: DocumentPosition(index: leafIndex, offset: 0)) {
                $0.exitContainer(at: leafIndex)
            }
        case .deleteBackward:
            guard selection.length == 0, caret == 0 else {
                return false
            }
            return restructure(at: leafIndex, from: leafIndex, caret: DocumentPosition(index: leafIndex, offset: 0)) {
                $0.unwrapStart(at: leafIndex)
            }
        case .tab where BlockListEngine.isInline(kind) && inItem, .backtab where BlockListEngine.isInline(kind) && inItem:
            if !shiftItems(in: leafIndex..<(leafIndex + 1), outward: command == .backtab) {
                host.beep()
            }
            return true
        default:
            return false
        }
    }

    /// Commits `edit`, made around leaf `leafIndex` and changing nothing before leaf `start`, as an undo step of its own
    /// when it applies (a trial on a copy says), with the caret then at `caret`, telling VoiceOver where that left the
    /// caret's block among lists and quotes. Returns whether it applied.
    private func restructure(
        at leafIndex: Int,
        from start: Int,
        named name: String = "Typing",
        caret: DocumentPosition,
        _ edit: (inout MarkdownDocument) -> Bool
    ) -> Bool {
        guard isEditable, var trial = document else {
            return false
        }
        // The offsets are the view's.
        reconcile([leafIndex], in: &trial)
        guard edit(&trial) else {
            return false
        }
        let place = listPlace(ofLeaf: leafIndex)
        let committed = commitStructural(touching: start, named: name) { document in
            reconcile([leafIndex], in: &document)
            _ = edit(&document)
        }
        if committed {
            placeCaret(at: caret)
            announceListChange(from: place, at: caret.index)
        }
        return true
    }

    // MARK: - Indenting

    /// The list items `range`'s leaves are in: for each leaf, the innermost item it's in, left out when an item around
    /// it is in the set too (it moves with that one). Their first leaves, in document order. Items are nested or apart,
    /// and met in order, so an item around earlier ones (a leaf of its after them) replaces them at the end of the list,
    /// and the leaves inside an item are passed over at once.
    package func itemStarts(in range: Range<Int>) -> [Int] {
        guard let document = document else {
            return []
        }
        var items: [Range<Int>] = []
        var leaf = range.lowerBound
        while leaf < min(range.upperBound, document.leaves.count) {
            guard let depth = document.itemDepth(at: leaf) else {
                leaf += 1
                continue
            }
            let extent = document.extent(ofFrameAt: depth, around: leaf)
            while let last = items.last, extent.lowerBound <= last.lowerBound, last.upperBound <= extent.upperBound {
                items.removeLast()
            }
            items.append(extent)
            leaf = extent.upperBound
        }
        return items.map(\.lowerBound)
    }

    /// Tab or ⇧Tab (Format ▸ Indent or Outdent) for the items `range`'s leaves are in, as one undo step, keeping the
    /// caret or selection where it is. Returns whether any item moved.
    @discardableResult
    package func shiftItems(in range: Range<Int>, outward: Bool) -> Bool {
        // A composition lands first, rather than with the view the edit pools.
        host.commitMarkedText()
        let starts = itemStarts(in: range)
        guard isEditable, let document = document, let first = starts.first else {
            return false
        }
        var trial = document
        // Neither adds nor removes leaves, so each item's first leaf stays where it was as the others move. Outdented
        // last first, a lifted item has no later items to take along and rewrite again.
        func shift(_ document: inout MarkdownDocument) -> Bool {
            var moved = false
            for start in outward ? starts.reversed() : starts {
                let shifted = outward ? document.outdentItem(at: start) : document.indentItem(at: start)
                moved = moved || shifted
            }
            return moved
        }
        guard shift(&trial) else {
            return false
        }
        let selected = selectedRange()
        let backward = selectionIsBackward()
        let selection = selection
        let blocks = blockSelection
        // Items apart (a paragraph between them) change apart, each from its first leaf on: each is shown afresh.
        let changed = starts.count > 1 ? Self.changedLeaves(from: document, to: trial, startingAt: starts) : nil
        let name = outward ? "Outdent" : "Indent"
        let places = starts.map(listPlace(ofLeaf:))
        let committed = commitStructural(touching: first, named: name, selection: selection, blocks: blocks, changing: changed) { document in
            _ = shift(&document)
        }
        guard committed else {
            return true
        }
        // Where the first item that moved went (one can't: the first in its list goes no deeper).
        if let (start, place) = zip(starts, places).first(where: { listPlace(ofLeaf: $0) != $1 }) {
            announceListChange(from: place, at: start)
        }
        if let blocks {
            selectBlocks(blocks)
        } else if let selection {
            select(anchor: selection.anchor, focus: selection.focus)
        } else if let selected {
            select(from: selected.start, to: selected.end, backward: backward)
        }
        return true
    }

    /// The leaves an edit changed the place of, as runs from each of `starts` (in order) to the first leaf it left as it
    /// was: one pass, each run picking up where the one before stopped.
    private static func changedLeaves(from old: MarkdownDocument, to new: MarkdownDocument, startingAt starts: [Int]) -> [Int] {
        var changed: [Int] = []
        var leaf = 0
        for start in starts {
            leaf = max(leaf, start)
            while leaf < old.leaves.count, !BlockListEngine.unchanged(old.leaves[leaf], new.leaves[leaf]) {
                changed.append(leaf)
                leaf += 1
            }
        }
        return changed
    }

    /// The leaf at `point`, in the canvas, that a swipe would move: an editable list item's paragraph or heading, so code
    /// blocks and tables keep their sideways scrolling.
    package func swipableLeaf(at point: CGPoint) -> Int? {
        guard isEditable, let document, point.y <= contentBottom, let leaf = position(at: point)?.index,
              BlockListEngine.isInline(document.leaves[leaf].kind), document.itemDepth(at: leaf) != nil else {
            return nil
        }
        return leaf
    }

    /// A swipe on leaf `leaf`: its item, or every selected item when the list's selection takes it in, as Tab would,
    /// except that it never lifts an item out of its list: a swipe is easily made by accident, and that's hard to undo by
    /// touch. Returns whether any item moved.
    @discardableResult
    package func shiftItems(atLeaf leaf: Int, outward: Bool) -> Bool {
        let selected = selection != nil || blockSelection != nil ? selectedLeaves() : nil
        let range = selected.flatMap { $0.contains(leaf) ? $0 : nil } ?? leaf..<(leaf + 1)
        if outward, let document, itemStarts(in: range).contains(where: { start in
            document.itemDepth(at: start).map { $0 == 0 || document.leaves[start].containers.frames[$0 - 1].listItem == nil } ?? false
        }) {
            return false
        }
        return shiftItems(in: range, outward: outward)
    }

    /// Format ▸ Indent or Outdent: the items of the selected blocks, the list's selection, or the caret's block.
    package func shiftSelectedItems(outward: Bool) {
        guard let range = selectedLeaves(), shiftItems(in: range, outward: outward) else {
            host.beep()
            return
        }
    }

    /// The leaves selected whole, or that the list's selection or the caret is in: not a block the selection reaches
    /// only the start of, nor one it starts at the end of, of whose text nothing shows selected (but a divider, whose
    /// start is its end, is in it, as is an empty block it starts in).
    package func selectedLeaves() -> Range<Int>? {
        if let blockSelection = blockSelection {
            return blockSelection.range
        }
        guard let range = selectedRange() else {
            return nil
        }
        let (start, end) = (range.start, range.end)
        let reachesOnlyStart = end.index > start.index && end.offset == 0 && (holdsCaret(end.index) || length(ofLeaf: end.index) > 0)
        // As its view shows it, past spaces a save dropped, of which a start before the end selects some; read only for a
        // start at the model's end, as menus ask this as they open (`validateEditItem`), and the view can show no less.
        let startsAtEnd = end.index > start.index && start.offset >= length(ofLeaf: start.index) && {
            let shown = shownLength(ofLeaf: start.index)
            return shown > 0 && start.offset >= shown
        }()
        let leaves = (start.index + (startsAtEnd ? 1 : 0))..<(end.index + (reachesOnlyStart ? 0 : 1))
        // Only the break between two blocks: the first, whose line end shows selected.
        return leaves.isEmpty ? start.index..<(start.index + 1) : leaves
    }

    /// Whether Format ▸ Indent (or, `outward`, Outdent) can act now: Outdent takes any item a selected block is in
    /// (`itemStarts(in:)`), Indent one that isn't its list's first. Asked as any menu opens (`validateEditItem`), it reads
    /// the selected blocks, `EditorLimits.validatedBlocks` at most, and back from them to their items' first leaves, as many again at
    /// most, never a whole item or list; past either, it says yes. It also says yes for an item nested in another the
    /// selection takes, which Indent leaves to the outer one. Either way the command beeps if no item takes it.
    package func canShiftSelectedItems(outward: Bool) -> Bool {
        guard isEditable, let document = document, let range = selectedLeaves() else {
            return false
        }
        let selected = range.clamped(to: 0..<document.leaves.count)
        guard selected.count <= EditorLimits.validatedBlocks else {
            return true
        }
        var budget = EditorLimits.validatedBlocks
        var previous: (depth: Int, id: UInt64)?
        for leaf in selected {
            guard let depth = document.itemDepth(at: leaf) else {
                previous = nil
                continue
            }
            if outward {
                return true
            }
            let id = document.leaves[leaf].containers.frames[depth].id
            defer { previous = (depth, id) }
            // The block before is in the same item, whose first leaf was read from there.
            if let previous, previous.depth == depth, previous.id == id {
                continue
            }
            var start = leaf
            while start > 0, Self.isIn(document.leaves[start - 1], frame: id, at: depth) {
                start -= 1
                budget -= 1
                if budget < 0 {
                    return true
                }
            }
            if document.canIndentItem(at: start) {
                return true
            }
        }
        return false
    }

    private static func isIn(_ leaf: Leaf, frame id: UInt64, at depth: Int) -> Bool {
        let frames = leaf.containers.frames
        return frames.count > depth && frames[depth].id == id
    }

    // MARK: - Shortcuts

    /// A space typed in `view`: when the paragraph's text before the caret is a block's Markdown (`BlockShortcut`), the
    /// paragraph becomes that block, as an undo step after the typing's, which puts the text typed back.
    package func typedSpace(in view: any BlockTextHosting) {
        guard isEditable, !isPastingText, selection == nil, let document = document, let item = item(of: view) else {
            return
        }
        let leafIndex = index.leaf(ofItem: item)
        let range = view.textSelection
        guard range.length == 0, document.leaves[leafIndex].kind == .paragraph, segmented[document.leaves[leafIndex].id] == nil,
              case .inline(let content) = document.content(at: leafIndex) else {
            return
        }
        let caret = modelOffset(range.location, in: view)
        guard caret <= BlockShortcut.longestLength else {
            return
        }
        let typed = String(decoding: Array(content.text.utf16.prefix(caret)), as: UTF16.self)
        guard let shortcut = BlockShortcut.matching(typed), document.canApply(shortcut, length: caret, at: leafIndex) else {
            return
        }
        let committed = commitStructural(touching: leafIndex, named: Self.undoName(of: shortcut)) { document in
            document.apply(shortcut, length: caret, at: leafIndex)
        }
        if committed {
            placeCaret(at: DocumentPosition(index: leafIndex, offset: 0))
        }
    }

    private static func undoName(of shortcut: BlockShortcut) -> String {
        switch shortcut {
        case .heading:
            "Heading"
        case .quote:
            "Quote"
        case .bullet, .ordered:
            "List"
        case .task:
            "Checklist"
        }
    }

    // MARK: - Task boxes

    /// A click on the task box of the item at `depth` in leaf `leafIndex`'s path: checked or unchecked, as an undo step of
    /// its own. The caret stays where it was, without scrolling to it. Returns whether the box changed.
    @discardableResult
    package func toggleTask(atLeaf leafIndex: Int, depth: Int) -> Bool {
        guard isEditable, let document = document, leafIndex < document.leaves.count, depth < document.leaves[leafIndex].containers.depth,
              let checked = document.leaves[leafIndex].containers.frames[depth].listItem?.task else {
            return false
        }
        host.commitMarkedText()
        // AppKit gave the canvas the keyboard before the click reached it: the caret is the block's that had it.
        let caret = caretPosition() ?? keyboardBlock.flatMap { caretPosition(in: $0) }
        let start = document.extent(ofFrameAt: depth, around: leafIndex).lowerBound
        let committed = commitStructural(touching: start, named: checked ? "Uncheck" : "Check") { document in
            document.setTask(!checked, ofItemAt: depth, around: leafIndex)
        }
        // Only for a list that has the keyboard: on iOS, with the keyboard down, restoring it would bring it up.
        if committed, let caret, host.listHasKeyboard, host.keyboardView == nil {
            restoreCaret(at: caret)
        }
        return committed
    }
}
