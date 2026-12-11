import AppKit
import MarkneatEditorCore
import MarkneatKit

/// Find and Replace over the rendered text (`MarkdownFindClient`), with the find bar above the list. A match is
/// selected in its block, or as the list's selection while the find bar has the keyboard; Replace All undoes as one
/// step.
extension BlockListView {
    /// Edit ▸ Find's items, by their senders' tags (`NSTextFinder.Action`, which the older find panel's tags match), as
    /// AppKit's text views read them: a menu item's, or any sender's with a `tag`.
    func performFindAction(_ sender: Any?) {
        guard let sender = sender as? NSObject, sender.responds(to: #selector(getter: NSMenuItem.tag)),
              let tag = sender.value(forKey: "tag") as? Int, let action = NSTextFinder.Action(rawValue: tag) else {
            return
        }
        commitMarkedText()
        textFinder.performAction(action)
    }

    func validateFindAction(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        NSTextFinder.Action(rawValue: item.tag).map(textFinder.validateAction) ?? false
    }

    /// Whether the find bar shows; as it closes from its own field, the keyboard comes back to the match it found.
    public override var isFindBarVisible: Bool {
        didSet {
            if oldValue, !isFindBarVisible {
                findBarDidHide()
            }
        }
    }

    private func findBarDidHide() {
        if !isEditable {
            engine.concealSourceAsFindBarCloses()
        }
        guard let window else {
            return
        }
        let responder = window.firstResponder
        let inBar = findBarView.map { bar in (responder as? NSView)?.isDescendant(of: bar) == true } ?? false
        guard responder == nil || responder === window || inBar else {
            return
        }
        if let selection = engine.selection {
            select(anchor: selection.anchor, focus: selection.focus)
        } else {
            window.makeFirstResponder(canvas)
        }
    }

    // MARK: - Selecting matches

    /// The selection, or the caret, in find's offsets: what VoiceOver reads as selected, and where Find Next looks from.
    /// With neither (the find bar has the keyboard), `orLastCaret` takes where the person last was
    /// (`lastSelectedRange()`, or `keptPlace` once that block's view is pooled), which a search goes on from rather than
    /// the top.
    func findSelectedRange(orLastCaret: Bool = false) -> NSRange {
        let last = { self.lastSelectedRange() ?? self.keptSelection().map { ($0.start, $0.end) } }
        guard let document = engine.document, let range = selectedRange() ?? (orLastCaret ? last() : nil) else {
            return NSRange(location: 0, length: 0)
        }
        let text = DocumentText(document)
        // In its block's text as find reads it, the model's: a row selected whole can end past it, at the end its view
        // shows.
        func found(_ position: DocumentPosition) -> Int {
            let model = modelPosition(ofShown: position)
            return text.offset(of: DocumentPosition(index: model.index, offset: min(model.offset, length(ofLeaf: model.index))))
        }
        let start = found(range.start)
        return NSRange(location: start, length: found(range.end) - start)
    }

    /// Selects a match: in its block while the document has the keyboard, or as the list's selection while the find
    /// bar does, which keeps typing in its field. What's typed or changed there next (the spelling panel's Change) is a
    /// step of its own to undo, as after a click, not part of typing before.
    func selectFound(_ range: NSRange) {
        history.breakTypingRun()
        guard let document = engine.document, let first = DocumentText(document).position(at: range.location),
              var last = DocumentText(document).position(at: NSMaxRange(range)) else {
            return
        }
        if frontMatterHeaderHasKeyboard {
            // What's typed in the header commits as the match takes the keyboard, changing the front matter's text, or
            // making it, a leaf before every other: a match there, or anywhere once it's made, is from the text before,
            // which the commit told the finder changed, so its next action finds it afresh.
            finishFrontMatterEditing(discarding: false)
            guard let now = self.engine.document?.leaves, now.count == document.leaves.count,
                  first.index > 0 || now.isIdentical(to: document.leaves) else {
                return
            }
        }
        if last.index != first.index {
            last = DocumentPosition(index: first.index, offset: length(ofLeaf: first.index))
        }
        // A match in a rendered block shows in its source, where it can be selected as it is, in a read-only file too (where
        // the block would be selected whole, which Find Next would go on from the end of).
        engine.revealSource(ofLeaf: first.index, forFind: true)
        // Mounted first, so the match is selected in its block, which keeps the keyboard in text, where the view shows
        // it: a space or two along from the model's text, when it shows spaces a save dropped.
        _ = revealedView(ofLeaf: first.index)
        let start = shownPosition(ofModel: first)
        // Empty in the block (a match from its end on, past the break after it), it's empty where it shows: a range's end
        // maps before spaces the view shows past the text, its start after them.
        let end = range.length == 0 || last == first ? start : shownPosition(ofModel: last, endingRange: true)
        showFound(from: start, to: end)
        // The block that showed its source for another match shows rendered again, now that any keyboard it had has left
        // it: while the find bar keeps the keyboard, no block takes it to say so. The match's block stays where it shows,
        // which AppKit scrolls to only when it's out of sight.
        engine.concealSource(unlessShowing: first.index, keepingStill: engine.mounted[engine.index.firstItem(ofLeaf: first.index)]?.view.textBlock)
    }

    /// Selects from `start` to `end` (where they show): in the block while the document has the keyboard, or as the
    /// list's selection while the find bar does, which keeps typing in its field.
    private func showFound(from start: DocumentPosition, to end: DocumentPosition) {
        // Placed, not moved up or down: the next ↑ or ↓ starts from here.
        engine.stickyX = nil
        let responder = window?.firstResponder
        if responder === canvas || responder is TextBlockView {
            select(anchor: start, focus: end)
        } else {
            engine.blockSelection = nil
            engine.selection = DocumentSelection(anchor: start, focus: end)
            collapseBlockSelections()
        }
    }

    func revealFound(_ range: NSRange) {
        guard let document = engine.document, let (leafIndex, start) = DocumentText(document).leaf(containing: range.location) else {
            return
        }
        let item = engine.index.firstItem(ofLeaf: leafIndex)
        engine.reveal(item)
        if holdsCaret(leafIndex), let view = engine.mounted[item]?.view.textBlock {
            view.scrollRangeToVisible(localRange(range, from: start, ofLeaf: leafIndex, in: view))
        }
        updateSelectionOverlay()
    }

    // MARK: - Showing matches

    /// The view showing the text at `offset`, and the range of the text it shows: the block's own text view, or the
    /// canvas for a block that shows other text than find searches (a table's source, a split block's segments).
    func findContentView(at offset: Int) -> (NSView, NSRange) {
        guard let document = engine.document, let (leafIndex, start) = DocumentText(document).leaf(containing: offset) else {
            return (canvas, NSRange(location: 0, length: findClient.stringLength()))
        }
        let range = NSRange(location: start, length: length(ofLeaf: leafIndex) + 1)
        if holdsCaret(leafIndex), let view = engine.mounted[engine.index.firstItem(ofLeaf: leafIndex)]?.view.textBlock {
            return (view, range)
        }
        return (canvas, range)
    }

    /// Where `range` shows, in its content view (`findContentView(at:)`): the text's lines in a block's view, or the
    /// whole block in the canvas.
    func findRects(for range: NSRange) -> [NSValue]? {
        guard let document = engine.document, let (leafIndex, start) = DocumentText(document).leaf(containing: range.location) else {
            return nil
        }
        let item = engine.index.firstItem(ofLeaf: leafIndex)
        guard holdsCaret(leafIndex), let view = engine.mounted[item]?.view.textBlock, let layoutManager = view.layoutManager,
              let container = view.textContainer else {
            let geometry = engine.columnGeometry()
            let top = blockTop(ofLeaf: leafIndex, geometry)
            return [NSValue(rect: NSRect(x: geometry.leading, y: top, width: geometry.width, height: blockBottom(ofLeaf: leafIndex, geometry) - top))]
        }
        let local = localRange(range, from: start, ofLeaf: leafIndex, in: view)
        let glyphs = layoutManager.glyphRange(forCharacterRange: local, actualCharacterRange: nil)
        var rects: [NSValue] = []
        layoutManager.enumerateEnclosingRects(
            forGlyphRange: glyphs,
            withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
            in: container
        ) { rect, _ in
            rects.append(NSValue(rect: rect.offsetBy(dx: view.textContainerOrigin.x, dy: view.textContainerOrigin.y)))
        }
        return rects
    }

    /// The blocks on screen, as one range of find's string, where incremental search shows its matches and VoiceOver
    /// reads what's visible. A long block shown in segments counts from its first segment on screen to its last, not
    /// whole: a 100 MB code block's whole text would take VoiceOver a few hundred milliseconds to fetch.
    func visibleFindRanges() -> [NSValue] {
        guard let document = engine.document, engine.index.count > 0 else {
            return []
        }
        let geometry = engine.columnGeometry()
        let visible = contentView.bounds
        let firstItem = engine.index.item(at: Double(visible.minY - geometry.top))
        let lastItem = engine.index.item(at: Double(visible.maxY - geometry.top))
        let first = engine.index.leaf(ofItem: firstItem)
        let last = engine.index.leaf(ofItem: lastItem)
        let text = DocumentText(document)
        let start = text.start(ofLeaf: first) + segmentStart(ofItem: firstItem, inLeaf: first)
        let end = text.start(ofLeaf: last) + segmentStart(ofItem: lastItem + 1, inLeaf: last)
        return [NSValue(range: NSRange(location: start, length: end - start))]
    }

    /// Takes incremental search's latest matches.
    func findMatchesDidChange() {
        findMatches = textFinder.incrementalMatchRanges.map(\.rangeValue).sorted { $0.location < $1.location }
        updateFindHighlights()
    }

    /// Hands the canvas the rects of the matches on screen, from where the blocks are now.
    func updateFindHighlights() {
        guard !findMatches.isEmpty, let visible = visibleFindRanges().first?.rangeValue else {
            canvas.findHighlights = []
            return
        }
        // The first match ending past the visible range's start, found by halving: a 100 MB file can match a million times.
        var low = 0
        var high = findMatches.count
        while low < high {
            let middle = (low + high) / 2
            if NSMaxRange(findMatches[middle]) <= visible.location {
                low = middle + 1
            } else {
                high = middle
            }
        }
        var rects: [NSRect] = []
        for match in findMatches[low...] {
            guard match.location < NSMaxRange(visible) else {
                break
            }
            let view = findContentView(at: match.location).0
            for rect in findRects(for: match) ?? [] {
                guard view !== canvas else {
                    rects.append(rect.rectValue)
                    continue
                }
                let shown = canvas.convert(rect.rectValue, from: view)
                // In code scrolled sideways, only what shows of the block.
                let visible = (view as? TextBlockView)?.host.map { shown.intersection($0.frame) } ?? shown
                if !visible.isEmpty {
                    rects.append(visible)
                }
            }
        }
        canvas.findHighlights = rects
    }

    /// Draws a match's text for the find indicator, dark on its yellow whatever the appearance.
    func drawFound(_ range: NSRange, in contentView: NSView) {
        guard let view = contentView as? TextBlockView, let item = engine.item(of: view), let document = engine.document,
              let layoutManager = view.layoutManager else {
            return
        }
        let leafIndex = engine.index.leaf(ofItem: item)
        let local = localRange(range, from: DocumentText(document).start(ofLeaf: leafIndex), ofLeaf: leafIndex, in: view)
        // Code's colors are temporary attributes too (`CodeHighlighting`), put back once the match is drawn.
        var colors: [(NSRange, Any)] = []
        if view.isDrawingFindIndicator {
            var location = local.location
            while location < NSMaxRange(local) {
                var run = NSRange()
                let color = layoutManager.temporaryAttribute(.foregroundColor, atCharacterIndex: location, longestEffectiveRange: &run, in: local)
                if let color {
                    colors.append((run, color))
                }
                location = max(NSMaxRange(run), location + 1)
            }
            layoutManager.addTemporaryAttribute(.foregroundColor, value: NSColor.black, forCharacterRange: local)
        }
        let glyphs = layoutManager.glyphRange(forCharacterRange: local, actualCharacterRange: nil)
        layoutManager.drawGlyphs(forGlyphRange: glyphs, at: view.textContainerOrigin)
        if view.isDrawingFindIndicator {
            layoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: local)
            for (run, color) in colors {
                layoutManager.addTemporaryAttribute(.foregroundColor, value: color, forCharacterRange: run)
            }
        }
    }

