import Foundation

/// Walks a document's leaves into `ReadingBlock`s, as `HTMLRenderer`'s writer walks them into elements.
struct BlockReader {
    private(set) var blocks: [ReadingBlock] = []
    private var footnotes = FootnoteNotes()
    /// The lists of the parse being read: each numbers its own from the same start.
    private var lists = ListMarks()
    /// The marked containers of an item whose blocks are read apart from it, for the first block that shows.
    private var pendingMarks: [ReadingContainer]?
    /// The table being gathered, its rows so far.
    private var table: GatheredTable?
    /// How the next blocks lay out, as an HTML block's elements say.
    private var alignment = HTMLDisplay.Alignment.natural
    private var direction = HTMLDisplay.Direction.natural
    /// The last text's own way, which text without a letter (a time, an emoji) keeps, as a list's items do.
    private var textWay = HTMLDisplay.Direction.natural

    mutating func read(_ document: MarkdownDocument) {
        // Notes nothing names show too, after the rest; a label's later definitions don't, as in every output.
        footnotes = document.footnoteNotes(keepingUnreferenced: true)
        for (index, leaf) in document.leaves.enumerated() {
            // A leaf of notes reads with the rest of them, below; one that defines none reads where it is.
            if leaf.kind == .raw(.footnoteDefinition), !document.footnoteLabels(of: leaf).isEmpty {
                continue
            }
            if leaf.kind == .paragraph, document.writesNothing(at: index) {
                continue
            }
            read(leaf, content: document.content(at: index), at: index, in: document, outer: [])
        }
        finishTable()
        guard !footnotes.notes.isEmpty else {
            return
        }
        // A rule the text ends in parts the notes from it, as on paper (`gatheringFootnotes()`).
        if blocks.last.map({ !$0.containers.isEmpty || !$0.isDivider }) ?? true {
            add(.divider, leaf: nil, containers: [])
        }
        for note in footnotes.notes {
            lists = ListMarks()
            pendingMarks = [.item(.footnote(note.number))]
            for (index, leaf) in note.blocks.leaves.enumerated() {
                read(leaf, content: note.blocks.content(at: index), at: nil, in: note.blocks, outer: [.item(nil)])
            }
            finishTable()
            if pendingMarks != nil {
                // A note that says nothing yet still shows its number, as its markers do.
                add(.paragraph(AttributedString()), leaf: nil, containers: [.item(nil)], direction: resolved([]))
            }
        }
    }

    private mutating func read(
        _ leaf: Leaf,
        content: LeafContent,
        at index: Int?,
        in document: MarkdownDocument,
        outer: [ReadingContainer]
    ) {
        if case .tableRow(let row) = leaf.kind {
            gather(row, content: content, leaf: index, containers: outer + containers(of: leaf))
            return
        }
        finishTable()
        if MarkdownDocument.paragraphText(ofUnreadDefinition: leaf.kind, content: content) != nil {
            // As the file reads it.
            let paragraph = MarkdownDocument.paragraph(ofUnreadDefinition: content, references: document.references)
            addText(paragraph, leaf: index, containers: outer + containers(of: leaf))
            return
        }
        let containers = outer + containers(of: leaf)
        switch leaf.kind {
        case .paragraph, .empty:
            addText(content.asInline, leaf: index, containers: containers)
        case .heading(let level, _):
            addText(content.asInline, heading: level, leaf: index, containers: containers)
        case .code(let style):
            add(.code(Self.code(content.asText, language: style.language)), leaf: index, containers: containers)
        case .thematicBreak:
            add(.divider, leaf: index, containers: containers)
        case .htmlBlock:
            readShown(htmlBlock: content.asText, leaf: index, containers: containers)
        case .frontMatter:
            add(Self.frontMatter(document.frontMatterFields(), yaml: content.asText), leaf: index, containers: containers)
        case .raw(let reason):
            if reason != .referenceDefinition {
                add(.source(content.asText), leaf: index, containers: containers)
            }
        case .tableRow:
            break
        }
    }

    /// An HTML block as the editor shows it: the blocks its elements stand for, laid out as they say, or its source.
    private mutating func readShown(htmlBlock source: String, leaf index: Int?, containers: [ReadingContainer]) {
        guard let display = HTMLDisplay(html: source) else {
            add(.source(source), leaf: index, containers: containers)
            return
        }
        let outerLists = lists
        lists = ListMarks()
        // Spends a note's pending number too, so its first inner block carries both.
        let marked = marking(containers)
        pendingMarks = marked
        for (inner, leaf) in display.document.leaves.enumerated() {
            (alignment, direction) = (display.alignments[inner], display.directions[inner])
            read(leaf, content: display.document.content(at: inner), at: index, in: display.document, outer: marked.map(\.unmarked))
        }
        finishTable()
        (alignment, direction, pendingMarks, lists) = (.natural, .natural, nil, outerLists)
    }

