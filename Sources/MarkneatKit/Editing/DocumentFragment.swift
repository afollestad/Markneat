import Foundation

/// Copied blocks: what the clipboard's Markdown and Markneat's own pasteboard type are made from.
///
/// The fragment is a document of its own whose leaves keep their kinds, with containers re-based on the copied
/// blocks' innermost common container, so copying items out of a nested list yields a top-level list. It shares the
/// source buffer of the document it came from, so wholly copied blocks keep their exact text (`LeafBody.moved`), and
/// only cut blocks are regenerated.
public struct DocumentFragment: Sendable {
    public let document: MarkdownDocument
    /// The line break the copy ended right after, which its Markdown leaves out (`fragment(from:to:)`): a paste before
    /// text puts it back on the last block, so a cut pasted back where it was gives back what the cut took.
    public let trailingBreak: HardBreakStyle?
    /// What else the copy's Markdown loses at its ends, which a paste back puts back (`CopyEdges`).
    public let edges: CopyEdges
    /// The document the copy was made from, as it was then, which `footnoteSources()` reads; `nil` for a fragment read
    /// from Markdown or HTML.
    let origin: MarkdownDocument?

    init(document: MarkdownDocument, trailingBreak: HardBreakStyle? = nil, edges: CopyEdges = CopyEdges(), origin: MarkdownDocument? = nil) {
        self.document = document
        self.trailingBreak = trailingBreak
        self.edges = edges
        self.origin = origin
    }

    /// `markdown`'s blocks, as Markneat's own copies paste back (with the break one ended after, the definitions of the
    /// labels its links name, `linkDefinitions(in:)`, and what it lost at its ends, which Markneat's own pasteboard types
    /// carry beside them) and plain text pastes. Its links read through `definitions` first, as they did in the document
    /// they were copied from, then through definitions it holds itself.
    public init(markdown: String, trailingBreak: HardBreakStyle? = nil, definitions: String = "", edges: CopyEdges = CopyEdges()) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        if !definitions.isEmpty {
            document.references = MarkdownParser.parse(SourceBuffer(definitions)).references.filling(from: document.references)
        }
        edges.restore(in: &document)
        self.document = document
        self.trailingBreak = trailingBreak
        self.edges = edges
        origin = nil
    }

    /// The definitions, as written, of the labels this fragment's links name in `markdown`, its Markdown: a copy's
    /// Markdown holds no definition it didn't copy, so alone its reference links would paste as their brackets
    /// (written escaped), or, in another document defining their labels, link elsewhere. Brackets that are text name no
    /// definition (`[1]` where nothing defines `1`), so they stay text wherever the copy goes.
    public func linkDefinitions(in markdown: [UInt8]) -> String {
        InlineParser.referencedDefinitions(in: markdown, references: document.references).map { String(utf8: $0) }.joined(separator: "\n")
    }

    /// The fragment with its last block ending in its trailing break again, where that block shows inline text (a cell's
    /// text copied alone is a paragraph; a row copied with more keeps its cells as they were cut). A break copied alone,
    /// whose Markdown is nothing, is a paragraph of it.
    var restoringTrailingBreak: DocumentFragment {
        var document = document
        if trailingBreak != nil, document.leaves.isEmpty {
            document.insert([(kind: .paragraph, content: .inline(.empty))], at: 0, containers: .root)
        }
        guard let trailingBreak, let last = document.leaves.indices.last, document.leaves[last].kind.holdsInlineText,
              case .inline(let inline) = document.content(at: last) else {
            return self
        }
        let lineBreak = InlineContent(text: "\u{2028}", spans: [InlineSpan(0..<1, .hardBreak(trailingBreak))])
        document.replaceContent(at: last, with: .inline(inline.appending(lineBreak)))
        return DocumentFragment(document: document, origin: origin)
    }

    /// The fragment as Markdown. Each regenerated block is still checked to read back, but not the context around it:
    /// a clipboard isn't a file, and copying a long list shouldn't re-parse it. A bare link it cuts short keeps its
    /// address, which pasting the part back puts back.
    public var markdown: [UInt8] { MarkdownSerializer.serialize(document, verifyingContext: false, settlingBareLinks: false).bytes }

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
        var trailingBreak: HardBreakStyle?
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
            // Cut right after a line break, the copy takes the line, not the break, which would end it with a `<br>`; the
            // fragment keeps it for a paste back (`restoringTrailingBreak`).
            if upper > lower, let style = Self.hardBreak(endingAt: upper, in: content) {
                upper -= 1
                trailingBreak = style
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
        let copy = fragment(of: fragmentLeaves)
        let edges = CopyEdges(of: copy.document, apart: start.index != end.index)
        return DocumentFragment(document: copy.document, trailingBreak: trailingBreak, edges: edges, origin: self)
    }

    /// The hard break that ends at `offset`, short of its paragraph's or cell's end (where the file holds it).
    private static func hardBreak(endingAt offset: Int, in content: LeafContent) -> HardBreakStyle? {
        switch content {
        case .inline(let inline):
            return offset < inline.length ? hardBreak(endingAt: offset, in: inline) : nil
        case .cells(let cells):
            var start = 0
            for cell in cells {
                if offset > start, offset < start + cell.length {
                    return hardBreak(endingAt: offset - start, in: cell)
                }
                start += cell.length + 1
            }
            return nil
        default:
            return nil
        }
    }

    private static func hardBreak(endingAt offset: Int, in inline: InlineContent) -> HardBreakStyle? {
        for span in inline.spans where span.range.upperBound == offset && span.range.count == 1 {
            if case .hardBreak(let style) = span.style {
                return style
            }
        }
        return nil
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
        return DocumentFragment(document: document, origin: self)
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

extension HardBreakStyle {
    /// The break as Markdown writes it before its line ending (an HTML one as its tag): how Markneat's own pasteboard
    /// type carries a copy's trailing break (`DocumentFragment.trailingBreak`).
    public var written: String {
        switch self {
        case .backslash:
            "\\"
        case .spaces:
            "  "
        case .html(let tag):
            tag
        }
    }

    /// The break `written` wrote; `nil` for anything else, which another app could have put there.
    public init?(written: String) {
        if written == "\\" {
            self = .backslash
        } else if written.count >= 2, written.allSatisfy({ $0 == " " }) {
            self = .spaces
        } else if let tag = HTMLTag(written), tag.name == "br", !tag.isClosing, !written.contains(where: \.isNewline) {
            self = .html(written)
        } else {
            return nil
        }
    }
}
