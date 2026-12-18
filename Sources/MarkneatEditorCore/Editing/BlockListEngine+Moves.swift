import CoreGraphics
import MarkneatKit

/// Moving blocks. ⌥⌘↑ and ⌥⌘↓ (Format ▸ Move Block Up and Down) step the caret's block, or the selected ones, past the
/// block beside them (`MarkdownDocument.step`). A block's handle, shown beside it on hover, drags it: it drops between
/// the blocks nearest the pointer, into the containers its horizontal travel reaches (`dropParents`). A click on the
/// handle selects the block.
extension BlockListEngine {
    // MARK: - Keyboard

    /// What a keyboard move takes: the selected blocks, or the blocks the list's selection or the caret is in.
    private func unitToMove() -> MoveUnit? {
        guard let document, let range = selectedLeaves(), !range.isEmpty, range.upperBound <= document.leaves.count else {
            return nil
        }
        return document.moveUnit(covering: range)
    }

    /// Whether Format ▸ Move Block Up (or, `down`, Down) can act now. Asked as any menu opens (`validateEditItem`), it
    /// reads only the selection's edges: what moves (`unitToMove()`) can take in a whole list, table, or quote, and where
    /// it goes (`MarkdownDocument.step`) the whole list beside it. Those can't move at the document's edge, past front
    /// matter, or with front matter in them (`isMovable`), which its edges tell; anywhere else they can, unless what
    /// moves reaches an edge itself (an item whose nested list ends the file), and the command beeps.
    package func canMoveBlock(down: Bool) -> Bool {
        guard isEditable, let document, let range = selectedLeaves(), !range.isEmpty, range.upperBound <= document.leaves.count else {
            return false
        }
        // Front matter only opens a document, so it's in the selection only as its first block.
        guard document.leaves[range.lowerBound].kind != .frontMatter else {
            return false
        }
        if down {
            return range.upperBound < document.leaves.count
        }
        return range.lowerBound > 1 || (range.lowerBound == 1 && document.leaves[0].kind != .frontMatter)
    }

    /// ⌥⌘↑ or ⌥⌘↓: the blocks move past the one beside them, and what was selected (or the caret) goes along.
    package func moveBlock(down: Bool) {
        guard isEditable, let document, let unit = unitToMove(), let step = document.step(unit, down: down) else {
            host.beep()
            return
        }
        host.commitMarkedText()
        let blocks = blockSelection
        let selected = (selection ?? keyboardBlockSelection()).map { ($0.anchor, $0.focus) } ?? selectedRange().map { ($0.start, $0.end) }
        guard let landed = commitMove(unit, to: step.slot, in: step.parent) else {
            return
        }
        let shift = landed.lowerBound - unit.range.lowerBound
        if blocks != nil {
            selectBlocks(BlockSelection(anchor: landed.lowerBound, focus: landed.upperBound - 1))
        } else if let (anchor, focus) = selected {
            // An end at the start of the block after the unit, which the selection only reached (`selectedLeaves()`), stayed
            // put: the selection ends at the end of the unit, not at the start of the block now after it, which a divider
            // there would count as selected. One at the end of the block before, which it only started at, starts the unit.
            func moved(_ position: DocumentPosition) -> DocumentPosition {
                if unit.range.contains(position.index) {
                    return DocumentPosition(index: position.index + shift, offset: position.offset)
                }
                if position.index < unit.range.lowerBound {
                    return DocumentPosition(index: landed.lowerBound, offset: 0)
                }
                return DocumentPosition(index: landed.upperBound - 1, offset: length(ofLeaf: landed.upperBound - 1))
            }
            let focus = moved(focus)
            reveal(item(holding: focus))
            select(anchor: moved(anchor), focus: focus)
        }
    }

    /// Commits a move as an undo step of its own, returning where the unit's leaves landed.
    private func commitMove(_ unit: MoveUnit, to slot: Int, in parent: [ContainerFrame]) -> Range<Int>? {
        var landed: Range<Int>?
        // The leaf before the slot can change too (an empty item's block there settles, `move`).
        let start = max(min(unit.range.lowerBound, slot) - 1, 0)
        let committed = commitStructural(touching: start, named: "Move", selection: selection, blocks: blockSelection) { document in
            landed = document.move(unit, to: slot, in: parent)
        }
        return committed ? landed : nil
    }

    // MARK: - Handles

    /// Shows the handle of the block under `point` (in the canvas), or none. The handle follows the pointer, and a scroll
    /// under it, without walking a long list or table: what the handle moves is worked out once it's pressed
    /// (`beginBlockDrag(ofLeaf:)`).
    package func updateHandle(at point: CGPoint?) {
        host.showHandle(point.flatMap(handle(at:)))
    }

