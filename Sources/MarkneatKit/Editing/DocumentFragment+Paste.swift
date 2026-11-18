import Foundation

/// Pasting copied blocks (`DocumentFragment`) into a document: into a leaf's text, or whole between leaves.
extension MarkdownDocument {
    /// Whether non-blank text follows `offset` in `content`, where a line break can go before it.
    static func textFollows(_ offset: Int, in content: LeafContent) -> Bool {
        guard offset < content.length else {
            return false
        }
        let text = PlainTextProjection.text(of: content.slice(offset..<min(offset + 1, content.length)))
        return !(text.first?.isWhitespace ?? true)
    }

    /// Pastes `fragment` at `position`. The leaf there splits; the fragment's first block joins its first half and its
    /// last block its second, with the target's kind winning unless that half is empty. Blocks between keep their
    /// kinds and go inside the target's containers. Pasted into a list item's text, the fragment's outermost items
    /// become items of the target's list (`FrameMapper`); once one follows the target item after the paste wrote in
    /// it, the second half and the rest of the target item go with the last pasted block, since Markdown can't go back
    /// into an item after another of its list (pasted before all of the item, the item just starts after them). Table
    /// rows, dividers, and empty containers never join text, so a table pasted mid-paragraph lands between its halves.
    /// Returns the position after the pasted content.
    @discardableResult
    public mutating func paste(_ fragment: DocumentFragment, at position: DocumentPosition) -> DocumentPosition {
        let target = leaves[position.index]
        let content = content(at: position.index)
        // A divider has no text, so the offset alone says which side of it the paste goes.
        let side = position
        let position = DocumentPosition(index: position.index, offset: min(max(position.offset, 0), content.length))
        // The line break a copy ended right after comes back before text (a cut pasted back where it was), not at a
        // block's end, where the copy left it out rather than end the block with a `<br>`, nor at a line's (before a soft
        // break or a space, which it would take the place of), nor where the fragment goes in whole, nor in HTML's source.
        let copied = fragment
        let restores = target.kind.holdsInlineText || target.kind.isCode
        let fragment = restores && Self.textFollows(position.offset, in: content) ? fragment.restoringTrailingBreak : fragment
        guard !fragment.document.leaves.isEmpty else {
            return position
        }
        let firstJoinsText = fragment.document.leaves[0].kind.holdsText
        // Items, as `FrameMapper` maps them: a list in a quote is a quote.
        let firstIsItem = fragment.document.leaves[0].containers.frames.first?.listItem != nil
        let spot = target.kind == .thematicBreak ? side : position
        if let destination = pasteDestinationOutside(target, at: spot, firstJoinsText: firstJoinsText, firstIsItem: firstIsItem) {
            return copied.document.leaves.isEmpty ? position : pasteWhole(copied, at: destination)
        }
        let head = content.slice(0..<position.offset)
        let tail = content.slice(position.offset..<content.length)
        var mapper = FrameMapper(target: target.containers, at: position.index, joinsFirst: head.length > 0 && firstJoinsText, in: fragment)
        var pieces = pieces(of: fragment, mapping: &mapper)
        // The second half stays where the target is, unless the paste left the target's item after writing in it: then
        // it goes with the last pasted block. (Pasted before all of the item, the item just starts after them.)
        let leavesItem = mapper.hasLeftItem && (head.length > 0 || mapper.wroteIntoItem || itemOpens(before: position.index, mapper.item))
        let tailContainers = leavesItem ? pieces[pieces.count - 1].containers : target.containers
        if head.length > 0 {
            Self.join(head: head, to: &pieces, as: target)
        }
        var end = Self.join(tail: tail, to: &pieces, as: target.kind, in: tailContainers, fillingEmpty: leavesItem)
        // After the joins: an item whose text joins the target's leaves no box behind. A box put before the pasted text's
        // end moves the end along.
        let endLength = pieces[end.index].content.length
        let boxed = Self.boxesAsTextInQuotes(pieces)
        pieces = boxed.pieces
        end.index = boxed.indices[end.index]
        end.offset += pieces[end.index].content.length - endLength
        place(pieces, at: position.index)
        var pasted = position.index..<(position.index + pieces.count)
        var restStart = pasted.upperBound
        if leavesItem, let item = mapper.item {
            pasted = pasted.lowerBound..<followLastPiece(restOf: item.frame.itemID, atDepth: item.depth, after: pasted.upperBound - 1)
        }
        // Only a pasted block showing nothing, dropped, can leave one at a container's start: the rest of the target
        // item follows the last pasted block in its item.
        let dropped = pieces.contains(where: Self.mayShowNothing) ? dropBlankStarts(in: pasted) : []
        pasted = pasted.lowerBound..<(pasted.upperBound - dropped.count)
        restStart -= dropped.count { $0 < restStart }
        let endIndex = position.index + end.index
        // Ending on one dropped, the paste ends at the start of the block that took its place.
        let ending = dropped.contains(endIndex)
            ? DocumentPosition(index: endIndex - dropped.count { $0 < endIndex }, offset: 0)
            : DocumentPosition(index: endIndex - dropped.count { $0 < endIndex }, offset: end.offset)
        keepNumbers(ofNewLists: mapper.newLists, in: pasted)
        settleLists(aroundPasted: pasted)
        if restStart < pasted.upperBound {
            // A list in the rest of the target item can meet one pasted at the end of the item it now follows.
            joinAdjacentLists(at: restStart)
        }
        return ending
    }