    /// `range` of find's string as a range of the text `view` shows of leaf `leafIndex`, whose text starts at `start`.
    private func localRange(_ range: NSRange, from start: Int, ofLeaf leafIndex: Int, in view: TextBlockView) -> NSRange {
        let length = (view.string as NSString).length
        let lower = shownPosition(ofModel: DocumentPosition(index: leafIndex, offset: range.location - start)).offset
        let upper = range.length == 0 ? lower
            : shownPosition(ofModel: DocumentPosition(index: leafIndex, offset: NSMaxRange(range) - start), endingRange: true).offset
        let location = min(max(lower, 0), length)
        return NSRange(location: location, length: min(max(upper - location, 0), length - location))
    }

    // MARK: - Replacing

    /// Answers whether any of `ranges` can be replaced, as AppKit asks before replacing them: Replace All asks once, with
    /// every match, then hands each over, last first, and says it's done. Its replacements are gathered and made in one
    /// commit then (`endReplacingFound()`), as a commit and a refresh each would take minutes over 100,000 matches.
    func willReplaceFound(_ ranges: [NSRange]) -> Bool {
        guard ranges.contains(where: canReplace) else {
            return false
        }
        if ranges.count > 1 {
            pendingReplacements = []
            // Made by the end of this turn of the run loop even should AppKit not say it's done, unless another document
            // has come (a reload), where the offsets gathered would land elsewhere.
            let leaves = engine.document?.leaves
            Task { @MainActor [weak self] in
                guard let self, pendingReplacements != nil else {
                    return
                }
                if let leaves, engine.document?.leaves.isIdentical(to: leaves) == true {
                    endReplacingFound()
                } else {
                    pendingReplacements = nil
                }
            }
        }
        return true
    }

