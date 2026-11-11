import Foundation

/// Parses Markdown into a `MarkdownDocument` whose leaves cover every byte of the source.
///
/// Block structure is parsed up front, in parallel chunks for large files; inline content is parsed per block later,
/// when the block is shown or edited (`InlineParser`).
public enum MarkdownParser {
    /// Parses on a background thread.
    @concurrent
    public static func parseInBackground(_ source: SourceBuffer) async -> MarkdownDocument {
        parse(source)
    }

    public static func parse(_ source: SourceBuffer) -> MarkdownDocument {
        parse(source, minimumChunkBytes: SafeSplitScanner.defaultMinimumChunkBytes, parallelThreshold: SafeSplitScanner.parallelThresholdBytes)
    }

    /// Parses with explicit chunking limits, which tests lower to exercise the parallel path on small inputs.
    static func parse(_ source: SourceBuffer, minimumChunkBytes: Int, parallelThreshold: Int) -> MarkdownDocument {
        var parsed: [ParsedLeaf] = []
        var bodyLines = 0..<source.lineCount
        if let frontMatter = FrontMatterScanner.scan(source) {
            let text = ContentExtractor(source: source).extract(kind: .frontMatter, containers: .root, range: source.range(ofLines: frontMatter)).text
            parsed.append(ParsedLeaf(
                kind: .frontMatter,
                containers: .root,
                lines: frontMatter,
                summary: InlineMeasure.measureText(String(utf8: text), countsWords: false)
            ))
            bodyLines = (frontMatter.upperBound + 1)..<source.lineCount
        }
        let isLarge = source.bytes.count >= parallelThreshold
        let chunks = isLarge
            ? SafeSplitScanner.chunks(source, lines: bodyLines, minimumChunkBytes: minimumChunkBytes)
            : (bodyLines.isEmpty ? [] : [bodyLines])
        let walked = parseChunks(chunks, source: source)
        parsed += walked.flatMap(\.leaves)
        var references = ReferenceTable()
        walked.forEach { references.add($0.definitions) }

        var assembler = DocumentAssembler(source: source)
        parsed.forEach { assembler.add($0) }
        let assembled = assembler.finish()
        return MarkdownDocument(
            source: source,
            leaves: PersistentBTree(assembled.leaves),
            references: references,
            epilogue: assembled.epilogue,
            // Chunk containers draw identifiers from `(chunk + 1) << 40`; anything new starts above every chunk's range.
            nextIdentifier: UInt64(chunks.count + 1) << 40
        )
    }

    /// Walks the chunks in parallel. A split only follows a blank line, so a chunk whose last leaf runs onto its final
    /// line was cut inside a block that spans blank lines (a fence or raw HTML block `SafeSplitScanner` misjudged):
    /// it's merged with the next chunk and walked again, so chunked parsing never differs from a single pass.
    private static func parseChunks(_ chunks: [Range<Int>], source: SourceBuffer) -> [BlockWalker] {
        let results = ChunkResults(count: chunks.count)
        DispatchQueue.concurrentPerform(iterations: chunks.count) { index in
            results.store(walk(chunks[index], identifierBlock: index, source: source), at: index)
        }
        var walkers = results.all
        var ranges = chunks
        var blocks = Array(chunks.indices)
        var index = 0
        while index + 1 < ranges.count {
            guard let last = walkers[index].leaves.last, last.lines.upperBound >= ranges[index].upperBound - 1 else {
                index += 1
                continue
            }
            ranges[index] = ranges[index].lowerBound..<ranges[index + 1].upperBound
            ranges.remove(at: index + 1)
            walkers.remove(at: index + 1)
            blocks.remove(at: index + 1)
            walkers[index] = walk(ranges[index], identifierBlock: blocks[index], source: source)
        }
        return walkers
    }

    /// Parses and walks one chunk, its containers drawing identifiers from block `identifierBlock`.
    private static func walk(_ lines: Range<Int>, identifierBlock: Int, source: SourceBuffer) -> BlockWalker {
        let tree = CMarkTree(parsing: source.bytes[source.range(ofLines: lines.lowerBound...(lines.upperBound - 1))])
        let identifiers = IdentifierAllocator(start: UInt64(identifierBlock + 1) << 40)
        var walker = BlockWalker(source: source, firstLine: lines.lowerBound, identifiers: identifiers)
        walker.walk(tree.root)
        return walker
    }
}

/// Collects per-chunk walks from `concurrentPerform`.
private final class ChunkResults: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [BlockWalker?]

    init(count: Int) {
        storage = Array(repeating: nil, count: count)
    }

    func store(_ walker: BlockWalker, at index: Int) {
        lock.withLock { storage[index] = walker }
    }

    var all: [BlockWalker] {
        lock.withLock { storage.compactMap(\.self) }
    }
}
