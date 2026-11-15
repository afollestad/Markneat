import Foundation

/// Copied blocks: what the clipboard's Markdown and Markneat's own pasteboard type are made from.
///
/// The fragment is a document of its own whose leaves keep their kinds, with containers re-based on the copied
/// blocks' innermost common container, so copying items out of a nested list yields a top-level list. It shares the
/// source buffer of the document it came from, so wholly copied blocks keep their exact text (`LeafBody.moved`), and
/// only cut blocks are regenerated.
public struct DocumentFragment: Sendable {
    public let document: MarkdownDocument

    init(document: MarkdownDocument) {
        self.document = document
    }

    /// `markdown`'s blocks, as Markneat's own copies paste back and plain text pastes.
    public init(markdown: String) {
        document = MarkdownParser.parse(SourceBuffer(markdown))
    }

    /// The fragment as Markdown. Each regenerated block is still checked to read back, but not the context around it:
    /// a clipboard isn't a file, and copying a long list shouldn't re-parse it.
    public var markdown: [UInt8] { MarkdownSerializer.serialize(document, verifyingContext: false).bytes }

    public var blockCount: Int { document.leaves.count }
}

extension MarkdownDocument {
    /// The blocks from `start` to `end`, with the first and last cut at those offsets. A range inside one leaf copies
    /// as inline text: one paragraph's worth with no containers.
    public func fragment(from start: DocumentPosition, to end: DocumentPosition) -> DocumentFragment {
        let (start, end) = (min(start, end), max(start, end))
        let copied = leaves.elements(in: start.index..<(end.index + 1))
        let common = copied.reduce(copied.first?.containers.depth ?? 0) { depth, leaf in
            // An empty container's leaf keeps that container.
            min(depth, ContainerPrefixes.sharedDepth(copied[0].containers, leaf.containers), leaf.kind == .empty ? leaf.containers.depth - 1 : .max)
        }
        var relative: [ObjectIdentifier: ContainerPath] = [:]
        let fragmentLeaves = copied.enumerated().map { offset, leaf -> Leaf in
            let index = start.index + offset
            var copy = leaf
            copy.trivia = .automatic
            // A leaf between the ends is copied whole, its content never read: ⌘A in a large file copies millions.
            guard index == start.index || index == end.index else {
                copy.body = Self.reprefixed(leaf.body, from: leaf.containers)
                let key = ObjectIdentifier(leaf.containers)
                copy.containers = relative[key] ?? ContainerPath(Array(leaf.containers.frames.dropFirst(common)))
                relative[key] = copy.containers
                return copy
            }
            let content = content(at: index)
            // Clamped: a position a view gave can lie past text the model was re-read without (a line's trailing spaces).
            let lower = min(max(index == start.index ? start.offset : 0, 0), content.length)
            var upper = max(min(index == end.index ? end.offset : content.length, content.length), lower)
            // Cut right after a line break, the copy takes the line, not the break, which would end it with a `<br>`.
            if upper > lower, Self.hasHardBreak(endingAt: upper, in: content) {
                upper -= 1
            }
            if start.index == end.index {
                copy.kind = .paragraph
                let inline = if case .cells(let cells) = content {
                    Self.text(of: cells, in: lower..<upper)
                } else {
                    content.slice(lower..<upper).asInline
                }
                copy.body = .edited(EditedBody(content: .inline(inline)))
                copy.containers = .root
                return copy
            }
            if lower > 0 || upper < content.length {
                copy.body = .edited(EditedBody(content: content.slice(lower..<upper)))
            } else {
                copy.body = Self.reprefixed(leaf.body, from: leaf.containers)
            }
            let key = ObjectIdentifier(leaf.containers)
            copy.containers = relative[key] ?? ContainerPath(Array(leaf.containers.frames.dropFirst(common)))
            relative[key] = copy.containers
            return copy
        }
        return fragment(of: fragmentLeaves)
    }

