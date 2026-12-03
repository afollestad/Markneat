import Foundation

/// Reference definitions, which cmark drops from its tree: as whole paragraphs they leave lines no node covers, and at
/// the start of a paragraph or setext heading they sit inside that node's lines.
extension BlockWalker {
    /// Turns runs of lines in `lines` that hold more than `path`'s prefixes into raw leaves. Lines of nothing but
    /// container syntax (the bare `>` a quote can end with) are separators, not content.
    mutating func claimGap(_ lines: Range<Int>, path: ContainerPath, containerStart: Int) {
        let extractor = ContentExtractor(source: source)
        var runStart: Int?
        for line in lines {
            let rest = extractor.stripContainers(source.lineRange(line), containers: path, isFirstLine: line == containerStart).rest.range
            let isContent = !LineClassifier.isContainerOnly(source.bytes[rest])
            if isContent, runStart == nil {
                runStart = line
            } else if !isContent, let start = runStart {
                appendGapLeaf(lines: start...(line - 1), path: path)
                runStart = nil
            }
        }
        if let start = runStart {
            appendGapLeaf(lines: start...(lines.upperBound - 1), path: path)
        }
    }

    /// Moves reference definitions at the start of the last leaf (a paragraph or setext heading) into a raw leaf of
    /// their own, so they never display as text.
    mutating func splitLeadingDefinitions() {
        guard let last = leaves.last else {
            return
        }
        let extractor = ContentExtractor(source: source)
        // The text's first byte, as `extract` reads its first line, before reading all of it: most paragraphs start
        // with no `[`, and a save re-reads every one it rewrote.
        var first = extractor.stripContainers(source.lineRange(last.lines.lowerBound), containers: last.containers, isFirstLine: true)
        first.skipWhitespace()
        guard first.rest.padding == 0, first.current == UInt8(ascii: "[") else {
            return
        }
        let content = extractor.extract(kind: last.kind, containers: last.containers, range: source.range(ofLines: last.lines))
        guard content.text.first == UInt8(ascii: "["), !content.text.starts(with: Array("[^".utf8)) else {
            return
        }
        let parsed = CMarkReferences.leadingDefinitions(in: content.text[...])
        let consumed = parsed.reduce(0) { $0 + $1.source.count }
        // cmark keeps a block only when text follows its definitions, so they always end on a line of their own.
        guard consumed < content.text.count else {
            return
        }
        let definitionLines = parsed.reduce(0) { $0 + $1.source.count { $0 == 10 } }
        let contentLines = last.kind == .paragraph ? last.lines.count : last.lines.count - 1
        guard definitionLines > 0, definitionLines < contentLines else {
            return
        }
        leaves.removeLast()
        let split = last.lines.lowerBound + definitionLines
        definitions += parsed
        let definitionLeaf = ParsedLeaf(
            kind: .raw(.referenceDefinition),
            containers: last.containers,
            lines: last.lines.lowerBound...(split - 1),
            summary: .zero
        )
        leaves.append(definitionLeaf)
        measureTextLeaf()
        // What follows the definitions can be a footnote definition, raw as one on its own is.
        if last.kind == .paragraph, Self.startsFootnoteDefinition(content.text[consumed...]) {
            leaves.append(ParsedLeaf(
                kind: .raw(.footnoteDefinition),
                containers: last.containers,
                lines: split...last.lines.upperBound,
                summary: .zero
            ))
            measureTextLeaf()
        } else {
            leaves.append(ParsedLeaf(kind: last.kind, containers: last.containers, lines: split...last.lines.upperBound, summary: last.summary))
        }
    }

    /// Whether a paragraph is a footnote definition (`[^label]: text`). Footnotes aren't parsed (cmark's footnote
    /// option stays off), so without this the definition would render as an ordinary paragraph.
    func isFootnoteDefinition(_ node: CMarkNode) -> Bool {
        Self.startsFootnoteDefinition(bytesFromStart(of: node))
    }

    /// Whether `text` starts with a footnote definition's `[^label]:`, the label running to the first unescaped `]`.
    static func startsFootnoteDefinition<Bytes: Collection<UInt8>>(_ text: Bytes) -> Bool where Bytes.Index == Int {
        guard text.starts(with: Array("[^".utf8)) else {
            return false
        }
        var index = text.startIndex + 2
        while index < text.endIndex, text[index] != UInt8(ascii: "]") {
            index += text[index] == UInt8(ascii: "\\") ? 2 : 1
        }
        return index + 1 < text.endIndex && text[index + 1] == UInt8(ascii: ":")
    }

    private mutating func appendGapLeaf(lines: ClosedRange<Int>, path: ContainerPath) {
        let content = ContentExtractor(source: source).extract(kind: .paragraph, containers: path, range: source.range(ofLines: lines)).text
        var reason = RawReason.unclaimed
        // A footnote defines no link, even where cmark (footnotes off) reads `[^label]: x` as a link's definition; its
        // label is read once the leaves are (`MarkdownDocument.readFootnoteLabels()`).
        if content.starts(with: Array("[^".utf8)) {
            reason = .footnoteDefinition
        } else {
            let parsed = CMarkReferences.leadingDefinitions(in: content[...])
            if !parsed.isEmpty {
                definitions += parsed
                reason = .referenceDefinition
            }
        }
        leaves.append(ParsedLeaf(kind: .raw(reason), containers: path, lines: lines, summary: .zero))
        measureTextLeaf()
    }
}
