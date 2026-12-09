import cmark_gfm
import Foundation

/// Parses one block's inline Markdown into `InlineContent`.
///
/// Blocks are parsed on their own, when shown or edited, rather than during the document parse, so a 100 MB file never
/// builds inline structures for blocks nobody looks at. Reference links still resolve against the definitions the block
/// refers to.
public enum InlineParser {
    /// Inline nodes nested deeper read as their source: building and measuring recurse once a level, and a word in
    /// hundreds of `*`s overflows a task thread's stack.
    static let maximumDepth = 32

    public static func parse(_ content: [UInt8], references: ReferenceTable) -> InlineContent {
        guard !content.isEmpty else {
            return .empty
        }
        // Built from the bytes cmark parsed, which its positions are in: an origin holds a NUL's U+FFFD, which an edited
        // block writes back, and `InlineSourceMap` maps source positions past one.
        let input = CMarkInput(content)
        let footnotes = namesFootnote(in: input.bytes, references: references)
        return build(input, references: references, footnotes: footnotes)
            ?? build(input, references: references, footnotes: false)
            ?? .empty
    }

    /// `input` parsed and built, or `nil` where `footnotes` read a reference whose place can't be trusted, most often one
    /// whose label ran over a line ending, or one no note defines that would read as more than text with them off
    /// (`InlineBuilder.misplacesFootnoteReference`): the block is read with footnotes off instead, its markers as text.
    private static func build(_ input: CMarkInput, references: ReferenceTable, footnotes: Bool) -> InlineContent? {
        let tree = inlineTree(input, references: references, footnotes: footnotes)
        // Nodes point into the tree, so it must stay alive while the builder reads them.
        return withExtendedLifetime(tree) {
            guard !tree.root.nestsDeeper(than: maximumDepth) else {
                return asWritten(input)
            }
            let layout = lineLayout(of: tree.root, in: input.bytes)
            var builder = InlineBuilder(
                content: input.bytes,
                lineStarts: layout.lineStarts,
                breaks: layout.breaks,
                footnotes: footnotes ? references.footnotes : []
            )
            builder.build(tree.root)
            return builder.misplacesFootnoteReference ? nil : builder.result
        }
    }

    /// Whether `content` holds a `[^` and names a footnote label `references` defines, in brackets, which is when
    /// cmark-gfm's footnote option can read a marker in it: a note's key a link's definition takes too (`[ ^x]: /u`)
    /// as well, which reads as the note's where a label no link defines follows (`[^x][^y]`). Off everywhere else, the
    /// parse reads exactly as it did before markers rendered, and an undefined `[^x]` reads as the text it has always
    /// been. The leaves measured again once the labels are read take in all of these
    /// (`MarkdownDocument.remeasureFootnoteReferences(stop:)`), or their summaries wouldn't be their content's. Off too
    /// where a reference may run over a line ending (`InlineBuilder.holdsReferenceOverLineEnd`), which cmark misplaces,
    /// an image's alt text's as well.
    static func namesFootnote(in content: [UInt8], references: ReferenceTable) -> Bool {
        guard !references.footnotes.isEmpty, content.withUnsafeBufferPointer({ MarkdownDocument.holdsFootnoteOpener($0) }) else {
            return false
        }
        return namesLabel(in: content) { references.footnotes.contains($0) } && !InlineBuilder.holdsReferenceOverLineEnd(content)
    }

    /// `content`'s display text, `parse(_:references:)`'s `text`, without the spans and origins, or the line layout that
    /// places them, from a tree parsed only as far as its text: what a paragraph shown as segments of plain text needs, a
    /// 10 MB one's in under half the time.
    public static func displayText(_ content: [UInt8], references: ReferenceTable) -> String {
        textOnly(content, references: references)?.text ?? parse(content, references: references).text
    }

    /// `content`'s text as its words are counted (`PlainTextProjection.wordText(of:)`), read as `displayText` reads it.
    static func wordText(_ content: [UInt8], references: ReferenceTable) -> String {
        guard let read = textOnly(content, references: references) else {
            return PlainTextProjection.wordText(of: .inline(parse(content, references: references)))
        }
        return PlainTextProjection.blanking(read.raw, in: read.text)
    }

