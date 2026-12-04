import Foundation

/// Positions in a leaf's content as source bytes, and back, for carrying a caret between the rendered view and source
/// mode. Each content line maps to its source line through `ContentExtractor`'s line origins, past the container
/// prefixes and leaf syntax it strips; inline text maps to its content through the top-level run (`InlineOrigin`)
/// holding it, character by character, skipping the run's markup; a table row's text, cell by cell.
extension MarkdownDocument {
    /// The source byte `position` stands at, or `nil` when its leaf no longer points into the source (an edit since). A
    /// leaf that writes nothing at the end (`unwrittenStart`: the editor's paragraph for the caret there) stands at the
    /// source's end.
    public func sourceOffset(of position: DocumentPosition) -> Int? {
        guard position.index >= 0, position.index < leaves.count else {
            return nil
        }
        guard let map = LeafSourceMap(leaves[position.index], in: self) else {
            return position.index >= unwrittenStart ? source.bytes.count : nil
        }
        return map.source(ofContent: map.content(ofDisplay: position.offset))
    }

    /// The position the source byte `offset` stands at: in the last leaf starting at or before it, as far into that
    /// leaf's content as the byte is, or at the source's end, in the first leaf that writes nothing there. `nil` when no
    /// leaf there points into the source.
    public func position(atSourceOffset offset: Int) -> DocumentPosition? {
        let unwritten = unwrittenStart
        if unwritten < leaves.count, offset >= source.bytes.count {
            return DocumentPosition(index: unwritten, offset: 0)
        }
        guard let index = leafIndex(atSourceOffset: offset, before: unwritten), let map = LeafSourceMap(leaves[index], in: self) else {
            return nil
        }
        return DocumentPosition(index: index, offset: map.display(ofContent: map.content(ofSource: offset)))
    }

    /// Where the source bytes `range` show, as `position(atSourceOffset:)` places each end. Content that shows nothing
    /// (a link's destination or title, an `<a href>` tag, an image's source) shows at one place: there, the link, image
    /// or footnote marker in the same run whose text ends at that place, or else starts there, is what shows it, so a
    /// search match in it selects the link rather than a place beside it. Other markup showing nothing stays a caret
    /// (an entity's name or a `<br>`'s letters even ending a link's text), unless it's in a run with a link at that
    /// place (a delimiter around it, `**[Docs](…)**`), which takes it for the link's.
    public func shownRange(ofSource range: Range<Int>) -> (start: DocumentPosition, end: DocumentPosition)? {
        guard let start = position(atSourceOffset: range.lowerBound), let end = position(atSourceOffset: range.upperBound) else {
            return nil
        }
        guard start == end, !range.isEmpty, start.index < unwrittenStart, let map = LeafSourceMap(leaves[start.index], in: self),
              let link = map.link(showingSource: range, at: start.offset) else {
            return (start, max(start, end))
        }
        return (DocumentPosition(index: start.index, offset: link.lowerBound), DocumentPosition(index: start.index, offset: link.upperBound))
    }

    /// The last leaf before `end` whose source starts at or before `offset`, by binary search over leaves in source
    /// order; a leaf with no source of its own (an edit since) ends the search where it's found, so the leaves that write
    /// nothing at the end, which have none, are left out.
    private func leafIndex(atSourceOffset offset: Int, before end: Int) -> Int? {
        var low = 0
        var high = end - 1
        var found: Int?
        while low <= high {
            let middle = (low + high) / 2
            guard case .source(let range) = leaves[middle].body else {
                return found ?? middle
            }
            if range.lowerBound <= offset {
                found = middle
                low = middle + 1
            } else {
                high = middle - 1
            }
        }
        return found ?? (end == 0 ? nil : 0)
    }
}

/// One clean leaf's content against its source and its displayed text.
private struct LeafSourceMap {
    /// The leaf's source lines.
    let range: Range<Int>
    let extracted: ExtractedContent
    /// Where each content line starts in `extracted.text`.
    let lineStarts: [Int]
    let display: Display

    /// How the displayed text stands against the content.
    enum Display {
        /// A text block's text is its content, byte for byte.
        case same(String)
        /// Inline text, against the content run by run.
        case inline(InlineSourceMap)
        /// A table row's cells, each against its bytes.
        case cells(CellsMap)
        /// No text (a delimiter row, a divider): every offset is the leaf's start.
        case none
    }

