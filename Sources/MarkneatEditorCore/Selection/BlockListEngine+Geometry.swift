import MarkneatKit

/// Where the caret and a selection's ends sit in the canvas, and the place under a point, read from the mounted blocks'
/// TextKit 1 layout.
extension BlockListEngine {
    /// The caret's rect in the canvas, or where it would be at `location`: with `upstream`, at the end of the line before,
    /// where `location` still starts a wrapped line.
    package func caretRect(in view: any BlockTextHosting, at location: Int? = nil, upstream: Bool = false) -> CGRect {
        guard let layoutManager = view.blockLayoutManager, let container = view.blockTextContainer else {
            return .zero
        }
        let location = location ?? view.textSelection.location
        if upstream, Self.lineFragment(startingAt: location, in: view) != nil {
            var rect = caretRect(in: view, at: location - 1)
            rect.origin.x = rect.maxX
            rect.size.width = 0
            return rect
        }
        let glyphs = layoutManager.numberOfGlyphs
        var rect: CGRect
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
        rect.origin.x += view.textOrigin.x
        rect.origin.y += view.textOrigin.y
        return view.canvasRect(fromView: rect)
    }

    /// Whether the caret, or the moving end of `view`'s own selection, is on the block's first line: by default the
    /// selection's start. On a table row, the first or last line of the caret's cell.
    package func isOnFirstLine(_ view: any BlockTextHosting, at location: Int? = nil, upstream: Bool = false) -> Bool {
        let location = lineLocation(location ?? view.textSelection.location, in: view, upstream: upstream)
        let first = view.cell(at: location).flatMap { view.cellLines($0.column)?.first } ?? firstLineRect(in: view)
        return lineRect(at: location, in: view).minY <= first.minY + 0.5
    }

    package func isOnLastLine(_ view: any BlockTextHosting, at location: Int? = nil, upstream: Bool = false) -> Bool {
        let location = lineLocation(location ?? view.textSelection.location, in: view, upstream: upstream)
        let last = view.cell(at: location).flatMap { view.cellLines($0.column)?.last } ?? lastLineRect(in: view)
        return lineRect(at: location, in: view).minY >= last.minY - 0.5
    }

    /// The caret's horizontal place in the canvas, where it is at `location` in `view`: at the end of a wrapped line
    /// when it shows there (`showsAtWrapEnd`, or `upstream`).
    package func caretX(in view: any BlockTextHosting, at location: Int, upstream: Bool = false) -> CGFloat {
        let atWrapEnd = upstream && location > 0 || showsAtWrapEnd(location, in: view)
        return atWrapEnd ? caretRect(in: view, at: location - 1).maxX : caretRect(in: view, at: location).minX
    }

    /// `location`, as far as its line goes: the character before it where it shows at the end of a wrapped line.
    package func lineLocation(_ location: Int, in view: any BlockTextHosting, upstream: Bool = false) -> Int {
        upstream && location > 0 || showsAtWrapEnd(location, in: view) ? location - 1 : location
    }

    /// Whether `focus`, the moving end of a selection in `view` or the list's, shows at a wrapped line's end, as
    /// `select` was told; a selection made since, in the view's own text, says for itself (`showsAtWrapEnd`).
    package func showsUpstream(_ focus: DocumentPosition, in view: any BlockTextHosting) -> Bool {
        focus == upstreamFocus && (host.hasKeyboard(view) ? view.anchorIsUnknownToView : selection?.focus == focus)
    }

    /// Whether `location`, where `view`'s caret is or a selection it extended forward ends, shows at the end of a line
    /// that wraps rather than at the start of the next, the same place in its text: AppKit puts it there with upstream
    /// affinity (⌘→ or ⇧⌘→ on a wrapped line), and ↑ and ↓ go from the line it shows on. Anywhere else, only `select`
    /// can say so (`showsUpstream`).
    private func showsAtWrapEnd(_ location: Int, in view: any BlockTextHosting) -> Bool {
        host.hasKeyboard(view) && view.selectionIsUpstream && location == NSMaxRange(view.textSelection)
            && Self.lineFragment(startingAt: location, in: view) != nil
    }

