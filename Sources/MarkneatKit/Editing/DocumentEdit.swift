import Foundation

/// A place in a document: a leaf's index and a UTF-16 offset into the text it displays (`PlainTextProjection`).
public struct DocumentPosition: Sendable, Hashable, Comparable {
    public var index: Int
    public var offset: Int

    public init(index: Int, offset: Int) {
        self.index = index
        self.offset = offset
    }

    public static func < (lhs: DocumentPosition, rhs: DocumentPosition) -> Bool {
        (lhs.index, lhs.offset) < (rhs.index, rhs.offset)
    }
}

/// The edits the editor makes, as operations on the model.
///
/// None of them records an inverse: the document's leaves are a persistent B-tree, so undo keeps the document from
/// before an edit, which shares every node the edit didn't touch. Leaves an edit creates get `.automatic` trivia, and
/// a leaf whose predecessor or containers change has its prefixes rewritten (`LeafBody.moved`), so saving writes
/// markers and separators that fit where it now sits.
extension MarkdownDocument {
    /// What the leaf at `index` holds now.
    public func content(at index: Int) -> LeafContent {
        LeafContentReader.content(of: leaves[index], in: self)
    }

    public mutating func replaceContent(at index: Int, with content: LeafContent) {
        replaceContent(at: index, with: content, keepingPrefixes: true)
    }

    /// Replaces the leaf's content, keeping the prefixes its lines were written with when `keepingPrefixes`. Callers
    /// that just changed the leaf's kind pass `false` unless both kinds keep them: code's indent, kept for a
    /// paragraph, would make it code again. A caller that knows the definitions don't change passes
    /// `rereadingDefinitions: false`.
    mutating func replaceContent(at index: Int, with content: LeafContent, keepingPrefixes: Bool, rereadingDefinitions: Bool = true) {
        var leaf = leaves[index]
        // Empty as written, which a save leaves an emptied item's first block, not empty from an edit since.
        let wasWrittenEmpty = if case .edited = leaf.body { false } else { leaf.kind == .paragraph && leaf.summary.displayLength == 0 }
        let prefixes = keepingPrefixes ? linePrefixes(of: leaf) : nil
        leaf.body = .edited(EditedBody(content: content, prefixes: prefixes, hiddenCells: hiddenCells(of: leaf), writtenIn: writtenIn(leaf)))
        leaf.summary = Self.summary(of: content)
        let wasReference = leaf.kind == .raw(.referenceDefinition)
        if wasReference || leaf.kind == .raw(.footnoteDefinition), let reason = Self.definitionReason(of: content) {
            // `[^1]: note` typed into `[1]: note` is a link's definition now, and the other way round.
            leaf.kind = .raw(reason)
        }
        unfencingCode(&leaf)
        leaves[index] = leaf
        if wasWrittenEmpty {
            separateFromEmptiedItem(after: index)
        }
        // A footnote, before and after, defines no link.
        if rereadingDefinitions, wasReference || leaf.kind == .raw(.referenceDefinition) {
            definitionsChanged()
        }
    }

    /// An item's first paragraph at `index`, written empty, given content (text, as it mostly is): the block after it
    /// in the item has no blank line before it (none, or a nested item's marker line), as one would have ended the
    /// item while the paragraph wrote its marker alone (as a save writes an emptied item), and is placed under text
    /// now (`predecessorChanged`): the separator `TriviaPolicy` picks, the blank line a loose item has between blocks,
    /// and the one a marker alone needs under text. A file read as it was never has a block in an item right after an
    /// empty first paragraph of its own, so nothing else changes; one emptied by an edit since keeps what the file had.
    private mutating func separateFromEmptiedItem(after index: Int) {
        let next = index + 1
        guard let item = itemOpened(at: index), next < leaves.count else {
            return
        }
        let depth = leaves[index].containers.depth
        guard leaves[next].containers.frames.count >= depth, leaves[next].containers.frames[depth - 1].id == item.itemID else {
            return
        }
        predecessorChanged(at: next)
    }

