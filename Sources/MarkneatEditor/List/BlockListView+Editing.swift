import AppKit
import MarkneatKit

/// Editing: typing, the keys that cross a block's edges, and the caret moving between blocks. Every change goes to the
/// model as `DocumentEdit` operations through `EditorController.commit`, and the list then updates only the items the
/// change touched (`apply(_:from:start:keeping:)`), so a keystroke costs the same in a 100 MB document as in a note.
extension BlockListView {
    /// Whether `kind` takes typing: inline text, text blocks, and a table's header and body rows (in their cells) do;
    /// a table's delimiter row and a divider show no text.
    static func isEditable(_ kind: LeafKind) -> Bool {
        switch kind {
        case .paragraph, .heading, .empty, .code, .raw, .htmlBlock, .frontMatter:
            true
        case .tableRow(let row):
            row.role != .delimiter
        case .thematicBreak:
            false
        }
    }

    static func isInline(_ kind: LeafKind) -> Bool {
        switch kind {
        case .paragraph, .heading, .empty:
            true
        default:
            false
        }
    }

    /// Whether a block of `kind` can show images: inline text, and HTML rendered as what it stands for.
    static func mayHoldImages(_ kind: LeafKind) -> Bool {
        switch kind {
        case .paragraph, .heading, .htmlBlock, .tableRow:
            true
        default:
            false
        }
    }

    // MARK: - Typing

    /// Notes the caret, and the selection the edit replaces, as an edit in `view` begins, for undo to put back.
    func editWillBegin(in view: TextBlockView) {
        caretBeforeEdit = caretPosition(in: view)
        // Unmarking re-inserts a composition, which began the edit over the selection noted then.
        if !view.isUnmarking {
            selectionBeforeEdit = ownSelection(in: view)
        }
    }

    /// Commits what `view` now holds as its leaf's content: never marked text (an input method's composition), until
    /// committed, nor a view that takes no typing, which may show other than its block's text (rendered HTML).
    /// `inserted` is where the edit put its text in the view, when known, in place of `removed` characters, which bare
    /// links follow; `composed` when it's an input method's composition committed.
    func textDidChange(in view: TextBlockView, inserted: NSRange? = nil, removed: Int = 0, composed: Bool = false) {
        stickyX = nil
        guard view.isEditable, !view.hasMarkedText(), let document, let item = item(of: view), let storage = view.textStorage else {
            return
        }
        let leafIndex = index.leaf(ofItem: item)
        let leaf = document.leaves[leafIndex]
        guard segmented[leaf.id] == nil else {
            return
        }
        guard let shown = shownContent(of: view, kind: leaf.kind, storage: storage) else {
            // A row that lost a cell's break shows its cells again, as the model has them.
            mounted[item]?.generation = -1
            tileBlocks()
            return
        }
        let caret = caretBeforeEdit
        let selection = selectionBeforeEdit
        caretBeforeEdit = nil
        selectionBeforeEdit = nil
        // A change that changes nothing (a composition cancelled) isn't an edit: nothing to save or undo.
        guard !Self.same(shown, document.content(at: leafIndex)) else {
            return
        }
        // A bare link typed into or against goes on showing its own address, as the Markdown typed would; the view
        // shows it so once the edit lands.
        let content = inserted.map { Self.following(shown, typed: $0, replacing: removed, composed: composed, in: view) } ?? shown
        let committed = commitEdit(touching: leafIndex, keeping: view) { document in
            if document.leaves[leafIndex].kind == .empty, content.length > 0 {
                document.changeKind(at: leafIndex, to: .paragraph)
            }
            document.replaceContent(at: leafIndex, with: content)
            // Typed in, an empty paragraph Return left between two items of a list cuts the list in two.
            document.settleLists(around: leafIndex)
        }
        guard committed != nil else {
            return
        }
        history.recordTyping(in: leaf.id, before: document, start: leafIndex, caret: caret, selection: selection)
        if content != shown, let shownItem = self.item(of: view) {
            mounted[shownItem]?.generation = -1
            tileBlocks()
            // Shown again, its text has new span tokens: the next character typed joins those, not the old ones.
            view.takeTypingAttributesFromText()
        }
    }