    private func handle(at point: CGPoint) -> BlockHandle? {
        guard isEditable, draggedUnit == nil, let document, index.count > 0 else {
            return nil
        }
        let geometry = columnGeometry()
        let offsetY = Double(point.y - geometry.top)
        // The find bar lies over the canvas's top: a pointer on it is over no block.
        guard offsetY >= 0, offsetY < index.totalHeight, point.y >= visibleTop else {
            return nil
        }
        // Front matter can't move, nor can the header that stands in for it before it's written (`pendingGap`).
        let header = frontMatterHeader.map(\.host).flatMap { $0.isHidden ? nil : $0.frame }
        let anchor = handleAnchor(forLeaf: index.leaf(ofItem: index.item(at: offsetY)), in: document)
        guard header.map({ point.y >= $0.maxY }) ?? true, document.leaves[anchor.leaves.lowerBound].kind != .frontMatter else {
            return nil
        }
        let rect = handleRect(beside: anchor.leaves, outside: anchor.outer, geometry)
        return BlockHandle(rect: rect, leaf: anchor.leaves.lowerBound, isHot: rect.insetBy(dx: -2, dy: -2).contains(point))
    }

    /// The leaves `leaf`'s block starts and ends at, a table's first and last rows or `leaf`, a press moving from the first
    /// (`moveUnit(at:)`); and the list items outside it, past whose edge the handle sits.
    private func handleAnchor(forLeaf leaf: Int, in document: MarkdownDocument) -> (leaves: ClosedRange<Int>, outer: [ContainerFrame]) {
        let rows = document.tableRows(around: leaf)
        let first = rows?.lowerBound ?? leaf
        let frames = document.leaves[first].containers.frames
        let previous = first > 0 ? document.leaves[first - 1].containers.frames : []
        // The outermost item the leaf starts moves with it, everything in that item along.
        let opened = frames.indices.first { depth in
            frames[depth].listItem != nil && (previous.count <= depth || previous[depth].id != frames[depth].id)
        }
        var outer = Array(frames.prefix(opened ?? frames.count))
        // Left of the bars of any quotes it's in, not over them.
        while let last = outer.last, last.listItem == nil {
            outer.removeLast()
        }
        return (first...(rows.map { $0.upperBound - 1 } ?? leaf), outer)
    }

    /// The handle beside the block of `leaves`, left of the edge of the containers `outer` (and so of a list item's
    /// marker), beside its first line, but kept on screen while that line is scrolled off. The block's own ends win over
    /// the screen's: past them, the pointer going to it would be over a neighbouring block and show that one's instead.
    private func handleRect(beside leaves: ClosedRange<Int>, outside outer: [ContainerFrame], _ geometry: ColumnGeometry) -> CGRect {
        let edge = geometry.leading + indent(of: ContainerPath(outer))
        let width = (theme.pointsPerEm * EditorMetrics.handleWidth).rounded()
        let height = (theme.pointsPerEm * 1.25).rounded()
        let top = blockTop(ofLeaf: leaves.lowerBound, geometry)
        let bottom = blockBottom(ofLeaf: leaves.upperBound, geometry)
        // An unmounted first line is far above the view, where the top stands in for it.
        let anchor = firstLineMidY(ofLeaf: leaves.lowerBound) ?? top + height / 2
        let shown = min(max(anchor, visibleTop + height / 2), visibleBottom - height / 2)
        let placed = min(max(shown, min(top + height / 2, anchor)), max(bottom - height / 2, anchor))
        let gap = (theme.pointsPerEm * EditorMetrics.handleGap).rounded()
        return CGRect(x: edge - gap - width, y: (placed - height / 2).rounded(), width: width, height: height)
    }