    /// The cells of a body row past its table's columns, as written (`EditedBody.hiddenCells`). A header has none: its
    /// cells are the columns, so a row made the header (`repairTables`) leaves its extras behind.
    private func hiddenCells(of leaf: Leaf) -> [String] {
        guard case .tableRow(let row) = leaf.kind, row.role == .body else {
            return []
        }
        if case .edited(let body) = leaf.body {
            return body.hiddenCells
        }
        guard let text = LeafContentReader.extractedText(of: leaf, in: self) else {
            return []
        }
        let bytes = Array(text.utf8)
        return GFMTableSplitter.cells(in: bytes).dropFirst(row.table.alignments.count).map { String(utf8: bytes[$0]) }
    }

    /// The containers the file wrote `leaf`'s lines in (`EditedBody.writtenIn`).
    private func writtenIn(_ leaf: Leaf) -> ContainerPath? {
        switch leaf.body {
        case .source:
            leaf.containers
        case .moved(_, let prefixedFor):
            prefixedFor
        case .edited(let body):
            body.writtenIn
        }
    }

    /// The prefixes a paragraph's or heading's lines are written with, kept for its edited lines (read once, at the
    /// first edit, and carried through later ones).
    private func linePrefixes(of leaf: Leaf) -> LinePrefixes? {
        guard leaf.kind.keepsLinePrefixes else {
            return nil
        }
        switch leaf.body {
        case .source(let range):
            return LinePrefixes.read(range, containers: leaf.containers, in: source)
        case let .moved(range, prefixedFor):
            return LinePrefixes.read(range, containers: prefixedFor, in: source)
        case .edited(let body):
            return body.prefixes
        }
    }

    /// Inserts new leaves before `index`, in `containers`. Returns their indices.
    @discardableResult
    public mutating func insert(_ blocks: [(kind: LeafKind, content: LeafContent)], at index: Int, containers: ContainerPath) -> Range<Int> {
        var new: [Leaf] = []
        for block in blocks {
            new.append(newLeaf(block.kind, containers: containers, content: block.content))
        }
        insertLeaves(new, at: index)
        return index..<(index + blocks.count)
    }

    /// Removes the leaves in `range`, leaving the rest of an item whose first block went in it: a paste puts blocks in
    /// its place, and keys remove empty blocks and table rows. Selected blocks deleted go through `deleteBlocks(_:)`.
    public mutating func delete(_ range: Range<Int>) {
        removeLeaves(range)
        joinAdjacentLists(at: range.lowerBound)
        repairTables(near: range.lowerBound)
    }

    /// Moves leaves to before `destination` (an index from before the move). Each moved leaf's first `depth` frames
    /// are replaced by `containers`, so a block joins the containers it's dropped among and keeps any nested in it.
    public mutating func move(_ range: Range<Int>, to destination: Int, replacingFrames depth: Int, with containers: ContainerPath) {
        guard !range.isEmpty, destination < range.lowerBound || destination > range.upperBound else {
            return
        }
        let moved = leaves.elements(in: range).map { leaf in
            var leaf = leaf
            leaf.trivia = .automatic
            leaf.body = Self.reprefixed(leaf.body, from: leaf.containers)
            leaf.containers = ContainerPath(containers.frames + leaf.containers.frames.dropFirst(depth))
            return leaf
        }
        removeLeaves(range, rereadingDefinitions: false)
        insertLeaves(moved, at: destination > range.upperBound ? destination - range.count : destination, rereadingDefinitions: false)
        if moved.contains(where: { $0.kind == .raw(.referenceDefinition) }) {
            definitionsChanged()
        }
    }