    /// `displayText` and `wordText` together, from one read: what measuring a block takes.
    static func textAndWordText(_ content: [UInt8], references: ReferenceTable) -> (text: String, wordText: String) {
        if let read = textOnly(content, references: references) {
            return (read.text, PlainTextProjection.blanking(read.raw, in: read.text))
        }
        let parsed = LeafContent.inline(parse(content, references: references))
        return (PlainTextProjection.text(of: parsed), PlainTextProjection.wordText(of: parsed))
    }

    /// `content`'s display text and where it shows source as written, from a text-only build, read with footnotes off
    /// where `parse(_:references:)` would be; `nil` when a node shown as its source (`[](url)`) needs the whole parse's
    /// tree and line layout to place it.
    private static func textOnly(_ content: [UInt8], references: ReferenceTable) -> (text: String, raw: [Range<Int>])? {
        guard !content.isEmpty else {
            return ("", [])
        }
        let input = CMarkInput(content)
        let footnotes = namesFootnote(in: input.bytes, references: references)
        guard var read = textOnly(input, references: references, footnotes: footnotes) else {
            let text = asWritten(input).text
            return (text, [0..<text.utf16.count])
        }
        if read.misplacesFootnoteReference, let unplaced = textOnly(input, references: references, footnotes: false) {
            read = unplaced
        }
        return read.needsSource ? nil : (read.text, read.rawRanges)
    }

    /// A text-only build of `input`; with `footnotes`, given the line layout that places their references, a walk of
    /// the tree's breaks far cheaper than the whole build. `nil` past `maximumDepth`.
    private static func textOnly(_ input: CMarkInput, references: ReferenceTable, footnotes: Bool) -> InlineBuilder? {
        let tree = inlineTree(input, references: references, textOnly: true, footnotes: footnotes)
        return withExtendedLifetime(tree) {
            guard !tree.root.nestsDeeper(than: maximumDepth) else {
                return nil
            }
            var builder = InlineBuilder(textOf: input.bytes)
            if footnotes {
                let layout = lineLayout(of: tree.root, in: input.bytes)
                builder = InlineBuilder(textOf: input.bytes, lineStarts: layout.lineStarts, breaks: layout.breaks, footnotes: references.footnotes)
            }
            builder.build(tree.root)
            return builder
        }
    }

    /// `input` as written, one raw span.
    private static func asWritten(_ input: CMarkInput) -> InlineContent {
        let text = String(utf8: input.bytes)
        let range = 0..<text.utf16.count
        return InlineContent(text: text, spans: [InlineSpan(range, .raw)], origins: [InlineOrigin(displayRange: range, source: text)])
    }

    /// `input` parsed by cmark's inline parser into a paragraph node; `textOnly`, only as far as its text, and with
    /// `footnotes`, reading footnote references (`CMarkTree.init(parsingInlines:definitions:textOnly:footnotes:)`).
    static func inlineTree(_ input: CMarkInput, references: ReferenceTable, textOnly: Bool = false, footnotes: Bool = false) -> CMarkTree {
        CMarkTree(
            parsingInlines: input,
            definitions: referencedDefinitions(in: input.bytes, references: references),
            textOnly: textOnly,
            footnotes: footnotes
        )
    }

    /// A table row's cells, parsed, as GFM displays them: `columns` of them, padding a short row with empty cells and
    /// dropping a long row's extras. Each cell's `\|` reads as `|` first, even in code spans, as in cmark-gfm.
    public static func parseCells(_ row: [UInt8], columns: Int, references: ReferenceTable) -> [InlineContent] {
        let cells = GFMTableSplitter.cells(in: row).prefix(columns).map { range in
            parse(unescapingPipes(row[range]), references: references)
        }
        return cells + Array(repeating: .empty, count: max(columns - cells.count, 0))
    }

    private static func unescapingPipes(_ cell: ArraySlice<UInt8>) -> [UInt8] {
        var result: [UInt8] = []
        result.reserveCapacity(cell.count)
        var index = cell.startIndex
        while index < cell.endIndex {
            if cell[index] == UInt8(ascii: "\\"), index + 1 < cell.endIndex, cell[index + 1] == UInt8(ascii: "|") {
                index += 1
            }
            result.append(cell[index])
            index += 1
        }
        return result
    }

    /// The source of each reference definition `content` may refer to: one for every bracketed run (labels can't hold
    /// unescaped brackets) that names a definition. Looking up more than cmark will use is harmless.
    static func referencedDefinitions(in content: [UInt8], references: ReferenceTable) -> [[UInt8]] {
        guard !references.sources.isEmpty else {
            return []
        }
        var found: Set<String> = []
        var result: [[UInt8]] = []
        _ = namesLabel(in: content) { label in
            if let source = references.sources[label], found.insert(label).inserted {
                result.append(Array(source.utf8))
            }
            return false
        }
        return result
    }

