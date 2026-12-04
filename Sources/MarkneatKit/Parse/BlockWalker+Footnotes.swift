import Foundation

/// Footnotes that run on past their first paragraph. The document parse leaves cmark's footnote option off
/// (`CMark.swift`), so a note's later blocks, indented four columns under it, read as indented code, and a line right
/// after that code as a paragraph of its own; here they join the note's one raw leaf, as cmark-gfm reads them with the
/// option on.
///
/// cmark carries a note on through a line indented four or more columns past its containers, or one with nothing at
/// all on it (`parse_footnote_definition_block_prefix`, which reads the line's first byte, before any container's
/// prefix: a blank line in a quote, `>`, ends the note), and through a lazy line that continues a paragraph the note
/// ends with. Which lines it takes is read from cmark itself, once per note (`footnoteEnd(of:)`): the lines that may be
/// its are found by that rule, then cmark, footnotes on, reads them. `FootnoteDefinition.text` reads the note's blocks
/// back by the same rule, and the cmark oracle tests (`FootnoteRegionTests`) hold both to cmark's own reading.
///
/// Where the parse with footnotes off reads a note's lines otherwise than as a paragraph's or code, they stay what it
/// read: a lazy line underlined into a heading, or a table's rows; a lazy line at an item's or a quote's note that ends
/// the container there (a list after it then starts over); and blocks after a note it reads as a link's definition and drops
/// (`[^1]: /url`), which leaves the note no paragraph to go on from: among link definitions, or as an item's first block
/// before two blank lines. A link's definition right under a later paragraph of the note, which cmark reads as a lazy
/// line of it, stays a definition, and one among the note's later blocks defines nothing for the document (it reads
/// as code). And the reverse: a paragraph lazily continuing a note is the note's whole, though a later line of it opens
/// a block that ends the note (`+`, `2.`, a tag alone on its line: none can interrupt a paragraph,
/// `foldParagraphIntoFootnote()`), though a later paragraph of a note in an item or quote with lines outside them (lazy
/// ones) stays its own (a definition opening on a line of it defines nothing, and typing in it parts it from the note
/// as GitHub reads it: written afresh, its lazy lines take the item's prefixes); so is a note's first paragraph, though
/// a line indented under it opens a fence, a heading, a divider, a tag or an empty quote, which cmark reads as a block
/// of the note ending its paragraph, so that a line after it is no longer lazily the note's.
extension BlockWalker {
    /// Folds the last leaf, indented code, into the footnote definition right before it in the same containers, as far
    /// as cmark gives the note lines: the code after a blank line that ends the note stays code. Measures whatever it
    /// leaves last; `false`, changing nothing, when the code isn't the note's.
    mutating func foldCodeIntoFootnote() -> Bool {
        guard leaves.count >= 2, case let note = leaves[leaves.count - 2], note.kind == .raw(.footnoteDefinition),
              let code = leaves.last, code.containers == note.containers else {
            return false
        }
        let end = footnoteEnd(of: note)
        guard code.lines.lowerBound <= end else {
            return false
        }
        leaves.removeLast(2)
        guard end < code.lines.upperBound else {
            leaves.append(extending(note, through: code.lines.upperBound))
            return true
        }
        // The code starts with text, which the note takes, and ends with text, which it doesn't.
        let containers = code.containers
        let lastTaken = (code.lines.lowerBound...end).last { !isBlank($0, containers: containers) } ?? code.lines.lowerBound
        let restStart = ((end + 1)...code.lines.upperBound).first { !isBlank($0, containers: containers) } ?? code.lines.upperBound
        leaves.append(extending(note, through: lastTaken))
        leaves.append(ParsedLeaf(kind: code.kind, containers: containers, lines: restStart...code.lines.upperBound, summary: .zero))
        measureTextLeaf()
        return true
    }

    /// Folds the last leaf, a paragraph, into the footnote definition on the line right before it in the same
    /// containers, when cmark-gfm reads its first line as a lazy line of the note: the note ends with a paragraph, in
    /// code folded into it. The whole paragraph goes, read as the note's; a later line of it that would open a block
    /// there (`2. `, which can't interrupt a paragraph, but ends a note) reads as text, as it did. `false`, changing
    /// nothing, otherwise.
    mutating func foldParagraphIntoFootnote() -> Bool {
        guard leaves.count >= 2, case let note = leaves[leaves.count - 2], note.kind == .raw(.footnoteDefinition),
              let paragraph = leaves.last, paragraph.containers == note.containers,
              paragraph.lines.lowerBound == note.lines.upperBound + 1, paragraph.lines.lowerBound <= footnoteEnd(of: note) else {
            return false
        }
        // Not one with lazy lines, outside the note's items or quotes: written back as the note's, under their prefixes,
        // they would read otherwise (`lazy`, `Head`, `===` underlined into a heading in the item).
        let extractor = ContentExtractor(source: source)
        guard paragraph.lines.allSatisfy({ line in
            extractor.stripContainers(source.lineRange(line), containers: note.containers, isFirstLine: false).matchesContainers
        }) else {
            return false
        }
        leaves.removeLast(2)
        leaves.append(extending(note, through: paragraph.lines.upperBound))
        // A line of it opening another definition (cmark reads one there, as the parse with footnotes off didn't) starts
        // the note the leaf now ends with, whose end is read again.
        if paragraph.lines.contains(where: { line in
            let cursor = extractor.stripContainers(source.lineRange(line), containers: note.containers, isFirstLine: false)
            return FootnoteReader.opensDefinition(source.bytes[cursor.rest.range])
        }) {
            footnoteEnd = nil
        }
        return true
    }