    /// Turns the leaf at `index` into another kind of block, converting its content: inline kinds get inline text,
    /// text kinds plain text, and dividers and empty containers nothing.
    public mutating func changeKind(at index: Int, to kind: LeafKind) {
        let content = content(at: index)
        let keepsPrefixes = leaves[index].kind.keepsLinePrefixes && kind.keepsLinePrefixes
        setKind(at: index, kind)
        replaceContent(at: index, with: Self.convert(content, to: kind), keepingPrefixes: keepsPrefixes)
        // A heading turned paragraph merges into an adjacent paragraph unless something separates them.
        separatorMayChange(at: index)
        separatorMayChange(at: index + 1)
    }

    /// Deletes the text from `start` to `end`. Leaves strictly between go, and the two ends join, the first's kind
    /// winning, where the first can take the other's text: not a divider, a table row, or an empty container, nor a
    /// code or other text block a paragraph's links or images would join. Returns where the caret goes.
    ///
    /// `whole` holds the leaves (by index) shown as something other than their text, such as rendered HTML, whose
    /// offsets count in text nobody sees: an end in one joins nothing, as a divider's doesn't, so its source never becomes
    /// another block's text, nor another block's text its source.
    @discardableResult
    public mutating func delete(from start: DocumentPosition, to end: DocumentPosition, whole: Set<Int> = []) -> DocumentPosition {
        var ended: ContainerPath?
        return delete(from: start, to: end, whole: whole, settling: true, ended: &ended)
    }

    /// `delete(from:to:whole:)`, which settles what's left of the items the joined end was in (`settleItems`) and joins
    /// the lists that meet, unless not `settling`: the end's containers go in `ended` instead, for a caller typing more
    /// lines at the joint (`replaceText`) to settle once they're in, so the rest follows the last, and join the lists.
    mutating func delete(
        from start: DocumentPosition,
        to end: DocumentPosition,
        whole: Set<Int>,
        settling: Bool,
        ended: inout ContainerPath?
    ) -> DocumentPosition {
        let (start, end) = (min(start, end), max(start, end))
        // Lists the deleted blocks stood between now meet, and may read as one: once what's left of the end's items has
        // settled, which may lift a list between them (the caller joins them then, not `settling`).
        defer {
            if settling {
                joinLists(meetingAt: start.index)
            }
        }
        guard start.index < end.index else {
            return delete(within: start.index, from: start.offset, to: end.offset, shownWhole: whole.contains(start.index))
        }
        let first = content(at: start.index)
        let last = content(at: end.index)
        let head = first.slice(0..<min(max(start.offset, 0), first.length))
        let tail = last.slice(min(max(end.offset, 0), last.length)..<last.length)
        let kind = leaves[start.index].kind
        // A table that loses its header with rows left over gets one back.
        defer { repairTables(near: start.index) }
        let endKind = leaves[end.index].kind
        let joinsStart = kind.holdsText && !whole.contains(start.index)
        let joinsEnd = endKind.holdsText && !whole.contains(end.index)
        let apart = joinsStart && joinsEnd && Self.keepsApart(kind, from: endKind, tail: tail)
        if joinsStart, joinsEnd, let joint = joiningCutHTML(from: start, to: end, head: head, tail: tail, apart: apart) {
            return joint
        }
        guard joinsStart, joinsEnd, !apart else {
            // A divider, table row, empty container, or block shown whole can't join text: it goes when the selection
            // covers it whole, and otherwise stays as it is; the other end keeps what wasn't selected. Kept apart, the
            // text block goes when nothing's left of it, the caret going to the rest of the paragraph.
            let removesEnd = !joinsEnd && end.offset >= last.length
            // Only what changed, so a selection of no more than the space between them leaves both as they were.
            if joinsEnd, tail.length < last.length {
                replaceContent(at: end.index, with: tail)
            }
            if joinsStart, head.length < first.length {
                replaceContent(at: start.index, with: head)
            }
            let removesStart = apart ? head.length == 0 : !joinsStart && start.offset == 0
            removeLeaves((start.index + 1)..<(removesEnd ? end.index + 1 : end.index))
            if removesStart, removesEnd, whole.contains(start.index) || whole.contains(end.index) {
                // Nothing's left of either end: as for one block shown whole, an empty paragraph takes their place.
                emptyParagraph(replacing: start.index)
                return DocumentPosition(index: start.index, offset: 0)
            }
            if removesStart {
                removeLeaves(start.index..<(start.index + 1))
                return DocumentPosition(index: start.index, offset: 0)
            }
            if apart {
                literalizingCutHTML(at: start.index, head: head, cutFrom: first.length)
            }
            return DocumentPosition(index: start.index, offset: head.length)
        }
        let endContainers = leaves[end.index].containers
        removeLeaves((start.index + 1)..<(end.index + 1))
        replaceContent(at: start.index, with: Self.join(head, tail, as: kind))
        settle(endContainers, joinedInto: start.index, now: settling, ended: &ended)
        return DocumentPosition(index: start.index, offset: head.length)
    }