    /// Replaces a match, or gathers it while Replace All hands them over; one that can't be replaced is left (a gathered
    /// one, as they're made: `replace(_:named:)` reads each block once for all its matches, not once a match).
    func replaceFound(_ range: NSRange, with string: String) {
        if pendingReplacements != nil {
            pendingReplacements?.append((range, string))
        } else if canReplace(range) {
            replace([(range, string)], named: "Replace")
        }
    }

    /// Makes the replacements Replace All handed over, as one edit and one undo step.
    func endReplacingFound() {
        guard let pending = pendingReplacements else {
            return
        }
        pendingReplacements = nil
        if !pending.isEmpty {
            replace(pending, named: "Replace All")
        }
    }

    /// Whether a match can be replaced: within one block (one cell of a row) that has text, and not in a block too large to
    /// show whole (`segmented`), which an edit would have laid out at once.
    func canReplace(_ range: NSRange) -> Bool {
        guard isEditable, let document = engine.document, let (leafIndex, local) = Self.found(range, in: document),
              engine.segmented[document.leaves[leafIndex].id] == nil else {
            return false
        }
        return document.canReplaceText(in: local, ofLeaf: leafIndex)
    }

    /// Makes `replacements` that can be made (`canReplace(_:)`), each in its block, the last first, so each one's
    /// offsets hold until it's made.
    ///
    /// The offsets are the model's, as find searched it, so the model's text is what's replaced, never the view's: a
    /// save can leave a block showing a space its re-read model lacks, which would shift them.
    private func replace(_ replacements: [(range: NSRange, string: String)], named name: String) {
        guard isEditable, let document = engine.document else {
            return
        }
        let found = replacements.compactMap { replacement in
            Self.found(replacement.range, in: document).map { FoundEdit(leaf: $0.leaf, range: $0.local, string: replacement.string) }
        }
        // Each block's, in the order of its matches, read once for all of them.
        let matched = Dictionary(grouping: found, by: \.leaf).filter { engine.segmented[document.leaves[$0.key].id] == nil }
        var edits: [FoundEdit] = []
        for (leaf, matches) in matched {
            let replaceable = document.canReplaceText(in: matches.map(\.range), ofLeaf: leaf)
            edits += zip(matches, replaceable).filter(\.1).map(\.0)
        }
        edits.sort { ($0.leaf, $0.range.lowerBound) > ($1.leaf, $1.range.lowerBound) }
        guard let first = edits.last?.leaf else {
            return
        }
        var leaves: [Int] = []
        var byLeaf: [(leaf: Int, edits: [(range: Range<Int>, string: String)])] = []
        for edit in edits {
            if byLeaf.last?.leaf == edit.leaf {
                byLeaf[byLeaf.count - 1].edits.append((edit.range, edit.string))
            } else {
                byLeaf.append((edit.leaf, [(edit.range, edit.string)]))
            }
        }
        for edit in edits.reversed() where leaves.last != edit.leaf {
            leaves.append(edit.leaf)
        }
        let blocks = engine.blockSelection
        let held = blocks == nil ? heldSelection() : nil
        // Carried by `held`, which `putBack` selects in its place: kept, its offsets would be the text's before this.
        keptPlace = nil
        // Where the view was, with HTML find showed the source of as tall as it shows: the commit may show it rendered.
        let revealed = engine.revealedBlock.map { (block: $0, place: engine.captureAnchor(engine.columnGeometry())) }
        let count = document.leaves.count
        let selection = engine.selection
        let committed = engine.commitStructural(touching: first, named: name, selection: selection, blocks: blocks, changing: leaves) { document in
            // The blocks replaced in, with the text find read, which the document the change lands in can lack blanks of
            // (`takeModelText(ofLeaves:into:)`).
            takeModelText(ofLeaves: leaves, into: &document)
            document.readingDefinitionsOnce { document in
                for block in byLeaf {
                    document.replaceText(block.edits, ofLeaf: block.leaf)
                }
            }
        }
        // Showing its blocks afresh took the selection away; it comes back unless the commit came back with other blocks.
        if committed, self.engine.document?.leaves.count == count {
            let new = self.engine.document ?? document
            // Most Replaces change no definition: there each block reads as its edits leave it.
            let relinks = !ChangedLabels(new.references, from: document.references).isEmpty
            putBack(held, blocks: blocks, revealed: revealed, through: edits) { relinks ? edits.carry($0, from: document, to: new) : $0 }
        }
    }

