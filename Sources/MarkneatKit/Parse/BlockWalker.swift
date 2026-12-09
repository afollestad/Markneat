import cmark_gfm
import Foundation

/// A leaf found by the block walk, before trivia and gaps are assigned.
struct ParsedLeaf {
    var kind: LeafKind
    var containers: ContainerPath
    /// Absolute line indices in the document's `SourceBuffer`.
    var lines: ClosedRange<Int>
    var summary: LeafSummary
}

/// Hands out identifiers from a range reserved for one parse chunk, so chunks parsed in parallel never collide.
struct IdentifierAllocator {
    private(set) var next: UInt64

    init(start: UInt64) {
        next = start
    }

    mutating func make() -> UInt64 {
        defer { next += 1 }
        return next
    }
}

/// Flattens a cmark block tree into leaves, each carrying the chain of containers (quotes, list items) it sits in.
///
/// Every non-blank line inside a container ends up in some leaf: lines cmark dropped from its tree (reference
/// definitions) become raw leaves (`BlockWalker+Gaps.swift`).
struct BlockWalker {
    let source: SourceBuffer
    /// The absolute line index of the parsed text's first line.
    let firstLine: Int
    /// Paragraphs and headings of this many source bytes or more keep the display text their measure reads.
    let minimumTextBytes: Int
    var identifiers: IdentifierAllocator
    var leaves: [ParsedLeaf] = []
    /// Large paragraphs' and headings' display texts, by first line (`appendInlineLeaf`): apart from `leaves`, whose
    /// every leaf would otherwise hold room for one.
    var texts: [Int: String] = [:]
    /// Every reference definition found, in document order.
    var definitions: [ParsedDefinition] = []
    /// The first line of the footnote leaf the walk last read the end of, and the last line cmark-gfm gives the note it
    /// ends with, or the leaf's own last line where it opens none (`footnoteEnd(of:)`), read once for all the blocks it
    /// takes in.
    var footnoteEnd: (start: Int, end: Int)?
    /// The task item walked last and its marker's line, where a block after its box can't be a footnote definition
    /// (`isFootnoteDefinition(_:path:startingOn:)`). An item nested in it replaces it, but by then its own first block is walked.
    var taskBoxLine: (itemID: UInt64, line: Int)?

    init(source: SourceBuffer, firstLine: Int, identifiers: IdentifierAllocator, minimumTextBytes: Int) {
        self.source = source
        self.firstLine = firstLine
        self.minimumTextBytes = minimumTextBytes
        self.identifiers = identifiers
    }

    /// Walks the parsed tree's root.
    mutating func walk(_ document: CMarkNode) {
        walkChildren(document.children, path: .root, lines: firstLine...max(firstLine, absoluteLine(document.endLine)))
        // cmark resolved the chunk's links against its own definitions, which the document's table may not hold.
        if !definitions.isEmpty {
            texts = [:]
        }
    }