    /// `content`, `view`'s, with its bare links following an edit that put text at `typed` of the view
    /// in place of `removed` characters (`InlineContent.followingTyping(typed:replacing:composed:)`): in a table row, the
    /// cell's, at its place in that cell.
    static func following(_ content: LeafContent, typed: NSRange, replacing removed: Int, composed: Bool, in view: TextBlockView) -> LeafContent {
        switch content {
        case .inline(let inline):
            return .inline(inline.followingTyping(typed: typed.location..<NSMaxRange(typed), replacing: removed, composed: composed))
        case .cells(var row):
            let cells = view.cellRanges
            guard row.count == cells.count,
                  let column = cells.firstIndex(where: { $0.location <= typed.location && NSMaxRange(typed) <= NSMaxRange($0) }) else {
                return content
            }
            let start = cells[column].location
            let inCell = (typed.location - start)..<(NSMaxRange(typed) - start)
            row[column] = row[column].followingTyping(typed: inCell, replacing: removed, composed: composed)
            return .cells(row)
        default:
            return content
        }
    }

    /// Whether extracted content reads as the model's: spans in any order (a parse lists nested ones that start
    /// together inner first, the extractor outer first), and an empty block's no content as empty text.
    static func same(_ extracted: LeafContent, _ model: LeafContent) -> Bool {
        switch (extracted, model) {
        case let (.cells(lhs), .cells(rhs)):
            return lhs.count == rhs.count && zip(lhs, rhs).allSatisfy { same(.inline($0), .inline($1)) }
        case let (.inline(lhs), .inline(rhs)):
            // Lengths first: a keystroke changes one, and comparing a long block's text whole costs milliseconds.
            return lhs.text.utf8.count == rhs.text.utf8.count && lhs.text == rhs.text && lhs.origins == rhs.origins
                && lhs.spans.count == rhs.spans.count
                && Set(lhs.spans) == Set(rhs.spans)
        case (.inline(let content), .none):
            return content.text.isEmpty
        case (.text(let text), .none):
            return text.isEmpty
        default:
            return extracted == model
        }
    }

    /// `attributes` dressed as their span keys say, for text typed in `view`'s block.
    func presented(_ attributes: [NSAttributedString.Key: Any], in view: TextBlockView) -> [NSAttributedString.Key: Any] {
        guard let document, let item = item(of: view) else {
            return attributes
        }
        let probe = NSMutableAttributedString(string: " ", attributes: attributes)
        BlockRenderer.applyPresentation(to: probe, kind: document.leaves[index.leaf(ofItem: item)].kind, theme: theme, images: imageContext)
        var presented = probe.attributes(at: 0, effectiveRange: nil)
        if view.tableLook != nil {
            // A cell's paragraph style is its column (`TextBlockView+Tables.swift`).
            presented[.paragraphStyle] = attributes[.paragraphStyle]
        }
        return presented
    }

    /// Applies `change` to the document wherever the app keeps it (or here, with no controller), then updates the items
    /// it touched, from leaf `start` on. `view`, the block being typed in, stays mounted with its caret. `changesFile`
    /// is false for a change the file holds nothing of (`addPlaceholder(inLastBlock:named:)`).
    @discardableResult
    func commitEdit(
        touching start: Int,
        keeping view: TextBlockView? = nil,
        changesFile: Bool = true,
        _ change: (inout MarkdownDocument) -> Void
    ) -> MarkdownDocument? {
        guard let old = document else {
            return nil
        }
        writingTools.personWillEdit()
        let new: MarkdownDocument
        if let commit = controller?.commit {
            // After the blanks a save left out of the session's document that this one's blocks show
            // (`takeModelText(into:)`), which change the file if any were.
            var took = false
            guard let committed = commit({ document in
                took = takeModelText(into: &document)
                change(&document)
            }, { changesFile || took }) else {
                return nil
            }
            new = committed
        } else {
            var copy = old
            change(&copy)
            new = copy
        }
        apply(new, from: old, start: start, keeping: view)
        controller?.onEdit?()
        return new
    }

