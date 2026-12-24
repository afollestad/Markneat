import Foundation

/// Reads a leaf's editable content: what an edit stored, or, for an untouched leaf, its source parsed on demand.
public enum LeafContentReader {
    public static func content(of leaf: Leaf, in document: MarkdownDocument) -> LeafContent {
        if case .edited(let edited) = leaf.body {
            return edited.content
        }
        if let kept = document.keptContent(of: leaf) {
            return kept.content
        }
        let extracted = extracted(leaf, in: document)?.text ?? []
        return content(of: leaf.kind, extracted: extracted, references: document.references)
    }

    /// The text `leaf` displays, `PlainTextProjection.text(of: content(of:in:))`, reading an unedited paragraph's or
    /// heading's text alone (`InlineParser.displayText`).
    public static func displayText(of leaf: Leaf, in document: MarkdownDocument) -> String {
        if case .edited(let edited) = leaf.body {
            return PlainTextProjection.text(of: edited.content)
        }
        if let parsed = document.parsedText(of: leaf) {
            return parsed
        }
        let extracted = extracted(leaf, in: document)?.text ?? []
        switch leaf.kind {
        case .paragraph, .heading:
            return InlineParser.displayText(extracted, references: document.references)
        default:
            return PlainTextProjection.text(of: content(of: leaf.kind, extracted: extracted, references: document.references))
        }
    }

    /// The text `leaf`'s words are counted in, `PlainTextProjection.wordText(of: content(of:in:))`, reading an unedited
    /// paragraph's or heading's text alone, as `displayText(of:in:)` does.
    static func wordText(of leaf: Leaf, in document: MarkdownDocument) -> String {
        if case .edited(let edited) = leaf.body {
            return PlainTextProjection.wordText(of: edited.content)
        }
        let extracted = extracted(leaf, in: document)?.text ?? []
        switch leaf.kind {
        case .paragraph, .heading:
            return InlineParser.wordText(extracted, references: document.references)
        default:
            return PlainTextProjection.wordText(of: content(of: leaf.kind, extracted: extracted, references: document.references))
        }
    }

    /// `leaf`'s summary, `MarkdownDocument.summary(of: content(of:in:))`, reading an unedited paragraph's or heading's
    /// text alone (`InlineParser.textAndWordText`).
    static func summary(of leaf: Leaf, in document: MarkdownDocument) -> LeafSummary {
        switch leaf.kind {
        case .paragraph, .heading:
            guard let extracted = extracted(leaf, in: document)?.text else {
                break
            }
            let read = InlineParser.textAndWordText(extracted, references: document.references)
            return InlineMeasure.measureText(read.text, wordText: read.wordText)
        default:
            break
        }
        return MarkdownDocument.summary(of: content(of: leaf, in: document))
    }

    /// The extracted text of an unedited leaf, as written (container prefixes and leaf syntax removed).
    public static func extractedText(of leaf: Leaf, in document: MarkdownDocument) -> String? {
        extracted(leaf, in: document).map { String(utf8: $0.text) }
    }

    /// An unedited leaf's content as written, container prefixes and leaf syntax removed; `nil` for an edited one.
    private static func extracted(_ leaf: Leaf, in document: MarkdownDocument) -> ExtractedContent? {
        switch leaf.body {
        case .source(let range):
            ContentExtractor(source: document.source).extract(kind: leaf.kind, containers: leaf.containers, range: range)
        case let .moved(range, prefixedFor):
            ContentExtractor(source: document.source).extract(kind: leaf.kind, containers: prefixedFor, range: range)
        case .edited:
            nil
        }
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
