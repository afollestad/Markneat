import AppKit
import MarkneatEditorCore
import MarkneatKit

/// The find bar above the list, over the rendered text (`MarkdownFindClient`), gathering Replace All's matches; the engine
/// selects and replaces them (`BlockListEngine+Find.swift`).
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
            engine.select(anchor: selection.anchor, focus: selection.focus)
        } else {
            window.makeFirstResponder(canvas)
        }
    }

    // MARK: - Showing matches

    /// The view showing the text at `offset`, and the range of the text it shows: the block's own text view (a long
    /// block's segment's), or the canvas for a block that shows other text than find searches (a table's source).
    func findContentView(at offset: Int) -> (NSView, NSRange) {
        guard let document = engine.document, let (leafIndex, start) = DocumentText(document).leaf(containing: offset) else {
            return (canvas, NSRange(location: 0, length: findClient.stringLength()))
        }
        let item = engine.item(holding: DocumentPosition(index: leafIndex, offset: offset - start))
        if engine.segmented[document.leaves[leafIndex].id] != nil, let view = engine.mounted[item]?.view.textBlock {
            let from = engine.segmentStart(ofItem: item, inLeaf: leafIndex)
            return (view, NSRange(location: start + from, length: engine.segmentStart(ofItem: item + 1, inLeaf: leafIndex) - from))
        }
        let range = NSRange(location: start, length: engine.length(ofLeaf: leafIndex) + 1)
        if engine.holdsCaret(leafIndex), let view = engine.mounted[item]?.view.textBlock {
            return (view, range)
        }
        return (canvas, range)
    }

    /// Where `range` shows, in its content view (`findContentView(at:)`): the text's lines in a block's view, or the
    /// whole block (a long block's segment) in the canvas.
    func findRects(for range: NSRange) -> [NSValue]? {
        guard let document = engine.document, let (leafIndex, start) = DocumentText(document).leaf(containing: range.location) else {
            return nil
        }
        let item = engine.item(holding: DocumentPosition(index: leafIndex, offset: range.location - start))
        guard let view = engine.mounted[item]?.view.textBlock, let layoutManager = view.layoutManager, let container = view.textContainer,
              let local = engine.shownFoundRange(range, from: start, item: item, ofLeaf: leafIndex, in: view) else {
            if let rects = engine.segmentFoundRects(range, from: start, ofLeaf: leafIndex) {
                return rects.map { NSValue(rect: $0) }
            }
            let geometry = engine.columnGeometry()
            let top = engine.blockTop(ofLeaf: leafIndex, geometry)
            let height = engine.blockBottom(ofLeaf: leafIndex, geometry) - top
            return [NSValue(rect: NSRect(x: geometry.leading, y: top, width: geometry.width, height: height))]
        }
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
    /// reads what's visible (`BlockListEngine.findRange(showingIn:)`).
    func visibleFindRanges() -> [NSValue] {
        engine.findRange(showingIn: contentView.bounds).map { [NSValue(range: $0)] } ?? []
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
        var rects: [NSRect] = []
        for match in BlockListEngine.matches(findMatches, within: visible) {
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
        let start = DocumentText(document).start(ofLeaf: leafIndex)
        guard let local = engine.shownFoundRange(range, from: start, item: item, ofLeaf: leafIndex, in: view) else {
            return
        }
        if view.isDrawingFindIndicator {
            layoutManager.addTemporaryAttribute(.foregroundColor, value: NSColor.black, forCharacterRange: local)
        }
        let glyphs = layoutManager.glyphRange(forCharacterRange: local, actualCharacterRange: nil)
        layoutManager.drawGlyphs(forGlyphRange: glyphs, at: view.textContainerOrigin)
        if view.isDrawingFindIndicator {
            layoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: local)
        }
    }

    // MARK: - Replacing

    /// Answers whether any of `ranges` can be replaced, as AppKit asks before replacing them: Replace All asks once, with
    /// every match, then hands each over, last first, and says it's done. Its replacements are gathered and made in one
    /// commit then (`endReplacingFound()`), as a commit and a refresh each would take minutes over 100,000 matches.
    func willReplaceFound(_ ranges: [NSRange]) -> Bool {
        guard ranges.contains(where: engine.canReplace) else {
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
        } else if engine.canReplace(range) {
            engine.replaceFound([(range, string)], named: "Replace")
        }
    }

    /// Makes the replacements Replace All handed over, as one edit and one undo step.
    func endReplacingFound() {
        guard let pending = pendingReplacements else {
            return
        }
        pendingReplacements = nil
        if !pending.isEmpty {
            engine.replaceFound(pending, named: "Replace All")
        }
    }
}
