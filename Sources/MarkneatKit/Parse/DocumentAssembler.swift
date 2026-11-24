import Foundation

/// Turns the block walk's leaves into a document's leaves, accounting for every byte between them.
///
/// Blank lines and container-only lines (a lone `>` or `-`) between leaves become trivia. Any other line no leaf
/// claimed becomes a raw leaf, so the document still reproduces its bytes exactly.
struct DocumentAssembler {
    let source: SourceBuffer
    private var identifiers = IdentifierAllocator(start: 1)
    /// Built into the tree as they come: a large file's leaves gathered in an array first would be held twice, in it and
    /// in the tree built from it.
    private var leaves = PersistentBTree<Leaf>.Builder()
    private var nextLine = 0
    private var triviaStart = 0

    init(source: SourceBuffer) {
        self.source = source
    }

    mutating func add(_ parsed: ParsedLeaf) {
        if parsed.lines.lowerBound < nextLine {
            mergeOverlap(parsed)
            return
        }
        addGap(nextLine..<parsed.lines.lowerBound)
        appendLeaf(kind: parsed.kind, containers: parsed.containers, lines: parsed.lines, summary: parsed.summary)
    }

    /// Closes the document: trailing non-blank lines become raw leaves and the remaining bytes the epilogue.
    consuming func finish() -> (leaves: PersistentBTree<Leaf>, epilogue: LeafText) {
        finish(before: source.lineCount)
    }

    /// Closes the document at line `end` (a preview's, which stops short of the source), as `finish()` does at the end.
    consuming func finish(before end: Int) -> (leaves: PersistentBTree<Leaf>, epilogue: LeafText) {
        addGap(nextLine..<end)
        let endByte = end < source.lineCount ? source.lineStarts[end] : source.bytes.count
        return (leaves.finish(), .source(triviaStart..<endByte))
    }

    private mutating func addGap(_ lines: Range<Int>) {
        var groupStart: Int?
        for line in lines {
            let bytes = source.bytes[source.lineRange(line)]
            let isContent = !LineClassifier.isBlank(bytes) && !LineClassifier.isContainerOnly(bytes)
            if isContent, groupStart == nil {
                groupStart = line
            } else if !isContent, let start = groupStart {
                appendRaw(lines: start...(line - 1))
                groupStart = nil
            }
        }
        if let start = groupStart {
            appendRaw(lines: start...(lines.upperBound - 1))
        }
    }

    /// Keeps bytes the walk left unclaimed; it claims every non-blank line, so this only guards against surprises in
    /// cmark's reported positions.
    private mutating func appendRaw(lines: ClosedRange<Int>) {
        let text = ContentExtractor(source: source).extract(kind: .raw(.unclaimed), containers: .root, range: source.range(ofLines: lines)).text
        let summary = InlineMeasure.measureText(String(utf8: text), countsWords: false)
        appendLeaf(kind: .raw(.unclaimed), containers: .root, lines: lines, summary: summary)
    }

    private mutating func appendLeaf(kind: LeafKind, containers: ContainerPath, lines: ClosedRange<Int>, summary: LeafSummary) {
        let range = source.range(ofLines: lines)
        leaves.append(Leaf(
            id: BlockID(rawValue: identifiers.make()),
            kind: kind,
            containers: containers,
            trivia: .source(triviaStart..<range.lowerBound),
            body: .source(range),
            summary: summary
        ))
        triviaStart = range.upperBound
        nextLine = lines.upperBound + 1
    }

    /// Folds a leaf that starts on a line the previous leaf already covers into that leaf, as raw source: two blocks
    /// can't share bytes, and keeping them together is the only way neither loses any.
    private mutating func mergeOverlap(_ parsed: ParsedLeaf) {
        guard var last = leaves.popLast(), case .source(let range) = last.body else {
            return
        }
        let lastLine = max(source.line(containing: max(range.upperBound - 1, range.lowerBound)), parsed.lines.upperBound)
        let merged = range.lowerBound..<source.range(ofLines: lastLine...lastLine).upperBound
        last = Leaf(
            id: last.id,
            kind: .raw(.unsupported),
            containers: .root,
            trivia: last.trivia,
            body: .source(merged),
            summary: InlineMeasure.measureText(source.text(merged), countsWords: false)
        )
        leaves.append(last)
        triviaStart = merged.upperBound
        nextLine = lastLine + 1
    }
}