    /// Walks `node`, which starts on line `start` and ends by line `lastLine` at the latest.
    ///
    /// cmark ends a fenced code block or setext heading on the line being parsed when it closes, which is the line
    /// *after* the block whenever something else closes it, so the walk clamps every block to end before its next
    /// sibling starts and within its parent.
    private mutating func walk(_ node: CMarkNode, path: ContainerPath, start: Int, lastLine: Int) {
        let span = (start: start, last: lastLine)
        switch node.type {
        case CMARK_NODE_BLOCK_QUOTE:
            walkContainer(node, frame: .quote(id: identifiers.make()), path: path, span: span)
        case CMARK_NODE_LIST:
            walkList(node, path: path, span: span)
        case CMARK_NODE_PARAGRAPH:
            if isFootnoteDefinition(node, path: path, startingOn: start) {
                appendLeaf(.raw(.footnoteDefinition), node: node, path: path, span: span, summary: .zero)
                measureTextLeaf()
            } else {
                let measured = appendInlineLeaf(.paragraph, node: node, path: path, span: span)
                if !foldParagraphIntoFootnote() {
                    splitLeadingDefinitions()
                }
                if !measured {
                    readLastAsSource(ifStill: .paragraph)
                }
            }
        case CMARK_NODE_HEADING:
            walkHeading(node, path: path, span: span)
        case CMARK_NODE_CODE_BLOCK:
            let style = codeStyle(node)
            appendLeaf(.code(style), node: node, path: path, span: span, summary: .zero)
            if style == .indented {
                // cmark ends indented code on the blank lines after it, which are trivia before the next leaf.
                trimTrailingBlankLines()
            }
            if style != .indented || !foldCodeIntoFootnote() {
                measureTextLeaf()
            }
        case CMARK_NODE_THEMATIC_BREAK:
            appendLeaf(.thematicBreak, node: node, path: path, span: span, summary: .zero)
            // cmark can end a divider on the blank line after it, which is trivia before the next leaf.
            trimTrailingBlankLines()
        case CMARK_NODE_HTML_BLOCK:
            // cmark ends an HTML block closed by its end marker (`</pre>`, `-->`) on the line before that marker, so
            // its lines are counted from its literal, which holds every one.
            let literal = node.literal.utf8
            let lineCount = max(literal.count { $0 == 10 } + (literal.last == 10 ? 0 : 1), 1)
            let end = min(span.start + lineCount - 1, span.last)
            leaves.append(ParsedLeaf(kind: .htmlBlock, containers: path, lines: span.start...max(end, span.start), summary: .zero))
            measureTextLeaf()
        default:
            if node.typeName == "table" {
                walkTable(node, path: path, span: span)
            } else {
                appendLeaf(.raw(.unsupported), node: node, path: path, span: span, summary: .zero)
                measureTextLeaf()
            }
        }
    }

    /// Measures the last leaf from the text it displays, which for code, HTML, and raw blocks is its extracted content.
    mutating func measureTextLeaf() {
        guard var last = leaves.popLast() else {
            return
        }
        let content = ContentExtractor(source: source).extract(kind: last.kind, containers: last.containers, range: source.range(ofLines: last.lines))
        last.summary = InlineMeasure.measureText(String(utf8: content.text), countsWords: false)
        leaves.append(last)
    }

    private mutating func walkHeading(_ node: CMarkNode, path: ContainerPath, span: (start: Int, last: Int)) {
        let style: HeadingStyle = node.isSetextHeading ? .setext : .atx(closed: headingIsClosed(node))
        let kind = LeafKind.heading(level: node.headingLevel, style: style)
        let measured = appendInlineLeaf(kind, node: node, path: path, span: span)
        if style == .setext {
            trimTrailingBlankLines()
            trimLinePastUnderline()
            splitLeadingDefinitions()
        }
        if !measured {
            readLastAsSource(ifStill: kind)
        }
    }

    /// Appends a paragraph or heading measured from `node`'s inlines. One of `minimumTextBytes` or more is read as its display
    /// text instead, which the leaf keeps (`MarkdownDocument.parsedText(of:)`) rather than the editor parsing it again.
    /// `false`, the leaf unmeasured, where the inlines nest past `InlineParser.maximumDepth`.
    private mutating func appendInlineLeaf(_ kind: LeafKind, node: CMarkNode, path: ContainerPath, span: (start: Int, last: Int)) -> Bool {
        appendLeaf(kind, node: node, path: path, span: span, summary: .zero)
        guard !node.nestsDeeper(than: InlineParser.maximumDepth), var last = leaves.popLast() else {
            return false
        }
        defer { leaves.append(last) }
        // Not a paragraph a table split off (no position, `startLine(of:at:)`): cmark-gfm read its `\|`s as `|`s.
        if node.startLine > 0, source.range(ofLines: last.lines).count >= minimumTextBytes {
            // Footnotes are off in the walk's tree, so only a node shown as its source needs the content it isn't given.
            var builder = InlineBuilder(textOf: [])
            builder.build(node)
            if !builder.needsSource {
                last.summary = InlineMeasure.measureText(builder.text, wordText: PlainTextProjection.blanking(builder.rawRanges, in: builder.text))
                texts[last.lines.lowerBound] = builder.text
                return true
            }
        }
        last.summary = measure(node)
        return true
    }

    /// Makes the last leaf one raw leaf of its source, unless a fold or split already changed its kind.
    private mutating func readLastAsSource(ifStill kind: LeafKind) {
        guard leaves.last?.kind == kind else {
            return
        }
        leaves[leaves.count - 1].kind = .raw(.unsupported)
        measureTextLeaf()
    }