    /// The middle of leaf `leaf`'s first line of text, in the canvas, from its first text character's baseline: TextKit
    /// puts an attachment's location at its cell's bottom, and a line end's at its fragment's. An image opening the block
    /// puts it half a line below the image's top, where the first line of text would be, unless that text sits higher.
    private func firstLineMidY(ofLeaf leaf: Int) -> CGFloat? {
        guard let view = mounted[index.firstItem(ofLeaf: leaf)]?.view, let layoutManager = view.blockLayoutManager,
              let storage = view.blockStorage, layoutManager.numberOfGlyphs > 0, storage.length > 0 else {
            return nil
        }
        var glyphs = NSRange()
        let fragment = layoutManager.lineFragmentRect(forGlyphAt: 0, effectiveRange: &glyphs)
        let characters = layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        let text = storage.string as NSString
        let opening = storage.attribute(.font, at: 0, effectiveRange: nil) as? PlatformFont ?? theme.bodyFont
        let halfLine = layoutManager.defaultLineHeight(for: opening) / 2
        let first = (characters.location..<NSMaxRange(characters)).first { index in
            storage.attribute(.attachment, at: index, effectiveRange: nil) == nil
                && !(Unicode.Scalar(text.character(at: index)).map(CharacterSet.newlines.contains) ?? false)
        }
        var midY = view.textOrigin.y + fragment.minY + halfLine
        if let first {
            let font = storage.attribute(.font, at: first, effectiveRange: nil) as? PlatformFont ?? opening
            let glyph = layoutManager.glyphIndexForCharacter(at: first)
            midY = view.textOrigin.y + fragment.minY + layoutManager.location(forGlyphAt: glyph).y - (font.ascender + font.descender) / 2
        }
        if AttachmentCell.of(storage.attribute(.attachment, at: 0, effectiveRange: nil) as? NSTextAttachment) is ImageCell,
           let image = view.imageFrame(atCharacter: 0) {
            midY = min(midY, image.minY + halfLine)
        }
        return view.canvasRect(fromView: CGRect(x: 0, y: midY, width: 0, height: 0)).minY
    }

    // MARK: - Dragging

    /// A press on the handle of leaf `leaf`'s block.
    package func beginBlockDrag(ofLeaf leaf: Int) -> BlockDrag? {
        guard isEditable, let document, leaf < document.leaves.count else {
            return nil
        }
        host.commitMarkedText()
        host.showHandle(nil)
        return BlockDrag(unit: document.moveUnit(at: leaf), leafCount: document.leaves.count, generation: generation)
    }

    /// Takes up the pressed block, once the pointer has moved far enough to drag it.
    package func liftBlocks(_ drag: inout BlockDrag) {
        guard draggedUnit == nil, let document else {
            return
        }
        draggedUnit = drag.unit
        drag.facts = document.dragFacts(for: drag.unit)
        host.showDragged(drag.unit)
    }

    /// A step of `drag`, lifted, the pointer at `point` (in the canvas), having set out from `startX`: shows where it would
    /// drop.
    package func dragBlock(_ drag: inout BlockDrag, to point: CGPoint, startX: CGFloat) {
        drag.target = dropTarget(for: drag.unit, at: point, startX: startX, facts: drag.facts)
        host.showDropIndicator(drag.target?.indicator)
    }

    /// Ends `drag`: a press never lifted selects its block; a lifted one drops where its last step showed.
    package func endBlockDrag(_ drag: BlockDrag) {
        let lifted = draggedUnit != nil
        cancelBlockDrag()
        guard isCurrent(drag) else {
            return
        }
        guard lifted else {
            selectBlocks(BlockSelection(anchor: drag.unit.range.lowerBound, focus: drag.unit.range.upperBound - 1))
            return
        }
        guard let target = drag.target, let document, !isInPlace(drag.unit, target, in: document),
              let landed = commitMove(drag.unit, to: target.slot, in: target.parent) else {
            return
        }
        selectBlocks(BlockSelection(anchor: landed.lowerBound, focus: landed.upperBound - 1))
    }

    /// Lets go of the lifted blocks without dropping them.
    package func cancelBlockDrag() {
        draggedUnit = nil
        host.showDropIndicator(nil)
        host.showDragged(nil)
    }

    /// Whether `drag` still takes blocks of the shown document: a reload while it's held (the file changed on disk, a save
    /// read back differently) ends it with nothing moved, and a host stops following it.
    package func isCurrent(_ drag: BlockDrag) -> Bool {
        generation == drag.generation && document?.leaves.count == drag.leafCount
    }

    /// Whether dropping at `target` leaves `unit` where it is, in the containers it's in.
    private func isInPlace(_ unit: MoveUnit, _ target: BlockDropTarget, in document: MarkdownDocument) -> Bool {
        let own = document.leaves[unit.range.lowerBound].containers.frames.prefix(unit.depth).map(\.id)
        return (target.slot == unit.range.lowerBound || target.slot == unit.range.upperBound) && target.parent.map(\.id) == own
    }