    /// Whether a hard break ends at `offset`, short of its paragraph's or cell's end (where the file holds it).
    private static func hasHardBreak(endingAt offset: Int, in content: LeafContent) -> Bool {
        switch content {
        case .inline(let inline):
            return offset < inline.length && hasHardBreak(endingAt: offset, in: inline)
        case .cells(let cells):
            var start = 0
            for cell in cells {
                if offset > start, offset < start + cell.length {
                    return hasHardBreak(endingAt: offset - start, in: cell)
                }
                start += cell.length + 1
            }
            return false
        default:
            return false
        }
    }

    private static func hasHardBreak(endingAt offset: Int, in inline: InlineContent) -> Bool {
        inline.spans.contains { span in
            if case .hardBreak = span.style {
                return span.range.upperBound == offset && span.range.count == 1
            }
            return false
        }
    }

    /// `leaves` with every run of one table's rows made a table again: a header (empty, when the run starts with body
    /// rows) and a delimiter row go first, since rows without them read as text.
    static func completingTables(_ leaves: [Leaf]) -> [Leaf] {
        func row(_ index: Int) -> TableRowInfo? {
            guard leaves.indices.contains(index), case .tableRow(let row) = leaves[index].kind else {
                return nil
            }
            return row
        }
        var result: [Leaf] = []
        for (index, leaf) in leaves.enumerated() {
            guard let current = row(index) else {
                result.append(leaf)
                continue
            }
            let columns = current.table.alignments.count
            if row(index - 1)?.table !== current.table, current.role != .header {
                result.append(syntheticRow(.header, like: leaf, content: .cells(Array(repeating: .empty, count: columns))))
                if current.role != .delimiter {
                    result.append(syntheticRow(.delimiter, like: leaf, content: .none))
                }
            }
            result.append(leaf)
            if current.role == .header, !(row(index + 1)?.table === current.table && row(index + 1)?.role == .delimiter) {
                result.append(syntheticRow(.delimiter, like: leaf, content: .none))
            }
        }
        return result
    }

    private static func syntheticRow(_ role: TableRowInfo.Role, like leaf: Leaf, content: LeafContent) -> Leaf {
        guard case .tableRow(let row) = leaf.kind else {
            return leaf
        }
        return Leaf(
            id: BlockID(rawValue: 0),
            kind: .tableRow(TableRowInfo(table: row.table, role: role)),
            containers: leaf.containers,
            trivia: .automatic,
            body: .edited(EditedBody(content: content)),
            summary: .zero
        )
    }

    /// Whole leaves, as block selection copies them. Containers are re-based on the leaves' innermost common one, as
    /// for any copy, except that a list item the first leaf opens is copied with it: its marker is the block's too.
    public func fragment(blocks: Range<Int>) -> DocumentFragment {
        let copied = leaves.elements(in: blocks)
        let depth = blockCopyDepth(of: copied, at: blocks.lowerBound)
        var relative: [ObjectIdentifier: ContainerPath] = [:]
        let fragmentLeaves = copied.map { leaf -> Leaf in
            var copy = leaf
            copy.trivia = .automatic
            copy.body = Self.reprefixed(leaf.body, from: leaf.containers)
            let key = ObjectIdentifier(leaf.containers)
            copy.containers = relative[key] ?? ContainerPath(Array(leaf.containers.frames.dropFirst(depth)))
            relative[key] = copy.containers
            return copy
        }
        return fragment(of: fragmentLeaves)
    }

    /// How many outer containers a copy of whole leaves `copied` (from `start` on) leaves behind: those every leaf shares,
    /// less the list items the first leaf opens. An empty container's leaf is that container, so it's never left behind.
    func blockCopyDepth(of copied: [Leaf], at start: Int) -> Int {
        guard let first = copied.first?.containers else {
            return 0
        }
        var depth = copied.reduce(first.depth) { depth, leaf in
            min(depth, ContainerPrefixes.sharedDepth(first, leaf.containers), leaf.kind == .empty ? leaf.containers.depth - 1 : .max)
        }
        while depth > 0, case .listItem(let item) = first.frames[depth - 1], start == 0
            || leaves[start - 1].containers.frames.count < depth || leaves[start - 1].containers.frames[depth - 1].id != item.itemID {
            depth -= 1
        }
        return max(depth, 0)
    }

