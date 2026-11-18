import AppKit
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
        guard let window else {
            return
        }
        let responder = window.firstResponder
        let inBar = findBarView.map { bar in (responder as? NSView)?.isDescendant(of: bar) == true } ?? false
        guard responder == nil || responder === window || inBar else {
            return
        }
        if let selection {
            select(anchor: selection.anchor, focus: selection.focus)
        } else {
            window.makeFirstResponder(canvas)
        }
    }

    // MARK: - Selecting matches

    /// The selection, or the caret, in find's offsets: where Find Next looks from.
    func findSelectedRange() -> NSRange {
        guard let document, let range = selectedRange() else {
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
    /// bar does, which keeps typing in its field.
    func selectFound(_ range: NSRange) {
        guard let document, let first = DocumentText(document).position(at: range.location),
              var last = DocumentText(document).position(at: NSMaxRange(range)) else {
            return
        }
        if last.index != first.index {
            last = DocumentPosition(index: first.index, offset: length(ofLeaf: first.index))
        }
        // A match in rendered HTML shows in its source, where it can be selected as it is.
        revealSource(ofLeaf: first.index)
        // Mounted first, so the match is selected in its block, which keeps the keyboard in text, where the view shows
        // it: a space or two along from the model's text, when it shows spaces a save dropped.
        _ = revealedView(ofLeaf: first.index)
        let start = shownPosition(ofModel: first)
        // Empty in the block (a match from its end on, past the break after it), it's empty where it shows: a range's end
        // maps before spaces the view shows past the text, its start after them.
        let end = range.length == 0 || last == first ? start : shownPosition(ofModel: last, endingRange: true)
        let responder = window?.firstResponder
        if responder === canvas || responder is TextBlockView {
            select(anchor: start, focus: end)
        } else {
            blockSelection = nil
            selection = DocumentSelection(anchor: start, focus: end)
            collapseBlockSelections()
        }
    }

    func revealFound(_ range: NSRange) {
        guard let document, let (leafIndex, start) = DocumentText(document).leaf(containing: range.location) else {
            return
        }
        let item = index.firstItem(ofLeaf: leafIndex)
        reveal(item)
        if holdsCaret(leafIndex), let view = mounted[item]?.view {
            view.scrollRangeToVisible(localRange(range, from: start, ofLeaf: leafIndex, in: view))
        }
        updateSelectionOverlay()
    }

    // MARK: - Showing matches

    /// The view showing the text at `offset`, and the range of the text it shows: the block's own text view, or the
    /// canvas for a block that shows other text than find searches (a table's source, a split block's segments).
    func findContentView(at offset: Int) -> (NSView, NSRange) {
        guard let document, let (leafIndex, start) = DocumentText(document).leaf(containing: offset) else {
            return (canvas, NSRange(location: 0, length: findClient.stringLength()))
        }
        let range = NSRange(location: start, length: length(ofLeaf: leafIndex) + 1)
        if holdsCaret(leafIndex), let view = mounted[index.firstItem(ofLeaf: leafIndex)]?.view {
            return (view, range)
        }
        return (canvas, range)
    }

    /// Where `range` shows, in its content view (`findContentView(at:)`): the text's lines in a block's view, or the
    /// whole block in the canvas.
    func findRects(for range: NSRange) -> [NSValue]? {
        guard let document, let (leafIndex, start) = DocumentText(document).leaf(containing: range.location) else {
            return nil
        }
        let item = index.firstItem(ofLeaf: leafIndex)
        guard holdsCaret(leafIndex), let view = mounted[item]?.view, let layoutManager = view.layoutManager,
              let container = view.textContainer else {
            let geometry = columnGeometry()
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

    /// The blocks on screen, as one range of find's string, where incremental search shows its matches.
    func visibleFindRanges() -> [NSValue] {
        guard let document, index.count > 0 else {
            return []
        }
        let geometry = columnGeometry()
        let visible = contentView.bounds
        let first = index.leaf(ofItem: index.item(at: Double(visible.minY - geometry.top)))
        let last = index.leaf(ofItem: index.item(at: Double(visible.maxY - geometry.top)))
        let text = DocumentText(document)
        let start = text.start(ofLeaf: first)
        return [NSValue(range: NSRange(location: start, length: text.start(ofLeaf: last) + length(ofLeaf: last) + 1 - start))]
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
        guard let view = contentView as? TextBlockView, let item = item(of: view), let document,
              let layoutManager = view.layoutManager else {
            return
        }
        let leafIndex = index.leaf(ofItem: item)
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

    /// Replaces a match. Replacements made in one turn of the run loop (Replace All makes them all, last first) undo as
    /// one step, recorded once they're done.
    ///
    /// The offsets are the model's, as find searched it, so the model's text is what's replaced, never the view's: a
    /// save can leave a block showing a space its re-read model lacks, which would shift them.
    func replaceFound(_ range: NSRange, with string: String) {
        guard isEditable, canReplace(range), let document,
              let (leafIndex, start) = DocumentText(document).leaf(containing: range.location) else {
            return
        }
        let length = length(ofLeaf: leafIndex)
        let local = min(range.location - start, length)..<min(NSMaxRange(range) - start, length)
        let before = document
        let caret = caretPosition()
        let selection = selection
        let replaced = commitEdit(touching: leafIndex) { document in
            document.replaceText(in: local, ofLeaf: leafIndex, with: string)
        }
        guard replaced != nil else {
            return
        }
        if replaceBatch == nil {
            replaceBatch = EditSnapshot(document: before, start: leafIndex, caret: caret, selection: selection, touched: [])
            Task { @MainActor [weak self] in
                self?.endReplaceBatch()
            }
        }
        replaceBatch?.touched?.append(leafIndex)
    }

    /// Whether a match can be replaced: not in a block too large to show whole (`segmented`), which an edit would have
    /// laid out at once.
    func canReplace(_ range: NSRange) -> Bool {
        guard isEditable, let document, let (leafIndex, _) = DocumentText(document).leaf(containing: range.location) else {
            return false
        }
        return segmented[document.leaves[leafIndex].id] == nil
    }

    /// Records the replacements just made as one undo step.
    func endReplaceBatch() {
        guard let batch = replaceBatch, let touched = batch.touched, let first = touched.min() else {
            replaceBatch = nil
            return
        }
        replaceBatch = nil
        let snapshot = EditSnapshot(
            document: batch.document,
            start: first,
            caret: batch.caret,
            selection: batch.selection,
            touched: Array(Set(touched))
        )
        history.recordStructural(snapshot, named: touched.count > 1 ? "Replace All" : "Replace")
    }
}
