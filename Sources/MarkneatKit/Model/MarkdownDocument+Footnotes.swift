import Foundation

/// The footnote labels the definition leaves define, which `references.footnotes` holds: read at parse
/// (`MarkdownParser`), again as an edit changes one or adds, removes, or re-kinds a definition leaf
/// (`definitionsChanged(readingLinks:readingFootnotes:)`), and from what a save wrote (`Writer.references(in:)`), all
/// through `footnoteLabels(of:in:)`, so the three agree.
extension MarkdownDocument {
    /// Reads `references.footnotes` afresh from every definition leaf, keeping its links' definitions.
    mutating func readFootnoteLabels() {
        var read = ReferenceTable()
        leaves.forEach(holding: \.definitions) { _, leaf in
            read.addFootnotes(Self.footnoteLabels(of: leaf, in: source))
        }
        references.takeFootnotes(from: read)
    }

    /// The labels, as written, of the footnotes `leaf` defines.
    func footnoteLabels(of leaf: Leaf) -> [ArraySlice<UInt8>] {
        Self.footnoteLabels(of: leaf, in: source)
    }

    /// The labels, as written, of the footnotes `leaf`, its bytes in `source`, defines: a footnote definition leaf's, none
    /// where it doesn't open as one (`opensAsFootnote(_:in:)`), and a link definition leaf's
    /// (`labelsAmongLinkDefinitions(in:)`), whose text can hold footnotes too. None for any other leaf. A footnote is
    /// read from its source lines where they carry no container prefixes, as most do: a keystroke in a footnote's label
    /// reads every footnote, and extracting each one's text took most of that.
    static func footnoteLabels(of leaf: Leaf, in source: SourceBuffer) -> [ArraySlice<UInt8>] {
        guard leaf.isDefinition else {
            return []
        }
        let isFootnote = leaf.kind == .raw(.footnoteDefinition)
        let range: Range<Int>
        let containers: ContainerPath
        switch leaf.body {
        case .source(let written):
            (range, containers) = (written, leaf.containers)
        case let .moved(written, prefixedFor):
            (range, containers) = (written, prefixedFor)
        case .edited(let edited):
            let bytes = Array(edited.content.asText.utf8)[...]
            return isFootnote || FootnoteReader.mayHoldDefinition(bytes) ? footnoteLabels(ofText: bytes, isFootnote: isFootnote) : []
        }
        guard isFootnote || FootnoteReader.mayHoldDefinition(source.bytes[range]) else {
            return []
        }
        guard containers.depth > 0 else {
            return footnoteLabels(ofText: source.bytes[range], isFootnote: isFootnote)
        }
        let extracted = ContentExtractor(source: source).extract(kind: leaf.kind, containers: containers, range: range).text
        return footnoteLabels(ofText: extracted[...], isFootnote: isFootnote)
    }

    /// Whether a footnote leaf opens as one, reading its first line alone, as parsing reads a paragraph's start
    /// (`BlockWalker.isFootnoteDefinition`): one that doesn't defines nothing, and is most often one an edit left
    /// unfinished, a paragraph in the file. (One whose label an edit ran on to a later line's `]:` still shows as a
    /// note, `paragraphText(ofUnreadDefinition:content:)` reading its whole text, until its save reads the file again.)
    /// Typing in a link's definition asks it of every footnote, and reading each one's labels took most of that
    /// keystroke.
    static func opensAsFootnote(_ leaf: Leaf, in source: SourceBuffer) -> Bool {
        let range: Range<Int>
        let containers: ContainerPath
        switch leaf.body {
        case .source(let written):
            (range, containers) = (written, leaf.containers)
        case let .moved(written, prefixedFor):
            (range, containers) = (written, prefixedFor)
        case .edited(let edited):
            return opensAsFootnote(text: Array(edited.content.asText.utf8)[...])
        }
        let firstLine = range.lowerBound..<FootnoteReader.end(ofLines: 1, in: source.bytes[range])
        guard containers.depth > 0 else {
            return opensAsFootnote(text: source.bytes[firstLine])
        }
        return opensAsFootnote(text: ContentExtractor(source: source).extract(kind: leaf.kind, containers: containers, range: firstLine).text[...])
    }

    /// The footnote labels a definition leaf's text defines, as the file then reads it. A footnote leaf an edit left
    /// unfinished reads as a paragraph there, defining nothing, whatever its later lines open.
    static func footnoteLabels(ofText text: ArraySlice<UInt8>, isFootnote: Bool) -> [ArraySlice<UInt8>] {
        guard isFootnote else {
            return labelsAmongLinkDefinitions(in: text)
        }
        return opensAsFootnote(text: text) ? FootnoteReader.labels(in: text) : []
    }

    /// Whether a footnote leaf's text opens as one: its first line, past its indentation.
    private static func opensAsFootnote(text: ArraySlice<UInt8>) -> Bool {
        let start = text.firstIndex { $0 != 32 && $0 != 9 } ?? text.endIndex
        return BlockWalker.startsFootnoteDefinition(text[start...].prefix { $0 != 10 && $0 != 13 })
    }

    /// The footnote labels in a link definition leaf's text, read as parsing reads its blocks
    /// (`BlockWalker.splitLeadingDefinitions()`): on the lines of the definitions it starts with, and on those after
    /// them where they open a footnote, a block of its own, not where they read as a paragraph; none where it starts
    /// with no definition. Not on its first line: one opening as a footnote's is a link's after a task's box
    /// (`BlockWalker.isFootnoteDefinition(_:path:startingOn:)`), the only place a link's definition leaf opens so.
    private static func labelsAmongLinkDefinitions(in text: ArraySlice<UInt8>) -> [ArraySlice<UInt8>] {
        let paragraph = definitionText(of: String(utf8: text))
        let parsed = CMarkReferences.leadingDefinitions(in: paragraph[...])
        guard !parsed.isEmpty else {
            return []
        }
        let start = BlockWalker.startsFootnoteDefinition(paragraph) ? FootnoteReader.end(ofLines: 1, in: text) : text.startIndex
        let rest = paragraph[min(parsed.reduce(0) { $0 + $1.source.count }, paragraph.count)...]
        guard rest.contains(where: isNotWhitespace), !BlockWalker.startsFootnoteDefinition(rest) else {
            return FootnoteReader.labels(in: text[start...])
        }
        let definitionLines = parsed.reduce(0) { $0 + $1.source.count { $0 == 10 } }
        return FootnoteReader.labels(in: text[start..<max(start, FootnoteReader.end(ofLines: definitionLines, in: text))])
    }
}