    /// `delete(from:to:whole:)` within the leaf at `index`, between two offsets in it.
    private mutating func delete(within index: Int, from lower: Int, to upper: Int, shownWhole: Bool) -> DocumentPosition {
        let content = content(at: index)
        let lower = min(max(lower, 0), content.length)
        let upper = min(max(upper, lower), content.length)
        if case .cells = content {
            // A row keeps its cells: what's deleted comes out of each one it covers.
            deleteInRow(lower..<upper, at: index)
            return DocumentPosition(index: index, offset: lower)
        }
        if shownWhole {
            // Covered, it gives way to an empty paragraph, as a block's text deleted leaves the block, for what's typed or
            // pasted over it; otherwise none of it goes.
            guard lower == 0, upper == content.length else {
                return DocumentPosition(index: index, offset: lower)
            }
            emptyParagraph(replacing: index)
            return DocumentPosition(index: index, offset: 0)
        }
        replaceContent(at: index, with: Self.join(content.slice(0..<lower), content.slice(upper..<content.length), as: leaves[index].kind))
        return DocumentPosition(index: index, offset: lower)
    }

    // MARK: Leaves

    /// An empty paragraph, in the same containers, in place of the leaf at `index`.
    private mutating func emptyParagraph(replacing index: Int) {
        let paragraph = newLeaf(.paragraph, containers: leaves[index].containers, content: .inline(.empty))
        removeLeaves(index..<(index + 1))
        insertLeaves([paragraph], at: index)
    }

    mutating func newLeaf(_ kind: LeafKind, containers: ContainerPath, content: LeafContent) -> Leaf {
        Leaf(
            id: makeBlockID(),
            kind: kind,
            containers: containers,
            trivia: .automatic,
            body: .edited(EditedBody(content: content)),
            summary: Self.summary(of: content)
        )
    }

    /// Inserts leaves and rewrites the prefixes of the leaf after them. A move, which removes the leaves first, reads the
    /// definitions once, past both (`rereadingDefinitions: false`): in between, a moved one is undefined, and reading
    /// that would update every block naming it twice over.
    mutating func insertLeaves(_ new: [Leaf], at index: Int, rereadingDefinitions: Bool = true) {
        if index == leaves.count {
            documentEndChanged()
        }
        let neighbors = [index - 1, index].filter(leaves.indices.contains).map { leaves[$0].containers }
        leaves.insert(contentsOf: new, at: index)
        markRestructuredLists(changing: new.map(\.containers), besides: neighbors)
        predecessorChanged(at: index + new.count)
        if rereadingDefinitions, new.contains(where: { $0.kind == .raw(.referenceDefinition) }) {
            definitionsChanged()
        }
    }