    /// Updates the items of the leaves `new` changed from `old`, which begin at leaf `start`: their entries in the
    /// index, the render cache, and the mounted views, whose keys shift by however many items were added or removed.
    /// The list's selection goes: its positions are `old`'s.
    ///
    /// Then tiles, holding the top of what shows still, unless `holding` is given: the caller tiles once it's shown all
    /// its edits (scattered leaves, the last first), holding the anchor it took before the first, which each returns
    /// shifted past its own items; nil once a reload lands.
    @discardableResult
    func apply(
        _ new: MarkdownDocument,
        from old: MarkdownDocument,
        start: Int,
        through end: Int? = nil,
        keeping keptView: TextBlockView? = nil,
        holding held: Anchor?? = nil
    ) -> Anchor? {
        selection = nil
        blockSelection = nil
        closeClickedLinkCard()
        let delta = new.leaves.count - old.leaves.count
        // The leaf that ends up at `start` is shown afresh whatever its identity: an undo putting back a block that a
        // split kept the identity of (the text of a selection deleted with it) changes its text, which `unchanged`
        // doesn't look at. So is every leaf before `end`, which a caller knows changed.
        var oldEnd = max(min(start + 1 + max(-delta, 0), old.leaves.count), min(end ?? 0, old.leaves.count))
        while oldEnd < old.leaves.count {
            let mirrored = oldEnd + delta
            if mirrored >= start, mirrored < new.leaves.count, Self.unchanged(old.leaves[oldEnd], new.leaves[mirrored]) {
                break
            }
            oldEnd += 1
        }
        let newCount = max(oldEnd - start + delta, 0)
        forgetListNumbers(from: old, to: new, start: start, oldEnd: oldEnd, newCount: newCount)
        let anchor = held ?? captureAnchor(columnGeometry())
        let oldItems = items(ofLeaves: start..<oldEnd, leafCount: old.leaves.count)
        for leafIndex in start..<oldEnd {
            forget(old.leaves[leafIndex].id)
        }
        forgetTableColumns(old.leaves.elements(in: start..<oldEnd), changed: start..<(start + newCount), in: new)
        var entries: [HeightEntry] = []
        for leafIndex in start..<(start + newCount) {
            let leaf = new.leaves[leafIndex]
            forget(leaf.id)
            let previous = leafIndex > 0 ? new.leaves[leafIndex - 1] : nil
            segmented[leaf.id] = BlockEstimator.appendItems(for: leaf, after: previous, in: new, to: &entries)
        }
        index.replace(oldItems, with: entries)
        let next = start + newCount
        if next < new.leaves.count {
            let gap = next > 0 ? BlockEstimator.gapEm(after: new.leaves[next - 1], before: new.leaves[next]) : 0
            index.setGap(item: index.firstItem(ofLeaf: next), to: gap)
        }
        let editedOffScreen = oldItems.contains { mounted[$0] == nil }
        let released = rekeyMounted(replacing: oldItems, with: entries.count, leafDelta: delta, keeping: keptView)
        document = new
        // Heights a measurement in flight brings would land on items that have moved (also as `release` turns the run
        // loop).
        stopMeasuringForEdit(forgettingMeasured: editedOffScreen)
        release(released)
        // A reload that landed as `release` turned the run loop showed its own document afresh, and `new`'s items and
        // the anchor no longer fit what's mounted.
        guard document?.leaves.isIdentical(to: new.leaves) == true else {
            return nil
        }
        measureInPlace(keptView)
        refreshChrome(ofItem: oldItems.lowerBound + entries.count, in: new)
        let shiftedAnchor = shifted(anchor, replacing: oldItems, with: entries.count)
        if held == nil {
            reshowRelinked(from: old, to: new)
            tileBlocks(keeping: shiftedAnchor)
        }
        return shiftedAnchor
    }

    /// Measures the block being typed in, if any, whose index entry an edit left an estimate: tiling against it would
    /// move the blocks below, and the anchor, until the next keystroke measured it.
    private func measureInPlace(_ view: TextBlockView?) {
        guard let view, let item = item(of: view), let block = mounted[item] else {
            return
        }
        let measured = view.layOut(width: block.width)
        index.setMeasured(item: item, blockHeight: Double(measured.height), firstLine: Double(measured.firstLine))
        mounted[item]?.height = measured.height
    }

    /// `leaves` as runs of neighbors, in order.
    static func runs(of leaves: [Int]) -> [Range<Int>] {
        var runs: [Range<Int>] = []
        for leaf in Set(leaves).sorted() {
            if let last = runs.last, last.upperBound == leaf {
                runs[runs.count - 1] = last.lowerBound..<(leaf + 1)
            } else {
                runs.append(leaf..<(leaf + 1))
            }
        }
        return runs
    }

    /// Whether a leaf after an edit is the same block, laid out the same way: content aside, which an edit leaves alone
    /// beyond where it changed, and which a save's re-basing changes without changing what's shown. So are its items'
    /// written numbers and the indents past them, which a save renumbering a list changes (`ListNumbering`) on every
    /// item after an edit: an item shows the number it has in its list (`displayNumber`), and no block shows indents.
    static func unchanged(_ old: Leaf, _ new: Leaf) -> Bool {
        old.id == new.id && old.kind == new.kind && (old.containers === new.containers || showsSame(old.containers, new.containers))
    }

