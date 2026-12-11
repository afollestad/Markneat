import AppKit
import MarkneatEditorCore
import MarkneatKit

/// Editing: typing, the keys that cross a block's edges, and the caret moving between blocks. Every change goes to the
/// model as `DocumentEdit` operations through `EditorController.commit`, and the list then updates only the items the
/// change touched (`apply(_:from:start:keeping:)`), so a keystroke costs the same in a 100 MB document as in a note.
extension BlockListView {
    // MARK: - Typing

    /// Notes the caret, and the selection the edit replaces, as an edit in `view` begins, for undo to put back.
    func editWillBegin(in view: TextBlockView) {
        engine.caretBeforeEdit = caretPosition(in: view)
        // Unmarking re-inserts a composition, which began the edit over the selection noted then.
        if !view.isUnmarking {
            engine.selectionBeforeEdit = ownSelection(in: view)
        }
    }

    /// Commits what `view` now holds as its leaf's content: never marked text (an input method's composition), until
    /// committed, nor a view that takes no typing, which may show other than its block's text (a rendered block).
    /// `inserted` is where the edit put its text in the view, when known, in place of `removed` characters, which bare
    /// links follow; `composed` when it's an input method's composition committed.
    func textDidChange(in view: TextBlockView, inserted: NSRange? = nil, removed: Int = 0, composed: Bool = false) {
        engine.stickyX = nil
        guard view.isEditable, !view.hasMarkedText(), let document = engine.document, let item = engine.item(of: view),
              let storage = view.textStorage else {
            return
        }
        let leafIndex = engine.index.leaf(ofItem: item)
        let leaf = document.leaves[leafIndex]
        guard engine.segmented[leaf.id] == nil else {
            return
        }
        guard let shown = engine.shownContent(of: view, kind: leaf.kind, storage: storage) else {
            // A row that lost a cell's break shows its cells again, as the model has them.
            engine.mounted[item]?.generation = -1
            engine.tileBlocks()
            return
        }
        let caret = engine.caretBeforeEdit
        let selection = engine.selectionBeforeEdit
        engine.caretBeforeEdit = nil
        engine.selectionBeforeEdit = nil
        // A change that changes nothing (a composition cancelled) isn't an edit: nothing to save or undo.
        guard !Self.same(shown, document.content(at: leafIndex)) else {
            return
        }
        // A bare link typed into or against goes on showing its own address, as the Markdown typed would; the view
        // shows it so once the edit lands.
        let content = inserted.map { Self.following(shown, typed: $0, replacing: removed, composed: composed, in: view) } ?? shown
        let committed = engine.commitEdit(touching: leafIndex, keeping: view) { document in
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
        if content != shown, let shownItem = self.engine.item(of: view) {
            engine.mounted[shownItem]?.generation = -1
            engine.tileBlocks()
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
        guard let document = engine.document, let item = engine.item(of: view) else {
            return attributes
        }
        let probe = NSMutableAttributedString(string: " ", attributes: attributes)
        BlockRenderer.applyPresentation(
            to: probe,
            kind: document.leaves[engine.index.leaf(ofItem: item)].kind,
            theme: theme,
            images: engine.imageContext
        )
        var presented = probe.attributes(at: 0, effectiveRange: nil)
        if view.tableLook != nil {
            // A cell's paragraph style is its column (`TextBlockView+Tables.swift`).
            presented[.paragraphStyle] = attributes[.paragraphStyle]
        }
        return presented
    }

    /// Puts into `document` the text the given leaves' views show, where it differs, before a structural edit that
    /// counts in it. A save re-bases the document on what it wrote, which reads back without spaces Markdown can't hold
    /// at a line's ends; the views keep showing them (past what `takeModelText(into:)` takes back), and a caret's offset
    /// is an offset in what's shown.
    func reconcile(_ leaves: [Int], in document: inout MarkdownDocument) {
        for leafIndex in leaves where leafIndex >= 0 && leafIndex < document.leaves.count && leafIndex < engine.index.leafCount {
            let leaf = document.leaves[leafIndex]
            guard engine.segmented[leaf.id] == nil, let view = engine.mounted[engine.index.firstItem(ofLeaf: leafIndex)]?.view.textBlock,
                  view.isEditable,
                  let storage = view.textStorage, let shown = engine.shownContent(of: view, kind: leaf.kind, storage: storage) else {
                continue
            }
            if !Self.same(shown, document.content(at: leafIndex)) {
                document.replaceContent(at: leafIndex, with: shown)
            }
        }
    }

    // MARK: - Caret

    /// Where the caret is, as a leaf and an offset in what its block shows, when a block has it.
    package func caretPosition() -> DocumentPosition? {
        (window?.firstResponder as? TextBlockView).flatMap { caretPosition(in: $0) }
    }

    func caretPosition(in view: TextBlockView) -> DocumentPosition? {
        engine.item(of: view).map { item in
            DocumentPosition(index: engine.index.leaf(ofItem: item), offset: Self.modelOffset(view.selectedRange().location, in: view))
        }
    }

    /// Puts the caret at `position`, or, when no block there takes it (a table, a divider), gives the canvas the
    /// keyboard, so the scroll keys still work.
    func placeCaretOrTakeKeyboard(at position: DocumentPosition) {
        placeCaret(at: position)
        if !documentHasKeyboard {
            window?.makeFirstResponder(canvas)
        }
    }

    /// Puts the caret at the start of the first block whose top is in view and that holds one, without scrolling, where
    /// a person who scrolled is reading; with none, the canvas takes the keyboard, so the scroll keys still work.
    func placeCaretInView() {
        let shownTop = engine.visibleTop
        let shownBottom = contentView.bounds.maxY
        let first = engine.mounted.values.filter { block in
            let top = block.view.textBlock.frameInList.minY
            return top >= shownTop - 0.5 && top < shownBottom && holdsCaret(block.leaf)
        }.min { $0.leaf < $1.leaf }
        if let first {
            engine.restoreCaret(at: DocumentPosition(index: first.leaf, offset: 0))
        }
        if !documentHasKeyboard {
            window?.makeFirstResponder(canvas)
        }
    }

    /// Puts the caret in leaf `position.index` at its offset, scrolling it into view first; without `takingKeyboard`,
    /// the block keeps it to show once the keyboard comes back, wherever the keyboard is (the find bar, the sidebar).
    package func placeCaret(at position: DocumentPosition, takingKeyboard: Bool = true) {
        // Placed, not moved up or down: the next ↑ or ↓ starts from here.
        engine.stickyX = nil
        guard engine.index.count > 0 else {
            return
        }
        let leafIndex = min(max(position.index, 0), engine.index.leafCount - 1)
        // A rendered block shows its source to take the caret.
        engine.revealSource(ofLeaf: leafIndex)
        let item = engine.index.firstItem(ofLeaf: leafIndex)
        engine.revealForCaret(item, ofLeaf: leafIndex)
        guard let view = engine.mounted[item]?.view.textBlock, view.isEditable else {
            return
        }
        if takingKeyboard {
            window?.makeFirstResponder(view)
        } else {
            // What the keyboard comes back to, and Find Next goes on from: the block a commit just showed afresh,
            // whose old view, pooled, was the one kept.
            keyboardBlock = view
        }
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
        engine.stickyX = nil
        history.breakTypingRun()
    }
}
