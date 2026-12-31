import MarkneatKit

/// The keys a block hands the list (the view's own key handling): the ones that cross its edges, as model edits, and
/// caret movement into the blocks around it. Any other key, or one that stays inside the block, stays with the block.
extension BlockListEngine {
    /// Handles `command` for `view`, returning whether it did. Vertical moves keep the caret's horizontal place
    /// (`stickyX`) from one block to the next; anything else lets it go.
    package func perform(_ command: EditorCommand, in view: any BlockTextHosting) -> Bool {
        stickyX = Self.keepsStickyX(command) ? stickyX : nil
        // A composition still marked in another block (its view no longer has the keyboard) lands first, rather than
        // reaching the model raw through a split or merge that reads that block's text.
        host.commitMarkedText()
        if performSlashMenuKey(command) {
            return true
        }
        // Whether the list or the block then takes it.
        if command.movesCaret {
            history.breakTypingRun()
        }
        guard let document = document, let item = item(of: view) else {
            return false
        }
        if case .extend(let move) = command {
            return extendSelection(move, in: view, item: item)
        }
        return perform(command, in: view, item: item, of: document)
    }

    /// `perform(_:in:)` for a key that isn't a Shift-move, in `view`, `document`'s item `item`.
    private func perform(_ command: EditorCommand, in view: any BlockTextHosting, item: Int, of document: MarkdownDocument) -> Bool {
        let leafIndex = index.leaf(ofItem: item)
        let kind = document.leaves[leafIndex].kind
        let selection = view.textSelection
        let caret = modelOffset(selection.location, in: view)
        // A Return taken back first, then a table's keys: a table in a list item takes Tab and Return for its cells.
        if (selection.length == 0 && takeBackPushDown(command, at: leafIndex, caret: caret, in: view))
            || performTableKey(command, in: view, leafIndex: leafIndex)
            || performListKey(command, leafIndex: leafIndex, selection: selection, caret: caret)
            || crossSegmentEdge(command, in: view, selection: selection) {
            return true
        }
        switch command {
        case .newline, .newlineIgnoringFieldEditor:
            return pressedReturn(in: leafIndex, kind: kind, selection: selection, caret: caret, view: view)
        case .deleteBackward where selection.length == 0 && caret == 0:
            mergeBackward(leafIndex)
        case .deleteForward where selection.length == 0 && caret == endOffset(of: view):
            mergeForward(leafIndex)
        case .tab where BlockListEngine.isInline(kind) && caret == 0:
            // A tab at a paragraph's start would make it code; lists and tables take Tab for themselves.
            break
        case .moveUp where isOnFirstLine(view):
            moveVertically(from: item, in: view, upward: true)
        case .moveDown where isOnLastLine(view):
            moveVertically(from: item, in: view, upward: false)
        case .moveLeft where selection.length == 0 && caret == 0:
            moveHorizontally(from: item, backward: true)
        case .moveRight where selection.length == 0 && caret == endOffset(of: view):
            moveHorizontally(from: item, backward: false)
        case .moveToDocumentStart:
            moveToDocumentEdge(end: false)
        case .moveToDocumentEnd:
            moveToDocumentEdge(end: true)
        case .pageDown:
            host.scrollPage(down: true)
        case .pageUp:
            host.scrollPage(down: false)
        default:
            return false
        }
        return true
    }

    /// Return in a paragraph or heading: a fence or rule typed as its text becomes that block (`ReturnShortcut`), and
    /// anything else splits it. Code and the other text blocks take Return as a line of their own (returns false),
    /// except after front matter's closing line, which nothing more of it can follow: there it starts the paragraph
    /// after it. At the very start of an HTML or raw block, where the file would read a blank line as the gap before it,
    /// Return pushes the block down; front matter, which nothing can go before, refuses it.
    private func pressedReturn(in leafIndex: Int, kind: LeafKind, selection: NSRange, caret: Int, view: any BlockTextHosting) -> Bool {
        guard BlockListEngine.isInline(kind) else {
            if caret == 0, selection.length == 0, Self.holdsNoLeadingBlankLine(kind) {
                if kind == .frontMatter {
                    host.beep()
                } else {
                    split(leafIndex, replacing: selection, in: view)
                }
                return true
            }
            guard kind == .frontMatter, caret == endOffset(of: view), Self.endsOnCloser(view.string) else {
                return false
            }
            leaveBlock(at: leafIndex)
            return true
        }
        if selection.length == 0, applyReturnShortcut(at: leafIndex, caret: caret) {
            return true
        }
        split(leafIndex, replacing: selection, in: view)
        return true
    }

