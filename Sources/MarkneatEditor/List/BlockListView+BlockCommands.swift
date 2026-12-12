import AppKit
import MarkneatEditorCore
import MarkneatKit

/// Format ▸ Block Style, the list and quote commands, and Insert ▸ over the blocks the caret or selection is in
/// (`BlockStyle`, `InsertCommand`), each an undo step of its own.
extension BlockListView {
    /// The leaves the block commands act on: the blocks selected whole, or those of the list's selection, or the
    /// caret's block (`selectedLeaves()`).
    func commandLeaves() -> Range<Int>? {
        guard let leaves = selectedLeaves(), let document = engine.document, leaves.upperBound <= document.leaves.count else {
            return nil
        }
        return leaves
    }

    /// `reconcile` over the leaves a command covers, which can be every leaf of a large file (⌘A): only the mounted ones
    /// show text, so only they're read.
    func reconcile(_ leaves: Range<Int>, in document: inout MarkdownDocument) {
        reconcile(Set(engine.mounted.values.map(\.leaf)).filter(leaves.contains).sorted(), in: &document)
    }

    func applyBlockStyle(_ style: BlockStyle) {
        // A composition lands first, as it may change the blocks the style goes on.
        commitMarkedText()
        guard isEditable, let leaves = commandLeaves(), let range = commandRange(), let document = engine.document,
              document.canApply(style, to: leaves) else {
            NSSound.beep()
            return
        }
        let blocks = engine.blockSelection
        var styled: Range<Int>?
        let name = style.title
        let committed = engine.commitStructural(
            touching: leaves.lowerBound,
            named: name,
            selection: engine.selection,
            blocks: blocks,
            diffing: true
        ) {
            // The offsets are the views'.
            reconcile(leaves, in: &$0)
            styled = $0.apply(style, to: leaves)
        }
        guard committed, let styled else {
            return
        }
        if blocks != nil {
            selectBlocks(BlockSelection(anchor: styled.lowerBound, focus: styled.upperBound - 1))
        } else if styled.count == leaves.count {
            // The same blocks, their text as it was: the selection or caret stays where it was in it.
            let shift = styled.lowerBound - leaves.lowerBound
            let start = DocumentPosition(index: range.start.index + shift, offset: range.start.offset)
            let end = DocumentPosition(index: range.end.index + shift, offset: range.end.offset)
            if start == end {
                placeCaret(at: start)
            } else {
                select(anchor: start, focus: end)
            }
        } else {
            let last = styled.upperBound - 1
            let end = DocumentPosition(index: last, offset: engine.length(ofLeaf: last))
            select(anchor: DocumentPosition(index: styled.lowerBound, offset: 0), focus: end)
        }
    }

    func canApplyBlockStyle(_ style: BlockStyle) -> Bool {
        guard isEditable, let leaves = commandLeaves(), let document = engine.document else {
            return false
        }
        // The menu doesn't read thousands of blocks to say so (⌘A in a large file): the command beeps if none take it.
        return leaves.count > EditorLimits.validatedBlocks || document.canApply(style, to: leaves)
    }

    /// Whether reading leaf `index`'s content, a parse of its source for a block the file holds as written, costs more
    /// than a menu should spend as it opens: it shows or is written past `EditorLimits.validatedLength` (a large file's one paragraph,
    /// or an image embedded as data, which shows little but is all parsed). The menu then says the command would act,
    /// and it beeps if it can't.
    func isTooLongToValidate(_ index: Int) -> Bool {
        guard let leaf = engine.document?.leaves[index] else {
            return false
        }
        switch leaf.body {
        case .source(let range), .moved(let range, prefixedFor: _):
            if range.count > EditorLimits.validatedLength {
                return true
            }
        case .edited:
            break
        }
        return leaf.summary.displayLength > EditorLimits.validatedLength
    }

    /// Insert ▸ and the slash menu: the block `command` makes at the caret's block (an empty paragraph becomes it), the
    /// caret going into it. A link is edited in its card instead, images are chosen in a panel, and a field or tag is
    /// typed in the front matter header.
    func insertBlock(_ command: InsertCommand) {
        if command == .link {
            editLink()
            return
        }
        if command == .image {
            chooseImagesToInsert()
            return
        }
        if command == .footnote {
            insertFootnote()
            return
        }
        if command == .frontMatter || command == .tags {
            beginFrontMatter(command)
            return
        }
        commitMarkedText()
        guard isEditable, let leaves = commandLeaves(), let document = engine.document, document.canInsert(command, at: leaves.upperBound - 1) else {
            NSSound.beep()
            return
        }
        let leafIndex = leaves.upperBound - 1
        var caret: DocumentPosition?
        let committed = engine.commitStructural(touching: leafIndex, named: command.title, diffing: true) {
            reconcile([leafIndex], in: &$0)
            caret = $0.insert(command, at: leafIndex)
        }
        if committed, let caret {
            placeCaret(at: caret)
        }
    }

    func canInsertBlock(_ command: InsertCommand) -> Bool {
        // A marker goes where a link's text can.
        if command == .link || command == .footnote {
            return linkableLeaf() != nil
        }
        if command == .image {
            return canInsertImages
        }
        if command == .frontMatter || command == .tags {
            return canBeginFrontMatter(command)
        }
        guard isEditable, let leaves = commandLeaves(), let document = engine.document else {
            return false
        }
        // A task list reads the block's content, to tell an empty task item it would only repeat.
        if command == .taskList, isTooLongToValidate(leaves.upperBound - 1) {
            return true
        }
        return document.canInsert(command, at: leaves.upperBound - 1)
    }
}
