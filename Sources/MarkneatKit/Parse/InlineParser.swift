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
        let tree = inlineTree(content, references: references)
        // Nodes point into the tree, so it must stay alive while the builder reads them.
        return withExtendedLifetime(tree) {
            var builder = InlineBuilder(content: content, lineStarts: contentLineStarts(content))
            builder.build(tree.root)
            return builder.result
        }
    }

    /// `content` parsed by cmark's inline parser into a paragraph node.
    static func inlineTree(_ content: [UInt8], references: ReferenceTable) -> CMarkTree {
        CMarkTree(parsingInlines: content, definitions: referencedDefinitions(in: content, references: references))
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
    private static func referencedDefinitions(in content: [UInt8], references: ReferenceTable) -> [[UInt8]] {
        guard !references.sources.isEmpty else {
            return []
        }
        var found: Set<String> = []
        var result: [[UInt8]] = []
        var open: Int?
        var index = 0
        while index < content.count {
            switch content[index] {
            case UInt8(ascii: "\\"):
                index += 1
            case UInt8(ascii: "["):
                open = index + 1
            case UInt8(ascii: "]"):
                if let start = open {
                    let label = ReferenceTable.normalize(String(utf8: content[start..<index]))
                    if let source = references.sources[label], found.insert(label).inserted {
                        result.append(Array(source.utf8))
                    }
                }
                open = nil
            default:
                break
            }
            index += 1
        }
        return result
    }

    private static func contentLineStarts(_ content: [UInt8]) -> [Int] {
        var starts = [0]
        for (index, byte) in content.enumerated() where byte == 10 {
            starts.append(index + 1)
        }
        return starts
    }
}