    /// Whether a pasted piece may be one `dropBlankStarts(in:)` takes out.
    private static func mayShowNothing(_ piece: PastePiece) -> Bool {
        piece.kind == .empty || piece.kind == .paragraph && piece.content.asInline.showsNothing
    }

    /// `pieces` with the first joined onto `head`, the target's text before the paste, as the target's kind in its
    /// containers; one that can't take text goes after it.
    private static func join(head: LeafContent, to pieces: inout [PastePiece], as target: Leaf) {
        if pieces[0].kind.holdsText {
            let joined = join(head, convert(pieces[0].content, to: target.kind), as: target.kind)
            pieces[0] = PastePiece(kind: target.kind, containers: target.containers, content: joined)
        } else {
            pieces.insert(PastePiece(kind: target.kind, containers: target.containers, content: head), at: 0)
        }
    }

    /// `pieces` with `tail`, the target's text after the paste, joined onto the last as `kind` in `containers`: an empty
    /// item takes it as its text where `fillingEmpty`, and a piece that can't take text gets it after it. Returns where
    /// the pasted content ends, by piece.
    private static func join(
        tail: LeafContent,
        to pieces: inout [PastePiece],
        as kind: LeafKind,
        in containers: ContainerPath,
        fillingEmpty: Bool
    ) -> DocumentPosition {
        let last = pieces.count - 1
        guard tail.length > 0 else {
            return DocumentPosition(index: last, offset: pieces[last].content.length)
        }
        if fillingEmpty, pieces[last].kind == .empty {
            // An empty item takes the second half as its text, as text joins an empty block.
            pieces[last] = PastePiece(kind: kind, containers: containers, content: tail)
            return DocumentPosition(index: last, offset: 0)
        }
        guard pieces[last].kind.holdsText else {
            pieces.append(PastePiece(kind: kind, containers: containers, content: tail))
            return DocumentPosition(index: last, offset: pieces[last].content.length)
        }
        let converted = convert(pieces[last].content, to: kind)
        pieces[last] = PastePiece(kind: kind, containers: containers, content: join(converted, tail, as: kind))
        return DocumentPosition(index: last, offset: converted.length)
    }

    /// Lets the lists made for pasted ones (`lists`, in `range`) keep the numbers they were copied with: each starts at
    /// its first item's number there, as Markdown reads it, and isn't renumbered unless it joins another or is split.
    private mutating func keepNumbers(ofNewLists lists: Set<UInt64>, in range: Range<Int>) {
        // Unmarked last: giving a list its start marks it again.
        defer { restructuredLists.subtract(lists) }
        var starts: [UInt64: Int] = [:]
        for index in range {
            for case .listItem(let item) in leaves[index].containers.frames where lists.contains(item.listID) && starts[item.listID] == nil {
                if case .ordered(_, let number, _) = item.marker {
                    starts[item.listID] = number
                }
            }
        }
        guard !starts.isEmpty else {
            return
        }
        // Only leaves whose start changes are rewritten.
        rewriteContainers(in: range) { frames in
            frames.map { frame in
                guard case .listItem(let item) = frame, let start = starts[item.listID] else {
                    return frame
                }
                return .listItem(item.relisted(item.listID, start: start))
            }
        }
    }

