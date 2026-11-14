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
        var leaf = leaves[index]
        leaf.body = .edited(EditedBody(content: content, prefixes: linePrefixes(of: leaf)))
        leaf.summary = Self.summary(of: content)
        leaves[index] = leaf
    }

    /// The prefixes a paragraph's or heading's lines are written with, kept for its edited lines (read once, at the
    /// first edit, and carried through later ones).
    private func linePrefixes(of leaf: Leaf) -> LinePrefixes? {
        switch leaf.kind {
        case .paragraph, .heading:
            break
        default:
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

    /// Splits a paragraph, heading, or empty container's leaf at `position`, as Return does. In a list item, the second
    /// half starts a new item after it, taking along the item's later leaves; at the item's end, the new item goes
    /// after them instead, and at its start, a new empty item goes before it. Returns the index of the leaf the caret
    /// goes to (the second half, or the block pushed down), or `nil` for a kind that doesn't split (code and tables
    /// insert line breaks or rows instead).
    @discardableResult
    public mutating func split(at position: DocumentPosition) -> Int? {
        let index = position.index
        let leaf = leaves[index]
        switch leaf.kind {
        case .paragraph, .heading, .empty:
            break
        default:
            return nil
        }
        let content = content(at: index)
        let offset = min(max(position.offset, 0), content.length)
        if offset == 0, content.length > 0 {
            return pushDown(at: index)
        }
        let right = content.slice(offset..<content.length)
        var rightKind = leaf.kind
        if case .heading = leaf.kind, right.length == 0 {
            rightKind = .paragraph
        }
        // At its end, the block keeps its text as written; anywhere else it's cut.
        if offset < content.length || content.length == 0 {
            replaceContent(at: index, with: content.slice(0..<offset))
        }
        if case .heading = leaf.kind, offset == 0 {
            // Return at a heading's start pushes the heading down, leaving an empty paragraph above it.
            setKind(at: index, .paragraph)
        }
        var containers = leaf.containers
        var target = index + 1
        if case .listItem(let item) = leaf.containers.frames.last {
            let sibling = newItem(after: item, near: index, task: item.task.map { _ in false })
            containers = ContainerPath(leaf.containers.frames.dropLast() + [.listItem(sibling)])
            target = splitItem(item, at: index, into: containers, carrying: right.length > 0)
        }
        insertLeaves([newLeaf(rightKind, containers: containers, content: right)], at: target)
        return target
    }

    /// Joins the leaf at `index` onto the one before, as Backspace at a block's start does: the earlier leaf's kind
    /// wins. A divider before is deleted instead, and an empty container before takes the leaf in. Returns where the
    /// two meet, or `nil` when the earlier leaf is a table row.
    @discardableResult
    public mutating func mergeWithPrevious(at index: Int) -> DocumentPosition? {
        guard index > 0 else {
            return nil
        }
        // Lists the joined blocks stood between now meet, and may read as one.
        defer {
            joinAdjacentLists(at: index - 1)
            joinAdjacentLists(at: index)
        }
        let previous = leaves[index - 1]
        switch previous.kind {
        case .tableRow:
            return nil
        case .thematicBreak:
            removeLeaves((index - 1)..<index)
            return DocumentPosition(index: index - 1, offset: 0)
        case .empty:
            setContainers(at: index, previous.containers)
            removeLeaves((index - 1)..<index)
            return DocumentPosition(index: index - 1, offset: 0)
        case .paragraph where content(at: index - 1).length == 0:
            // An empty paragraph before (the one Return at a block's start leaves, or the item Return at an item's end
            // makes) goes, and the block stays as it was, its item's checkbox and number with it, taking back the
            // separator it gave the paragraph.
            let blankBytes: Set<UInt8> = [9, 10, 13, 32]
            let isAutomatic = if case .automatic = leaves[index].trivia { true } else { false }
            let separator = previous.trivia
            removeLeaves((index - 1)..<index)
            // Only now: the removal takes a separator of no lines for one that may not fit. Blank lines alone, since one
            // with a marker or quote in it goes with the prefixes the block was rewritten for.
            if isAutomatic, bytes(of: separator).allSatisfy(blankBytes.contains) {
                leaves[index - 1].trivia = separator
            }
            return DocumentPosition(index: index - 1, offset: 0)
        default:
            let joinedLength = content(at: index - 1).length
            let opened = itemOpened(at: index)
            let opener = leaves[index].containers
            // A block with no text (a divider, an empty item, the paragraph Return just made) joins as nothing: it goes,
            // and the block before stays untouched, so its bytes save as they were.
            if content(at: index).length > 0 {
                replaceContent(at: index - 1, with: Self.join(content(at: index - 1), content(at: index), as: previous.kind))
            }
            removeLeaves(index..<(index + 1))
            if let opened {
                moveRest(of: opened, from: index, into: leaves[index - 1].containers, opener: opener)
            }
            return DocumentPosition(index: index - 1, offset: joinedLength)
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
        removeLeaves(range)
        insertLeaves(moved, at: destination > range.upperBound ? destination - range.count : destination)
    }

    /// Turns the leaf at `index` into another kind of block, converting its content: inline kinds get inline text,
    /// text kinds plain text, and dividers and empty containers nothing.
    public mutating func changeKind(at index: Int, to kind: LeafKind) {
        let content = content(at: index)
        setKind(at: index, kind)
        replaceContent(at: index, with: Self.convert(content, to: kind))
        // A heading turned paragraph merges into an adjacent paragraph unless something separates them.
        separatorMayChange(at: index)
        separatorMayChange(at: index + 1)
    }

    /// Deletes the text from `start` to `end`. Leaves strictly between go, and the two ends join, the first's kind
    /// winning, where the first can take the other's text: not a divider, a table row, or an empty container, nor a
    /// code or other text block a paragraph's links or images would join. Returns where the caret goes.
    @discardableResult
    public mutating func delete(from start: DocumentPosition, to end: DocumentPosition) -> DocumentPosition {
        let (start, end) = (min(start, end), max(start, end))
        // Lists the deleted blocks stood between now meet, and may read as one.
        defer {
            joinAdjacentLists(at: start.index)
            joinAdjacentLists(at: start.index + 1)
        }
        let first = content(at: start.index)
        let last = content(at: end.index)
        let head = first.slice(0..<min(max(start.offset, 0), first.length))
        let tail = last.slice(min(max(end.offset, 0), last.length)..<last.length)
        let kind = leaves[start.index].kind
        guard start.index < end.index else {
            if case .cells = first {
                // A row keeps its cells: what's deleted comes out of each one it covers.
                deleteInRow(min(max(start.offset, 0), first.length)..<min(max(end.offset, 0), first.length), at: start.index)
                return DocumentPosition(index: start.index, offset: min(max(start.offset, 0), first.length))
            }
            replaceContent(at: start.index, with: Self.join(head, tail, as: kind))
            return DocumentPosition(index: start.index, offset: head.length)
        }
        // A table that loses its header with rows left over gets one back.
        defer { repairTables(near: start.index) }
        let endKind = leaves[end.index].kind
        // A code or other text block takes in a paragraph's rest as its display text, which a link's address or an
        // image isn't part of: those keep the two apart, as Backspace keeps them.
        let apart = kind.holdsText && !kind.holdsInlineText && endKind.holdsInlineText && tail.showsLinksOrImages
        guard kind.holdsText, endKind.holdsText, !apart else {
            // A divider, table row, or empty container can't join text: it goes when the selection covers it whole,
            // and otherwise stays as it is; the other end keeps what wasn't selected. Kept apart, the text block goes
            // when nothing's left of it, the caret going to the rest of the paragraph.
            let removesEnd = !endKind.holdsText && end.offset >= last.length
            // Only what changed, so a selection of no more than the space between them leaves both as they were.
            if endKind.holdsText, tail.length < last.length {
                replaceContent(at: end.index, with: tail)
            }
            if kind.holdsText, head.length < first.length {
                replaceContent(at: start.index, with: head)
            }
            let removesStart = apart ? head.length == 0 : !kind.holdsText && start.offset == 0
            removeLeaves((start.index + 1)..<(removesEnd ? end.index + 1 : end.index))
            if removesStart {
                removeLeaves(start.index..<(start.index + 1))
                return DocumentPosition(index: start.index, offset: 0)
            }
            return DocumentPosition(index: start.index, offset: head.length)
        }
        removeLeaves((start.index + 1)..<(end.index + 1))
        replaceContent(at: start.index, with: Self.join(head, tail, as: kind))
        return DocumentPosition(index: start.index, offset: head.length)
    }

    // MARK: Leaves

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

    /// Inserts leaves and rewrites the prefixes of the leaf after them.
    mutating func insertLeaves(_ new: [Leaf], at index: Int) {
        if index == leaves.count {
            documentEndChanged()
        }
        let neighbors = [index - 1, index].filter(leaves.indices.contains).map { leaves[$0].containers }
        leaves.insert(contentsOf: new, at: index)
        markRestructuredLists(changing: new.map(\.containers), besides: neighbors)
        predecessorChanged(at: index + new.count)
    }

    mutating func removeLeaves(_ range: Range<Int>) {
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
        leaf.kind = kind
        leaves[index] = leaf
    }

    mutating func setContainers(at index: Int, _ containers: ContainerPath) {
        var leaf = leaves[index]
        let old = leaf.containers
        leaf.body = Self.reprefixed(leaf.body, from: leaf.containers)
        leaf.containers = containers
        leaves[index] = leaf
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
    private func repeatsNumbers(of item: ListItemFrame, near index: Int) -> Bool {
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

extension LeafKind {
    /// Whether the kind holds text an edit can join onto, as opposed to a divider, a table row, or an empty container.
    public var holdsText: Bool {
        switch self {
        case .paragraph, .heading, .code, .raw, .htmlBlock, .frontMatter:
            true
        case .tableRow, .thematicBreak, .empty:
            false
        }
    }

    /// Whether the kind's text is inline Markdown (a paragraph's or heading's), as opposed to a text block's source.
    var holdsInlineText: Bool {
        switch self {
        case .paragraph, .heading:
            true
        case .code, .raw, .htmlBlock, .frontMatter, .tableRow, .thematicBreak, .empty:
            false
        }
    }
}

private extension LeafContent {
    /// Whether the content shows a link or an image, which the plain text a code block takes in can't hold.
    var showsLinksOrImages: Bool {
        guard case .inline(let inline) = self else {
            return false
        }
        return inline.spans.contains { span in
            switch span.style {
            case .link, .image:
                true
            default:
                false
            }
        }
    }
}
