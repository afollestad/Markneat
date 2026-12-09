import AppKit
import MarkneatKit

/// The list and quote keys: Return in an empty item or quote paragraph leaves it, Backspace at an item's or quote's
/// start takes its marker away, and Tab and ⇧Tab (Format ▸ Indent and Outdent) move an item in and out a level; also the
/// Markdown typed at a paragraph's start that turns it into another block, and task boxes clicked. Each is a model edit
/// (`DocumentEdit+ListItems.swift`, `DocumentEdit+Shortcuts.swift`) and an undo step of its own.
extension BlockListView {
    /// Handles a list key in `view`'s block, leaf `leafIndex`, with the view's selection and the caret's model offset.
    /// Returns whether it did; any other key, or one that changes nothing here, goes on to the block's own keys.
    func performListKey(_ selector: Selector, leafIndex: Int, selection: NSRange, caret: Int) -> Bool {
        guard let document else {
            return false
        }
        let kind = document.leaves[leafIndex].kind
        let inItem = document.itemDepth(at: leafIndex) != nil
        switch selector {
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)),
             #selector(NSResponder.insertParagraphSeparator(_:)):
            guard Self.isInline(kind), selection.length == 0 else {
                return false
            }
            return restructure(at: leafIndex, from: leafIndex, caret: DocumentPosition(index: leafIndex, offset: 0)) {
                $0.exitContainer(at: leafIndex)
            }
        case #selector(NSResponder.deleteBackward(_:)):
            guard selection.length == 0, caret == 0 else {
                return false
            }
            return restructure(at: leafIndex, from: leafIndex, caret: DocumentPosition(index: leafIndex, offset: 0)) {
                $0.unwrapStart(at: leafIndex)
            }
        case #selector(NSResponder.insertTab(_:)) where Self.isInline(kind) && inItem,
             #selector(NSResponder.insertBacktab(_:)) where Self.isInline(kind) && inItem:
            if !shiftItems(in: leafIndex..<(leafIndex + 1), outward: selector == #selector(NSResponder.insertBacktab(_:))) {
                NSSound.beep()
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
    func itemStarts(in range: Range<Int>) -> [Int] {
        guard let document else {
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
    func shiftItems(in range: Range<Int>, outward: Bool) -> Bool {
        // A composition lands first, rather than with the view the edit pools.
        commitMarkedText()
        let starts = itemStarts(in: range)
        guard isEditable, let document, let first = starts.first else {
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
            select(anchor: selected.start, focus: selected.end)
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
            while leaf < old.leaves.count, !unchanged(old.leaves[leaf], new.leaves[leaf]) {
                changed.append(leaf)
                leaf += 1
            }
        }
        return changed
    }

    /// Format ▸ Indent or Outdent: the items of the selected blocks, the list's selection, or the caret's block.
    func shiftSelectedItems(outward: Bool) {
        guard let range = selectedLeaves(), shiftItems(in: range, outward: outward) else {
            NSSound.beep()
            return
        }
    }

    /// The leaves selected whole, or that the list's selection or the caret is in: not a block the selection reaches
    /// only the start of, nor one it starts at the end of, of whose text nothing shows selected (but a divider, whose
    /// start is its end, is in it, as is an empty block it starts in).
    func selectedLeaves() -> Range<Int>? {
        if let blockSelection {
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
    func canShiftSelectedItems(outward: Bool) -> Bool {
        guard isEditable, let document, let range = selectedLeaves() else {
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
    func typedSpace(in view: TextBlockView) {
        guard isEditable, !isPastingText, selection == nil, let document, let item = item(of: view) else {
            return
        }
        let leafIndex = index.leaf(ofItem: item)
        let range = view.selectedRange()
        guard range.length == 0, document.leaves[leafIndex].kind == .paragraph, segmented[document.leaves[leafIndex].id] == nil,
              case .inline(let content) = document.content(at: leafIndex) else {
            return
        }
        let caret = Self.modelOffset(range.location, in: view)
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
    func toggleTask(atLeaf leafIndex: Int, depth: Int) -> Bool {
        guard isEditable, let document, leafIndex < document.leaves.count, depth < document.leaves[leafIndex].containers.depth,
              let checked = document.leaves[leafIndex].containers.frames[depth].listItem?.task else {
            return false
        }
        commitMarkedText()
        // AppKit gave the canvas the keyboard before the click reached it: the caret is the block's that had it.
        let caret = caretPosition() ?? keyboardBlock.flatMap { caretPosition(in: $0) }
        let start = document.extent(ofFrameAt: depth, around: leafIndex).lowerBound
        let committed = commitStructural(touching: start, named: checked ? "Uncheck" : "Check") { document in
            document.setTask(!checked, ofItemAt: depth, around: leafIndex)
        }
        if committed, let caret, !(window?.firstResponder is TextBlockView) {
            restoreCaret(at: caret)
        }
        return committed
    }

    // MARK: - Numbers

    /// The number an ordered item shows (`MarkdownDocument.shownNumber`), kept by list until an edit changes the list
    /// (`forgetListNumbers`), as each tile places it again.
    func displayNumber(of item: ListItemFrame, atDepth depth: Int, leaf: Int) -> Int? {
        if let number = listNumbers[item.listID]?[item.itemID] {
            return number
        }
        guard let document, leaf < document.leaves.count else {
            return nil
        }
        let number = document.shownNumber(ofItemAt: depth, around: leaf)
        listNumbers[item.listID, default: [:]][item.itemID] = number
        return number
    }

    /// Forgets the numbers of the ordered lists an edit from `old` to `new` changed the items of: leaves `start..<oldEnd`
    /// of `old` became `newCount` leaves from `start` in `new`, and those past it the edit relabeled.
    func forgetListNumbers(from old: MarkdownDocument, to new: MarkdownDocument, start: Int, oldEnd: Int, newCount: Int) {
        guard !listNumbers.isEmpty else {
            return
        }
        let oldLeaves = old.leaves.elements(in: start..<oldEnd)
        let newLeaves = new.leaves.elements(in: start..<(start + newCount))
        if oldLeaves.count != newLeaves.count || zip(oldLeaves, newLeaves).contains(where: { $0.containers != $1.containers }) {
            forgetListNumbers(of: oldLeaves)
            forgetListNumbers(of: newLeaves)
        }
        forgetListNumbers(past: oldEnd, from: old, to: new)
    }

    /// Forgets the numbers of the list that the first leaf of `old` past `end` that writes something is in, if the edit to
    /// `new` changed its list: `end` is the first leaf it left as it was, past the leaves it changed.
    ///
    /// A change of content changes no numbers, unless it changes whether a block writes anything: text typed into the
    /// empty paragraph Return twice leaves cuts its list there, and deleting the text joins it again, each giving the
    /// items after it a list of their own or another's (`relabelList`), past the blocks after it that write nothing too.
    /// The edit stops at the first leaf it left as it was, which one of those can be: the first leaf past them says
    /// whether its list changed.
    func forgetListNumbers(past end: Int, from old: MarkdownDocument, to new: MarkdownDocument) {
        let delta = new.leaves.count - old.leaves.count
        guard !listNumbers.isEmpty, end < old.leaves.count, let past = old.visibleLeaf(from: end, step: 1), past > end,
              new.leaves.indices.contains(past + delta) else {
            return
        }
        let before = old.leaves[past]
        let after = new.leaves[past + delta]
        if before.containers != after.containers {
            forgetListNumbers(of: [before, after])
        }
    }

    /// Forgets the numbers of the ordered lists `leaves` are in.
    private func forgetListNumbers(of leaves: [Leaf]) {
        for leaf in leaves {
            forgetListNumbers(in: leaf.containers)
        }
    }

    /// Forgets the numbers of the ordered lists `containers` holds items of.
    func forgetListNumbers(in containers: ContainerPath) {
        guard !listNumbers.isEmpty else {
            return
        }
        for frame in containers.frames {
            if let item = frame.listItem, item.marker.isOrdered {
                listNumbers[item.listID] = nil
            }
        }
    }
}