    /// Walks the children of a container spanning `lines`, each limited to end before the next one starts, and claims
    /// the lines between them.
    private mutating func walkChildren(_ children: [CMarkNode], path: ContainerPath, lines: ClosedRange<Int>) {
        let starts = children.indices.map { startLine(of: children, at: $0) }
        var next = lines.lowerBound
        for (index, child) in children.enumerated() {
            let start = starts[index]
            claimGap(next..<max(next, start), path: path, containerStart: lines.lowerBound)
            let limit = index + 1 < children.count ? min(lines.upperBound, starts[index + 1] - 1) : lines.upperBound
            if path.depth >= ContainerPath.maximumDepth, child.type == CMARK_NODE_BLOCK_QUOTE || child.type == CMARK_NODE_LIST {
                appendLeaf(.raw(.unsupported), node: child, path: path, span: (start, max(limit, start)), summary: .zero)
                trimTrailingBlankLines()
                measureTextLeaf()
            } else {
                walk(child, path: path, start: start, lastLine: max(limit, start))
            }
            next = max(next, start, (leaves.last?.lines.upperBound ?? start) + 1)
        }
        claimGap(next..<max(next, lines.upperBound + 1), path: path, containerStart: lines.lowerBound)
    }

    /// Where `children[index]` starts. When a table interrupts a paragraph, cmark-gfm's table extension turns the
    /// paragraph's node into the table, so the table reports the paragraph's first line and the paragraph split off in
    /// front of it reports no position at all.
    private func startLine(of children: [CMarkNode], at index: Int) -> Int {
        let child = children[index]
        if child.typeName == "table" {
            return tableHeaderLine(child)
        }
        if child.startLine == 0, index + 1 < children.count, children[index + 1].typeName == "table" {
            return absoluteLine(children[index + 1].startLine)
        }
        return absoluteLine(child.startLine)
    }

    /// A table's header line, counted back from its last line: its rows are consecutive lines, and its end and body
    /// rows keep accurate positions when its start doesn't (`startLine(of:at:)`).
    private func tableHeaderLine(_ table: CMarkNode) -> Int {
        let bodyRows = table.children.count { !$0.isTableHeaderRow }
        return max(absoluteLine(table.endLine) - bodyRows - 1, absoluteLine(table.startLine))
    }

    private mutating func walkContainer(_ node: CMarkNode, frame: ContainerFrame, path: ContainerPath, span: (start: Int, last: Int)) {
        let nested = path.appending(frame)
        let before = leaves.count
        let limit = max(min(span.last, absoluteLine(node.endLine)), span.start)
        walkChildren(node.children, path: nested, lines: span.start...limit)
        if leaves.count == before {
            appendLeaf(.empty, node: node, path: nested, span: (span.start, limit), summary: .zero)
        }
    }

    private mutating func walkList(_ list: CMarkNode, path: ContainerPath, span: (start: Int, last: Int)) {
        let listID = identifiers.make()
        let items = list.children
        for (index, item) in items.enumerated() {
            var frame = ListItemFrame(
                itemID: identifiers.make(),
                listID: listID,
                marker: marker(of: item, in: list),
                task: item.isTaskItem ? taskBox(of: item, in: list) : nil,
                contentIndent: item.listItemContentIndent,
                isTight: list.listIsTight,
                opensOnOwnLine: item.firstChild.map { $0.startLine > item.startLine } ?? false
            )
            let start = index == 0 ? span.start : absoluteLine(item.startLine)
            if frame.task != nil {
                taskBoxLine = (frame.itemID, absoluteLine(item.startLine))
            }
            let limit = index + 1 < items.count ? min(span.last, absoluteLine(items[index + 1].startLine) - 1) : span.last
            if item.firstChild == nil {
                frame.opensOnOwnLine = holdsTextPastMarkerLine(frame, in: path, markerLine: absoluteLine(item.startLine), through: limit)
            }
            walkContainer(item, frame: .listItem(frame), path: path, span: (start, max(limit, start)))
        }
    }