    /// Whether two paths show the same containers: `unchanged`.
    private static func showsSame(_ old: ContainerPath, _ new: ContainerPath) -> Bool {
        old.frames.count == new.frames.count && zip(old.frames, new.frames).allSatisfy { old, new in
            guard case .listItem(let was) = old, case .listItem(let item) = new else {
                return old == new
            }
            let marker = switch (was.marker, item.marker) {
            case let (.ordered(wasStart, _, wasDelimiter), .ordered(start, _, delimiter)):
                wasStart == start && wasDelimiter == delimiter
            default:
                was.marker == item.marker
            }
            return marker && was.itemID == item.itemID && was.listID == item.listID && was.task == item.task
                && was.isTight == item.isTight && was.opensOnOwnLine == item.opensOnOwnLine
        }
    }

    /// The items of `leaves`, or the empty range at the end when they start past the last leaf.
    private func items(ofLeaves leaves: Range<Int>, leafCount: Int) -> Range<Int> {
        let lower = leaves.lowerBound < leafCount ? index.firstItem(ofLeaf: leaves.lowerBound) : index.count
        let upper = leaves.upperBound < leafCount ? index.firstItem(ofLeaf: leaves.upperBound) : index.count
        return lower..<max(upper, lower)
    }

    private func forget(_ block: BlockID) {
        for segment in 0..<(segmented[block]?.segmentCount ?? 1) {
            renderCache[RenderKey(block: block, segment: segment)] = nil
        }
        segmented[block] = nil
        rendersHTML[block] = nil
        tableRowWidths[block] = nil
    }

    /// The quote bars and list markers beside `item`, whose block may follow another one now.
    private func refreshChrome(ofItem item: Int, in document: MarkdownDocument) {
        guard let block = mounted[item] else {
            return
        }
        let leaf = document.leaves[block.leaf]
        let previous = block.leaf > 0 ? document.leaves[block.leaf - 1] : nil
        mounted[item]?.continues = continuation(of: leaf, segment: block.segment, after: previous)
        mounted[item]?.opens = openings(of: leaf, segment: block.segment, after: previous)
    }

    /// Mounted views after an edit replaced `range` with `count` items: those before stay, those after shift, and those
    /// inside are returned for `release(_:)`, except the one being typed in, which keeps its storage and caret.
    private func rekeyMounted(
        replacing range: Range<Int>,
        with count: Int,
        leafDelta: Int,
        keeping keptView: TextBlockView?
    ) -> [TextBlockView] {
        var rekeyed: [Int: MountedBlock] = [:]
        var released: [TextBlockView] = []
        for (item, block) in mounted {
            if item < range.lowerBound {
                rekeyed[item] = block
            } else if item >= range.upperBound {
                var block = block
                block.leaf += leafDelta
                rekeyed[item + count - range.count] = block
            } else if block.view === keptView, item - range.lowerBound < count {
                rekeyed[item] = block
            } else {
                released.append(block.view)
            }
        }
        mounted = rekeyed
        return released
    }

    /// Pools the views an edit unmounted, once the blocks, the index, and `document` are all the edit's: pooling the
    /// caret's view and moving the keyboard switch the input context, and an input method (Japanese, Chinese) answers
    /// that while the main run loop turns, where SwiftUI hands this view the edit's document (`updateNSView`, which
    /// would take any other as a reload) and AppKit tiles it.
    private func release(_ views: [TextBlockView]) {
        for view in views {
            let hadKeyboard = view === window?.firstResponder
            pool.enqueue(view)
            if hadKeyboard {
                // The keyboard stays in the document until the caret lands again (after the view is pooled, which
                // drops any composition rather than committing it mid-edit).
                window?.makeFirstResponder(canvas)
            }
        }
    }

    /// Puts into `document` the text the given leaves' views show, where it differs, before a structural edit that
    /// counts in it. A save re-bases the document on what it wrote, which reads back without spaces Markdown can't hold
    /// at a line's ends; the views keep showing them (past what `takeModelText(into:)` takes back), and a caret's offset
    /// is an offset in what's shown.
    func reconcile(_ leaves: [Int], in document: inout MarkdownDocument) {
        for leafIndex in leaves where leafIndex >= 0 && leafIndex < document.leaves.count && leafIndex < index.leafCount {
            let leaf = document.leaves[leafIndex]
            guard segmented[leaf.id] == nil, let view = mounted[index.firstItem(ofLeaf: leafIndex)]?.view, view.isEditable,
                  let storage = view.textStorage, let shown = shownContent(of: view, kind: leaf.kind, storage: storage) else {
                continue
            }
            if !Self.same(shown, document.content(at: leafIndex)) {
                document.replaceContent(at: leafIndex, with: shown)
            }
        }
    }