    /// Selects again, after `edits` (find's, each in its block), what was selected before them, in HTML's source when
    /// find had `revealed` it (with the view where it was then): blocks selected whole stay so. The match selected,
    /// replaced, is a caret after what replaced it, as a text view leaves it (one that was only a caret too, AppKit's
    /// Replace putting text in there); a selection or caret anywhere else stays on its text, where a text view would move
    /// it after the replacement, which Replace All may make far away.
    ///
    /// `carry` takes a place past the edits to the same text where its block also reads otherwise for definitions they
    /// changed (`[FoundEdit].carry(_:from:to:)`): its view shown afresh, it's selected again there too.
    private func putBack(
        _ held: DocumentSelection?,
        blocks: BlockSelection?,
        revealed: (block: BlockID, place: Anchor?)?,
        through edits: [FoundEdit],
        carrying carry: (DocumentPosition) -> DocumentPosition
    ) {
        if let blocks {
            engine.selection = nil
            engine.blockSelection = blocks
            collapseBlockSelections()
            updateSelectionOverlay()
            return
        }
        guard let held else {
            return
        }
        let (start, end) = (held.start, held.end)
        let replaced = edits.first { $0.leaf == start.index && start.index == end.index && $0.range == start.offset..<end.offset }
        let caret = replaced.map { edit in
            let lowerBound = edits.position(DocumentPosition(index: edit.leaf, offset: edit.range.lowerBound))
            return DocumentPosition(index: edit.leaf, offset: lowerBound.offset + edit.string.utf16.count)
        }
        let anchor = carry(caret ?? edits.position(held.anchor))
        let focus = caret != nil || held.focus == held.anchor ? anchor : carry(edits.position(held.focus))
        // Untouched, in the view that still has the keyboard, it's there as it was: selected again, a composition's
        // clause would go to its end and a caret at a wrapped line's end to the next line's start. Not where its text
        // changed with definitions the edits changed, its view shown afresh.
        if held.anchor.index == held.focus.index, !edits.contains(where: { $0.leaf == held.anchor.index }),
           anchor == held.anchor, focus == held.focus,
           let view = window?.firstResponder as? TextBlockView, let item = engine.item(of: view),
           engine.index.leaf(ofItem: item) == held.anchor.index {
            return
        }
        // HTML find showed the source of, which the commit showed rendered again as it took the block's view away: shown
        // again, with the view where it was over it, which the rendered block, shorter, couldn't hold.
        if let revealed, engine.revealedBlock != revealed.block, let document = engine.document, document.leaves[anchor.index].id == revealed.block {
            engine.revealSource(ofLeaf: anchor.index, forFind: true)
            engine.tileBlocks(keeping: revealed.place)
        }
        // Mounted in place first: the commit pooled the blocks it showed afresh, and one scrolled away would take no caret.
        engine.mountingInPlace(ofLeaf: anchor.index) {
            engine.mountingInPlace(ofLeaf: focus.index) {
                showFound(
                    from: shownPosition(ofModel: anchor, endingRange: anchor != focus && focus < anchor),
                    to: shownPosition(ofModel: focus, endingRange: anchor != focus && anchor < focus)
                )
            }
        }
    }