    /// Whether an item cmark gives no block (all it holds is link definitions, which cmark drops from its tree) holds
    /// them from the line after its marker's, which then sits alone on its line: the separator before its first leaf
    /// holds the marker (`Writer.openedInSeparator`), and an edit writing it again would add an empty item. An item
    /// opening with a blank line ends at a second one, and cmark ends nothing it drops, so a line outside it (lazy, or
    /// less indented) can follow: neither is the item's.
    private func holdsTextPastMarkerLine(_ frame: ListItemFrame, in path: ContainerPath, markerLine: Int, through last: Int) -> Bool {
        let nested = path.appending(.listItem(frame))
        let extractor = ContentExtractor(source: source)
        guard markerLine < last,
              extractor.stripContainers(source.lineRange(markerLine), containers: nested, isFirstLine: true).isBlankRest else {
            return false
        }
        let next = extractor.stripContainers(source.lineRange(markerLine + 1), containers: nested, isFirstLine: false)
        return next.matchesContainers && !next.isLazy && !next.isBlankRest
    }

    /// Drops trailing lines from the last leaf that hold nothing once its containers' prefixes are stripped (blank lines,
    /// or a lone `>` in a quote); they belong to the trivia before the next leaf.
    mutating func trimTrailingBlankLines() {
        guard var last = leaves.popLast() else {
            return
        }
        let extractor = ContentExtractor(source: source)
        var end = last.lines.upperBound
        while end > last.lines.lowerBound,
              extractor.stripContainers(source.lineRange(end), containers: last.containers, isFirstLine: false).isBlankRest {
            end -= 1
        }
        last.lines = last.lines.lowerBound...end
        leaves.append(last)
    }

    private mutating func walkTable(_ table: CMarkNode, path: ContainerPath, span: (start: Int, last: Int)) {
        // A row, then its cells, then their inlines.
        guard !table.nestsDeeper(than: InlineParser.maximumDepth + 2) else {
            appendLeaf(.raw(.unsupported), node: table, path: path, span: span, summary: .zero)
            trimTrailingBlankLines()
            measureTextLeaf()
            return
        }
        let shape = TableShape(id: identifiers.make(), alignments: table.tableAlignments)
        for row in table.children {
            guard row.isTableHeaderRow else {
                let kind = LeafKind.tableRow(TableRowInfo(table: shape, role: .body))
                appendLeaf(kind, node: row, path: path, span: (absoluteLine(row.startLine), span.last), summary: measure(row))
                continue
            }
            // The header row's own position may be wrong (`tableHeaderLine(_:)`), and GFM's delimiter row
            // (`|---|:--:|`) has no node at all; it's always the line after the header.
            let header = span.start
            leaves.append(ParsedLeaf(
                kind: .tableRow(TableRowInfo(table: shape, role: .header)),
                containers: path,
                lines: header...header,
                summary: measure(row)
            ))
            leaves.append(ParsedLeaf(
                kind: .tableRow(TableRowInfo(table: shape, role: .delimiter)),
                containers: path,
                lines: (header + 1)...(header + 1),
                summary: .zero
            ))
        }
    }

    private mutating func appendLeaf(_ kind: LeafKind, node: CMarkNode, path: ContainerPath, span: (start: Int, last: Int), summary: LeafSummary) {
        // A node cmark left without a position (`startLine(of:at:)`) runs to its limit.
        let reportedEnd = node.endLine > 0 ? absoluteLine(node.endLine) : span.last
        let end = max(span.start, min(reportedEnd, span.last))
        leaves.append(ParsedLeaf(kind: kind, containers: path, lines: span.start...end, summary: summary))
    }

    func absoluteLine(_ cmarkLine: Int) -> Int {
        Self.absoluteLine(cmarkLine, firstLine: firstLine, lineCount: source.lineCount)
    }

    static func absoluteLine(_ cmarkLine: Int, firstLine: Int, lineCount: Int) -> Int {
        min(firstLine + max(min(cmarkLine, lineCount), 1) - 1, max(lineCount - 1, 0))
    }

    /// `node`'s inline summary (`InlineMeasure`), what it reads as written taken from the source and first line alone,
    /// not the walker, whose leaves grow as the summary goes into one.
    func measure(_ node: CMarkNode) -> LeafSummary {
        let (source, firstLine) = (source, firstLine)
        return InlineMeasure.measure(node) { Self.written($0, in: source, firstLine: firstLine) }
    }