    /// Whether `line` carries on a footnote definition in `containers`, as cmark reads it: every container's prefix
    /// matched, and then four columns of indentation, or a line with nothing at all on it.
    func continuesFootnote(_ line: Int, containers: ContainerPath) -> Bool {
        Self.continuesFootnote(source.lineRange(line), in: source, containers: containers)
    }

    /// `continuesFootnote(_:containers:)` for the line at `range` in `source`, which needn't be a parsed document's: the
    /// serializer reads what it wrote after a note so (`Writer.codeRunOn`).
    static func continuesFootnote(_ range: Range<Int>, in source: SourceBuffer, containers: ContainerPath) -> Bool {
        let cursor = ContentExtractor(source: source).stripContainers(range, containers: containers, isFirstLine: false)
        guard cursor.matchesContainers else {
            return false
        }
        // Nothing at all: cmark reads each line without its ending, then puts a line feed after it.
        let first = source.bytes[range].first
        return first == 10 || first == 13 || cursor.indent >= 4
    }

    /// The last line cmark gives the footnote `note` ends with, from the lines after it that may be the note's: each
    /// carrying it on (`continuesFootnote`), or with text right after a line with text, which may be a lazy line. A
    /// blank line that doesn't carry it on ends them, as does a line with text indented less after a blank one, one
    /// opening another definition or a block (`opensBlockAfterNote(_:)`: cmark's reading would stop there all the same,
    /// but reading on to it would read each nested item's note to the list's end), or one outside the note's containers
    /// (cmark may read it lazily, but the parse with footnotes off ended them there, and only blocks in them are folded).
    /// Read once for the note, from its opening: the blocks it takes in then extend it, and a note a list item holds
    /// reads no further than the item. A leaf opening none reads nothing.
    private mutating func footnoteEnd(of note: ParsedLeaf) -> Int {
        if let known = footnoteEnd, known.start == note.lines.lowerBound {
            return known.end
        }
        // A leaf opening no note by cmark's labels (`[^a b]:`) takes nothing in: reading on would read the lines after
        // it, which no such opening ends, again for each one.
        guard let opening = lastOpening(in: note) else {
            footnoteEnd = (note.lines.lowerBound, note.lines.upperBound)
            return note.lines.upperBound
        }
        let extractor = ContentExtractor(source: source)
        var last = note.lines.upperBound
        var followsBlank = false
        for line in (note.lines.upperBound + 1)..<source.lineCount {
            let cursor = extractor.stripContainers(source.lineRange(line), containers: note.containers, isFirstLine: false)
            if cursor.isBlankRest, !cursor.isLazy {
                guard continuesFootnote(line, containers: note.containers) else {
                    break
                }
                followsBlank = true
            } else {
                let text = source.bytes[cursor.rest.range]
                guard cursor.matchesContainers,
                      cursor.indent >= 4 || !followsBlank && !FootnoteReader.opensDefinition(text) && !Self.opensBlockAfterNote(text) else {
                    break
                }
                followsBlank = false
            }
            last = line
        }
        var end = note.lines.upperBound
        if last > end {
            let lines = opening.line...last
            let range = source.range(ofLines: lines)
            let text = opening.line == note.lines.lowerBound
                ? extractor.extract(kind: note.kind, containers: note.containers, range: range).text
                : extractor.extractContinuation(containers: note.containers, range: range).text
            // The opening line reads the same at the text's start as alone.
            let (read, label) = Self.readable(text, label: opening.label)
            let taken = min(CMarkFootnotes(read[...], labels: [label[...]]).linesTaken, last - opening.line + 1)
            end = max(end, opening.line + taken - 1)
        }
        footnoteEnd = (note.lines.lowerBound, end)
        return end
    }

