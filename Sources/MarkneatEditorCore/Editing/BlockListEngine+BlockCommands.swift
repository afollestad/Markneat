import MarkneatKit

/// Format ▸ Block Style, the list and quote commands, and Insert ▸ over the blocks the caret or selection is in
/// (`BlockStyle`, `InsertCommand`), each an undo step of its own.
extension BlockListEngine {
    /// The leaves the block commands act on: the blocks selected whole, or those of the list's selection, or the
    /// caret's block (`selectedLeaves()`).
    package func commandLeaves() -> Range<Int>? {
        guard let leaves = selectedLeaves(), let document, leaves.upperBound <= document.leaves.count else {
            return nil
        }
        return leaves
    }

    package func applyBlockStyle(_ style: BlockStyle) {
        // A composition lands first, as it may change the blocks the style goes on.
        host.commitMarkedText()
        guard isEditable, let leaves = commandLeaves(), let range = commandRange(), let document,
              document.canApply(style, to: leaves) else {
            host.beep()
            return
        }
        let blocks = blockSelection
        var styled: Range<Int>?
        let name = style.title
        let committed = commitStructural(
            touching: leaves.lowerBound,
            named: name,
            selection: selection,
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
            host.selectBlocks(BlockSelection(anchor: styled.lowerBound, focus: styled.upperBound - 1))
        } else if styled.count == leaves.count {
            // The same blocks, their text as it was: the selection or caret stays where it was in it.
            let shift = styled.lowerBound - leaves.lowerBound
            let start = DocumentPosition(index: range.start.index + shift, offset: range.start.offset)
            let end = DocumentPosition(index: range.end.index + shift, offset: range.end.offset)
            if start == end {
                placeCaret(at: start)
            } else {
                host.select(anchor: start, focus: end)
            }
        } else {
            let last = styled.upperBound - 1
            let end = DocumentPosition(index: last, offset: length(ofLeaf: last))
            host.select(anchor: DocumentPosition(index: styled.lowerBound, offset: 0), focus: end)
        }
    }

    package func canApplyBlockStyle(_ style: BlockStyle) -> Bool {
        guard isEditable, let leaves = commandLeaves(), let document else {
            return false
        }
        // The menu doesn't read thousands of blocks to say so (⌘A in a large file): the command beeps if none take it.
        return leaves.count > EditorLimits.validatedBlocks || document.canApply(style, to: leaves)
    }

    /// Insert ▸: the block `command` makes at the caret's block (an empty paragraph becomes it), the
    /// caret going into it. A field or tag is typed in the front matter header instead, a link in its card, and images
    /// are chosen first.
    package func insertBlock(_ command: InsertCommand) {
        switch command {
        case .frontMatter, .tags:
            beginFrontMatter(command)
            return
        case .link:
            editLink()
            return
        case .image:
            chooseImagesToInsert()
            return
        default:
            break
        }
        host.commitMarkedText()
        guard isEditable, let leaves = commandLeaves(), let document, document.canInsert(command, at: leaves.upperBound - 1) else {
            host.beep()
            return
        }
        let leafIndex = leaves.upperBound - 1
        var caret: DocumentPosition?
        let committed = commitStructural(touching: leafIndex, named: command.title, diffing: true) {
            reconcile([leafIndex], in: &$0)
            caret = $0.insert(command, at: leafIndex)
        }
        if committed, let caret {
            placeCaret(at: caret)
        }
    }

    package func canInsertBlock(_ command: InsertCommand) -> Bool {
        switch command {
        case .frontMatter, .tags:
            return canBeginFrontMatter(command)
        case .link:
            return linkableLeaf() != nil
        case .image:
            return canInsertImages
        default:
            break
        }
        guard isEditable, let leaves = commandLeaves(), let document else {
            return false
        }
        // A task list reads the block's content, to tell an empty task item it would only repeat.
        if command == .taskList, isTooLongToValidate(leaves.upperBound - 1) {
            return true
        }
        return document.canInsert(command, at: leaves.upperBound - 1)
    }
}