    /// The selection or caret a replacement carries, in the model's text: the list's, or the one in the block that last
    /// had the keyboard, its anchor where the person started it, kept once that block's view was pooled (`keptPlace`):
    /// what AppKit's Replace replaces with nothing found, which then leaves a caret after the replacement, as for a
    /// selection that still shows, rather than the kept range over text that's no longer what it held.
    private func heldSelection() -> DocumentSelection? {
        if let selection = engine.selection {
            return DocumentSelection(anchor: modelPosition(ofShown: selection.anchor), focus: modelPosition(ofShown: selection.focus))
        }
        guard let (start, end) = selectedRange() ?? lastSelectedRange() else {
            return keptSelection().map { DocumentSelection(anchor: modelPosition(ofShown: $0.anchor), focus: modelPosition(ofShown: $0.focus)) }
        }
        let backward = keyboardBlock.map { $0.selectedRange().length > 0 && $0.anchorLocation == NSMaxRange($0.selectedRange()) } ?? false
        let (anchor, focus) = backward ? (end, start) : (start, end)
        return DocumentSelection(anchor: modelPosition(ofShown: anchor), focus: modelPosition(ofShown: focus))
    }

    /// `range` of find's string as the leaf holding its start and a range of that leaf's text, ending at most at the
    /// text's end: a match can run on over the break after it.
    private static func found(_ range: NSRange, in document: MarkdownDocument) -> (leaf: Int, local: Range<Int>)? {
        guard let (leafIndex, start) = DocumentText(document).leaf(containing: range.location) else {
            return nil
        }
        let length = document.leaves[leafIndex].summary.displayLength
        return (leafIndex, min(range.location - start, length)..<min(NSMaxRange(range) - start, length))
    }
}