    /// `text`, a note's lines opening with its definition, as cmark is to read them for where the note ends, and the label
    /// it then has. Its label, at `label`, is one no definition the text nests can have (a run of `~` longer than any in
    /// it): cmark keeps one definition a label names, a nested one over the note (`[^1]: A.` holding `    [^1]: C.`),
    /// whose end would then hang on later lines, which an edit can change with the note's leaf untouched. (cmark looks up
    /// no label over 1,000 bytes, so a note holding a run of 1,000 `~` or more reads as its first paragraph alone.) Then
    /// a line of text: cmark leaves no block of a paragraph that holds only links' definitions, which would make a last
    /// line of them read as the note's; the text after them keeps the paragraph, and its first line. A `<` alone, which
    /// opens nothing, and which no definition takes as its destination (`[b]:` then `x` defines `b`) nor as its title.
    private static func readable(_ text: [UInt8], label: Range<Int>) -> (text: [UInt8], label: [UInt8]) {
        var read = text
        var longestRun = 0
        var run = 0
        for byte in text {
            run = byte == UInt8(ascii: "~") ? run + 1 : 0
            longestRun = max(longestRun, run)
        }
        let tildes = [UInt8](repeating: UInt8(ascii: "~"), count: longestRun + 1)
        read.replaceSubrange(label, with: tildes)
        if read.last == 10 {
            read.removeLast()
        }
        if read.last == 13 {
            read.removeLast()
        }
        return (read + Array("\n<".utf8), tildes)
    }

    /// Whether `line`, with text and indented less than four columns, opens a block right after a note's paragraph, as
    /// cmark-gfm reads it there, which ends the note where a lazy line would go on with it: any block but a paragraph.
    /// More open there than can interrupt a paragraph (an item numbered from 2, or with no text; an HTML tag alone on
    /// its line): cmark tries a new block in the note's container, which isn't the paragraph. cmark reads the line
    /// alone, so its rules are kept whole, but only one starting with a byte that can open a block: most don't.
    private static func opensBlockAfterNote(_ line: ArraySlice<UInt8>) -> Bool {
        let text = line.drop { $0 == 32 || $0 == 9 }
        guard let first = text.first, first >= 48 && first <= 57 || Array("<>-*+_#`~".utf8).contains(first) else {
            return false
        }
        let tree = CMarkTree(parsing: text)
        return withExtendedLifetime(tree) {
            // A link's definition reads as no block: as a lazy line, it's more of the paragraph.
            tree.root.children.first.map { $0.typeName != "paragraph" } ?? false
        }
    }

    /// Whether a definition leaf's text takes in a line right after it opening an item that can't interrupt a paragraph
    /// (numbered past 1, or empty), as the parse reads them, so the item reads as no item: it ends in paragraph text (a link's
    /// definition, a note's first paragraph or a lazy line) or a block that runs to a blank line (`<div>`), not in code
    /// or a fence a note took in.
    static func takesInItemAfter(_ text: ArraySlice<UInt8>) -> Bool {
        var text = text
        if text.last == 10 {
            text = text.dropLast()
        }
        if text.last == 13 {
            text = text.dropLast()
        }
        let document = MarkdownParser.parseBlocks(SourceBuffer(bytes: Array(text) + Array("\n2. x\n".utf8)))
        // Taken, the probe is no item of its own: more of the text's last block, or a paragraph after a definition.
        return document.leaves.last?.containers.depth != 1
    }

    /// Whether a note, its text `note` in `containers`, takes in `block`, the lines of a block of `kind` past the prefixes
    /// of its own `blockContainers` (all the note is in, or some), written right under it, as the parse reads them: both
    /// written under their prefixes (but the block's lazy lines), so a block outside the note's items reads as the file's
    /// lazy line would (text after a link's definition the note ends with goes on with its paragraph, in the note's
    /// items). Taken unless a block of that kind starts there, in as many containers. A paragraph joins a note ending in
    /// paragraph text; `***` or `<div>` interrupts it, `---` underlines it. A table's header row is read with a delimiter
    /// row under it, as it's written. `nil` (a block whose lines aren't known) counts as taken.
    static func takesIn(
        _ block: [Line]?,
        of kind: LeafKind,
        in blockContainers: ContainerPath,
        after note: ArraySlice<UInt8>,
        in containers: ContainerPath
    ) -> Bool {
        guard var lines = block else {
            return true
        }
        if case .tableRow(let row) = kind, row.role == .header {
            lines.append(Line(text: Array(("|" + String(repeating: " - |", count: row.table.alignments.count)).utf8), ending: [10]))
        }
        // The note's items written without their boxes: `- [ ] [^1]:` is no note.
        let noteContainers = ContainerPath(containers.frames.map { frame in
            guard case .listItem(var item) = frame else {
                return frame
            }
            item.task = nil
            return .listItem(item)
        })
        var bytes: [UInt8] = []
        for (index, line) in Self.lines(of: note).enumerated() {
            bytes += Self.prefixed(line, in: noteContainers, first: index == 0)
        }
        let probeStart = bytes.count
        for line in lines {
            bytes += line.isLazy ? line.text + [10] : Self.prefixed(line.text, in: blockContainers, first: false)
        }
        let document = MarkdownParser.parseBlocks(SourceBuffer(bytes: bytes))
        var index = document.leaves.count - 1
        while index >= 0, case .source(let body) = document.leaves[index].body, body.lowerBound > probeStart {
            index -= 1
        }
        guard index >= 0, case .source(let body) = document.leaves[index].body, body.lowerBound == probeStart else {
            return true
        }
        let leaf = document.leaves[index]
        return leaf.containers.depth != blockContainers.depth || !Self.readsAs(leaf.kind, kind)
    }