    /// Where `unit` would drop with the pointer at `point` (in the canvas), having set out from `startX`: between the
    /// blocks nearest the pointer, outside any table, and as deep in the containers open there as the unit's own edge,
    /// carried along by the pointer's horizontal travel, reaches. A drag passes its `facts` (`MarkdownDocument.dragFacts`).
    func dropTarget(for unit: MoveUnit, at point: CGPoint, startX: CGFloat, facts: DragFacts? = nil) -> BlockDropTarget? {
        guard let document, index.count > 0 else {
            return nil
        }
        let facts = facts ?? document.dragFacts(for: unit)
        guard facts.isMovable else {
            return nil
        }
        let geometry = columnGeometry()
        let leafCount = document.leaves.count
        var slot = nearestSlot(to: point.y, geometry, leafCount: leafCount)
        if slot > unit.range.lowerBound, slot < unit.range.upperBound {
            slot = slot - unit.range.lowerBound < unit.range.upperBound - slot ? unit.range.lowerBound : unit.range.upperBound
        }
        var parents = document.dropParents(at: slot, for: unit, facts: facts)
        // Between a table's rows, the nearest slot outside it, on the side the pointer is nearer: its nearer edge, found
        // without walking its rows, unless no drop goes there, when the search below walks on past it.
        if parents.isEmpty, slot < leafCount, let rows = document.tableRows(around: slot), rows.lowerBound < slot {
            let edge = slot - rows.lowerBound <= rows.upperBound - slot ? rows.lowerBound : rows.upperBound
            let atEdge = document.dropParents(at: edge, for: unit, facts: facts)
            if !atEdge.isEmpty {
                parents = atEdge
                slot = edge
            }
        }
        var distance = 1
        while parents.isEmpty, distance <= leafCount {
            for candidate in [slot - distance, slot + distance] where (0...leafCount).contains(candidate)
                && !(candidate > unit.range.lowerBound && candidate < unit.range.upperBound) && parents.isEmpty {
                parents = document.dropParents(at: candidate, for: unit, facts: facts)
                if !parents.isEmpty {
                    slot = candidate
                }
            }
            distance += 1
        }
        guard !parents.isEmpty else {
            return nil
        }
        let own = ContainerPath(Array(document.leaves[unit.range.lowerBound].containers.frames.prefix(unit.depth)))
        let reach = geometry.leading + indent(of: own) + (point.x - startX) + (theme.pointsPerEm * EditorMetrics.listIndent / 2)
        let parent = parents.last { geometry.leading + indent(of: ContainerPath($0)) <= reach } ?? parents[0]
        let edge = geometry.leading + indent(of: ContainerPath(parent))
        let lineY = slotY(slot, geometry, leafCount: leafCount)
        let indicator = CGRect(x: edge, y: lineY - 1, width: geometry.leading + geometry.width - edge, height: 2)
        return BlockDropTarget(slot: slot, parent: parent, indicator: indicator)
    }

    /// The boundary between leaves nearest `pointY`: before a block when it's in the block's upper half, after it
    /// otherwise.
    private func nearestSlot(to pointY: CGFloat, _ geometry: ColumnGeometry, leafCount: Int) -> Int {
        let offsetY = Double(pointY - geometry.top)
        guard offsetY >= 0 else {
            return 0
        }
        guard offsetY < index.totalHeight else {
            return leafCount
        }
        let leaf = index.leaf(ofItem: index.item(at: offsetY))
        return pointY < (blockTop(ofLeaf: leaf, geometry) + blockBottom(ofLeaf: leaf, geometry)) / 2 ? leaf : leaf + 1
    }

    /// The middle of the gap before leaf `slot`, where a drop there shows its line.
    private func slotY(_ slot: Int, _ geometry: ColumnGeometry, leafCount: Int) -> CGFloat {
        let gap = (theme.pointsPerEm * EditorMetrics.paragraphGap / 2).rounded()
        if slot >= leafCount {
            return blockBottom(ofLeaf: leafCount - 1, geometry) + gap
        }
        if slot == 0 {
            return blockTop(ofLeaf: 0, geometry) - gap
        }
        return ((blockBottom(ofLeaf: slot - 1, geometry) + blockTop(ofLeaf: slot, geometry)) / 2).rounded()
    }
}

/// A block's drag handle, shown beside it while the pointer is over it, for the block leaf `leaf` starts: `isHot` while
/// the pointer is on the handle.
package struct BlockHandle: Equatable {
    package let rect: CGRect
    package let leaf: Int
    package let isHot: Bool
}

/// Where a dragged block would drop: before leaf `slot`, into `parent`, with the line that shows it.
package struct BlockDropTarget: Equatable {
    var slot: Int
    var parent: [ContainerFrame]
    var indicator: CGRect
}

/// A press on a block's handle (`BlockListEngine.beginBlockDrag(ofLeaf:)`).
package struct BlockDrag {
    let unit: MoveUnit
    let leafCount: Int
    let generation: Int
    /// Read once as the blocks are lifted, so no step walks them.
    var facts: DragFacts?
    package internal(set) var target: BlockDropTarget?
}