    /// A fragment of `leaves`, sharing this document's source and references.
    private func fragment(of leaves: [Leaf]) -> DocumentFragment {
        let document = rebased(source: source, leaves: PersistentBTree(Self.completingTables(leaves)), references: references, epilogue: .automatic)
        return DocumentFragment(document: document)
    }

    /// Pastes `fragment` at `position`. The leaf there splits; the fragment's first block joins its first half and its
    /// last block its second, with the target's kind winning unless that half is empty. Blocks between keep their
    /// kinds and join the target's containers: pasted list items become items of a list the target is in. Table rows,
    /// dividers, and empty containers never join text, so a table pasted mid-paragraph lands between its halves.
    /// Returns the position after the pasted content.
    @discardableResult
    public mutating func paste(_ fragment: DocumentFragment, at position: DocumentPosition) -> DocumentPosition {
        let target = leaves[position.index]
        let content = content(at: position.index)
        let position = DocumentPosition(index: position.index, offset: min(max(position.offset, 0), content.length))
        guard !fragment.document.leaves.isEmpty else {
            return position
        }
        if let destination = pasteDestinationOutside(target, at: position, firstJoinsText: fragment.document.leaves[0].kind.holdsText) {
            return pasteWhole(fragment, at: destination)
        }
        let head = content.slice(0..<position.offset)
        let tail = content.slice(position.offset..<content.length)
        var pieces = pieces(of: fragment, in: target.containers)
        if head.length > 0 {
            if pieces[0].kind.holdsText {
                let joined = Self.join(head, Self.convert(pieces[0].content, to: target.kind), as: target.kind)
                pieces[0] = PastePiece(kind: target.kind, containers: target.containers, content: joined)
            } else {
                pieces.insert(PastePiece(kind: target.kind, containers: target.containers, content: head), at: 0)
            }
        }
        // Where the pasted content ends: the last piece, before any tail joined onto it.
        var end = DocumentPosition(index: pieces.count - 1, offset: Self.convert(pieces[pieces.count - 1].content, to: target.kind).length)
        if tail.length > 0 {
            let last = pieces.count - 1
            if pieces[last].kind.holdsText {
                let converted = Self.convert(pieces[last].content, to: target.kind)
                end.offset = converted.length
                pieces[last] = PastePiece(kind: target.kind, containers: target.containers, content: Self.join(converted, tail, as: target.kind))
            } else {
                end.offset = pieces[last].content.length
                pieces.append(PastePiece(kind: target.kind, containers: target.containers, content: tail))
            }
        } else {
            end.offset = pieces[pieces.count - 1].content.length
        }
        setKind(at: position.index, pieces[0].kind)
        if pieces[0].containers != target.containers {
            setContainers(at: position.index, pieces[0].containers)
        }
        replaceContent(at: position.index, with: pieces[0].content)
        var new: [Leaf] = []
        for piece in pieces.dropFirst() {
            new.append(newLeaf(piece.kind, containers: piece.containers, content: piece.content))
        }
        insertLeaves(new, at: position.index + 1)
        return DocumentPosition(index: position.index + end.index, offset: end.offset)
    }

    /// The fragment's blocks placed in `containers`, each with fresh identities.
    private mutating func pieces(of fragment: DocumentFragment, in containers: ContainerPath) -> [PastePiece] {
        var mapper = FrameMapper(target: containers)
        var pieces: [PastePiece] = []
        for (index, leaf) in fragment.document.leaves.enumerated() {
            let mapped = mapper.containers(for: leaf.containers, in: &self)
            let kind = mapper.kind(for: leaf.kind, in: &self)
            pieces.append(PastePiece(kind: kind, containers: mapped, content: fragment.document.content(at: index)))
        }
        return pieces
    }

