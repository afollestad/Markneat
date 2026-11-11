import Foundation

/// Reads a leaf's editable content: what an edit stored, or, for an untouched leaf, its source parsed on demand.
public enum LeafContentReader {
    public static func content(of leaf: Leaf, in document: MarkdownDocument) -> LeafContent {
        switch leaf.body {
        case .edited(let edited):
            return edited.content
        case .source(let range):
            let extracted = ContentExtractor(source: document.source).extract(kind: leaf.kind, containers: leaf.containers, range: range)
            return content(of: leaf.kind, extracted: extracted.text, references: document.references)
        case let .moved(range, prefixedFor):
            let extracted = ContentExtractor(source: document.source).extract(kind: leaf.kind, containers: prefixedFor, range: range)
            return content(of: leaf.kind, extracted: extracted.text, references: document.references)
        }
    }

    /// The extracted text of an unedited leaf, as cmark sees its content (container prefixes and leaf syntax removed).
    public static func extractedText(of leaf: Leaf, in document: MarkdownDocument) -> String? {
        let extracted: ExtractedContent
        switch leaf.body {
        case .source(let range):
            extracted = ContentExtractor(source: document.source).extract(kind: leaf.kind, containers: leaf.containers, range: range)
        case let .moved(range, prefixedFor):
            extracted = ContentExtractor(source: document.source).extract(kind: leaf.kind, containers: prefixedFor, range: range)
        case .edited:
            return nil
        }
        return String(utf8: extracted.text)
    }

    static func content(of kind: LeafKind, extracted: [UInt8], references: ReferenceTable) -> LeafContent {
        switch kind {
        case .paragraph, .heading:
            return .inline(InlineParser.parse(extracted, references: references))
        case .tableRow(let row):
            guard row.role != .delimiter else {
                return .none
            }
            return .cells(InlineParser.parseCells(extracted, columns: row.table.alignments.count, references: references))
        case .code, .raw, .htmlBlock, .frontMatter:
            return .text(String(utf8: extracted))
        case .thematicBreak, .empty:
            return .none
        }
    }
}
