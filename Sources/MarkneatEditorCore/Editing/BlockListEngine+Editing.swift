import MarkneatKit

/// Typing, and placing the caret. Every change goes to the model as `DocumentEdit` operations through
/// `EditorController.commit`, and the list then updates only the items the change touched (`apply`), so a keystroke
/// costs the same in a 100 MB document as in a note.
extension BlockListEngine {
    // MARK: - Typing

    /// Notes the caret, and the selection the edit replaces, as an edit in `view` begins (once for a composition, as it
    /// starts), for undo to put back.
    package func editWillBegin(in view: any BlockTextHosting) {
        caretBeforeEdit = caretPosition(in: view)
        // Unmarking re-inserts a composition, which began the edit over the selection noted then.
        if !view.isUnmarking {
            selectionBeforeEdit = ownSelection(in: view)
        }
    }

    /// Commits what `view` now holds as its leaf's content: never marked text (an input method's composition), until
    /// committed, nor a view that takes no typing, which may show other than its block's text (a rendered block).
    /// `inserted` is where the edit put its text in the view, when known, in place of `removed` characters, which bare
    /// links follow; `composed` when it's an input method's composition committed.
    package func textDidChange(in view: any BlockTextHosting, inserted: NSRange? = nil, removed: Int = 0, composed: Bool = false) {
        stickyX = nil
        guard view.isEditable, !view.hasMarkedText(), let document = document, let item = item(of: view),
              let storage = view.blockStorage else {
            return
        }
        let leafIndex = index.leaf(ofItem: item)
        let leaf = document.leaves[leafIndex]
        if let segments = segmented[leaf.id] {
            typedInSegment(item - index.firstItem(ofLeaf: leafIndex), of: segments, leaf: leafIndex, in: view)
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
        let content = inserted.map { following(shown, typed: $0, replacing: removed, composed: composed, in: view) } ?? shown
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
    /// in place of `removed` characters (`InlineContent.followingTyping(typed:replacing:composed:from:)`): in a table row,
    /// the cell's, at its place in that cell.
    private func following(
        _ content: LeafContent, typed: NSRange, replacing removed: Int, composed: Bool, in view: any BlockTextHosting
    ) -> LeafContent {
        guard let document, let item = item(of: view) else {
            return content
        }
        let old = document.content(at: index.leaf(ofItem: item))
        switch content {
        case .inline(let inline):
            let typed = typed.location..<NSMaxRange(typed)
            return .inline(inline.followingTyping(typed: typed, replacing: removed, composed: composed, from: old.asInline))
        case .cells(var row):
            let cells = view.cellRanges
            guard case .cells(let oldRow) = old, oldRow.count == row.count, row.count == cells.count,
                  let column = cells.firstIndex(where: { $0.location <= typed.location && NSMaxRange(typed) <= NSMaxRange($0) }) else {
                return content
            }
            let start = cells[column].location
            let inCell = (typed.location - start)..<(NSMaxRange(typed) - start)
            row[column] = row[column].followingTyping(typed: inCell, replacing: removed, composed: composed, from: oldRow[column])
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
    package func presented(_ attributes: [NSAttributedString.Key: Any], in view: any BlockTextHosting) -> [NSAttributedString.Key: Any] {
        guard let document = document, let item = item(of: view) else {
            return attributes
        }
        let probe = NSMutableAttributedString(string: " ", attributes: attributes)
        BlockRenderer.applyPresentation(
            to: probe,
            kind: document.leaves[index.leaf(ofItem: item)].kind,
            theme: theme,
            images: imageContext
        )
        var presented = probe.attributes(at: 0, effectiveRange: nil)
        if view.tableLook != nil {
            // A cell's paragraph style is its column (`TypingBlock+Cells.swift`).
            presented[.paragraphStyle] = attributes[.paragraphStyle]
        }
        return presented
    }

    /// Puts into `document` the text the given leaves' views show, where it differs, before a structural edit that
    /// counts in it. A save re-bases the document on what it wrote, which reads back without spaces Markdown can't hold
    /// at a line's ends; the views keep showing them (past what `takeModelText(into:)` takes back), and a caret's offset
    /// is an offset in what's shown.
    package func reconcile(_ leaves: [Int], in document: inout MarkdownDocument) {
        for leafIndex in leaves where leafIndex >= 0 && leafIndex < document.leaves.count && leafIndex < index.leafCount {
            let leaf = document.leaves[leafIndex]
            guard segmented[leaf.id] == nil, let view = mounted[index.firstItem(ofLeaf: leafIndex)]?.view,
                  view.isEditable,
                  let storage = view.blockStorage, let shown = shownContent(of: view, kind: leaf.kind, storage: storage) else {
                continue
            }
            if !Self.same(shown, document.content(at: leafIndex)) {
                document.replaceContent(at: leafIndex, with: shown)
            }
        }
    }

    /// `reconcile` over the leaves a command covers, which can be every leaf of a large file (⌘A): only the mounted ones
    /// show text, so only they're read.
    package func reconcile(_ leaves: Range<Int>, in document: inout MarkdownDocument) {
        reconcile(Set(mounted.values.map(\.leaf)).filter(leaves.contains).sorted(), in: &document)
    }

    // MARK: - Caret

    /// Whether the document's text has the keyboard: the canvas or a block, not the header's inputs, which sit on the
    /// canvas too.
    package var documentHasKeyboard: Bool {
        host.listHasKeyboard && !frontMatterHeaderHasKeyboard
    }

    /// Puts the caret at `position`, or, when no block there takes it (a table, a divider), gives the canvas the
    /// keyboard, so the scroll keys still work.
    package func placeCaretOrTakeKeyboard(at position: DocumentPosition) {
        placeCaret(at: position)
        if !documentHasKeyboard {
            host.giveKeyboardToCanvas()
        }
    }

    /// Puts the caret at the start of the first block whose top is in view and that holds one, without scrolling, where
    /// a person who scrolled is reading; with none, the canvas takes the keyboard, so the scroll keys still work.
    package func placeCaretInView() {
        let shownTop = visibleTop
        let shownBottom = visibleBottom
        let first = mounted.filter { _, block in
            let top = block.view.frameInList.minY
            return top >= shownTop - 0.5 && top < shownBottom && holdsCaret(block.leaf)
        }.min { $0.key < $1.key }
        if let (_, block) = first {
            // A segment's start, which a paragraph's segment before shares.
            restoreCaret(at: DocumentPosition(index: block.leaf, offset: modelOffset(0, in: block.view)))
        }
        if !documentHasKeyboard {
            host.giveKeyboardToCanvas()
        }
    }

    /// Puts the caret in leaf `position.index` at its offset, scrolling it into view first; without `takingKeyboard`,
    /// the block keeps it to show once the keyboard comes back, wherever the keyboard is (the find bar, the sidebar).
    /// In a paragraph shown in segments, a caret where two meet goes at the end of the one before when `upstream`.
    package func placeCaret(at position: DocumentPosition, takingKeyboard: Bool = true, upstream: Bool = false) {
        // Placed, not moved up or down: the next ↑ or ↓ starts from here.
        stickyX = nil
        guard index.count > 0 else {
            return
        }
        let leafIndex = min(max(position.index, 0), index.leafCount - 1)
        // A rendered block shows its source to take the caret.
        revealSource(ofLeaf: leafIndex)
        let item = item(holding: DocumentPosition(index: leafIndex, offset: position.offset), upstream: upstream)
        revealForCaret(item, ofLeaf: leafIndex)
        guard let view = mounted[item]?.view, view.isEditable else {
            return
        }
        if takingKeyboard {
            host.giveKeyboard(to: view)
        } else {
            // What the keyboard comes back to, and Find Next goes on from: the block a commit just showed afresh,
            // whose old view, pooled, was the one kept.
            keyboardBlock = view
        }
        placeCaret(position.offset - segmentBase(of: view), in: view)
        view.scrollListToShow(view.textSelection)
    }

    /// Puts the caret `offset` into `view`'s text, or at the start of an empty block's placeholder.
    func placeCaret(_ offset: Int, in view: any BlockTextHosting) {
        let length = (view.string as NSString).length
        let isPlaceholder = view.blockStorage.map { storage in
            storage.length > 0 && storage.attribute(SemanticAttributes.placeholder, at: 0, effectiveRange: nil) != nil
        } ?? false
        view.placeCaret(atLocation: isPlaceholder ? 0 : min(max(offset, 0), length))
    }

    /// The person moved the caret other than by a key (`perform(_:in:)`): the next arrow press starts from where it is, and
    /// typing starts a new undo step. Commit marked text first, where there may be any: it starts a run as it lands.
    package func caretMovedByHand() {
        stickyX = nil
        history.breakTypingRun()
    }
}