    /// Backspace at the start of the block Return just pushed down, or Delete in the empty block it left above, takes the
    /// Return back whole (`blockPushedDownByLastSplit`), whatever the block: an HTML or raw block, of the other sort,
    /// would only see the empty block go, not its separator come back. Returns whether it did.
    private func takeBackPushDown(_ command: EditorCommand, at leafIndex: Int, caret: Int, in view: any BlockTextHosting) -> Bool {
        guard let document = document, let pushed = document.blockPushedDownByLastSplit else {
            return false
        }
        switch command {
        case .deleteBackward where caret == 0 && leafIndex == pushed:
            break
        case .deleteForward where caret == endOffset(of: view) && leafIndex == pushed - 1:
            break
        default:
            return false
        }
        var joined: DocumentPosition?
        // Only where the edit landed and still shows: `joined` is a place in its document.
        let landed = commitStructural(touching: pushed - 1) { document in
            reconcile([leafIndex], in: &document)
            joined = document.mergeWithPrevious(at: pushed)
        }
        if landed, let joined {
            placeCaret(at: joined)
        }
        return true
    }

    /// Whether a block of `kind` can't start with a blank line, which the file would read as the gap before it. Code
    /// can: a fence holds it, and indented code with one is written fenced.
    private static func holdsNoLeadingBlankLine(_ kind: LeafKind) -> Bool {
        switch kind {
        case .htmlBlock, .raw, .frontMatter:
            true
        default:
            false
        }
    }

    /// Whether front matter's text ends on a closing `---` or `...` line, as `FrontMatterScanner` reads one.
    private static func endsOnCloser(_ text: String) -> Bool {
        guard let lastBreak = text.lastIndex(of: "\n") else {
            return false
        }
        var line = text[text.index(after: lastBreak)...]
        while let last = line.last, last == " " || last == "\t" {
            line.removeLast()
        }
        return line == "---" || line == "..."
    }

    /// The end of `view`'s block as a model offset: the end of its text as the view shows it, where an empty block's
    /// placeholder isn't text; `nil` where the view shows a segment that another follows.
    private func endOffset(of view: any BlockTextHosting) -> Int? {
        let length = (view.string as NSString).length
        return segmentEdge(of: view, forward: true, at: length) == nil ? modelOffset(length, in: view) : nil
    }

    /// Whether `command` keeps `stickyX`: a vertical move.
    private static func keepsStickyX(_ command: EditorCommand) -> Bool {
        switch command {
        case .moveUp, .moveDown, .extend(.line), .extend(.page):
            true
        default:
            false
        }
    }

    // MARK: - Structural edits

    /// Return: the block splits at the caret (`DocumentEdit.split`), and the caret starts the new one. Selected text goes
    /// first, in the same step, as typing over it would; a hard break right before the caret becomes the split.
    private func split(_ leafIndex: Int, replacing selection: NSRange, in view: any BlockTextHosting) {
        let start = modelOffset(selection.location, in: view)
        let end = modelOffset(NSMaxRange(selection), in: view)
        var created: Int?
        let place = listPlace(ofLeaf: leafIndex)
        let landed = commitStructural(touching: leafIndex) { document in
            // The offsets are the view's.
            reconcile([leafIndex], in: &document)
            if end > start {
                document.delete(from: DocumentPosition(index: leafIndex, offset: start), to: DocumentPosition(index: leafIndex, offset: end))
            }
            created = document.split(at: DocumentPosition(index: leafIndex, offset: start), replacingBreak: true)
        }
        if landed, let created {
            placeCaret(at: DocumentPosition(index: created, offset: 0))
            // A new item.
            announceListChange(from: place, at: created)
        }
    }