    init?(_ leaf: Leaf, in document: MarkdownDocument) {
        guard case .source(let range) = leaf.body else {
            return nil
        }
        self.range = range
        let extracted = ContentExtractor(source: document.source).extract(kind: leaf.kind, containers: leaf.containers, range: range)
        self.extracted = extracted
        var starts = [0]
        for (index, byte) in extracted.text.enumerated() where byte == 10 {
            starts.append(index + 1)
        }
        lineStarts = starts
        switch LeafContentReader.content(of: leaf, in: document) {
        case .inline(let inline):
            display = .inline(InlineSourceMap(inline, content: extracted.text))
        case .text(let text):
            display = .same(text)
        case .cells(let cells):
            display = .cells(CellsMap(cells, content: extracted.text))
        case .none:
            display = .none
        }
    }

    // MARK: Display ↔ content

    func content(ofDisplay offset: Int) -> Int {
        switch display {
        case .same(let text):
            let utf16 = text.utf16
            var index = utf16.index(utf16.startIndex, offsetBy: min(max(offset, 0), utf16.count))
            while index > utf16.startIndex, index.samePosition(in: text.unicodeScalars) == nil {
                index = utf16.index(before: index)
            }
            return text.utf8.distance(from: text.utf8.startIndex, to: index)
        case .inline(let map):
            return map.content(ofDisplay: offset)
        case .cells(let map):
            return map.content(ofDisplay: offset)
        case .none:
            return 0
        }
    }

    func display(ofContent byte: Int) -> Int {
        switch display {
        case .same(let text):
            let utf8 = text.utf8
            var index = utf8.index(utf8.startIndex, offsetBy: min(max(byte, 0), utf8.count))
            while index > utf8.startIndex, index.samePosition(in: text.unicodeScalars) == nil {
                index = utf8.index(before: index)
            }
            return text.utf16.distance(from: text.utf16.startIndex, to: index)
        case .inline(let map):
            return map.display(ofContent: byte)
        case .cells(let map):
            return map.display(ofContent: byte)
        case .none:
            return 0
        }
    }

    /// The display range of the link, image or footnote marker showing the source bytes `range`, which show nothing but
    /// at `offset` (`MarkdownDocument.shownRange(ofSource:)`), when they're past one content byte (not a block's
    /// syntax).
    func link(showingSource range: Range<Int>, at offset: Int) -> Range<Int>? {
        let byte = content(ofSource: range.lowerBound)
        guard byte < content(ofSource: range.upperBound) else {
            return nil
        }
        // Bytes inside the character before the place (a reference's name) are its markup, not a link's.
        switch display {
        case .inline(let map):
            guard !map.isInsideCharacter(before: offset, at: byte) else {
                return nil
            }
            return Self.link(in: map.spans, at: offset, within: map.runDisplay(ofContent: byte))
        case .cells(let map):
            guard let (column, run) = map.runDisplay(ofContent: byte) else {
                return nil
            }
            let start = CellPosition.start(of: column, in: map.cells)
            let cell = map.written[column]
            guard !cell.map.isInsideCharacter(before: offset - start, at: cell.read(ofContent: byte)) else {
                return nil
            }
            return Self.link(in: map.cells[column].spans, at: offset - start, within: run).map { ($0.lowerBound + start)..<($0.upperBound + start) }
        case .same, .none:
            return nil
        }
    }

    /// The innermost link, image or footnote marker in `spans`, showing within `run` (a link beside the run, the next
    /// one's or one before, isn't what shows its markup), whose text ends at `offset`, or else starts there.
    private static func link(in spans: [InlineSpan], at offset: Int, within run: Range<Int>?) -> Range<Int>? {
        guard let run else {
            return nil
        }
        let links = spans.filter { span in
            guard !span.range.isEmpty, span.range.overlaps(run) else {
                return false
            }
            switch span.style {
            case .link, .image, .footnoteReference:
                return true
            default:
                return false
            }
        }
        let ending = links.filter { $0.range.upperBound == offset }
        return (ending.isEmpty ? links.filter { $0.range.lowerBound == offset } : ending).min { $0.range.count < $1.range.count }?.range
    }

    // MARK: Content ↔ source

    /// The source byte a content byte stands at: the same column of its line, past that line's prefixes, and past any
    /// spaces standing in for a split tab, which have no byte of their own.
    func source(ofContent byte: Int) -> Int {
        guard !extracted.lineOrigins.isEmpty else {
            return range.lowerBound
        }
        let line = min((lineStarts.lastIndex { $0 <= byte } ?? 0), extracted.lineOrigins.count - 1)
        let column = max(byte - lineStarts[line] - padding(of: line), 0)
        return min(extracted.lineOrigins[line] + column, range.upperBound)
    }