    // MARK: - Caret

    /// The mounted item `view` shows.
    func item(of view: TextBlockView) -> Int? {
        mounted.first { $0.value.view === view }?.key
    }

    /// Where the caret is, as a leaf and an offset in what its block shows, when a block has it.
    func caretPosition() -> DocumentPosition? {
        (window?.firstResponder as? TextBlockView).flatMap { caretPosition(in: $0) }
    }

    func caretPosition(in view: TextBlockView) -> DocumentPosition? {
        item(of: view).map { item in
            DocumentPosition(index: index.leaf(ofItem: item), offset: Self.modelOffset(view.selectedRange().location, in: view))
        }
    }

    /// Puts the caret at `position`, or, when no block there takes it (a table, a divider), gives the canvas the
    /// keyboard, so the scroll keys still work.
    func placeCaretOrTakeKeyboard(at position: DocumentPosition) {
        placeCaret(at: position)
        if !((window?.firstResponder as? NSView)?.isDescendant(of: canvas) ?? false) {
            window?.makeFirstResponder(canvas)
        }
    }

    /// Puts the caret at the start of the first block whose top is in view and that holds one, without scrolling, where
    /// a person who scrolled is reading; with none, the canvas takes the keyboard, so the scroll keys still work.
    func placeCaretInView() {
        let shownTop = visibleTop
        let shownBottom = contentView.bounds.maxY
        let first = mounted.values.filter { block in
            let top = block.view.frameInList.minY
            return top >= shownTop - 0.5 && top < shownBottom && holdsCaret(block.leaf)
        }.min { $0.leaf < $1.leaf }
        if let first {
            restoreCaret(at: DocumentPosition(index: first.leaf, offset: 0))
        }
        if !((window?.firstResponder as? NSView)?.isDescendant(of: canvas) ?? false) {
            window?.makeFirstResponder(canvas)
        }
    }

    /// Puts the caret in leaf `position.index` at its offset, scrolling it into view first.
    func placeCaret(at position: DocumentPosition) {
        // Placed, not moved up or down: the next ↑ or ↓ starts from here.
        stickyX = nil
        guard index.count > 0 else {
            return
        }
        let leafIndex = min(max(position.index, 0), index.leafCount - 1)
        // Rendered HTML shows its source to take the caret.
        revealSource(ofLeaf: leafIndex)
        let item = index.firstItem(ofLeaf: leafIndex)
        revealForCaret(item, ofLeaf: leafIndex)
        guard let view = mounted[item]?.view, view.isEditable else {
            return
        }
        window?.makeFirstResponder(view)
        select(position.offset, in: view)
        view.scrollRangeToVisible(view.selectedRange())
    }

    /// Puts the caret `offset` into `view`'s text, or at the start of an empty block's placeholder.
    func select(_ offset: Int, in view: TextBlockView) {
        let length = (view.string as NSString).length
        let isPlaceholder = view.textStorage.map { storage in
            storage.length > 0 && storage.attribute(SemanticAttributes.placeholder, at: 0, effectiveRange: nil) != nil
        } ?? false
        // Downstream: where a line wraps, at the start of the next line, not the end of the one before (as ⌘→ may have
        // left the view's affinity).
        let location = isPlaceholder ? 0 : min(max(offset, 0), length)
        view.setSelectedRange(NSRange(location: location, length: 0), affinity: .downstream, stillSelecting: false)
    }

    /// A caret offset in `view` as an offset in its leaf's content: an empty block's placeholder isn't content, nor is a
    /// table row's last cell's break.
    static func modelOffset(_ offset: Int, in view: TextBlockView) -> Int {
        if view.tableLook != nil, let storage = view.textStorage {
            return min(max(offset, 0), max(storage.length - 1, 0))
        }
        guard let storage = view.textStorage, storage.length > 0,
              storage.attribute(SemanticAttributes.placeholder, at: 0, effectiveRange: nil) != nil else {
            return offset
        }
        return 0
    }

    /// The person moved the caret by clicking: the next arrow press starts from where it is, and typing starts a new
    /// undo step.
    func caretMovedByHand() {
        stickyX = nil
        history.breakTypingRun()
    }
}