    /// Backspace at a block's start: it joins the block before (`mergeWithPrevious`), or takes its place when that's
    /// a divider. A table row before it stays; the caret moves to the block before instead. So does a block of the other
    /// sort, text into inline or the reverse, which a join would keep only the display text of (a link's address, an
    /// image's Markdown gone), unless it's empty, when it simply goes, and a rendered block, whose source nobody sees. Where
    /// no join can be made, an empty block Backspace is pressed in goes too (as one made by a click below a trailing
    /// table), the caret going back before it, or on to the block after; with neither, it stays (`emptyBlockStays`).
    private func mergeBackward(_ leafIndex: Int) {
        // A table row's cells join nothing: the row would lose them.
        guard let document = document, leafIndex > 0, !BlockListEngine.isTableRow(document.leaves[leafIndex].kind) else {
            return
        }
        let previous = document.leaves[leafIndex - 1]
        let otherSort = (BlockListEngine.isInline(previous.kind) != BlockListEngine.isInline(document.leaves[leafIndex].kind)
            || showsRendered(previous))
            && previous.kind != .thematicBreak
        if otherSort, !BlockListEngine.isTableRow(previous.kind), document.content(at: leafIndex - 1).length == 0 {
            if commitStructural(touching: leafIndex - 1, { $0.delete((leafIndex - 1)..<leafIndex) }) {
                placeCaret(at: DocumentPosition(index: leafIndex - 1, offset: 0))
            }
            return
        }
        guard !otherSort, !BlockListEngine.isTableRow(previous.kind) else {
            let item = index.firstItem(ofLeaf: leafIndex)
            guard document.content(at: leafIndex).length == 0 else {
                moveHorizontally(from: item, backward: true)
                return
            }
            // Found first, by leaf, with the caret still here for undo to put back; shown only once the edit lands
            // (`BlockListEngine.placeCaret` shows HTML's source). With none before, the caret goes to the start of the
            // block after (one index nearer once this block goes), and with neither, the block stays, as the only place
            // the caret can be.
            let target: DocumentPosition
            if let before = caretLeaf(from: leafIndex, step: -1) {
                target = DocumentPosition(index: before, offset: Int.max)
            } else if let after = caretLeaf(from: leafIndex, step: 1) {
                target = DocumentPosition(index: after - 1, offset: 0)
            } else {
                emptyBlockStays(leafIndex)
                return
            }
            if commitStructural(touching: leafIndex, { $0.deleteBlocks(leafIndex..<(leafIndex + 1)) }) {
                placeCaret(at: target)
            }
            return
        }
        var joined: DocumentPosition?
        // Taking a split back puts back the block Return was pressed in, which may stand above the one before.
        let start = min(leafIndex - 1, document.splitPress(undoneByJoiningAt: leafIndex) ?? leafIndex)
        let landed = commitStructural(touching: start) { document in
            reconcile([leafIndex - 1, leafIndex], in: &document)
            joined = document.mergeWithPrevious(at: leafIndex)
        }
        if landed, let joined {
            placeCaret(nearest: joined, backward: true)
        }
    }

    /// Backspace in the empty block at `leafIndex`, the only one that takes the caret: a heading or code block becomes a
    /// paragraph, as typing `## ` and Return there might have made one, and as Format ▸ Paragraph makes one (an empty one
    /// between two items of a list writes nothing, so they're one list again); a paragraph stays.
    private func emptyBlockStays(_ leafIndex: Int) {
        switch document?.leaves[leafIndex].kind {
        case .heading, .code:
            if commitStructural(touching: leafIndex, { $0.apply(.paragraph, to: leafIndex..<(leafIndex + 1)) }) {
                placeCaret(at: DocumentPosition(index: leafIndex, offset: 0))
            }
        default:
            host.beep()
        }
    }

    /// Delete at a block's end: the block after joins this one, unless it's a table row, of the other sort (text and
    /// inline), which a join would keep only the display text of, or a rendered block, whose source nobody sees; an empty
    /// one of the other sort simply goes. An empty block before a divider goes (`mergeWithPrevious`),
    /// the caret going to the end of the block before, where Return made it.
    private func mergeForward(_ leafIndex: Int) {
        guard let document = document, leafIndex + 1 < document.leaves.count else {
            return
        }
        let next = document.leaves[leafIndex + 1]
        guard !BlockListEngine.isTableRow(document.leaves[leafIndex].kind), !BlockListEngine.isTableRow(next.kind) else {
            return
        }
        if BlockListEngine.isInline(next.kind) != BlockListEngine.isInline(document.leaves[leafIndex].kind) || showsRendered(next),
           next.kind != .thematicBreak {
            if document.content(at: leafIndex + 1).length == 0 {
                let caret = caretPosition()
                if commitStructural(touching: leafIndex + 1, { $0.deleteBlocks((leafIndex + 1)..<(leafIndex + 2)) }), let caret {
                    placeCaret(at: caret)
                }
            }
            return
        }
        var joined: DocumentPosition?
        // Taking a split back puts back the block Return was pressed in, before this one.
        let start = min(leafIndex, document.splitPress(undoneByJoiningAt: leafIndex + 1) ?? leafIndex)
        let landed = commitStructural(touching: start) { document in
            reconcile([leafIndex, leafIndex + 1], in: &document)
            joined = document.mergeWithPrevious(at: leafIndex + 1)
        }
        if landed, let joined {
            placeCaret(nearest: joined, backward: true)
        }
    }