    private mutating func addText(_ content: InlineContent, heading level: Int? = nil, leaf: Int?, containers: [ReadingContainer]) {
        let text = { (text: AttributedString) in level.map { ReadingContent.heading(text, level: $0) } ?? .paragraph(text) }
        let pieces = InlineReader(footnotes: footnotes).pieces(of: content)
        guard !pieces.isEmpty else {
            add(text(AttributedString()), leaf: leaf, containers: containers, direction: resolved([]))
            return
        }
        let way = resolved(pieces)
        for (index, piece) in pieces.enumerated() {
            let containers = index == 0 ? containers : containers.map(\.unmarked)
            switch piece {
            case .text(let shown):
                add(text(shown), leaf: leaf, containers: containers, direction: way)
            case .image(let image):
                add(.image(image), leaf: leaf, containers: containers, direction: way)
            }
        }
    }

    private mutating func gather(_ row: TableRowInfo, content: LeafContent, leaf: Int?, containers: [ReadingContainer]) {
        if table?.shape.id != row.table.id {
            finishTable()
            table = GatheredTable(leaf: leaf, containers: containers, shape: row.table)
        }
        guard row.role != .delimiter, case .cells(let cells) = content else {
            return
        }
        let reader = InlineReader(footnotes: footnotes)
        table?.rows.append(cells.map { reader.text(of: $0) })
    }

    private mutating func finishTable() {
        guard let table else {
            return
        }
        self.table = nil
        add(.table(ReadingTable(rows: table.rows, alignments: table.shape.alignments)), leaf: table.leaf, containers: table.containers)
    }

    private mutating func add(
        _ content: ReadingContent,
        leaf: Int?,
        containers: [ReadingContainer],
        direction: HTMLDisplay.Direction? = nil
    ) {
        let block = ReadingBlock(
            id: blocks.count,
            leaf: leaf,
            containers: marking(containers),
            alignment: alignment,
            direction: direction ?? self.direction,
            content: content
        )
        blocks.append(block)
    }

    /// The text's way, by its first letter, where nothing says one: one for all its pieces, as the editor shows them
    /// in one paragraph.
    private mutating func resolved(_ pieces: [InlineReader.Piece]) -> HTMLDisplay.Direction {
        guard direction == .natural else {
            return direction
        }
        let text = pieces.map { piece in
            guard case .text(let shown) = piece else {
                return ""
            }
            return String(shown.characters)
        }.joined()
        if let rightToLeft = HTMLDisplay.firstLetterReadsRightToLeft(text) {
            textWay = rightToLeft ? .rightToLeft : .leftToRight
        }
        return textWay
    }

    /// `containers` with the pending marks over its outermost, which they're then spent on.
    private mutating func marking(_ containers: [ReadingContainer]) -> [ReadingContainer] {
        guard let marks = pendingMarks else {
            return containers
        }
        pendingMarks = nil
        return marks + containers.dropFirst(marks.count)
    }

    private mutating func containers(of leaf: Leaf) -> [ReadingContainer] {
        var depth = 0
        return leaf.containers.frames.map { frame in
            guard case .listItem(let item) = frame else {
                return .quote
            }
            defer { depth += 1 }
            guard lists.marked.insert(item.itemID).inserted else {
                return .item(nil)
            }
            return .item(marker(for: item, depth: depth))
        }
    }

    private mutating func marker(for item: ListItemFrame, depth: Int) -> ReadingMarker {
        var number = 0
        if case let .ordered(_, written, _) = item.marker {
            number = lists.last[item.listID].map { $0 + 1 } ?? written
        }
        lists.last[item.listID] = number
        if let task = item.task {
            return .task(checked: task)
        }
        guard case let .ordered(_, _, delimiter) = item.marker else {
            return .bullet(depth: depth)
        }
        return .number("\(number)\(UnicodeScalar(delimiter))")
    }

    private static func code(_ text: String, language name: String?) -> ReadingCode {
        guard let language = CodeTokenizer.language(named: name) else {
            return ReadingCode(text: text, language: name, tokens: [])
        }
        return ReadingCode(text: text, language: name, tokens: CodeTokenizer.tokens(in: text, language: language))
    }

    /// Its tags and fields as the editor's header shows them, or its YAML where the editor shows that instead.
    private static func frontMatter(_ fields: FrontMatterFields?, yaml: String) -> ReadingContent {
        guard let fields else {
            return .code(code(yaml, language: "yaml"))
        }
        let tagField = fields.tagField
        let rows = fields.fields.filter { $0.id != tagField?.id }.map { field in
            switch field.value {
            case .text(let value):
                ReadingFrontMatter.Field(name: field.key, value: value)
            case .tags(let tags):
                ReadingFrontMatter.Field(name: field.key, value: tags.joined(separator: ", "))
            case .fixed(let yaml):
                ReadingFrontMatter.Field(name: field.key, value: yaml)
            }
        }
        return .frontMatter(ReadingFrontMatter(tags: fields.tags, fields: rows))
    }
}

extension ReadingBlock {
    var isDivider: Bool {
        if case .divider = content {
            return true
        }
        return false
    }
}

private struct ListMarks {
    /// The number each list's last item shows, so an ordered list counts from its first item's.
    var last: [UInt64: Int] = [:]
    /// The items whose marker a block showed already.
    var marked: Set<UInt64> = []
}

private struct GatheredTable {
    let leaf: Int?
    let containers: [ReadingContainer]
    let shape: TableShape
    var rows: [[AttributedString]] = []
}

private extension ReadingContainer {
    /// The same container on a block after its item's first.
    var unmarked: ReadingContainer {
        if case .item = self {
            return .item(nil)
        }
        return self
    }
}
