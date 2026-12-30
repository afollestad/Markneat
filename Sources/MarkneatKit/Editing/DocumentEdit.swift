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

    /// The text the leaf at `index` displays, `PlainTextProjection.text(of: content(at:))`, read without what only
    /// styles it (`LeafContentReader.displayText(of:in:)`).
    public func displayText(at index: Int) -> String {
        LeafContentReader.displayText(of: leaves[index], in: self)
    }

    public mutating func replaceContent(at index: Int, with content: LeafContent) {
        replaceContent(at: index, with: content, keepingPrefixes: true)
    }

    /// Replaces the leaf's content, keeping the prefixes its lines were written with when `keepingPrefixes`. Callers
    /// that just changed the leaf's kind pass `false` unless both kinds keep them: code's indent, kept for a
    /// paragraph, would make it code again. A caller that knows the definitions don't change passes
    /// `rereadingDefinitions: false`.
    /// `summary`, where given, is `content`'s, counted already.
    mutating func replaceContent(
        at index: Int, with content: LeafContent, keepingPrefixes: Bool, rereadingDefinitions: Bool = true, summary: LeafSummary? = nil
    ) {
        var leaf = leaves[index]
        // Empty as written, which a save leaves an emptied item's first block, not empty from an edit since.
        // Blank lines as written (or an item's marker alone), which a save leaves an emptied block, not empty from an
        // edit since, nor text that shows nothing (an anchor's `<a name="x"></a>`).
        let wroteBlankLines = if case .edited = leaf.body { false } else { leaf.kind == .paragraph && writesBlankLines(leaf) }
        // Of what a note says, the definitions hold only its labels: an edit that leaves them as they were (typing in its
        // body) reads no definition again.
        let labelsBefore = rereadingDefinitions && leaf.kind.isDefinition ? footnoteLabels(of: leaf) : nil
        let prefixes = keepingPrefixes ? linePrefixes(of: leaf) : nil
        let written = written(leaf)
        let body = EditedBody(content: content, prefixes: prefixes, hiddenCells: hiddenCells(of: leaf), writtenIn: written.in, writtenAt: written.at)
        leaf.body = .edited(body)
        leaf.summary = summary ?? Self.summary(of: content)
        let wasReference = leaf.kind == .raw(.referenceDefinition)
        if leaf.kind.isDefinition, let reason = Self.definitionReason(of: content) {
            // `[^1]: note` typed into `[1]: note` is a link's definition now, and the other way round.
            leaf.kind = .raw(reason)
        }
        unfencingCode(&leaf)
        leaves[index] = leaf
        if wroteBlankLines {
            separateFromEmptiedItem(after: index)
        } else if leaf.kind.isDefinition {
            separateFromDefinition(after: index)
        }
        let footnotesChanged = labelsBefore.map { $0 != footnoteLabels(of: leaf) } == true
        let linkChanged = wasReference || leaf.kind == .raw(.referenceDefinition)
        if rereadingDefinitions, linkChanged || footnotesChanged {
            definitionsChanged(readingLinks: linkChanged, readingFootnotes: footnotesChanged)
        }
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

    /// The containers the file wrote `leaf`'s lines in, and those lines (`EditedBody.writtenIn`, `writtenAt`).
    private func written(_ leaf: Leaf) -> (in: ContainerPath?, at: Range<Int>?) {
        switch leaf.body {
        case .source(let range):
            (leaf.containers, range)
        case let .moved(range, prefixedFor):
            (prefixedFor, range)
        case .edited(let body):
            (body.writtenIn, body.writtenAt)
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

    /// Removes the leaves in `range`, leaving the rest of an item whose first block went in it: a paste over them puts
    /// blocks in its place (`paste(_:overBlocks:)`), and keys remove table rows and blocks nothing is nested under. Other
    /// blocks deleted go through `deleteBlocks(_:)`.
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
        // A footnote's label is defined wherever its leaf is; a link's definition, only the first of a label's.
        if moved.contains(where: { $0.kind == .raw(.referenceDefinition) }) {
            definitionsChanged(readingFootnotes: false)
        }
    }

    /// Turns the leaf at `index` into another kind of block, converting its content: inline kinds get inline text,
    /// text kinds plain text, and dividers and empty containers nothing.
    public mutating func changeKind(at index: Int, to kind: LeafKind) {
        changeKind(at: index, to: kind, with: Self.convert(content(at: index), to: kind))
    }

    /// Turns the leaf at `index` into another kind of block holding `content`, for a caller that makes the new content
    /// itself: converted first, a long paragraph's lines were each written out only to be thrown away.
    mutating func changeKind(at index: Int, to kind: LeafKind, with content: LeafContent) {
        let keepsPrefixes = leaves[index].kind.keepsLinePrefixes && kind.keepsLinePrefixes
        setKind(at: index, kind)
        replaceContent(at: index, with: content, keepingPrefixes: keepsPrefixes)
        // A heading turned paragraph merges into an adjacent paragraph unless something separates them.
        separatorMayChange(at: index)
        separatorMayChange(at: index + 1)
    }

    /// Deletes the text from `start` to `end`. Leaves strictly between go, and the two ends join, the first's kind
    /// winning, where the first can take the other's text: not a divider, a table row, or an empty container, nor a
    /// code or other text block a paragraph's links, images or footnote markers would join. Returns where the caret
    /// goes, never past the document's end: blocks taken whole to it (a divider, a table, and the delimiter row a
    /// header's repair takes with it) leave an empty paragraph in the first one's containers, where what's typed or
    /// pasted over them goes, rather than at the end of the block before, which it would join.
    ///
    /// `whole` holds the leaves (by index) shown as something other than their text, such as rendered HTML, whose
    /// offsets count in text nobody sees: an end in one joins nothing, as a divider's doesn't, so its source never becomes
    /// another block's text, nor another block's text its source.
    ///
    /// `replacement`, what goes in at the position returned: for text or a key, blocks taken whole right before a divider
    /// leave an empty paragraph too. Otherwise the position is the divider's, which takes no caret.
    @discardableResult
    public mutating func delete(
        from start: DocumentPosition, to end: DocumentPosition, whole: Set<Int> = [], for replacement: DeletionReplacement? = nil
    ) -> DocumentPosition {
        var ended: ContainerPath?
        return delete(from: start, to: end, whole: whole, settling: ItemSettling(replacement), ended: &ended)
    }

    /// `delete(from:to:whole:)`, which settles what's left of the items the end was in (`settleItems`) and joins
    /// the lists that meet, unless `settling` is `.byCaller`: the end's containers go in `ended` instead, for a caller typing
    /// more lines at the joint (`replaceText`) to settle once they're in, so the rest follows the last, and join the lists.
    mutating func delete(
        from start: DocumentPosition, to end: DocumentPosition, whole: Set<Int>, settling: ItemSettling, ended: inout ContainerPath?
    ) -> DocumentPosition {
        let first = min(start, end).index
        let containers = first < leaves.count ? leaves[first].containers : .root
        let position = deleteText(from: start, to: end, whole: whole, settling: settling, ended: &ended)
        // Checked once the tables are repaired: a header taken to the end leaves its delimiter row, which goes then.
        guard position.index >= leaves.count else {
            return position
        }
        insert([(kind: .paragraph, content: .inline(.empty))], at: leaves.count, containers: containers)
        return DocumentPosition(index: leaves.count - 1, offset: 0)
    }

    private mutating func deleteText(
        from start: DocumentPosition, to end: DocumentPosition, whole: Set<Int>, settling: ItemSettling, ended: inout ContainerPath?
    ) -> DocumentPosition {
        let (start, end) = (min(start, end), max(start, end))
        // Lists the deleted blocks stood between now meet, and may read as one: once what's left of the end's items has
        // settled, which may lift a list between them (the caller joins them then, if `.byCaller`).
        defer {
            if settling != .byCaller {
                joinLists(meetingAt: start.index)
            }
        }
        guard start.index < end.index else {
            return delete(within: start.index, from: start.offset, to: end.offset, shownWhole: whole.contains(start.index))
        }
        let (first, last) = (content(at: start.index), content(at: end.index))
        let head = first.slice(0..<min(max(start.offset, 0), first.length))
        let tail = last.slice(min(max(end.offset, 0), last.length)..<last.length)
        let (kind, endKind) = (leaves[start.index].kind, leaves[end.index].kind)
        // A header left with no rows of its own right before another table, which `settleItems` takes for that table's.
        defer { repairTables(near: start.index) }
        let joinsStart = kind.holdsText && !whole.contains(start.index)
        let joinsEnd = endKind.holdsText && !whole.contains(end.index)
        let apart = joinsStart && joinsEnd && Self.keepsApart(kind, from: endKind, tail: tail)
        if joinsStart, joinsEnd, let joint = joiningCutHTML(from: start, to: end, head: head, tail: tail, apart: apart) {
            return joint
        }
        let endContainers = leaves[end.index].containers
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
            let cut = removesEnd ? endContainers : containersOpened(before: end.index)
            removeLeaves((start.index + 1)..<(removesEnd ? end.index + 1 : end.index))
            let isGone = removesStart && !(removesEnd && (!whole.isDisjoint(with: [start.index, end.index]) || needsBlock(at: start.index, settling)))
            defer { settle(cut, joinedInto: isGone ? start.index - 1 : start.index, keepingText: removesStart, settling, ended: &ended) }
            if removesStart {
                if isGone {
                    removeLeaves(start.index..<(start.index + 1))
                } else {
                    // Nothing's left of either end: as for one block shown whole, an empty paragraph takes their place.
                    emptyParagraph(replacing: start.index)
                }
                return DocumentPosition(index: start.index, offset: 0)
            }
            if apart {
                literalizingCutHTML(at: start.index, head: head, cutFrom: first.length)
            }
            // What's left of the start ends at the caret (a row is never cut), as it reads now: a marker or link in it
            // whose definition went is text again, and longer. A block shown whole stays as it was, the caret in it.
            return DocumentPosition(index: start.index, offset: whole.contains(start.index) ? head.length : content(at: start.index).length)
        }
        let joint = joining(head, tail, from: start.index, through: end.index)
        settle(endContainers, joinedInto: start.index, settling, ended: &ended)
        return joint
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
        if rereadingDefinitions, new.contains(where: \.isDefinition) {
            definitionsChanged(readingLinks: new.contains { $0.kind == .raw(.referenceDefinition) })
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
        if rereadingDefinitions, removed.contains(where: \.isDefinition) {
            definitionsChanged(readingLinks: removed.contains { $0.kind == .raw(.referenceDefinition) })
        }
    }

    /// The last leaf changed, so what followed it (a quote's closing `>`, say) may not fit after the new one: past any
    /// blank lines, the end of the document is left for saving to write.
    mutating func documentEndChanged() {
        if !bytes(of: epilogue).allSatisfy(LineClassifier.isSpaceOrNewline) {
            epilogue = .automatic
        }
    }

    /// Records the ordered lists that gained or lost an item: those of the `changed` paths' items that `neighbors` (the
    /// containers of the leaves on either side, which an item spanning the change would also hold) don't share.
    private mutating func markRestructuredLists(changing changed: [ContainerPath], besides neighbors: [ContainerPath]) {
        for path in changed {
            markRestructuredLists(changing: path, besides: neighbors)
        }
    }

    /// `markRestructuredLists(changing:besides:)` for one path, reading no further than its ordered items not yet
    /// recorded: a relabeled list (`rewriteContainers(in:_:)`) asks of every item.
    mutating func markRestructuredLists(changing path: ContainerPath, besides neighbors: [ContainerPath?]) {
        for case .listItem(let item) in path.frames where item.marker.isOrdered && !restructuredLists.contains(item.listID) {
            if !neighbors.contains(where: { $0?.frames.contains { $0.id == item.itemID } == true }) {
                restructuredLists.insert(item.listID)
            }
        }
    }

    mutating func setKind(at index: Int, _ kind: LeafKind) {
        guard leaves[index].kind != kind else {
            return
        }
        var leaf = leaves[index]
        let definition = leaf.isDefinition || kind.isDefinition
        let link = leaf.kind == .raw(.referenceDefinition) || kind == .raw(.referenceDefinition)
        leaf.kind = kind
        leaves[index] = leaf
        // A kind given since is what it is, not code a save fenced.
        indentedCodeWrittenFenced.remove(leaf.id)
        if definition {
            definitionsChanged(readingLinks: link)
        }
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
        if fitSeparator(of: &leaf, isNewFirst: isNewFirst) {
            leaves[index] = leaf
        }
    }

    /// `separatorMayChange(at:isNewFirst:)` on `leaf` itself, returning whether it changed it.
    @discardableResult
    func fitSeparator(of leaf: inout Leaf, isNewFirst: Bool = false) -> Bool {
        let trivia = bytes(of: leaf.trivia)
        var lines = trivia
        while let last = lines.last, last == 10 || last == 13 {
            lines = lines.dropLast()
        }
        let lastLine = lines.lastIndex(of: 10).map { lines[($0 + 1)...] } ?? lines
        let isMarkerLine = LineClassifier.isMarkerOnly(lastLine)
        guard isNewFirst || trivia.isEmpty || isMarkerLine else {
            return false
        }
        leaf.trivia = .automatic
        if isMarkerLine {
            // The marker moves from the separator to the leaf's own first line.
            leaf.body = Self.reprefixed(leaf.body, from: leaf.containers)
        }
        return true
    }

    // MARK: Content

    static func reprefixed(_ body: LeafBody, from containers: ContainerPath) -> LeafBody {
        if case .source(let range) = body {
            return .moved(range, prefixedFor: containers)
        }
        return body
    }

    /// `content`'s summary as it shows, its words counted in `PlainTextProjection.wordText(of:)`: none in what shows as
    /// written, as a parse counts none there.
    static func summary(of content: LeafContent) -> LeafSummary {
        var summary = InlineMeasure.measureText(PlainTextProjection.text(of: content), countsWords: false)
        switch content {
        case .inline, .cells:
            summary.words = InlineMeasure.countWords(in: PlainTextProjection.wordText(of: content).utf8)
        case .text, .none:
            break
        }
        return summary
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
