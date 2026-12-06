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

    /// Ends the last leaf, a setext heading, on its underline. cmark ends one on the line that closes it, which the next
    /// block's start cuts off (`walk`); a paragraph of reference definitions leaves no block, and its line, read as the
    /// underline, would go with the heading's next edit.
    mutating func trimLinePastUnderline() {
        guard let last = leaves.last, last.lines.count > 2 else {
            return
        }
        let lastLine = source.lineRange(last.lines.upperBound)
        let rest = ContentExtractor(source: source).stripContainers(lastLine, containers: last.containers, isFirstLine: false).rest.range
        if !LineClassifier.isSetextUnderline(source.bytes[rest]) {
            leaves[leaves.count - 1].lines = last.lines.lowerBound...(last.lines.upperBound - 1)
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
        // A footnote's `[^label]:` opens a definition of its own, but for one after a task's box, a link's there.
        guard content.text.first == UInt8(ascii: "["),
              !content.text.starts(with: Array("[^".utf8)) || followsTaskBox(startingOn: last.lines.lowerBound, in: last.containers) else {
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

    /// Whether a paragraph, in `path`, is a footnote definition (`[^label]: text`). Footnotes aren't parsed (cmark's
    /// footnote option stays off), so without this the definition would render as an ordinary paragraph. Not text right
    /// after a task item's box, on its line: cmark-gfm reads a definition only where a block starts, and the box is there
    /// (`- [ ] [^1]: A.` defines no note, but a link's definition for `^1`, and a note there would take in the code under
    /// it). A box alone on its line leaves the next line a block's start. An edit taking the text off the box's line (the
    /// box removed, the item outdented or restyled) keeps its kind, so its save reads the file, now a note there, again.
    ///
    /// `start` is the line the walk places the paragraph on. One a table split off reports no position of its own
    /// (`startLine(of:at:)`), and read by it would answer for the first line parsed: every paragraph right above a
    /// table a note, in a document a note opens. Its line is read past its containers' prefixes instead.
    func isFootnoteDefinition(_ node: CMarkNode, path: ContainerPath, startingOn start: Int) -> Bool {
        guard !followsTaskBox(startingOn: start, in: path) else {
            return false
        }
        guard node.startLine > 0 else {
            let line = ContentExtractor(source: source).extract(kind: .paragraph, containers: path, range: source.range(ofLines: start...start))
            return Self.startsFootnoteDefinition(line.text)
        }
        return Self.startsFootnoteDefinition(bytesFromStart(of: node))
    }

    /// Whether a block starting on `line` in `path` follows its task item's box, on the box's line.
    private func followsTaskBox(startingOn line: Int, in path: ContainerPath) -> Bool {
        guard case .listItem(let item)? = path.frames.last, item.task != nil, let box = taskBoxLine else {
            return false
        }
        return box.itemID == item.itemID && box.line == line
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
        // label is read once the leaves are (`MarkdownDocument.readFootnoteLabels()`). On a task's box's line, it's a
        // link's, as anywhere else no block starts (`isFootnoteDefinition(_:path:startingOn:)`).
        if content.starts(with: Array("[^".utf8)), !followsTaskBox(startingOn: lines.lowerBound, in: path) {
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
