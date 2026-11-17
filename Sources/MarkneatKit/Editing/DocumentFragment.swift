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
        var numbering = CopyNumbering()
        let fragmentLeaves = copied.enumerated().map { offset, leaf -> Leaf in
            let index = start.index + offset
            var copy = leaf
            copy.trivia = .automatic
            // A leaf between the ends is copied whole, its content never read: ⌘A in a large file copies millions.
            guard index == start.index || index == end.index else {
                copy.body = Self.reprefixed(leaf.body, from: leaf.containers)
                let key = ObjectIdentifier(leaf.containers)
                copy.containers = relative[key] ?? numbering.path(of: leaf.containers, at: index, in: self, droppingFirst: common)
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
            copy.containers = relative[key] ?? numbering.path(of: leaf.containers, at: index, in: self, droppingFirst: common)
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
    /// Ordered items are numbered as the file holds them once saved.
    public func fragment(blocks: Range<Int>) -> DocumentFragment {
        let copied = leaves.elements(in: blocks)
        let depth = blockCopyDepth(of: copied, at: blocks.lowerBound)
        var relative: [ObjectIdentifier: ContainerPath] = [:]
        var numbering = CopyNumbering()
        let fragmentLeaves = copied.enumerated().map { offset, leaf -> Leaf in
            var copy = leaf
            copy.trivia = .automatic
            copy.body = Self.reprefixed(leaf.body, from: leaf.containers)
            let key = ObjectIdentifier(leaf.containers)
            let index = blocks.lowerBound + offset
            copy.containers = relative[key] ?? numbering.path(of: leaf.containers, at: index, in: self, droppingFirst: depth)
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
}

/// Copies' ordered items numbered as the file holds them once saved: as written, unless an edit changed their list
/// (`restructuredLists`), which a save renumbers (`ListNumbering`), counting from its start, so the numbers written can
/// lag behind. Only such a list's first copied item is counted from its list's start; the rest count on from it.
private struct CopyNumbering {
    /// The number the next copied item of each renumbered list gets.
    private var next: [UInt64: Int] = [:]
    /// The copied items renumbered, by identity, for every leaf of theirs.
    private var numbered: [UInt64: ListItemFrame] = [:]
    /// Whether each renumbered list repeats its start, which a save keeps.
    private var repeating: [UInt64: Bool] = [:]

    /// `containers`, a leaf's at `index` in `document`, less its first `depth` frames, with its ordered items numbered
    /// as the file holds them once saved.
    mutating func path(of containers: ContainerPath, at index: Int, in document: MarkdownDocument, droppingFirst depth: Int) -> ContainerPath {
        guard !document.restructuredLists.isEmpty else {
            return ContainerPath(Array(containers.frames.dropFirst(depth)))
        }
        return ContainerPath(containers.frames.enumerated().dropFirst(depth).map { frameDepth, frame in
            guard case .listItem(var item) = frame, case let .ordered(start, number, delimiter) = item.marker,
                  document.restructuredLists.contains(item.listID) else {
                return frame
            }
            if let done = numbered[item.itemID] {
                return .listItem(done)
            }
            // A list repeating its start (`1.` throughout) keeps repeating it; read once, at its first copied item,
            // which the rest count on from.
            let written: Int
            let repeats: Bool
            if let known = repeating[item.listID] {
                (repeats, written) = (known, known ? number : next[item.listID] ?? number)
            } else {
                let saved = document.savedNumbering(ofItemAt: frameDepth, around: index)
                (repeats, written) = (saved.repeats, saved.repeats ? number : saved.shown ?? number)
                repeating[item.listID] = repeats
            }
            next[item.listID] = repeats ? written : written + 1
            let marker = ListMarker.ordered(start: start, number: written, delimiter: delimiter)
            let width = ContainerPrefixes.width(of: marker)
            item.contentIndent = max(item.contentIndent + width - ContainerPrefixes.width(of: item.marker), width + 1)
            item.marker = marker
            numbered[item.itemID] = item
            return .listItem(item)
        })
    }
}