    /// Whether `item` (at its depth) holds a block from the leaf at `index` on, past ones that write nothing.
    private func itemGoesOn(from index: Int, _ item: (frame: ListItemFrame, depth: Int)) -> Bool {
        guard index < leaves.count, let next = visibleLeaf(from: index, step: 1) else {
            return false
        }
        let frames = leaves[next].containers.frames
        return frames.count > item.depth && frames[item.depth].id == item.frame.itemID
    }

    /// Whether `item` (the target's, at its depth) holds a block before the leaf at `index`, past ones that write nothing.
    private func itemOpens(before index: Int, _ item: (frame: ListItemFrame, depth: Int)?) -> Bool {
        guard let item, index > 0, let previous = visibleLeaf(from: index - 1, step: -1) else {
            return false
        }
        let frames = leaves[previous].containers.frames
        return frames.count > item.depth && frames[item.depth].id == item.frame.itemID
    }

    /// Puts `pieces` in place of the leaf at `index`, which becomes the first.
    private mutating func place(_ pieces: [PastePiece], at index: Int) {
        let target = leaves[index]
        setKind(at: index, pieces[0].kind)
        if pieces[0].kind != target.kind, case .source = target.trivia, bytes(of: target.trivia).isEmpty, index > 0,
           leaves[index - 1].kind == .paragraph || leaves[index - 1].kind.tableID != nil {
            // A paragraph where code was runs into a paragraph or table above it unless something separates them;
            // after anything else, it starts a line of its own as the code did. (A separator holding an item's marker
            // line stays: the item still opens there.)
            leaves[index].trivia = .automatic
        }
        if pieces[0].containers != target.containers {
            setContainers(at: index, pieces[0].containers)
            // Its separator was picked for where it was: a blank line before it in a tight list would loosen the list.
            leaves[index].trivia = .automatic
        }
        replaceContent(at: index, with: pieces[0].content, keepingPrefixes: target.kind.keepsLinePrefixes && pieces[0].kind.keepsLinePrefixes)
        insertLeaves(pieces.dropFirst().map { newLeaf($0.kind, containers: $0.containers, content: $0.content) }, at: index + 1)
    }

    /// The rest of item `item` (at `depth`) after the pasted leaves, which end at `last` in another item of its list,
    /// goes into that item. Returns where the rest ends.
    private mutating func followLastPiece(restOf item: UInt64, atDepth depth: Int, after last: Int) -> Int {
        var end = last + 1
        while end < leaves.count, leaves[end].containers.depth > depth, leaves[end].containers.frames[depth].id == item {
            end += 1
        }
        let kept = leaves[last].containers.frames.prefix(depth + 1)
        rewriteContainers(in: (last + 1)..<end) { frames in Array(kept) + frames.dropFirst(depth + 1) }
        return end
    }

    /// The fragment's blocks placed by `mapper`, each with fresh identities.
    private mutating func pieces(of fragment: DocumentFragment, mapping mapper: inout FrameMapper) -> [PastePiece] {
        var pieces: [PastePiece] = []
        for (index, leaf) in fragment.document.leaves.enumerated() {
            let mapped = mapper.containers(for: leaf.containers, in: &self)
            let kind = mapper.kind(for: leaf.kind, in: &self)
            pieces.append(PastePiece(kind: kind, containers: mapped, content: fragment.document.content(at: index)))
        }
        return pieces
    }

