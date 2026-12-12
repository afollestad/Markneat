import AppKit
import MarkneatEditorCore
import MarkneatKit

/// Moving blocks. ⌥⌘↑ and ⌥⌘↓ (Format ▸ Move Block Up and Down) step the caret's block, or the selected ones, past the
/// block beside them (`MarkdownDocument.step`). A block's handle, shown beside it on hover, drags it: it drops between
/// the blocks nearest the pointer, into the containers its horizontal travel reaches (`dropParents`). A click on the
/// handle selects the block.
extension BlockListView {
    /// Where a dragged block would drop: before leaf `slot`, into `parent`, with the line that shows it.
    struct DropTarget: Equatable {
        var slot: Int
        var parent: [ContainerFrame]
        var indicator: NSRect
    }

    // MARK: - Keyboard

    /// What a keyboard move takes: the selected blocks, or the blocks the list's selection or the caret is in.
    private func unitToMove() -> MoveUnit? {
        guard let document = engine.document, let range = engine.selectedLeaves(), !range.isEmpty, range.upperBound <= document.leaves.count else {
            return nil
        }
        return document.moveUnit(covering: range)
    }

    /// Whether Format ▸ Move Block Up (or, `down`, Down) can act now. Asked as any menu opens (`validateEditItem`), it
    /// reads only the selection's edges: what moves (`unitToMove()`) can take in a whole list, table, or quote, and where
    /// it goes (`MarkdownDocument.step`) the whole list beside it. Those can't move at the document's edge, past front
    /// matter, or with front matter in them (`isMovable`), which its edges tell; anywhere else they can, unless what
    /// moves reaches an edge itself (an item whose nested list ends the file), and the command beeps.
    func canMoveBlock(down: Bool) -> Bool {
        guard isEditable, let document = engine.document, let range = engine.selectedLeaves(), !range.isEmpty,
              range.upperBound <= document.leaves.count else {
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
    func moveBlock(down: Bool) {
        guard isEditable, let document = engine.document, let unit = unitToMove(), let step = document.step(unit, down: down) else {
            NSSound.beep()
            return
        }
        commitMarkedText()
        let blocks = engine.blockSelection
        let selected = engine.selection.map { ($0.anchor, $0.focus) } ?? engine.selectedRange().map { ($0.start, $0.end) }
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
                return DocumentPosition(index: landed.upperBound - 1, offset: engine.length(ofLeaf: landed.upperBound - 1))
            }
            let focus = moved(focus)
            engine.reveal(engine.index.firstItem(ofLeaf: focus.index))
            select(anchor: moved(anchor), focus: focus)
        }
    }

    /// Commits a move as an undo step of its own, returning where the unit's leaves landed.
    private func commitMove(_ unit: MoveUnit, to slot: Int, in parent: [ContainerFrame]) -> Range<Int>? {
        var landed: Range<Int>?
        // The leaf before the slot can change too (an empty item's block there settles, `move`).
        let start = max(min(unit.range.lowerBound, slot) - 1, 0)
        let committed = engine.commitStructural(
            touching: start,
            named: "Move",
            selection: engine.selection,
            blocks: engine.blockSelection
        ) { document in
            landed = document.move(unit, to: slot, in: parent)
        }
        return committed ? landed : nil
    }

    // MARK: - Handles

