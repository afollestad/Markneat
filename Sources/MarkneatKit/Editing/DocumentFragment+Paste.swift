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
    /// it or over all its text, the second half and the rest of the target item go with the last pasted block, since Markdown
    /// can't go back into an item after another of its list (pasted before all of the item, the item just starts after them). Table
    /// rows, dividers, and empty containers never join text, so a table pasted mid-paragraph lands between its halves;
    /// nor does a footnote the fragment ends with join the second half, which would become part of the note.
    /// Returns the position after the pasted content.
    ///
    /// The fragment's markers read through the notes the destination defines and those it brings
    /// (`settlingFootnotes(into:bringingOwn:)`), one labelled as a note of the destination's taking a label of its own
    /// first (`renamingFootnotes(definedIn:exceptFirst:)`); a note of its own that the paste didn't keep a definition,
    /// its first block's text joining the target's before it, leaves its markers text again
    /// (`unsettlingFootnotes(_:ending:)`).
    @discardableResult
    public mutating func paste(_ fragment: DocumentFragment, at position: DocumentPosition) -> DocumentPosition {
        let destination = references.footnotes
        // A note the fragment starts with joins text before the paste (`join(head:to:as:)`), and is no note there.
        let joinsFirst = position.offset > 0 && leaves[position.index].kind.holdsText
        let renamed = fragment.renamingFootnotes(definedIn: references, exceptFirst: joinsFirst)
        let settled = renamed.settlingFootnotes(into: references)
        let end = pasteSettled(settled, at: position)
        return unsettlingFootnotes(settled.document.references.footnotes.subtracting(destination), ending: end)
    }

    /// Leaves text again the markers `paste(_:at:)` made for notes `brought` that the document doesn't define after it,
    /// keeping `end`, the paste's end, after the same text. Only pasted text holds such markers, all before `end` in its
    /// block: the destination's own text names no note it didn't define.
    private mutating func unsettlingFootnotes(_ brought: Set<String>, ending end: DocumentPosition) -> DocumentPosition {
        let lost = brought.subtracting(references.footnotes)
        guard !lost.isEmpty else {
            return end
        }
        let after = content(at: end.index).length - end.offset
        var before = references
        before.addFootnoteKeys(lost)
        followFootnotes(from: before)
        return DocumentPosition(index: end.index, offset: content(at: end.index).length - after)
    }

    private mutating func pasteSettled(_ settled: DocumentFragment, at position: DocumentPosition) -> DocumentPosition {
        let target = leaves[position.index]
        let content = content(at: position.index)
        // A divider has no text, so the offset alone says which side of it the paste goes.
        let side = position
        let position = DocumentPosition(index: position.index, offset: min(max(position.offset, 0), content.length))
        // The line break a copy ended right after comes back before text (a cut pasted back where it was), not at a
        // block's end, where the copy left it out rather than end the block with a `<br>`, nor at a line's (before a soft
        // break or a space, which it would take the place of), nor where the fragment goes in whole, nor in HTML's source.
        let copied = settled
        let restores = target.kind.holdsInlineText || target.kind.isCode
        let fragment = restores && Self.textFollows(position.offset, in: content) ? settled.restoringTrailingBreak : settled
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
        var pieces = pieces(of: fragment.document, mapping: &mapper)
        // The second half stays where the target is, unless the paste left the target's item after writing in it: then
        // it goes with the last pasted block. (Pasted before all of the item, the item just starts after them, but pasted
        // over all its text, it has none left to start with.)
        let leavesItem = mapper.hasLeftItem
            && (head.length > 0 || tail.length == 0 || mapper.wroteIntoItem || itemOpens(before: position.index, mapper.item))
        var end = Self.join(head: head, tail: tail, to: &pieces, as: target, leavingItem: leavesItem)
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

    /// `pieces` with `head` and `tail`, the target's text before and after the paste, joined onto them
    /// (`join(head:to:as:)`, `join(tail:to:as:in:fillingEmpty:)`): the tail in the last pasted block's containers where
    /// the paste is `leavingItem`, else the target's. Returns where the pasted content ends, by piece.
    ///
    /// Pasted into one block's text, it goes in as typed there would: an autolink it lands in or at the end of follows it, as
    /// GFM reads the text (`456` pasted over `123` in `…/ABC-123` links `…/ABC-456`), rather than keeping its old address
    /// over the text before the paste and leaving the paste plain after it (`InlineContent.followingPaste(_:)`). So does
    /// one before the first of several blocks pasted, whose text it then ends against, where a save wouldn't settle it.
    private static func join(
        head: LeafContent,
        tail: LeafContent,
        to pieces: inout [PastePiece],
        as target: Leaf,
        leavingItem: Bool
    ) -> DocumentPosition {
        let containers = leavingItem ? pieces[pieces.count - 1].containers : target.containers
        let headJoins = head.length > 0 && pieces[0].kind.holdsText
        if head.length > 0 {
            join(head: head, to: &pieces, as: target)
        }
        let last = pieces.count - 1
        let end: DocumentPosition
        // A pasted note keeps to itself: joined, the rest of the target would be the note's. (The last piece is pasted
        // unless it's the target's own text, a note's, that the paste went into.)
        if tail.length > 0, pieces[last].kind == .raw(.footnoteDefinition), !(headJoins && last == 0) {
            pieces.append(PastePiece(kind: target.kind, containers: containers, content: tail))
            end = DocumentPosition(index: last, offset: pieces[last].content.length)
        } else {
            end = join(tail: tail, to: &pieces, as: target.kind, in: containers, fillingEmpty: leavingItem)
        }
        // The first piece holds the paste's start, after the text before it, and its end too when it's the only one.
        if pieces.count == 1 || headJoins, case .inline(let joined) = pieces[0].content {
            pieces[0].content = .inline(joined.followingPaste(head.length..<(pieces.count == 1 ? end.offset : joined.length)))
        }
        return end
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
        insertLeaves(pieces.dropFirst().map { newLeaf(Self.placedKind(of: $0), containers: $0.containers, content: $0.content) }, at: index + 1)
    }

    /// A pasted piece's kind, or, for a definition, the sort its text now reads as, as typing reads it
    /// (`replaceContent`): the rest of a definition the paste split goes in as a piece of its kind, joined to the last
    /// pasted one or after it (`join(tail:to:as:in:fillingEmpty:)`), though what's pasted before it may open the other
    /// sort.
    private static func placedKind(of piece: PastePiece) -> LeafKind {
        guard piece.kind.isDefinition, let reason = definitionReason(of: piece.content) else {
            return piece.kind
        }
        return .raw(reason)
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

    /// `blocks`' leaves placed by `mapper`, each with fresh identities.
    private mutating func pieces(of blocks: MarkdownDocument, mapping mapper: inout FrameMapper) -> [PastePiece] {
        var pieces: [PastePiece] = []
        for (index, leaf) in blocks.leaves.enumerated() {
            let mapped = mapper.containers(for: leaf.containers, in: &self)
            let kind = mapper.kind(for: leaf.kind, in: &self)
            pieces.append(PastePiece(kind: kind, containers: mapped, content: blocks.content(at: index)))
        }
        return pieces
    }

    /// `blocks`' leaves as new leaves of this document inside `containers`, each one's content passed through `content`,
    /// mapped as a paste maps a fragment's blocks; the caller inserts them. Unlike a paste, nothing splits or joins the
    /// lists they land beside (`splitList`, `joinAdjacentLists`), so only for a copy that is shown and never saved
    /// (`gatheringFootnotes()`).
    mutating func newLeaves(of blocks: MarkdownDocument, inside containers: ContainerPath, content: (LeafContent) -> LeafContent) -> [Leaf] {
        var mapper = FrameMapper(target: containers)
        return pieces(of: blocks, mapping: &mapper).map { newLeaf($0.kind, containers: $0.containers, content: content($0.content)) }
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

    /// Inserts a fragment's blocks whole at `destination`. Pasted lists are lists of their own, joined to the lists
    /// they meet as Markdown reads them (`settleLists(aroundPasted:)`), except beside an item (`PasteDestination.sibling`),
    /// whose list the outermost pasted items join as its items, the fragment's other outermost blocks going into the
    /// pasted item before them (`FrameMapper(beside:in:near:)`).
    mutating func pasteWhole(_ fragment: DocumentFragment, at destination: PasteDestination) -> DocumentPosition {
        let index = destination.index
        var mapper = destination.sibling.map { FrameMapper(beside: $0, in: destination.containers, near: destination.near) }
            ?? FrameMapper(target: destination.containers)
        let pieces = Self.boxesAsTextInQuotes(pieces(of: fragment.document, mapping: &mapper)).pieces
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