    /// `pieces` with each task item placed inside a quote made a plain item whose text starts with its box, as Markdown
    /// reads it there: cmark-gfm finds a box only on a line starting with its item's marker, never after a `>`. An item
    /// starting with something other than a paragraph gets its box as a line of its own. `indices` gives where each piece is
    /// now.
    private static func boxesAsTextInQuotes(_ pieces: [PastePiece]) -> (pieces: [PastePiece], indices: [Int]) {
        var boxed: Set<UInt64> = []
        var result: [PastePiece] = []
        var indices: [Int] = []
        for piece in pieces {
            var frames = piece.containers.frames
            // Each box first met here, with the depth of its item.
            var boxes: [(text: String, depth: Int)] = []
            for (depth, frame) in frames.enumerated() {
                guard case .listItem(var item) = frame, let checked = item.task,
                      frames.prefix(depth).contains(where: { if case .quote = $0 { true } else { false } }) else {
                    continue
                }
                item.task = nil
                frames[depth] = .listItem(item)
                if boxed.insert(item.itemID).inserted {
                    boxes.append((checked ? "[x]" : "[ ]", depth))
                }
            }
            guard frames != piece.containers.frames else {
                indices.append(result.count)
                result.append(piece)
                continue
            }
            let containers = ContainerPath(frames)
            var content = piece.content
            var lines = boxes
            if let last = boxes.last, last.depth == frames.count - 1, piece.kind == .paragraph, case .inline(let inline) = content {
                // Its item starts with this paragraph, which starts with the box.
                content = .inline(inline.replacing(0..<0, with: last.text + " "))
                lines.removeLast()
            }
            for box in lines {
                result.append(PastePiece(
                    kind: .paragraph,
                    containers: ContainerPath(Array(frames.prefix(box.depth + 1))),
                    content: .inline(InlineContent(text: box.text))
                ))
            }
            if piece.kind == .empty, boxes.last?.depth == frames.count - 1 {
                // The box is all the empty item shows.
                indices.append(result.count - 1)
                continue
            }
            indices.append(result.count)
            result.append(PastePiece(kind: piece.kind, containers: containers, content: content))
        }
        return (result, indices)
    }

    /// Where a paste goes when it can't go into the target's text: before or after a whole table or divider (which
    /// have no text to split, `destination(at:before:in:itemsFirst:)`), or before a task item whose first line it lands
    /// at the start of, when it begins with a block that isn't text (cmark-gfm reads nothing but a paragraph after a
    /// task box).
    private func pasteDestinationOutside(
        _ target: Leaf,
        at position: DocumentPosition,
        firstJoinsText: Bool,
        firstIsItem: Bool
    ) -> PasteDestination? {
        switch target.kind {
        case .tableRow(let row):
            var first = position.index
            var last = position.index
            while first > 0, case .tableRow(let previous) = leaves[first - 1].kind, previous.table === row.table {
                first -= 1
            }
            while last + 1 < leaves.count, case .tableRow(let next) = leaves[last + 1].kind, next.table === row.table {
                last += 1
            }
            let before = position.offset == 0 && position.index == first
            return destination(at: before ? first : last + 1, before: before, in: target.containers, itemsFirst: firstIsItem)
        case .thematicBreak:
            let before = position.offset == 0
            return destination(at: position.index + (before ? 0 : 1), before: before, in: target.containers, itemsFirst: firstIsItem)
        default:
            break
        }
        guard position.offset == 0, !firstJoinsText, case .listItem(let item) = target.containers.frames.last, item.task != nil,
              !itemOpens(before: position.index, (item, target.containers.depth - 1)) else {
            return nil
        }
        // Pasted items meeting the task item join its list (`settleLists(aroundPasted:)`) where Markdown reads them so.
        return PasteDestination(index: position.index, containers: ContainerPath(Array(target.containers.frames.dropLast())))
    }