    /// Shows the handle of the block under `point` (in the canvas), or none. The handle follows the pointer, and a scroll
    /// under it, without walking a long list or table: what the handle moves is worked out once it's pressed
    /// (`trackHandle`).
    func updateHandle(at point: NSPoint?) {
        guard let point, isEditable, canvas.draggedUnit == nil, let document = engine.document, engine.index.count > 0 else {
            canvas.handle = nil
            return
        }
        let geometry = engine.columnGeometry()
        let offsetY = Double(point.y - geometry.top)
        // The find bar lies over the canvas's top: a pointer on it is over no block.
        guard offsetY >= 0, offsetY < engine.index.totalHeight, point.y >= engine.visibleTop else {
            canvas.handle = nil
            return
        }
        // Front matter can't move, nor can the header that stands in for it before it's written (`pendingGap`).
        let header = engine.frontMatterHeader.map(\.host).flatMap { $0.isHidden ? nil : $0.frame }
        let anchor = handleAnchor(forLeaf: engine.index.leaf(ofItem: engine.index.item(at: offsetY)), in: document)
        guard header.map({ point.y >= $0.maxY }) ?? true, document.leaves[anchor.leaves.lowerBound].kind != .frontMatter else {
            canvas.handle = nil
            return
        }
        let rect = handleRect(beside: anchor.leaves, outside: anchor.outer, geometry)
        canvas.handle = BlockHandle(rect: rect, leaf: anchor.leaves.lowerBound, isHot: rect.insetBy(dx: -2, dy: -2).contains(point))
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
    /// marker), centered on the block, but kept on screen beside a block taller than the view. The block's own ends win
    /// over the screen's: past them, the pointer going to it would be over a neighbouring block and show that one's instead.
    private func handleRect(beside leaves: ClosedRange<Int>, outside outer: [ContainerFrame], _ geometry: ColumnGeometry) -> NSRect {
        let edge = geometry.leading + engine.indent(of: ContainerPath(outer))
        let width = (theme.pointsPerEm * EditorMetrics.handleWidth).rounded()
        let height = (theme.pointsPerEm * 1.25).rounded()
        let top = engine.blockTop(ofLeaf: leaves.lowerBound, geometry)
        let bottom = engine.blockBottom(ofLeaf: leaves.upperBound, geometry)
        let middle = (top + bottom) / 2
        let shown = min(max(middle, engine.visibleTop + height / 2), contentView.bounds.maxY - height / 2)
        let placed = min(max(shown, min(top + height / 2, middle)), max(bottom - height / 2, middle))
        let gap = (theme.pointsPerEm * EditorMetrics.handleGap).rounded()
        return NSRect(x: edge - gap - width, y: (placed - height / 2).rounded(), width: width, height: height)
    }

    /// Follows a press on the handle of leaf `leaf`'s block until the button comes up: a click selects the block; a drag
    /// shows where it would drop, scrolling past the view's edges, and drops it there. A reload while the button is down
    /// (the file changed on disk, a save read back differently) ends it with nothing moved: the block it took is the old
    /// document's.
    func trackHandle(from event: NSEvent, leaf: Int) {
        guard isEditable, let document = engine.document, leaf < document.leaves.count else {
            return
        }
        let unit = document.moveUnit(at: leaf)
        commitMarkedText()
        let start = event.locationInWindow
        var point = start
        var target: DropTarget?
        var facts: DragFacts?
        let pressedGeneration = engine.generation
        var isCurrent: Bool { engine.generation == pressedGeneration && self.engine.document?.leaves.count == document.leaves.count }
        canvas.handle = nil
        followPress({ [self] event in
            guard event.type != .leftMouseUp, isCurrent else {
                return false
            }
            if event.type == .periodic {
                autoscroll(toward: canvas.convert(point, from: nil))
            } else {
                point = event.locationInWindow
            }
            if canvas.draggedUnit == nil {
                guard hypot(point.x - start.x, point.y - start.y) >= 3 else {
                    return true
                }
                beginDragging(unit)
                facts = document.dragFacts(for: unit)
            }
            target = dragStep(unit, to: canvas.convert(point, from: nil), startX: canvas.convert(start, from: nil).x, facts: facts)
            return true
        }, then: { [self] in
            let dragged = canvas.draggedUnit != nil
            endDragging()
            guard isCurrent else {
                return
            }
            guard dragged else {
                selectBlocks(BlockSelection(anchor: unit.range.lowerBound, focus: unit.range.upperBound - 1))
                return
            }
            guard let target, let current = self.engine.document, !isInPlace(unit, target, in: current),
                  let landed = commitMove(unit, to: target.slot, in: target.parent) else {
                return
            }
            selectBlocks(BlockSelection(anchor: landed.lowerBound, focus: landed.upperBound - 1))
        })
    }

    /// Whether dropping at `target` leaves `unit` where it is, in the containers it's in.
    private func isInPlace(_ unit: MoveUnit, _ target: DropTarget, in document: MarkdownDocument) -> Bool {
        let own = document.leaves[unit.range.lowerBound].containers.frames.prefix(unit.depth).map(\.id)
        return (target.slot == unit.range.lowerBound || target.slot == unit.range.upperBound) && target.parent.map(\.id) == own
    }

    func beginDragging(_ unit: MoveUnit) {
        canvas.draggedUnit = unit
        for block in engine.mounted.values where unit.range.contains(block.leaf) {
            block.view.textBlock.alphaValue = 0.4
        }
    }

    func endDragging() {
        canvas.draggedUnit = nil
        canvas.dropIndicator = nil
        for block in engine.mounted.values {
            block.view.textBlock.alphaValue = 1
        }
    }

    /// A step of a handle drag of `unit`, the pointer at `point` (in the canvas): shows where it would drop, and returns
    /// that.
    func dragStep(_ unit: MoveUnit, to point: NSPoint, startX: CGFloat, facts: DragFacts?) -> DropTarget? {
        let target = dropTarget(for: unit, at: point, startX: startX, facts: facts)
        canvas.dropIndicator = target?.indicator
        return target
    }

    /// Where `unit` would drop with the pointer at `point` (in the canvas), having set out from `startX`: between the
    /// blocks nearest the pointer, outside any table, and as deep in the containers open there as the unit's own edge,
    /// carried along by the pointer's horizontal travel, reaches. A drag passes its `facts` (`MarkdownDocument.dragFacts`),
    /// read once as it starts, so no step walks the unit.
    func dropTarget(for unit: MoveUnit, at point: NSPoint, startX: CGFloat, facts: DragFacts? = nil) -> DropTarget? {
        guard let document = engine.document, engine.index.count > 0 else {
            return nil
        }
        let facts = facts ?? document.dragFacts(for: unit)
        guard facts.isMovable else {
            return nil
        }
        let geometry = engine.columnGeometry()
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
        let reach = geometry.leading + engine.indent(of: own) + (point.x - startX) + (theme.pointsPerEm * EditorMetrics.listIndent / 2)
        let parent = parents.last { geometry.leading + engine.indent(of: ContainerPath($0)) <= reach } ?? parents[0]
        let edge = geometry.leading + engine.indent(of: ContainerPath(parent))
        let lineY = slotY(slot, geometry, leafCount: leafCount)
        let indicator = NSRect(x: edge, y: lineY - 1, width: geometry.leading + geometry.width - edge, height: 2)
        return DropTarget(slot: slot, parent: parent, indicator: indicator)
    }

    /// The boundary between leaves nearest `pointY`: before a block when it's in the block's upper half, after it
    /// otherwise.
    private func nearestSlot(to pointY: CGFloat, _ geometry: ColumnGeometry, leafCount: Int) -> Int {
        let offsetY = Double(pointY - geometry.top)
        guard offsetY >= 0 else {
            return 0
        }
        guard offsetY < engine.index.totalHeight else {
            return leafCount
        }
        let leaf = engine.index.leaf(ofItem: engine.index.item(at: offsetY))
        return pointY < (engine.blockTop(ofLeaf: leaf, geometry) + engine.blockBottom(ofLeaf: leaf, geometry)) / 2 ? leaf : leaf + 1
    }

    /// The middle of the gap before leaf `slot`, where a drop there shows its line.
    private func slotY(_ slot: Int, _ geometry: ColumnGeometry, leafCount: Int) -> CGFloat {
        let gap = (theme.pointsPerEm * EditorMetrics.paragraphGap / 2).rounded()
        if slot >= leafCount {
            return engine.blockBottom(ofLeaf: leafCount - 1, geometry) + gap
        }
        if slot == 0 {
            return engine.blockTop(ofLeaf: 0, geometry) - gap
        }
        return ((engine.blockBottom(ofLeaf: slot - 1, geometry) + engine.blockTop(ofLeaf: slot, geometry)) / 2).rounded()
    }
}

/// A block's drag handle, shown beside it while the pointer is over it, for the block leaf `leaf` starts: `isHot` while
/// the pointer is on the handle.
struct BlockHandle: Equatable {
    var rect: NSRect
    var leaf: Int
    var isHot: Bool
}