    // MARK: - Moving between blocks

    /// ↑ on a block's first line or ↓ on its last: the caret goes to the nearest block that takes typing, on its last
    /// or first line, as near the same horizontal place as that line allows. Past the document's ends it goes to the
    /// start or end of the block it's in, as in a text view.
    private func moveVertically(from item: Int, in view: any BlockTextHosting, upward: Bool) {
        let caretX = stickyX ?? caretX(in: view, at: view.textSelection.location)
        stickyX = caretX
        guard let target = editableItem(from: item, step: upward ? -1 : 1), let targetView = mounted[target]?.view else {
            // ↓ on the last line of the last block, when it's code (or other text that isn't a paragraph), goes on to a
            // paragraph made after it.
            let leafIndex = index.leaf(ofItem: item)
            if !upward, isEditable, let document = document, leafIndex == document.leaves.count - 1,
               !BlockListEngine.isInline(document.leaves[leafIndex].kind) {
                leaveBlock(at: leafIndex)
                return
            }
            let end = (view.string as NSString).length
            view.selectText(NSRange(location: upward ? 0 : end, length: 0))
            return
        }
        let point = targetView.viewPoint(fromCanvas: CGPoint(x: caretX, y: 0))
        var line = upward ? lastLineRect(in: targetView) : firstLineRect(in: targetView)
        // In a table row, the lines of the cell below or above the caret.
        if targetView.tableLook != nil, let lines = targetView.cellLines(targetView.column(atX: point.x)) {
            line = upward ? lines.last : lines.first
        }
        let offset = targetView.insertionIndex(at: CGPoint(x: point.x, y: line.midY))
        host.giveKeyboard(to: targetView)
        let location = min(offset, (targetView.string as NSString).length)
        let upstream = Self.isUpstream(location, aimedAtY: line.midY, in: targetView)
        targetView.selectText(NSRange(location: location, length: 0), upstream: upstream)
        targetView.scrollListToShow(targetView.textSelection)
    }

    /// ⌘↑ or ⌘↓: the caret goes to the start of the first block that takes typing, or the end of the last, and the view
    /// to the document's start or end, past any block that doesn't.
    package func moveToDocumentEdge(end: Bool) {
        guard let document = document else {
            return
        }
        let step = end ? -1 : 1
        var leafIndex = end ? document.leaves.count - 1 : 0
        while leafIndex >= 0, leafIndex < document.leaves.count {
            if takesCaret(leafIndex) {
                placeCaret(at: DocumentPosition(index: leafIndex, offset: end ? Int.max : 0))
                break
            }
            leafIndex += step
        }
        host.scrollToDocumentEdge(end: end)
    }

    /// ← at a block's start or → at its end: the caret goes to the end of the block before or the start of the one
    /// after.
    private func moveHorizontally(from item: Int, backward: Bool) {
        guard let target = editableItem(from: item, step: backward ? -1 : 1) else {
            return
        }
        // The end as the block shows it (`BlockListEngine.placeCaret` clamps to its text), which a save may have read back shorter.
        placeCaret(at: DocumentPosition(index: index.leaf(ofItem: target), offset: backward ? Int.max : 0))
    }

    /// The item past `item` in the direction of `step` that takes typing, mounted and scrolled into view: the next
    /// segment of `item`'s block, or else the near end of the nearest leaf that takes typing.
    private func editableItem(from item: Int, step: Int) -> Int? {
        let leafIndex = index.leaf(ofItem: item)
        let candidate: Int
        if item + step >= 0, item + step < index.count, index.leaf(ofItem: item + step) == leafIndex {
            candidate = item + step
            // Mounted beside the caret's, the next segment shows its line once the caret's there (`revealForCaret`).
            if mounted[candidate] != nil {
                return candidate
            }
        } else {
            guard let target = caretLeaf(from: leafIndex, step: step) else {
                return nil
            }
            // A rendered block shows its source to take the caret.
            revealSource(ofLeaf: target)
            let next = target + 1 < index.leafCount ? index.firstItem(ofLeaf: target + 1) : index.count
            candidate = step < 0 ? next - 1 : index.firstItem(ofLeaf: target)
        }
        reveal(candidate)
        return mounted[candidate] == nil ? nil : candidate
    }
}