    /// Whether a bracketed run in `content` (labels can't hold unescaped brackets) names a label, normalized, that
    /// `matches`; stops at the first that does.
    static func namesLabel(in content: [UInt8], where matches: (String) -> Bool) -> Bool {
        var open: Int?
        var index = 0
        while index < content.count {
            switch content[index] {
            case UInt8(ascii: "\\"):
                index += 1
            case UInt8(ascii: "["):
                open = index + 1
            case UInt8(ascii: "]"):
                if let start = open, matches(ReferenceTable.normalize(String(utf8: content[start..<index]))) {
                    return true
                }
                open = nil
            default:
                break
            }
            index += 1
        }
        return false
    }

    /// Each line break's line ending, and where each line starts as cmark's inline parser counts lines, which its
    /// nodes' positions are in.
    ///
    /// cmark gives breaks no position. Each consumes one line ending, in order, so when the content's line endings are
    /// exactly as many as its breaks, the nth break is the nth line ending. Any others (in a code span, an HTML tag, a
    /// link title) leave the breaks unplaced (`nil`), and the runs around them without origins. Lines: cmark counts one
    /// at a soft break or a spaces hard break, where it also restarts its columns, and none at a backslash hard break,
    /// or at a line ending inside a node, past which columns run on from the line before.
    static func lineLayout(of root: CMarkNode, in content: [UInt8]) -> (breaks: [UnsafeMutablePointer<cmark_node>: Int]?, lineStarts: [Int]) {
        var breaks: [CMarkNode] = []
        collectBreaks(in: root, into: &breaks)
        // No breaks: cmark counts no lines, and its columns run on from the start, past any line ending in a code span.
        guard !breaks.isEmpty else {
            return ([:], [0])
        }
        let newlines = content.indices.filter { content[$0] == 10 }
        guard breaks.count == newlines.count else {
            return (nil, walkedLineStarts(of: root, in: content))
        }
        var placed: [UnsafeMutablePointer<cmark_node>: Int] = [:]
        var lineStarts = [0]
        for (node, newline) in zip(breaks, newlines) {
            placed[node.pointer] = newline
            let isBackslash = node.type == CMARK_NODE_LINEBREAK && newline > 0 && content[newline - 1] == UInt8(ascii: "\\")
            if !isBackslash {
                lineStarts.append(newline + 1)
            }
        }
        return (placed, lineStarts)
    }

    /// Line starts for content whose line endings aren't all breaks, by walking its nodes in order: each break's line
    /// ending is the first one past everything before it (a code span's own line endings come before its end).
    private static func walkedLineStarts(of root: CMarkNode, in content: [UInt8]) -> [Int] {
        var lineStarts = [0]
        var cursor = 0
        func walk(_ node: CMarkNode) {
            for child in node.children {
                if child.type == CMARK_NODE_SOFTBREAK || child.type == CMARK_NODE_LINEBREAK {
                    guard let newline = content[min(cursor, content.count)...].firstIndex(of: 10) else {
                        continue
                    }
                    let isBackslash = child.type == CMARK_NODE_LINEBREAK && newline > 0 && content[newline - 1] == UInt8(ascii: "\\")
                    if !isBackslash {
                        lineStarts.append(newline + 1)
                    }
                    cursor = newline + 1
                    continue
                }
                walk(child)
                // Columns are 1-based and an end column inclusive, so the line's start plus it is just past the node.
                let line = child.endLine
                if line >= 1, line <= lineStarts.count {
                    cursor = max(cursor, min(lineStarts[line - 1] + child.endColumn, content.count))
                }
            }
        }
        walk(root)
        return lineStarts
    }

    /// Every soft and hard break under `node`, in document order: sibling by sibling, as an array of each node's children
    /// made a long paragraph's hundreds of thousands of nodes slow to walk.
    private static func collectBreaks(in node: CMarkNode, into breaks: inout [CMarkNode]) {
        var child = node.firstChild
        while let current = child {
            if current.type == CMARK_NODE_SOFTBREAK || current.type == CMARK_NODE_LINEBREAK {
                breaks.append(current)
            } else if current.firstChild != nil {
                collectBreaks(in: current, into: &breaks)
            }
            child = current.next
        }
    }
}
