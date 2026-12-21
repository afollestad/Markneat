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
        let backward = selectionIsBackward()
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
            selectBlocks(BlockSelection(anchor: styled.lowerBound, focus: styled.upperBound - 1))
        } else if styled.count == leaves.count {
            // The same blocks, their text as it was: the selection or caret stays where it was in it.
            let shift = styled.lowerBound - leaves.lowerBound
            let start = DocumentPosition(index: range.start.index + shift, offset: range.start.offset)
            let end = DocumentPosition(index: range.end.index + shift, offset: range.end.offset)
            if start == end {
                placeCaret(at: start)
            } else {
                select(from: start, to: end, backward: backward)
            }
        } else {
            let last = styled.upperBound - 1
            let end = DocumentPosition(index: last, offset: length(ofLeaf: last))
            select(anchor: DocumentPosition(index: styled.lowerBound, offset: 0), focus: end)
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
    /// caret going into it. A field or tag is typed in the front matter header instead, a link in its card, images
    /// are chosen first, and a sketch drawn first.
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
        case .sketch:
            drawSketchToInsert()
            return
        case .footnote:
            insertFootnote()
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
        // A footnote's marker goes where a link's text can.
        case .link, .footnote:
            return linkableLeaf() != nil
        case .image:
            return canInsertImages
        case .sketch:
            return canDrawSketch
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

    /// Insert ▸ Footnote: a marker at the caret, or after the selection, and its note at the document's end, the caret
    /// going into the note, as one undo step. The note first, so the marker names one that's there; each is a commit of
    /// its own, since one over both would show every block between them afresh.
    private func insertFootnote() {
        host.commitMarkedText()
        // A Writing Tools session under way becomes its own step first, not part of this one.
        if isEditable {
            writingTools.personWillEdit()
        }
        guard let leafIndex = linkableLeaf(), let offset = commandRange()?.end.offset, let new = document?.newFootnote(forMarkerIn: leafIndex) else {
            host.beep()
            return
        }
        var caret: DocumentPosition?
        var place = DocumentPosition(index: leafIndex, offset: offset)
        var landed = false
        history.asOneStep {
            let noted = commitStructural(touching: new.index, named: InsertCommand.footnote.title) {
                // The offset is the view's, and the note makes a `[^1]` typed before it a marker, a character.
                reconcile([leafIndex], in: &$0)
                let text = Array(PlainTextProjection.text(of: $0.content(at: leafIndex)).utf16)
                caret = $0.insertFootnoteDefinition(labelled: new.label, at: new.index)
                place = $0.position(of: place, relinkedFrom: text)
            }
            landed = noted && commitStructural(touching: leafIndex, named: InsertCommand.footnote.title, changing: [leafIndex]) {
                $0.insertFootnoteMarker(labelled: new.label, at: place.offset, inLeaf: leafIndex)
            }
        }
        if landed, let caret {
            placeCaret(at: caret)
        }
    }
}

/// The Format and Insert commands source mode takes too (`FormatCommand`), for a host that runs them all through one
/// action rather than a selector each.
extension BlockListEngine {
    package func run(_ command: FormatCommand) {
        switch command {
        case .indent, .outdent: shiftSelectedItems(outward: command == .outdent)
        case .moveUp, .moveDown: moveBlock(down: command == .moveDown)
        case .toggle(let format): formatInline(format)
        case .style(let style): applyBlockStyle(style)
        case .insert(let insert): insertBlock(insert)
        }
    }

    package func canRun(_ command: FormatCommand) -> Bool {
        switch command {
        case .indent, .outdent: canShiftSelectedItems(outward: command == .outdent)
        case .moveUp, .moveDown: canMoveBlock(down: command == .moveDown)
        case .toggle(let format): canFormat(format)
        case .style(let style): canApplyBlockStyle(style)
        case .insert(let insert): canInsertBlock(insert)
        }
    }
}