    mutating func removeLeaves(_ range: Range<Int>, rereadingDefinitions: Bool = true) {
        guard !range.isEmpty else {
            return
        }
        let removed = leaves.elements(in: range)
        if range.upperBound == leaves.count {
            documentEndChanged()
        }
        leaves.removeSubrange(range)
        let neighbors = [range.lowerBound - 1, range.lowerBound].filter(leaves.indices.contains).map { leaves[$0].containers }
        markRestructuredLists(changing: removed.map(\.containers), besides: neighbors)
        if range.lowerBound < leaves.count {
            predecessorChanged(at: range.lowerBound)
        } else if let last = leaves.indices.last {
            // Nothing follows anymore; rewriting the new last leaf has saving check how it reads without what went.
            var leaf = leaves[last]
            leaf.body = Self.reprefixed(leaf.body, from: leaf.containers)
            leaves[last] = leaf
        }
        if rereadingDefinitions, removed.contains(where: { $0.kind == .raw(.referenceDefinition) }) {
            definitionsChanged()
        }
    }

    /// The last leaf changed, so what followed it (a quote's closing `>`, say) may not fit after the new one: past any
    /// blank lines, the end of the document is left for saving to write.
    private mutating func documentEndChanged() {
        if !bytes(of: epilogue).allSatisfy(LineClassifier.isSpaceOrNewline) {
            epilogue = .automatic
        }
    }

    /// Records the ordered lists that gained or lost an item: those of the `changed` paths' items that `neighbors` (the
    /// containers of the leaves on either side, which an item spanning the change would also hold) don't share.
    private mutating func markRestructuredLists(changing changed: [ContainerPath], besides neighbors: [ContainerPath]) {
        let neighborItems = Set(neighbors.flatMap { $0.frames.map(\.id) })
        for path in changed {
            for case .listItem(let item) in path.frames where item.marker.isOrdered && !neighborItems.contains(item.itemID) {
                restructuredLists.insert(item.listID)
            }
        }
    }

    mutating func setKind(at index: Int, _ kind: LeafKind) {
        guard leaves[index].kind != kind else {
            return
        }
        var leaf = leaves[index]
        let definition = leaf.kind == .raw(.referenceDefinition) || kind == .raw(.referenceDefinition)
        leaf.kind = kind
        leaves[index] = leaf
        // A kind given since is what it is, not code a save fenced.
        indentedCodeWrittenFenced.remove(leaf.id)
        if definition {
            definitionsChanged()
        }
    }

    mutating func setContainers(at index: Int, _ containers: ContainerPath) {
        var leaf = leaves[index]
        let old = leaf.containers
        leaf.body = Self.reprefixed(leaf.body, from: leaf.containers)
        leaf.containers = containers
        leaves[index] = leaf
        if index == leaves.count - 1, old.frames.map(\.id) != containers.frames.map(\.id) {
            // Blank lines after the last block, written under its old containers' prefixes, could read as more of it.
            // (A list relabeled or renumbered keeps them.)
            documentEndChanged()
        }
        // The items it leaves, and the ones it joins, gain or lose a block; either can appear or disappear.
        let neighbors = [index - 1, index + 1].filter(leaves.indices.contains).map { leaves[$0].containers }
        markRestructuredLists(changing: [old], besides: neighbors + [containers])
        markRestructuredLists(changing: [containers], besides: neighbors)
        // A separator ending in the marker of an item the leaf no longer opens would write that marker again.
        separatorMayChange(at: index)
    }

    /// The leaf at `index` follows a different leaf now. That can change which of its containers open on its first
    /// line (and so which markers it writes) and whether a list before it would swallow it, so saving rewrites its
    /// prefixes; and with no separator of its own (it was first, or followed a tight list item), it gets the one
    /// `TriviaPolicy` picks.
    mutating func predecessorChanged(at index: Int) {
        guard index < leaves.count else {
            return
        }
        separatorMayChange(at: index, isNewFirst: index == 0)
        var leaf = leaves[index]
        leaf.body = Self.reprefixed(leaf.body, from: leaf.containers)
        leaves[index] = leaf
    }

