import AppKit
import MarkneatEditorCore
import MarkneatKit

/// The keys a block hands the list (`TextBlockView.doCommand(by:)`): the ones that cross its edges, as model edits, and
/// caret movement into the blocks around it. Any other key, or one that stays inside the block, stays with the block.
extension BlockListView {
    /// Handles `selector` for `view`, returning whether it did. Vertical moves keep the caret's horizontal place
    /// (`stickyX`) from one block to the next; anything else lets it go.
    func perform(_ selector: Selector, in view: TextBlockView) -> Bool {
        engine.stickyX = Self.verticalMoves.contains(selector) ? engine.stickyX : nil
        // A composition still marked in another block (its view no longer has the keyboard) lands first, rather than
        // reaching the model raw through a split or merge that reads that block's text.
        commitMarkedText()
        if performSlashMenuKey(selector) {
            return true
        }
        guard let document = engine.document, let item = engine.item(of: view) else {
            return false
        }
        if let move = Self.selectionMove(for: selector) {
            return extendSelection(move, in: view, item: item)
        }
        let leafIndex = engine.index.leaf(ofItem: item)
        let kind = document.leaves[leafIndex].kind
        let selection = view.selectedRange()
        let caret = BlockListEngine.modelOffset(selection.location, in: view)
        // A Return taken back first, then a table's keys: a table in a list item takes Tab and Return for its cells.
        if (selection.length == 0 && takeBackPushDown(selector, at: leafIndex, caret: caret, in: view))
            || performTableKey(selector, in: view, leafIndex: leafIndex)
            || performListKey(selector, leafIndex: leafIndex, selection: selection, caret: caret) {
            return true
        }
        switch selector {
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)),
             #selector(NSResponder.insertParagraphSeparator(_:)):
            return pressedReturn(in: leafIndex, kind: kind, selection: selection, caret: caret, view: view)
        case #selector(NSResponder.deleteBackward(_:)) where selection.length == 0 && caret == 0:
            mergeBackward(leafIndex)
        case #selector(NSResponder.deleteForward(_:)) where selection.length == 0 && caret == Self.endOffset(of: view):
            mergeForward(leafIndex)
        case #selector(NSResponder.insertTab(_:)) where BlockListEngine.isInline(kind) && caret == 0:
            // A tab at a paragraph's start would make it code; lists and tables take Tab for themselves.
            break
        case #selector(NSResponder.moveUp(_:)) where isOnFirstLine(view):
            moveVertically(from: item, in: view, upward: true)
        case #selector(NSResponder.moveDown(_:)) where isOnLastLine(view):
            moveVertically(from: item, in: view, upward: false)
        case #selector(NSResponder.moveLeft(_:)) where selection.length == 0 && caret == 0:
            moveHorizontally(from: item, backward: true)
        case #selector(NSResponder.moveRight(_:)) where selection.length == 0 && caret == Self.endOffset(of: view):
            moveHorizontally(from: item, backward: false)
        case #selector(NSResponder.moveToBeginningOfDocument(_:)):
            moveToDocumentEdge(end: false)
        case #selector(NSResponder.moveToEndOfDocument(_:)):
            moveToDocumentEdge(end: true)
        case #selector(NSResponder.scrollPageDown(_:)), #selector(NSResponder.pageDown(_:)):
            canvas.scrollPageDown(nil)
        case #selector(NSResponder.scrollPageUp(_:)), #selector(NSResponder.pageUp(_:)):
            canvas.scrollPageUp(nil)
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
    private func pressedReturn(in leafIndex: Int, kind: LeafKind, selection: NSRange, caret: Int, view: TextBlockView) -> Bool {
        guard BlockListEngine.isInline(kind) else {
            if selection.location == 0, selection.length == 0, Self.holdsNoLeadingBlankLine(kind) {
                if kind == .frontMatter {
                    NSSound.beep()
                } else {
                    split(leafIndex, replacing: selection, in: view)
                }
                return true
            }
            guard kind == .frontMatter, caret == Self.endOffset(of: view), Self.endsOnCloser(view.string),
                  let id = engine.document?.leaves[leafIndex].id, engine.segmented[id] == nil else {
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
    /// Return back whole (`blockPushedDownByLastSplit`), whatever the block: a list key would take the pushed-down item's
    /// marker away, joining it into the empty item as a second block, and an HTML or raw block, of the other sort, would
    /// only see the empty block go, not its separator come back. Returns whether it did.
    private func takeBackPushDown(_ selector: Selector, at leafIndex: Int, caret: Int, in view: TextBlockView) -> Bool {
        guard let document = engine.document, let pushed = document.blockPushedDownByLastSplit else {
            return false
        }
        switch selector {
        case #selector(NSResponder.deleteBackward(_:)) where caret == 0 && leafIndex == pushed:
            break
        case #selector(NSResponder.deleteForward(_:)) where caret == Self.endOffset(of: view) && leafIndex == pushed - 1:
            break
        default:
            return false
        }
        var joined: DocumentPosition?
        // Only where the edit landed and still shows: `joined` is a place in its document.
        let landed = engine.commitStructural(touching: pushed - 1) { document in
            engine.reconcile([leafIndex], in: &document)
            joined = document.mergeWithPrevious(at: pushed)
        }
        if landed, let joined {
            engine.placeCaret(at: joined)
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

    /// The end of `view`'s text as a model offset: the end as the view shows it, where an empty block's placeholder
    /// isn't text.
    private static func endOffset(of view: TextBlockView) -> Int {
        BlockListEngine.modelOffset((view.string as NSString).length, in: view)
    }

    /// The moves that keep `stickyX`.
    private static let verticalMoves: Set<Selector> = [
        #selector(NSResponder.moveUp(_:)), #selector(NSResponder.moveDown(_:)),
        #selector(NSResponder.moveUpAndModifySelection(_:)), #selector(NSResponder.moveDownAndModifySelection(_:)),
        #selector(NSResponder.pageUpAndModifySelection(_:)), #selector(NSResponder.pageDownAndModifySelection(_:))
    ]

    // MARK: - Structural edits

    /// Return: the block splits at the caret (`DocumentEdit.split`), and the caret starts the new one. Selected text goes
    /// first, in the same step, as typing over it would; a hard break right before the caret becomes the split.
    private func split(_ leafIndex: Int, replacing selection: NSRange, in view: TextBlockView) {
        let start = BlockListEngine.modelOffset(selection.location, in: view)
        let end = BlockListEngine.modelOffset(NSMaxRange(selection), in: view)
        var created: Int?
        let place = listPlace(ofLeaf: leafIndex)
        let landed = engine.commitStructural(touching: leafIndex) { document in
            // The offsets are the view's.
            engine.reconcile([leafIndex], in: &document)
            if end > start {
                document.delete(from: DocumentPosition(index: leafIndex, offset: start), to: DocumentPosition(index: leafIndex, offset: end))
            }
            created = document.split(at: DocumentPosition(index: leafIndex, offset: start), replacingBreak: true)
        }
        if landed, let created {
            engine.placeCaret(at: DocumentPosition(index: created, offset: 0))
            // A new item.
            announceListChange(from: place, at: created)
        }
    }

    /// Backspace at a block's start: it joins the block before (`mergeWithPrevious`), or takes its place when that's
    /// a divider. A table row before it stays, and so does a block too large to show whole (`segmented`), which
    /// joined would be laid out at once; the caret moves to the block before instead. So does a block of the other
    /// sort, text into inline or the reverse, which a join would keep only the display text of (a link's address, an
    /// image's Markdown gone), unless it's empty, when it simply goes, and a rendered block, whose source nobody sees. Where
    /// no join can be made, an empty block Backspace is pressed in goes too (as one made by a click below a trailing
    /// table), the caret going back before it, or on to the block after where it would cross a block too large to show
    /// whole; with neither, it stays (`emptyBlockStays`).
    private func mergeBackward(_ leafIndex: Int) {
        // A table row's cells join nothing: the row would lose them.
        guard let document = engine.document, leafIndex > 0, !BlockListEngine.isTableRow(document.leaves[leafIndex].kind) else {
            return
        }
        let previous = document.leaves[leafIndex - 1]
        let otherSort = (BlockListEngine.isInline(previous.kind) != BlockListEngine.isInline(document.leaves[leafIndex].kind)
            || engine.showsRendered(previous))
            && previous.kind != .thematicBreak
        if otherSort, !BlockListEngine.isTableRow(previous.kind), engine.segmented[previous.id] == nil,
           document.content(at: leafIndex - 1).length == 0 {
            if engine.commitStructural(touching: leafIndex - 1, { $0.delete((leafIndex - 1)..<leafIndex) }) {
                engine.placeCaret(at: DocumentPosition(index: leafIndex - 1, offset: 0))
            }
            return
        }
        guard !otherSort, !BlockListEngine.isTableRow(previous.kind), engine.segmented[previous.id] == nil else {
            let item = engine.index.firstItem(ofLeaf: leafIndex)
            guard document.content(at: leafIndex).length == 0 else {
                moveHorizontally(from: item, backward: true)
                return
            }
            // Found first, by leaf, with the caret still here for undo to put back; shown only once the edit lands
            // (`BlockListEngine.placeCaret` shows HTML's source). Never across a block too large to show whole, which would take the view
            // thousands of points away: past one before, the caret goes to the start of the block after (one index
            // nearer once this block goes), and with neither, the block stays, as the only place the caret can be.
            let target: DocumentPosition
            if let before = engine.caretLeaf(from: leafIndex, step: -1, crossingHuge: false) {
                target = DocumentPosition(index: before, offset: Int.max)
            } else if let after = engine.caretLeaf(from: leafIndex, step: 1, crossingHuge: false) {
                target = DocumentPosition(index: after - 1, offset: 0)
            } else {
                emptyBlockStays(leafIndex)
                return
            }
            if engine.commitStructural(touching: leafIndex, { $0.delete(leafIndex..<(leafIndex + 1)) }) {
                engine.placeCaret(at: target)
            }
            return
        }
        var joined: DocumentPosition?
        // Taking a split back puts back the block Return was pressed in, which may stand above the one before.
        let start = min(leafIndex - 1, document.splitPress(undoneByJoiningAt: leafIndex) ?? leafIndex)
        let landed = engine.commitStructural(touching: start) { document in
            engine.reconcile([leafIndex - 1, leafIndex], in: &document)
            joined = document.mergeWithPrevious(at: leafIndex)
        }
        if landed, let joined {
            engine.placeCaret(at: joined)
        }
    }

    /// Backspace in the empty block at `leafIndex`, the only one the caret can be in this side of a block too large to show
    /// whole: a heading or code block becomes a paragraph, as typing `## ` and Return there might have made one, and
    /// as Format ▸ Paragraph makes one (an empty one between two items of a list writes nothing, so they're one list
    /// again); a paragraph stays.
    private func emptyBlockStays(_ leafIndex: Int) {
        switch engine.document?.leaves[leafIndex].kind {
        case .heading, .code:
            if engine.commitStructural(touching: leafIndex, { $0.apply(.paragraph, to: leafIndex..<(leafIndex + 1)) }) {
                engine.placeCaret(at: DocumentPosition(index: leafIndex, offset: 0))
            }
        default:
            NSSound.beep()
        }
    }

    /// Delete at a block's end: the block after joins this one, unless it's a table row, too large to show whole, of the
    /// other sort (text and inline), which a join would keep only the display text of, or a rendered block, whose source
    /// nobody sees; an empty one of the other sort simply goes. An empty block before a divider goes (`mergeWithPrevious`),
    /// the caret going to the end of the block before, where Return made it.
    private func mergeForward(_ leafIndex: Int) {
        guard let document = engine.document, leafIndex + 1 < document.leaves.count else {
            return
        }
        let next = document.leaves[leafIndex + 1]
        guard !BlockListEngine.isTableRow(document.leaves[leafIndex].kind), !BlockListEngine.isTableRow(next.kind),
              engine.segmented[next.id] == nil else {
            return
        }
        if BlockListEngine.isInline(next.kind) != BlockListEngine.isInline(document.leaves[leafIndex].kind) || engine.showsRendered(next),
           next.kind != .thematicBreak {
            if document.content(at: leafIndex + 1).length == 0 {
                let caret = engine.caretPosition()
                if engine.commitStructural(touching: leafIndex + 1, { $0.delete((leafIndex + 1)..<(leafIndex + 2)) }), let caret {
                    engine.placeCaret(at: caret)
                }
            }
            return
        }
        var joined: DocumentPosition?
        // Taking a split back puts back the block Return was pressed in, before this one.
        let start = min(leafIndex, document.splitPress(undoneByJoiningAt: leafIndex + 1) ?? leafIndex)
        let landed = engine.commitStructural(touching: start) { document in
            engine.reconcile([leafIndex, leafIndex + 1], in: &document)
            joined = document.mergeWithPrevious(at: leafIndex + 1)
        }
        if landed, let joined {
            engine.placeCaret(nearest: joined, backward: true)
        }
    }

    // MARK: - Moving between blocks

    /// ↑ on a block's first line or ↓ on its last: the caret goes to the nearest block that takes typing, on its last
    /// or first line, as near the same horizontal place as that line allows. Past the document's ends it goes to the
    /// start or end of the block it's in, as in a text view.
    private func moveVertically(from item: Int, in view: TextBlockView, upward: Bool) {
        let caretX = engine.stickyX ?? caretX(in: view, at: view.selectedRange().location)
        engine.stickyX = caretX
        guard let target = editableItem(from: item, step: upward ? -1 : 1), let targetView = engine.mounted[target]?.view.textBlock else {
            // ↓ on the last line of the last block, when it's code (or other text that isn't a paragraph), goes on to a
            // paragraph made after it.
            let leafIndex = engine.index.leaf(ofItem: item)
            if !upward, isEditable, let document = engine.document, leafIndex == document.leaves.count - 1,
               !BlockListEngine.isInline(document.leaves[leafIndex].kind) {
                leaveBlock(at: leafIndex)
                return
            }
            let end = (view.string as NSString).length
            view.setSelectedRange(NSRange(location: upward ? 0 : end, length: 0))
            return
        }
        engine.history.breakTypingRun()
        let point = targetView.convert(NSPoint(x: caretX, y: 0), from: canvas)
        var line = upward ? lastLineRect(in: targetView) : firstLineRect(in: targetView)
        // In a table row, the lines of the cell below or above the caret.
        if targetView.tableLook != nil, let lines = targetView.cellLines(targetView.column(atX: point.x)) {
            line = upward ? lines.last : lines.first
        }
        let offset = targetView.characterIndexForInsertion(at: NSPoint(x: point.x, y: line.midY))
        window?.makeFirstResponder(targetView)
        let location = min(offset, (targetView.string as NSString).length)
        let affinity = Self.affinity(of: location, aimedAtY: line.midY, in: targetView)
        targetView.setSelectedRange(NSRange(location: location, length: 0), affinity: affinity, stillSelecting: false)
        targetView.scrollRangeToVisible(targetView.selectedRange())
    }

    /// ⌘↑ or ⌘↓: the caret goes to the start of the first block that takes typing, or the end of the last, and the view
    /// to the document's start or end, past any block that doesn't.
    func moveToDocumentEdge(end: Bool) {
        guard let document = engine.document else {
            return
        }
        let step = end ? -1 : 1
        var leafIndex = end ? document.leaves.count - 1 : 0
        while leafIndex >= 0, leafIndex < document.leaves.count {
            if engine.takesCaret(leafIndex) {
                engine.placeCaret(at: DocumentPosition(index: leafIndex, offset: end ? Int.max : 0))
                break
            }
            leafIndex += step
        }
        if end {
            canvas.scrollToEndOfDocument(nil)
        } else {
            canvas.scrollToBeginningOfDocument(nil)
        }
    }

    /// ← at a block's start or → at its end: the caret goes to the end of the block before or the start of the one
    /// after.
    private func moveHorizontally(from item: Int, backward: Bool) {
        guard let target = editableItem(from: item, step: backward ? -1 : 1) else {
            return
        }
        engine.history.breakTypingRun()
        // The end as the block shows it (`BlockListEngine.placeCaret` clamps to its text), which a save may have read back shorter.
        engine.placeCaret(at: DocumentPosition(index: engine.index.leaf(ofItem: target), offset: backward ? Int.max : 0))
    }

    /// The item of the nearest leaf past `item`'s in the direction of `step` that takes typing, mounted and scrolled
    /// into view. It steps by leaf, so a segmented block's items are passed over at once.
    private func editableItem(from item: Int, step: Int) -> Int? {
        guard let leafIndex = engine.caretLeaf(from: engine.index.leaf(ofItem: item), step: step) else {
            return nil
        }
        // A rendered block shows its source to take the caret.
        engine.revealSource(ofLeaf: leafIndex)
        let candidate = engine.index.firstItem(ofLeaf: leafIndex)
        engine.reveal(candidate)
        return engine.mounted[candidate] == nil ? nil : candidate
    }

    /// The caret's rect in the canvas, or where it would be at `location`.
    func caretRect(in view: TextBlockView, at location: Int? = nil) -> NSRect {
        guard let layoutManager = view.layoutManager, let container = view.textContainer else {
            return .zero
        }
        let location = location ?? view.selectedRange().location
        let glyphs = layoutManager.numberOfGlyphs
        var rect: NSRect
        if glyphs == 0 {
            rect = layoutManager.extraLineFragmentRect
        } else if location >= (view.string as NSString).length, !layoutManager.extraLineFragmentRect.isEmpty {
            // After a final line break, on the blank line below it.
            rect = layoutManager.extraLineFragmentRect
            rect.size.width = 0
        } else if location >= (view.string as NSString).length {
            rect = layoutManager.boundingRect(forGlyphRange: NSRange(location: glyphs - 1, length: 1), in: container)
            rect.origin.x = rect.maxX
        } else {
            let glyph = layoutManager.glyphIndexForCharacter(at: location)
            rect = layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
        }
        rect.origin.x += view.textContainerOrigin.x
        rect.origin.y += view.textContainerOrigin.y
        return canvas.convert(rect, from: view)
    }

    /// Whether the caret, or the moving end of `view`'s own selection, is on the block's first line: by default the
    /// selection's start. On a table row, the first or last line of the caret's cell.
    func isOnFirstLine(_ view: TextBlockView, at location: Int? = nil) -> Bool {
        let location = lineLocation(location ?? view.selectedRange().location, in: view)
        let first = view.cell(at: location).flatMap { view.cellLines($0.column)?.first } ?? firstLineRect(in: view)
        return lineRect(at: location, in: view).minY <= first.minY + 0.5
    }

    func isOnLastLine(_ view: TextBlockView, at location: Int? = nil) -> Bool {
        let location = lineLocation(location ?? view.selectedRange().location, in: view)
        let last = view.cell(at: location).flatMap { view.cellLines($0.column)?.last } ?? lastLineRect(in: view)
        return lineRect(at: location, in: view).minY >= last.minY - 0.5
    }

    /// The caret's horizontal place in the canvas, where it is at `location` in `view`: at the end of a wrapped line
    /// when it shows there (`showsAtWrapEnd`).
    func caretX(in view: TextBlockView, at location: Int) -> CGFloat {
        showsAtWrapEnd(location, in: view) ? caretRect(in: view, at: location - 1).maxX : caretRect(in: view, at: location).minX
    }

    /// `location`, as far as its line goes: the character before it where it shows at the end of a wrapped line.
    func lineLocation(_ location: Int, in view: TextBlockView) -> Int {
        showsAtWrapEnd(location, in: view) ? location - 1 : location
    }

    /// Whether `location`, where `view`'s caret is or a selection it extended forward ends, shows at the end of a line
    /// that wraps rather than at the start of the next, the same place in its text: AppKit puts it there with upstream
    /// affinity (⌘→ or ⇧⌘→ on a wrapped line), and ↑ and ↓ go from the line it shows on. Any other location, such as a
    /// selection's end the list holds (the view then has no keyboard), is on the line after.
    private func showsAtWrapEnd(_ location: Int, in view: TextBlockView) -> Bool {
        let text = view.string as NSString
        guard view.window?.firstResponder === view, view.selectionAffinity == .upstream, location == NSMaxRange(view.selectedRange()),
              location > 0, location < text.length, let layoutManager = view.layoutManager, layoutManager.numberOfGlyphs > 0 else {
            return false
        }
        let glyph = layoutManager.glyphIndexForCharacter(at: location)
        var line = NSRange()
        layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: &line)
        return line.location == glyph
    }

    /// The affinity for a caret at `location` in `view` found for a point at `aimedY` (in the view): upstream where the
    /// point is on the line before the one `location` starts, right of a wrapped line's end, where AppKit finds the next
    /// line's start, so the caret shows on the line aimed at, and ↑ and ↓ go from there (`showsAtWrapEnd`).
    static func affinity(of location: Int, aimedAtY aimedY: CGFloat, in view: TextBlockView) -> NSSelectionAffinity {
        guard location > 0, location < (view.string as NSString).length, let layoutManager = view.layoutManager,
              layoutManager.numberOfGlyphs > 0 else {
            return .downstream
        }
        let glyph = layoutManager.glyphIndexForCharacter(at: location)
        var line = NSRange()
        let fragment = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: &line)
        return line.location == glyph && aimedY < fragment.minY + view.textContainerOrigin.y ? .upstream : .downstream
    }

    /// The line fragment holding the caret at `location`, in the view.
    func lineRect(at location: Int, in view: TextBlockView) -> NSRect {
        guard let layoutManager = view.layoutManager, layoutManager.numberOfGlyphs > 0 else {
            return firstLineRect(in: view)
        }
        let length = (view.string as NSString).length
        if location >= length, !layoutManager.extraLineFragmentRect.isEmpty {
            return layoutManager.extraLineFragmentRect.offsetBy(dx: view.textContainerOrigin.x, dy: view.textContainerOrigin.y)
        }
        let glyph = layoutManager.glyphIndexForCharacter(at: min(location, max(length - 1, 0)))
        return layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            .offsetBy(dx: view.textContainerOrigin.x, dy: view.textContainerOrigin.y)
    }

    private func firstLineRect(in view: TextBlockView) -> NSRect {
        guard let layoutManager = view.layoutManager, layoutManager.numberOfGlyphs > 0 else {
            return view.layoutManager?.extraLineFragmentRect.offsetBy(dx: view.textContainerOrigin.x, dy: view.textContainerOrigin.y) ?? .zero
        }
        return layoutManager.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil)
            .offsetBy(dx: view.textContainerOrigin.x, dy: view.textContainerOrigin.y)
    }

    private func lastLineRect(in view: TextBlockView) -> NSRect {
        lineRect(at: (view.string as NSString).length, in: view)
    }
}