    /// The line fragment `location` starts by a soft wrap, in the container. A table row's cell starts after a break, and a
    /// tap in its top padding would draw the caret in the cell before.
    private static func lineFragment(startingAt location: Int, in view: any BlockTextHosting) -> CGRect? {
        let text = view.string as NSString
        guard location > 0, location < text.length, !TypedText.endsLine(text.character(at: location - 1)),
              let layoutManager = view.blockLayoutManager, layoutManager.numberOfGlyphs > 0 else {
            return nil
        }
        let glyph = layoutManager.glyphIndexForCharacter(at: location)
        var line = NSRange()
        let fragment = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: &line)
        return line.location == glyph ? fragment : nil
    }

    /// Whether a caret at `location` in `view` found for a point at `aimedY` (in the view) is upstream: where the
    /// point is on the line before the one `location` starts, right of a wrapped line's end, where AppKit finds the next
    /// line's start, so the caret shows on the line aimed at, and ↑ and ↓ go from there (`showsAtWrapEnd`).
    package static func isUpstream(_ location: Int, aimedAtY aimedY: CGFloat, in view: any BlockTextHosting) -> Bool {
        lineFragment(startingAt: location, in: view).map { aimedY < $0.minY + view.textOrigin.y } ?? false
    }

    /// Whether a caret or selection end at `position`, found under `point` in the canvas, shows at a wrapped line's end
    /// in its block's view.
    package func isUpstream(at point: CGPoint, for position: DocumentPosition) -> Bool {
        guard holdsCaret(position.index), let view = mounted[item(holding: position)]?.view else {
            return false
        }
        return Self.isUpstream(viewLocation(position.offset, in: view), aimedAtY: view.viewPoint(fromCanvas: point).y, in: view)
    }

    /// The line fragment holding the caret at `location`, in the view.
    package func lineRect(at location: Int, in view: any BlockTextHosting) -> CGRect {
        guard let layoutManager = view.blockLayoutManager, layoutManager.numberOfGlyphs > 0 else {
            return firstLineRect(in: view)
        }
        let length = (view.string as NSString).length
        if location >= length, !layoutManager.extraLineFragmentRect.isEmpty {
            return layoutManager.extraLineFragmentRect.offsetBy(dx: view.textOrigin.x, dy: view.textOrigin.y)
        }
        let glyph = layoutManager.glyphIndexForCharacter(at: min(location, max(length - 1, 0)))
        return layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            .offsetBy(dx: view.textOrigin.x, dy: view.textOrigin.y)
    }

    func firstLineRect(in view: any BlockTextHosting) -> CGRect {
        guard let layoutManager = view.blockLayoutManager, layoutManager.numberOfGlyphs > 0 else {
            return view.blockLayoutManager?.extraLineFragmentRect.offsetBy(dx: view.textOrigin.x, dy: view.textOrigin.y) ?? .zero
        }
        return layoutManager.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil)
            .offsetBy(dx: view.textOrigin.x, dy: view.textOrigin.y)
    }

    func lastLineRect(in view: any BlockTextHosting) -> CGRect {
        lineRect(at: (view.string as NSString).length, in: view)
    }

    package func blockTop(ofLeaf leafIndex: Int, _ geometry: ColumnGeometry) -> CGFloat {
        let item = index.firstItem(ofLeaf: leafIndex)
        if let block = mounted[item] {
            return block.view.frameInList.minY
        }
        return geometry.top + CGFloat(index.y(ofItem: item) + index.gap(ofItem: item))
    }

    package func blockBottom(ofLeaf leafIndex: Int, _ geometry: ColumnGeometry) -> CGFloat {
        let item = leafIndex + 1 < index.leafCount ? index.firstItem(ofLeaf: leafIndex + 1) - 1 : index.count - 1
        if let block = mounted[item] {
            return block.view.frameInList.maxY
        }
        return geometry.top + CGFloat(index.y(ofItem: item) + index.height(ofItem: item))
    }

    /// Where a selection starting (or, `isEnd`, ending) at `position` meets its line, in the canvas. A block that can't
    /// hold a caret is one line, taken whole or not at all, as `DocumentSelection` describes; an unmounted block is far
    /// off screen, where its edges are close enough. A table row is too (`wholeRows`), for a selection across blocks.
    package func caretLine(at position: DocumentPosition, isEnd: Bool, wholeRows: Bool = true, _ geometry: ColumnGeometry) -> CaretLine {
        let leading = geometry.leading
        let trailing = geometry.leading + geometry.width
        let top = blockTop(ofLeaf: position.index, geometry)
        let bottom = blockBottom(ofLeaf: position.index, geometry)
        let isWholeRow = wholeRows && (document.map { BlockListEngine.isTableRow($0.leaves[position.index].kind) } ?? false)
        guard holdsCaret(position.index), !isWholeRow else {
            let length = length(ofLeaf: position.index)
            let isWhole = position.offset == 0 && !(isEnd && length == 0)
            return CaretLine(caretX: isWhole ? leading : trailing, top: top, bottom: bottom)
        }
        let item = item(holding: position, upstream: isEnd)
        guard let view = mounted[item]?.view else {
            // A segment's own edges, for a block too long to show whole.
            let first = index.firstItem(ofLeaf: position.index)
            let top = item == first ? top : geometry.top + CGFloat(index.y(ofItem: item) + index.gap(ofItem: item))
            let atStart = position.offset == segmentStart(ofItem: item, inLeaf: position.index)
            let bottom = atStart ? top : min(bottom, geometry.top + CGFloat(index.y(ofItem: item) + index.height(ofItem: item)))
            return atStart ? CaretLine(caretX: leading, top: top, bottom: top) : CaretLine(caretX: trailing, top: bottom, bottom: bottom)
        }
        // Ending at a block's start (or a segment's) selects nothing on its first line, however far in its text starts.
        let location = viewLocation(position.offset, in: view)
        return caretLine(at: location, in: view, caretX: isEnd && location == 0 && position.offset == segmentBase(of: view) ? leading : nil)
    }

    /// The line at `location` of `view`'s text, in the canvas, with the caret there or at `caretX`.
    package func caretLine(at location: Int, in view: any BlockTextHosting, caretX: CGFloat? = nil) -> CaretLine {
        let line = view.canvasRect(fromView: lineRect(at: location, in: view))
        var caretX = caretX ?? caretRect(in: view, at: location).minX
        if let frame = view.sidewaysHostFrame {
            // In code scrolled sideways, where the caret would be past the block's edge is as far as it shows.
            caretX = min(max(caretX, frame.minX), frame.maxX)
        }
        return CaretLine(caretX: caretX, top: line.minY, bottom: line.maxY)
    }

    /// The place in the document nearest `point`, in the canvas: in a block's text where it holds a caret; at a block's
    /// start or end for one that doesn't, whichever half `point` is in; at the end of the block before, in the gap above
    /// a block, or, `belowDivider`, at the start of that block where it holds a caret and the one before is a divider
    /// (`position(at:movingFrom:)`).
    package func position(at point: CGPoint, belowDivider: Bool = false) -> DocumentPosition? {
        guard let document = document, index.count > 0 else {
            return nil
        }
        let geometry = columnGeometry()
        let offsetY = Double(point.y - geometry.top)
        let lastLeaf = lastShownLeaf(in: document)
        guard offsetY >= 0 else {
            return DocumentPosition(index: 0, offset: 0)
        }
        // A block's end where its view shows it, past spaces a save dropped: the blocks beside the point are mounted.
        guard offsetY < index.totalHeight else {
            return DocumentPosition(index: lastLeaf, offset: shownLength(ofLeaf: lastLeaf))
        }
        let item = index.item(at: offsetY)
        let leafIndex = index.leaf(ofItem: item)
        let isFirstItem = index.firstItem(ofLeaf: leafIndex) == item
        if isFirstItem, leafIndex > 0, offsetY < index.y(ofItem: item) + index.gap(ofItem: item) {
            if belowDivider, !holdsCaret(leafIndex - 1), length(ofLeaf: leafIndex - 1) == 0, holdsCaret(leafIndex) {
                return DocumentPosition(index: leafIndex, offset: 0)
            }
            return DocumentPosition(index: leafIndex - 1, offset: shownLength(ofLeaf: leafIndex - 1))
        }
        if holdsCaret(leafIndex), let view = mounted[item]?.view {
            let location = view.insertionIndex(at: view.viewPoint(fromCanvas: point))
            return DocumentPosition(index: leafIndex, offset: modelOffset(location, in: view))
        }
        if let segments = segmented[document.leaves[leafIndex].id] {
            // A segment scrolled away under a drag: its start or end.
            let segment = item - index.firstItem(ofLeaf: leafIndex)
            let start = segments.utf16Offset(ofSegment: segment)
            let middle = geometry.top + CGFloat(index.y(ofItem: item) + index.height(ofItem: item) / 2)
            return DocumentPosition(index: leafIndex, offset: point.y < middle ? start : start + segments.shownUTF16Count(ofSegment: segment))
        }
        let top = blockTop(ofLeaf: leafIndex, geometry)
        let bottom = blockBottom(ofLeaf: leafIndex, geometry)
        return DocumentPosition(index: leafIndex, offset: point.y < (top + bottom) / 2 ? 0 : length(ofLeaf: leafIndex))
    }

    /// `position(at:)` for the press of a drag (`anchor` `nil`) or an end it moves from `anchor`: in the gap below a
    /// divider, whose end is its start, the start of the block under it where it holds a caret, for the press and an end
    /// at or before the anchor, so a drag from there into the block takes its text, not the divider, as a click there goes to
    /// the block; and the divider for an end after the anchor, so Delete takes the divider rather than join the block
    /// before it to the one after. (A drag up from such a press goes from the divider.)
    package func position(at point: CGPoint, movingFrom anchor: DocumentPosition?) -> DocumentPosition? {
        guard let here = position(at: point) else {
            return nil
        }
        // Only a divider's place can be the gap below one.
        guard !holdsCaret(here.index), length(ofLeaf: here.index) == 0, let below = position(at: point, belowDivider: true),
              below != here else {
            return here
        }
        if let anchor, below > anchor {
            return here
        }
        return below
    }
}