    /// Where pasted blocks go at `index`, before or after a table or divider in `containers`: pasted items (`itemsFirst`)
    /// go beside the innermost item it starts or ends, as items of its list (`PasteDestination.sibling`), as pasting
    /// items into an item's text puts them beside it; other blocks, or items next to more of the item, go into it.
    private func destination(at index: Int, before: Bool, in containers: ContainerPath, itemsFirst: Bool) -> PasteDestination {
        let depth = containers.depth - 1
        guard itemsFirst, case .listItem(let sibling) = containers.frames.last,
              before ? !itemOpens(before: index, (sibling, depth)) : !itemGoesOn(from: index, (sibling, depth)) else {
            return PasteDestination(index: index, containers: containers)
        }
        let beside = ContainerPath(Array(containers.frames.dropLast()))
        guard !before else {
            return PasteDestination(index: index, containers: beside, sibling: sibling, near: index)
        }
        // The item's own blocks after it that write nothing (the empty paragraph Return leaves) stay in it, before the
        // pasted ones.
        let near = index - 1
        var index = index
        while index < leaves.count, writesNothing(at: index), leaves[index].containers.depth > depth,
              leaves[index].containers.frames[depth].id == sibling.itemID {
            index += 1
        }
        return PasteDestination(index: index, containers: beside, sibling: sibling, near: near)
    }

    /// Inserts a fragment's blocks whole at `destination`. Pasted lists are lists of their own, joined to the lists
    /// they meet as Markdown reads them (`settleLists(aroundPasted:)`), except beside an item (`PasteDestination.sibling`),
    /// whose list the outermost pasted items join as its items, the fragment's other outermost blocks going into the
    /// pasted item before them (`FrameMapper(beside:in:near:)`).
    mutating func pasteWhole(_ fragment: DocumentFragment, at destination: PasteDestination) -> DocumentPosition {
        let index = destination.index
        var mapper = destination.sibling.map { FrameMapper(beside: $0, in: destination.containers, near: destination.near) }
            ?? FrameMapper(target: destination.containers)
        let pieces = Self.boxesAsTextInQuotes(pieces(of: fragment, mapping: &mapper)).pieces
        let new = pieces.map { newLeaf($0.kind, containers: $0.containers, content: $0.content) }
        insertLeaves(new, at: index)
        let dropped = pieces.contains(where: Self.mayShowNothing) ? dropBlankStarts(in: index..<(index + new.count)) : []
        let pasted = index..<(index + new.count - dropped.count)
        keepNumbers(ofNewLists: mapper.newLists, in: pasted)
        settleLists(aroundPasted: pasted)
        // With every block dropped, the paste ends at the start of the block that took their place.
        return pasted.isEmpty
            ? DocumentPosition(index: index, offset: 0)
            : DocumentPosition(index: pasted.upperBound - 1, offset: content(at: pasted.upperBound - 1).length)
    }
}

/// Where a paste goes when it can't join the target's text: before `index`, inside `containers`.
struct PasteDestination {
    var index: Int
    var containers: ContainerPath
    /// The item in `containers`' list the pasted items go beside, as items of its list with its marker and spacing (an
    /// item indented past a narrower one's text would read as nested in it), read near leaf `near`.
    var sibling: ListItemFrame?
    var near = 0
}

private struct PastePiece {
    var kind: LeafKind
    var containers: ContainerPath
    var content: LeafContent
}

/// Places a fragment's blocks inside the target's containers. Every frame and table gets a fresh identity in this
/// document (pasted rows are a table of their own, never rows of one they land beside), so a pasted list is a list of
/// its own, keeping its markers and numbers, until `settleLists(aroundPasted:)` joins it to a list it meets.
///
/// Pasted into a list item's text, the fragment's outermost items become items of the target's list instead: the
/// first is the target item itself when it joins the text before the paste (`joinsFirst`), and each other one follows
/// the one before. The fragment's other blocks go into the item they follow, as they went into the target item before
/// any did. Once one item follows the target item (`hasLeftItem`), Markdown can't go back into that.
private struct FrameMapper {
    let target: ContainerPath
    /// The target's innermost container, when it's a list item, and its depth.
    let item: (frame: ListItemFrame, depth: Int)?
    /// The leaf the paste lands in, near which the target's list's numbering is read.
    private let targetIndex: Int
    private var identities: [UInt64: UInt64] = [:]
    private var paths: [PathKey: ContainerPath] = [:]
    private var tables: [ObjectIdentifier: TableShape] = [:]
    /// The items outermost pasted items became, by their identity in the fragment.
    private var siblings: [UInt64: ListItemFrame] = [:]
    /// The item the last of them became: the one the blocks after it go into.
    private var current: ListItemFrame?
    /// The lists made for the fragment's: their numbers are the fragment's own, not changed by the paste.
    private(set) var newLists: Set<UInt64> = []
    /// Whether a block went into the target item itself (before any pasted item followed it).
    private(set) var wroteIntoItem = false