    /// Lets `TriviaPolicy` pick the separator before the leaf at `index` when the one it has may not fit anymore: none
    /// at all, one ending in the marker line of an item it may no longer open, or the previous first leaf's, which
    /// would put a blank line at the top of the file.
    mutating func separatorMayChange(at index: Int, isNewFirst: Bool = false) {
        guard leaves.indices.contains(index) else {
            return
        }
        var leaf = leaves[index]
        let trivia = bytes(of: leaf.trivia)
        var lines = trivia
        while let last = lines.last, last == 10 || last == 13 {
            lines = lines.dropLast()
        }
        let lastLine = lines.split(separator: 10, omittingEmptySubsequences: false).last ?? []
        let isMarkerLine = LineClassifier.isMarkerOnly(lastLine)
        if isNewFirst || trivia.isEmpty || isMarkerLine {
            leaf.trivia = .automatic
            if isMarkerLine {
                // The marker moves from the separator to the leaf's own first line.
                leaf.body = Self.reprefixed(leaf.body, from: leaf.containers)
            }
            leaves[index] = leaf
        }
    }

    /// A new item after `item` (in the leaf at `index`): it repeats the number when the list repeats one (`1.` on every
    /// item), and counts on otherwise.
    mutating func newItem(after item: ListItemFrame, near index: Int, task: Bool?) -> ListItemFrame {
        var sibling = item.nextSibling(itemID: makeIdentifier(), task: task)
        if case let .ordered(start, number, delimiter) = item.marker, repeatsNumbers(of: item, near: index) {
            sibling.marker = .ordered(start: start, number: number, delimiter: delimiter)
            sibling.contentIndent = item.contentIndent
        }
        return sibling
    }

    /// Whether the nearest other item of `item`'s list carries the same number.
    func repeatsNumbers(of item: ListItemFrame, near index: Int) -> Bool {
        func otherItem(in leaf: Leaf) -> ListItemFrame? {
            leaf.containers.frames.lazy.compactMap { frame -> ListItemFrame? in
                guard case .listItem(let other) = frame, other.listID == item.listID, other.itemID != item.itemID else {
                    return nil
                }
                return other
            }.first
        }
        let nearby = stride(from: index - 1, through: max(index - 64, 0), by: -1).lazy.compactMap { otherItem(in: leaves[$0]) }.first
            ?? (index + 1..<min(index + 64, leaves.count)).lazy.compactMap { otherItem(in: leaves[$0]) }.first
        return nearby?.marker == item.marker
    }

    // MARK: Content

    static func reprefixed(_ body: LeafBody, from containers: ContainerPath) -> LeafBody {
        if case .source(let range) = body {
            return .moved(range, prefixedFor: containers)
        }
        return body
    }

    static func summary(of content: LeafContent) -> LeafSummary {
        switch content {
        case .inline, .cells:
            InlineMeasure.measureText(PlainTextProjection.text(of: content), countsWords: true)
        case .text, .none:
            InlineMeasure.measureText(PlainTextProjection.text(of: content), countsWords: false)
        }
    }

    /// `head` followed by `tail`, as a leaf of `kind` holds them.
    static func join(_ head: LeafContent, _ tail: LeafContent, as kind: LeafKind) -> LeafContent {
        switch kind {
        case .paragraph, .heading:
            .inline(head.asInline.appending(tail.asInline))
        case .code, .raw, .htmlBlock, .frontMatter:
            .text(head.asText + tail.asText)
        case .tableRow, .thematicBreak, .empty:
            head
        }
    }

    static func convert(_ content: LeafContent, to kind: LeafKind) -> LeafContent {
        switch kind {
        case .paragraph, .heading:
            .inline(content.asInline)
        case .code, .raw, .htmlBlock, .frontMatter:
            .text(content.asSourceText)
        case .tableRow(let row):
            row.role == .delimiter ? .none : .cells([content.asInline] + Array(repeating: .empty, count: max(row.table.alignments.count - 1, 0)))
        case .thematicBreak, .empty:
            .none
        }
    }
}