    /// Where a paste goes when it can't go into the target's text: before or after a whole table or divider (which
    /// have no text to split), or before a task item whose first line it lands at the start of, when it begins with a
    /// block that isn't text (cmark-gfm reads nothing but a paragraph after a task box).
    private func pasteDestinationOutside(_ target: Leaf, at position: DocumentPosition, firstJoinsText: Bool) -> PasteDestination? {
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
            let index = position.offset == 0 && position.index == first ? first : last + 1
            return PasteDestination(index: index, containers: target.containers, joining: nil)
        case .thematicBreak:
            return PasteDestination(index: position.offset == 0 ? position.index : position.index + 1, containers: target.containers, joining: nil)
        default:
            break
        }
        guard position.offset == 0, !firstJoinsText, case .listItem(let item) = target.containers.frames.last, item.task != nil,
              position.index == 0 || leaves[position.index - 1].containers.listItem?.itemID != item.itemID else {
            return nil
        }
        return PasteDestination(index: position.index, containers: ContainerPath(Array(target.containers.frames.dropLast())), joining: item)
    }

    /// Inserts a fragment's blocks whole at `destination`.
    mutating func pasteWhole(_ fragment: DocumentFragment, at destination: PasteDestination) -> DocumentPosition {
        let index = destination.index
        var mapper = FrameMapper(target: destination.containers, joining: destination.joining)
        var new: [Leaf] = []
        for (offset, leaf) in fragment.document.leaves.enumerated() {
            let mapped = mapper.containers(for: leaf.containers, in: &self)
            new.append(newLeaf(mapper.kind(for: leaf.kind, in: &self), containers: mapped, content: fragment.document.content(at: offset)))
        }
        insertLeaves(new, at: index)
        return DocumentPosition(index: index + new.count - 1, offset: new.last.map { LeafContentReader.content(of: $0, in: self).length } ?? 0)
    }
}

/// Where a paste goes when it can't join the target's text: before `index`, inside `containers`, with pasted list items
/// joining `joining`'s list when they land right before that item.
struct PasteDestination {
    var index: Int
    var containers: ContainerPath
    var joining: ListItemFrame?
}

private struct PastePiece {
    var kind: LeafKind
    var containers: ContainerPath
    var content: LeafContent
}

/// Places a fragment's blocks inside the target's containers: every frame and table gets a fresh identity in this
/// document (pasted rows are a table of their own, never rows of one they land beside), and an outermost list item
/// becomes an item of the list the target sits in, or of `joining`'s list when the paste lands right before that item.
/// (Two adjacent lists with the same kind of marker read as one, so a pasted list can't stay apart from them.)
private struct FrameMapper {
    let target: ContainerPath
    let joining: ListItemFrame?
    private var identities: [UInt64: UInt64] = [:]
    private var paths: [ObjectIdentifier: ContainerPath] = [:]
    private var tables: [ObjectIdentifier: TableShape] = [:]
    /// The items made for pasted outermost items, by their identity in the fragment, each the next after the one before
    /// (numbered on from it).
    private var siblings: [UInt64: ListItemFrame] = [:]
    private var lastSibling: ListItemFrame?

    init(target: ContainerPath, joining: ListItemFrame? = nil) {
        self.target = target
        self.joining = joining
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
        if let mapped = paths[ObjectIdentifier(relative)] {
            return mapped
        }
        var base = target.frames
        var frames = relative.frames
        var targetItem = joining
        if joining == nil, case .listItem(let item) = base.last {
            targetItem = item
        }
        if let targetItem, case .listItem(let pasted) = frames.first {
            if joining == nil {
                base.removeLast()
            }
            let sibling = siblings[pasted.itemID]
                ?? (lastSibling ?? targetItem).nextSibling(itemID: identity(pasted.itemID, &document), task: pasted.task)
            siblings[pasted.itemID] = sibling
            lastSibling = sibling
            frames[0] = .listItem(sibling)
            if targetItem.marker.isOrdered {
                document.restructuredLists.insert(targetItem.listID)
            }
            frames = [frames[0]] + frames.dropFirst().map { remap($0, &document) }
        } else {
            frames = frames.map { remap($0, &document) }
        }
        let path = ContainerPath(base + frames)
        paths[ObjectIdentifier(relative)] = path
        return path
    }

    private mutating func remap(_ frame: ContainerFrame, _ document: inout MarkdownDocument) -> ContainerFrame {
        switch frame {
        case .quote(let id):
            return .quote(id: identity(id, &document))
        case .listItem(let item):
            return .listItem(item.reidentified(itemID: identity(item.itemID, &document), listID: identity(item.listID, &document)))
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
