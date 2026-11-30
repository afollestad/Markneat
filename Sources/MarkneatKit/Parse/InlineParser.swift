import cmark_gfm
import Foundation

/// Parses one block's inline Markdown into `InlineContent`.
///
/// Blocks are parsed on their own, when shown or edited, rather than during the document parse, so a 100 MB file never
/// builds inline structures for blocks nobody looks at. Reference links still resolve against the definitions the block
/// refers to.
public enum InlineParser {
    public static func parse(_ content: [UInt8], references: ReferenceTable) -> InlineContent {
        guard !content.isEmpty else {
            return .empty
        }
        // Built from the bytes cmark parsed, which its positions are in: an origin holds a NUL's U+FFFD, which an edited
        // block writes back, and `InlineSourceMap` maps source positions past one.
        let input = CMarkInput(content)
        let tree = inlineTree(input, references: references)
        // Nodes point into the tree, so it must stay alive while the builder reads them.
        return withExtendedLifetime(tree) {
            let layout = lineLayout(of: tree.root, in: input.bytes)
            var builder = InlineBuilder(content: input.bytes, lineStarts: layout.lineStarts, breaks: layout.breaks)
            builder.build(tree.root)
            return builder.result
        }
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

    /// `content`'s display text and where it shows source as written, from a text-only build; `nil` when a node shown as
    /// its source (`[](url)`) needs the whole parse's tree and line layout to place it.
    private static func textOnly(_ content: [UInt8], references: ReferenceTable) -> (text: String, raw: [Range<Int>])? {
        guard !content.isEmpty else {
            return ("", [])
        }
        let input = CMarkInput(content)
        let tree = inlineTree(input, references: references, textOnly: true)
        return withExtendedLifetime(tree) {
            var builder = InlineBuilder(textOf: input.bytes)
            builder.build(tree.root)
            return builder.needsSource ? nil : (builder.text, builder.rawRanges)
        }
    }

    /// `input` parsed by cmark's inline parser into a paragraph node; `textOnly`, only as far as its text
    /// (`CMarkTree.init(parsingInlines:definitions:textOnly:)`).
    static func inlineTree(_ input: CMarkInput, references: ReferenceTable, textOnly: Bool = false) -> CMarkTree {
        CMarkTree(parsingInlines: input, definitions: referencedDefinitions(in: input.bytes, references: references), textOnly: textOnly)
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
        let newlines = content.indices.filter { content[$0] == 10 }
        var breaks: [CMarkNode] = []
        collectBreaks(in: root, into: &breaks)
        // No breaks: cmark counts no lines, and its columns run on from the start, past any line ending in a code span.
        guard !breaks.isEmpty else {
            return ([:], [0])
        }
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

    /// Every soft and hard break under `node`, in document order.
    private static func collectBreaks(in node: CMarkNode, into breaks: inout [CMarkNode]) {
        for child in node.children {
            if child.type == CMARK_NODE_SOFTBREAK || child.type == CMARK_NODE_LINEBREAK {
                breaks.append(child)
            } else {
                collectBreaks(in: child, into: &breaks)
            }
        }
    }
}