    /// `text`'s lines, without their line endings.
    private static func lines(of text: ArraySlice<UInt8>) -> [[UInt8]] {
        var text = text
        while text.last == 10 || text.last == 13 {
            text = text.dropLast()
        }
        return text.split(separator: 10, omittingEmptySubsequences: false).map { line in
            Array(line.last == 13 ? line.dropLast() : line)
        }
    }

    /// `line` written in `containers`, as a leaf's `first` line opening them all, or a later one; empty, as a blank line
    /// in them.
    private static func prefixed(_ line: [UInt8], in containers: ContainerPath, first: Bool) -> [UInt8] {
        let prefix = if first {
            ContainerPrefixes.firstLine(containers, opening: 0)
        } else if line.isEmpty {
            ContainerPrefixes.blankLine(containers, depth: containers.depth)
        } else {
            ContainerPrefixes.continuation(containers)
        }
        return prefix + line + [10]
    }

    /// Whether cmark-gfm, footnotes on, reads the first line of `block` right under `note` (both past their containers'
    /// prefixes) as a lazy line of the note. For a block outside the note's items or quotes, which the parse never
    /// folds into the note (`foldParagraphIntoFootnote()`), but GitHub shows as the note's.
    static func continuesLazily(_ first: [UInt8], after note: ArraySlice<UInt8>) -> Bool {
        let noteLines = lines(of: note)
        guard let opening = noteLines.first,
              let label = FootnoteReader.lastLabel(in: opening[...]) else {
            return false
        }
        let text = Array(noteLines.joined(separator: [10])) + [10] + first
        let (read, tildes) = readable(text, label: label.startIndex..<label.endIndex)
        return CMarkFootnotes(read[...], labels: [tildes[...]]).linesTaken > noteLines.count
    }

    /// Whether a leaf of `read` kind is a block of `kind`: a table row of the same role, any other kind the same.
    private static func readsAs(_ read: LeafKind, _ kind: LeafKind) -> Bool {
        if case .tableRow(let readRow) = read, case .tableRow(let row) = kind {
            return readRow.role == row.role
        }
        return read == kind
    }

    /// The line the last definition in `note` opens on, read from its end back (the leaf may hold thousands, one after
    /// another), and where its label is in that line's text.
    private func lastOpening(in note: ParsedLeaf) -> (line: Int, label: Range<Int>)? {
        let extractor = ContentExtractor(source: source)
        for line in note.lines.reversed() {
            let content = line == note.lines.lowerBound
                ? extractor.extract(kind: note.kind, containers: note.containers, range: source.lineRange(line)).text
                : extractor.extractContinuation(containers: note.containers, range: source.lineRange(line)).text
            if let label = FootnoteReader.lastLabel(in: content[...]) {
                return (line, label.startIndex..<label.endIndex)
            }
        }
        return nil
    }

    /// `note` taking in the lines after it through `last`, measured by adding theirs: measuring it whole again for each
    /// block it takes in would read a long note again and again.
    private func extending(_ note: ParsedLeaf, through last: Int) -> ParsedLeaf {
        let range = source.range(ofLines: (note.lines.upperBound + 1)...last)
        let text = ContentExtractor(source: source).extractContinuation(containers: note.containers, range: range).text
        // The line feed that joins them.
        let joint = LeafSummary(displayLength: 1, words: 0, breaks: 1)
        let summary = note.summary + joint + InlineMeasure.measureText(String(utf8: text), countsWords: false)
        return ParsedLeaf(kind: note.kind, containers: note.containers, lines: note.lines.lowerBound...last, summary: summary)
    }

    private func isBlank(_ line: Int, containers: ContainerPath) -> Bool {
        ContentExtractor(source: source).stripContainers(source.lineRange(line), containers: containers, isFirstLine: false).isBlankRest
    }
}