    var hasLeftItem: Bool {
        current.map { $0.itemID != item?.frame.itemID } ?? false
    }

    private struct PathKey: Hashable {
        let path: ObjectIdentifier
        let item: UInt64?
    }

    /// A mapper placing blocks inside `target`, as whole blocks are.
    init(target: ContainerPath) {
        self.target = target
        item = nil
        targetIndex = 0
    }

    /// A mapper placing whole blocks beside item `sibling`, in `containers`: the outermost pasted items are items of its
    /// list, as they would be pasted at either end of its text (leaf `index`'s, near which its list's numbering is
    /// read). Placed before it, they're numbered once a save renumbers the list.
    init(beside sibling: ListItemFrame, in containers: ContainerPath, near index: Int) {
        target = ContainerPath(containers.frames + [.listItem(sibling)])
        item = (sibling, containers.depth)
        targetIndex = index
    }

    /// A mapper for a paste into the text of leaf `index`, inside `target`.
    init(target: ContainerPath, at index: Int, joinsFirst: Bool, in fragment: DocumentFragment) {
        self.target = target
        targetIndex = index
        guard case .listItem(let targetItem) = target.frames.last else {
            item = nil
            return
        }
        item = (targetItem, target.depth - 1)
        if joinsFirst, case .listItem(let first) = fragment.document.leaves.first?.containers.frames.first {
            siblings[first.itemID] = targetItem
            current = targetItem
        }
    }

    mutating func kind(for kind: LeafKind, in document: inout MarkdownDocument) -> LeafKind {
        guard case .tableRow(let row) = kind else {
            return kind
        }
        let key = ObjectIdentifier(row.table)
        let table = tables[key] ?? TableShape(id: document.makeIdentifier(), alignments: row.table.alignments)
        tables[key] = table
        return .tableRow(TableRowInfo(table: table, role: row.role))
    }

    mutating func containers(for relative: ContainerPath, in document: inout MarkdownDocument) -> ContainerPath {
        let frames = relative.frames
        if let item, case .listItem(let pasted) = frames.first {
            let sibling = siblings[pasted.itemID] ?? document.newItem(after: current ?? item.frame, near: targetIndex, task: pasted.task)
            siblings[pasted.itemID] = sibling
            current = sibling
            if item.frame.marker.isOrdered {
                document.restructuredLists.insert(item.frame.listID)
            }
            return ContainerPath(Array(target.frames.prefix(item.depth)) + [.listItem(sibling)] + frames.dropFirst().map { remap($0, &document) })
        }
        if let item, current.map({ $0.itemID == item.frame.itemID }) ?? true {
            wroteIntoItem = true
        }
        let key = PathKey(path: ObjectIdentifier(relative), item: current?.itemID)
        if let mapped = paths[key] {
            return mapped
        }
        var base = target.frames
        if let item, let current {
            base = Array(base.prefix(item.depth)) + [.listItem(current)]
        }
        let path = ContainerPath(base + frames.map { remap($0, &document) })
        paths[key] = path
        return path
    }

    private mutating func remap(_ frame: ContainerFrame, _ document: inout MarkdownDocument) -> ContainerFrame {
        switch frame {
        case .quote(let id):
            return .quote(id: identity(id, &document))
        case .listItem(let item):
            let list = identity(item.listID, &document)
            newLists.insert(list)
            return .listItem(item.reidentified(itemID: identity(item.itemID, &document), listID: list))
        }
    }

    private mutating func identity(_ id: UInt64, _ document: inout MarkdownDocument) -> UInt64 {
        if let mapped = identities[id] {
            return mapped
        }
        let new = document.makeIdentifier()
        identities[id] = new
        return new
    }
}