    /// The content byte a source byte stands at: the same column of its line, or the nearest end of the line's content
    /// when the byte is in a prefix or a line ending.
    func content(ofSource offset: Int) -> Int {
        guard let line = extracted.lineOrigins.lastIndex(where: { $0 <= offset }), line < lineStarts.count else {
            return 0
        }
        let end = line + 1 < lineStarts.count ? lineStarts[line + 1] - 1 : extracted.text.count
        return min(lineStarts[line] + padding(of: line) + offset - extracted.lineOrigins[line], end)
    }

    private func padding(of line: Int) -> Int {
        line < extracted.linePaddings.count ? extracted.linePaddings[line] : 0
    }
}

/// A table row's text against its content: the row's text is its cells' joined by one unit each
/// (`CellPosition`), and each cell is inline text against its bytes (`GFMTableSplitter`), with `\|` read as `|`.
/// Bytes between cells stand at the end of the cell before their pipe and the start of the one after it.
private struct CellsMap {
    let cells: [InlineContent]
    /// The cells the row's bytes write, up to as many as the table shows, each with where its bytes are in the content.
    let written: [Cell]

    struct Cell {
        let range: Range<Int>
        let map: InlineSourceMap
        /// Where each `\|` is in the cell's bytes as read (its `|`), in order.
        let escapes: [Int]
        /// The pipe after the cell in the content, or the content's end where none follows.
        let pipe: Int

        /// The content byte the cell's byte as read stands at: past the backslashes before it.
        func content(ofRead byte: Int) -> Int {
            range.lowerBound + byte + escapes.prefix { $0 < byte }.count
        }

        /// The cell's byte as read that a content byte stands at: a backslash as the `|` after it.
        func read(ofContent byte: Int) -> Int {
            let offset = min(max(byte - range.lowerBound, 0), range.count)
            let before = escapes.enumerated().prefix { $0.element + $0.offset < offset }.count
            return offset - before
        }
    }

    init(_ cells: [InlineContent], content: [UInt8]) {
        self.cells = cells
        let ranges = Array(GFMTableSplitter.cells(in: content).prefix(cells.count))
        written = ranges.enumerated().map { column, range in
            var read: [UInt8] = []
            var escapes: [Int] = []
            var index = range.lowerBound
            while index < range.upperBound {
                if content[index] == UInt8(ascii: "\\"), index + 1 < range.upperBound, content[index + 1] == UInt8(ascii: "|") {
                    escapes.append(read.count)
                    index += 1
                }
                read.append(content[index])
                index += 1
            }
            let next = column + 1 < ranges.count ? ranges[column + 1].lowerBound : content.count
            let pipe = content[range.upperBound..<next].firstIndex(of: UInt8(ascii: "|")) ?? next
            return Cell(range: range, map: InlineSourceMap(cells[column], content: read), escapes: escapes, pipe: pipe)
        }
    }

    func content(ofDisplay offset: Int) -> Int {
        let place = CellPosition(offset, in: cells)
        guard place.column < written.count else {
            return written.last?.range.upperBound ?? 0
        }
        let cell = written[place.column]
        return cell.content(ofRead: cell.map.content(ofDisplay: place.offset))
    }

    func display(ofContent byte: Int) -> Int {
        guard let column = column(ofContent: byte) else {
            return 0
        }
        let cell = written[column]
        let start = CellPosition.start(of: column, in: cells)
        if byte > cell.range.upperBound {
            return byte <= cell.pipe || column + 1 == written.count ? start + cells[column].length : start + cells[column].length + 1
        }
        return start + cell.map.display(ofContent: cell.read(ofContent: byte))
    }

    /// The column holding content byte `byte` and the display range, in that cell's text, of the run holding it.
    func runDisplay(ofContent byte: Int) -> (column: Int, run: Range<Int>)? {
        guard let column = column(ofContent: byte), byte <= written[column].range.upperBound else {
            return nil
        }
        let cell = written[column]
        return cell.map.runDisplay(ofContent: cell.read(ofContent: byte)).map { (column, $0) }
    }

    /// The last written cell starting at or before `byte`, or the first.
    private func column(ofContent byte: Int) -> Int? {
        guard !written.isEmpty else {
            return nil
        }
        return written.lastIndex { $0.range.lowerBound <= byte } ?? 0
    }
}