    /// An inline node's source as written, where it lies on one line: `nil` across lines, or where cmark gave no place.
    static func written(_ node: CMarkNode, in source: SourceBuffer, firstLine: Int) -> ArraySlice<UInt8>? {
        guard node.startLine > 0, node.endLine == node.startLine, node.startColumn > 0, node.endColumn >= node.startColumn,
              source.lineCount > 0 else {
            return nil
        }
        let range = source.lineRange(absoluteLine(node.startLine, firstLine: firstLine, lineCount: source.lineCount))
        let start = range.lowerBound + node.startColumn - 1
        let end = range.lowerBound + node.endColumn
        return end <= range.upperBound ? source.bytes[start..<end] : nil
    }

    /// The bytes of a node's first line from its start column on.
    func bytesFromStart(of node: CMarkNode) -> ArraySlice<UInt8> {
        guard source.lineCount > 0 else {
            return []
        }
        let range = source.lineRange(absoluteLine(node.startLine))
        let start = min(range.lowerBound + max(node.startColumn - 1, 0), range.upperBound)
        return source.bytes[start..<range.upperBound]
    }

    private func marker(of item: CMarkNode, in list: CMarkNode) -> ListMarker {
        let bytes = bytesFromStart(of: item)
        guard list.listIsOrdered else {
            return .bullet(bytes.first ?? UInt8(ascii: "-"))
        }
        let digits = bytes.prefix { $0 >= UInt8(ascii: "0") && $0 <= UInt8(ascii: "9") }
        let number = Int(String(utf8: digits)) ?? list.listStart
        let delimiter: UInt8 = list.listUsesParenthesis ? UInt8(ascii: ")") : UInt8(ascii: ".")
        return .ordered(start: list.listStart, number: number, delimiter: delimiter)
    }

    /// Whether a task item's box is checked, read from the box itself, as the GFM spec and other GFM readers have it, or
    /// `nil` when its marker's line holds none. cmark-gfm checks a task whose first line holds `[x]` or `[X]` anywhere (a
    /// code span, an image's alt text, a link's text there would check an unchecked box, and a save would write it
    /// checked), and tries its box scanner on any line inside an item: after a blank line, `  2x [x] faster` makes the
    /// item a task, whose marker line would then lose its first 3 bytes as the box.
    private func taskBox(of item: CMarkNode, in list: CMarkNode) -> Bool? {
        var bytes = bytesFromStart(of: item)
        if list.listIsOrdered {
            bytes = bytes.drop { $0 >= UInt8(ascii: "0") && $0 <= UInt8(ascii: "9") }
        }
        // The bullet or the number's delimiter, then the box between the spaces cmark-gfm's scanner takes around it.
        let spaces: [UInt8] = [32, 9, 11, 12]
        let box = Array(bytes.dropFirst().drop { spaces.contains($0) }.prefix(4))
        let checked: [UInt8] = [UInt8(ascii: "x"), UInt8(ascii: "X")]
        guard box.count == 4, box[0] == UInt8(ascii: "["), box[1] == 32 || checked.contains(box[1]), box[2] == UInt8(ascii: "]"),
              spaces.contains(box[3]) else {
            return nil
        }
        return checked.contains(box[1])
    }

    private func codeStyle(_ node: CMarkNode) -> CodeStyle {
        guard let fence = node.fence else {
            return .indented
        }
        return .fenced(character: fence.character, length: fence.length, info: node.fenceInfo)
    }

    /// Whether an ATX heading's source ends with a closing run of `#`s, which serializing an edit keeps.
    private func headingIsClosed(_ node: CMarkNode) -> Bool {
        let line = bytesFromStart(of: node)
        let trimmed = line.reversed().drop { $0 == 10 || $0 == 13 || $0 == 32 || $0 == 9 }
        guard trimmed.first == UInt8(ascii: "#") else {
            return false
        }
        let afterHashes = trimmed.drop { $0 == UInt8(ascii: "#") }
        return afterHashes.first == 32 || afterHashes.first == 9
    }
}
