import Foundation
import Synchronization

/// Parses Markdown into a `MarkdownDocument` whose leaves cover every byte of the source.
///
/// Block structure is parsed up front, in parallel chunks for large files; inline content is parsed per block later,
/// when the block is shown or edited (`InlineParser`). A large file's start can be parsed first on its own
/// (`preview(of:)`), to show while the rest parses (`parse(_:continuing:)`).
public enum MarkdownParser {
    /// Documents at least this large are worth showing their start before the rest has parsed.
    public static let previewThresholdBytes = 8 * 1_024 * 1_024
    /// About how much of a document its preview covers: far more than a screenful, and a few milliseconds to parse.
    static let previewBytes = 256 * 1_024
    /// The most a preview may cover: past it, the walk would take longer than it saves. A document with no safe split
    /// that soon is cut inside a block instead (`cutStart(of:at:bytes:maximumBytes:)`).
    static let previewMaximumBytes = 1_024 * 1_024
    /// Paragraphs and headings this large, in source bytes, keep the display text the parse reads
    /// (`MarkdownDocument.parsedText(of:)`).
    public static let largeParagraphBytes = 256 * 1_024

    /// Parses on a background thread.
    @concurrent
    public static func parseInBackground(_ source: SourceBuffer) async -> MarkdownDocument {
        parse(source)
    }

    public static func parse(_ source: SourceBuffer) -> MarkdownDocument {
        parse(source, minimumChunkBytes: SafeSplitScanner.defaultMinimumChunkBytes, parallelThreshold: SafeSplitScanner.parallelThresholdBytes)
    }

    /// Parses a block's own Markdown, such as a footnote's (`FootnoteDefinition.blocks(references:)`), in one piece and
    /// without front matter: only a file opens with that, and a `---` there is a divider.
    static func parseBlocks(_ source: SourceBuffer) -> MarkdownDocument {
        let document = parse(source, minimumChunkBytes: .max, parallelThreshold: .max, continuing: nil, stop: nil, readsFrontMatter: false)
        guard let document else {
            preconditionFailure("A parse nothing can stop always finishes")
        }
        return document
    }

    @concurrent
    public static func previewInBackground(of source: SourceBuffer) async -> ParsePreview? {
        preview(of: source)
    }

    /// The start of a document of at least `previewThresholdBytes`, parsed alone, or `nil` when the document is smaller,
    /// or has no place to cut it near the start.
    public static func preview(of source: SourceBuffer) -> ParsePreview? {
        preview(of: source, thresholdBytes: previewThresholdBytes, bytes: previewBytes, maximumBytes: previewMaximumBytes)
    }

    /// The whole document `preview` is the start of, reusing its walk where it has one: the same document `parse(_:)`
    /// makes. `nil` once the task is cancelled (its file closed): the parse stops between chunks, a large file's rest
    /// taking a second or more and most of its memory.
    @concurrent
    public static func parseInBackground(_ source: SourceBuffer, continuing preview: ParsePreview) async -> MarkdownDocument? {
        precondition(preview.source == source, "A preview goes on only to the whole of its own source")
        let stop = ParseStop()
        return await withTaskCancellationHandler {
            parse(
                source,
                minimumChunkBytes: SafeSplitScanner.defaultMinimumChunkBytes,
                parallelThreshold: SafeSplitScanner.parallelThresholdBytes,
                continuing: preview,
                stop: stop
            )
        } onCancel: {
            stop.set()
        }
    }

    public static func parse(_ source: SourceBuffer, continuing preview: ParsePreview) -> MarkdownDocument {
        precondition(preview.source == source, "A preview goes on only to the whole of its own source")
        return parse(
            source,
            minimumChunkBytes: SafeSplitScanner.defaultMinimumChunkBytes,
            parallelThreshold: SafeSplitScanner.parallelThresholdBytes,
            continuing: preview
        )
    }

    /// A preview with explicit limits, which tests lower to preview small inputs.
    static func preview(of source: SourceBuffer, thresholdBytes: Int, bytes: Int, maximumBytes: Int = .max) -> ParsePreview? {
        guard source.bytes.count >= thresholdBytes else {
            return nil
        }
        let (frontMatter, bodyLines) = frontMatter(of: source)
        guard let (lines, walker) = safeStart(of: source, bodyLines: bodyLines, bytes: bytes, maximumBytes: maximumBytes) else {
            let bodyStart = bodyLines.isEmpty ? source.bytes.count : source.lineStarts[bodyLines.lowerBound]
            return cutStart(of: source, at: bodyStart, bytes: bytes, maximumBytes: maximumBytes).map { document in
                ParsePreview(document: document, source: source, frontMatter: frontMatter, bodyLines: bodyLines, safeStart: nil)
            }
        }
        var assembler = DocumentAssembler(source: source)
        frontMatter.map { assembler.add($0) }
        assembler.add(walker)
        let assembled = assembler.finish(before: lines.upperBound)
        var references = ReferenceTable()
        references.add(walker.definitions)
        var document = MarkdownDocument(
            source: source,
            leaves: assembled.leaves,
            references: references,
            epilogue: assembled.epilogue,
            nextIdentifier: 2 << 40
        )
        document.readFootnoteLabels()
        document.keepParsedTexts(assembled.texts)
        document.remeasureFootnoteReferences()
        return ParsePreview(document: document, source: source, frontMatter: frontMatter, bodyLines: bodyLines, safeStart: (lines, walker))
    }

    /// The body lines a preview covers, ending at a safe split, and their walk; `nil` when there's none within
    /// `maximumBytes`. A walk whose last block runs onto the split's line (a fence the scanner misjudged) takes in the
    /// next chunk too, as `parseChunks` does.
    private static func safeStart(
        of source: SourceBuffer,
        bodyLines: Range<Int>,
        bytes: Int,
        maximumBytes: Int
    ) -> (Range<Int>, BlockWalker)? {
        guard var lines = SafeSplitScanner.firstChunk(source, lines: bodyLines, minimumChunkBytes: bytes, maximumBytes: maximumBytes) else {
            return nil
        }
        var walker = walk(lines, identifierBlock: 0, source: source, minimumTextBytes: largeParagraphBytes)
        while let last = walker.leaves.last, last.lines.upperBound >= lines.upperBound - 1 {
            let budget = maximumBytes - source.range(ofLines: lines.lowerBound...(lines.upperBound - 1)).count
            let rest = lines.upperBound..<bodyLines.upperBound
            guard let next = SafeSplitScanner.firstChunk(source, lines: rest, minimumChunkBytes: bytes, maximumBytes: budget) else {
                return nil
            }
            lines = lines.lowerBound..<next.upperBound
            walker = walk(lines, identifierBlock: 0, source: source, minimumTextBytes: largeParagraphBytes)
        }
        return (lines, walker)
    }

    /// The start of a document with no safe split soon, cut inside a block from `bytes` past the body's start at
    /// `bodyStart`, and parsed alone: over the whole file, a block cut mid-line would read to that line's end. `nil` for
    /// a body no longer than `maximumBytes`, which parses whole sooner, front matter longer, which the start would hold
    /// whole, or no place to cut.
    private static func cutStart(of source: SourceBuffer, at bodyStart: Int, bytes: Int, maximumBytes: Int) -> MarkdownDocument? {
        guard bodyStart <= maximumBytes, source.bytes.count - bodyStart > maximumBytes,
              let end = cut(of: source, from: bodyStart + bytes, to: bodyStart + maximumBytes) else {
            return nil
        }
        let start = parse(SourceBuffer(bytes: Array(source.bytes[..<end])), minimumChunkBytes: .max, parallelThreshold: .max)
        // A paragraph cut just short of the size a view splits one at would lay out whole and styled, slowly, then change
        // to segments once the whole file arrives. One much shorter most likely ended there (a list item's).
        guard let last = start.leaves.last, last.kind == .paragraph, case .source(let range) = last.body,
              (largeParagraphBytes / 2..<largeParagraphBytes).contains(range.count),
              let further = cut(of: source, from: range.lowerBound + largeParagraphBytes, to: bodyStart + maximumBytes) else {
            return start
        }
        return parse(SourceBuffer(bytes: Array(source.bytes[..<further])), minimumChunkBytes: .max, parallelThreshold: .max)
    }

    /// The first line start from `lower` through `upper`, else, inside a line running past both, the first space between
    /// them; `nil` without either.
    private static func cut(of source: SourceBuffer, from lower: Int, to upper: Int) -> Int? {
        guard lower <= upper else {
            return nil
        }
        var line = source.line(containing: lower)
        if source.lineStarts[line] < lower {
            line += 1
        }
        if line < source.lineCount, source.lineStarts[line] <= upper {
            return source.lineStarts[line]
        }
        return source.bytes[lower..<upper].firstIndex(of: UInt8(ascii: " "))
    }

    /// Parses with explicit chunking limits, which tests lower to exercise the parallel path on small inputs; with a
    /// `preview` that ends at a safe split, its walk is the first chunk's, and only the lines after it are parsed.
    static func parse(
        _ source: SourceBuffer,
        minimumChunkBytes: Int,
        parallelThreshold: Int,
        continuing preview: ParsePreview? = nil,
        minimumTextBytes: Int = largeParagraphBytes
    ) -> MarkdownDocument {
        let document = parse(
            source,
            minimumChunkBytes: minimumChunkBytes,
            parallelThreshold: parallelThreshold,
            continuing: preview,
            stop: nil,
            minimumTextBytes: minimumTextBytes
        )
        guard let document else {
            preconditionFailure("A parse nothing can stop always finishes")
        }
        return document
    }

    /// `parse(_:minimumChunkBytes:parallelThreshold:continuing:)`, or `nil` once `stop` is set, which it checks as it
    /// finds chunks, between walking them, and between assembling what they found.
    static func parse(
        _ source: SourceBuffer,
        minimumChunkBytes: Int,
        parallelThreshold: Int,
        continuing preview: ParsePreview?,
        stop: ParseStop?,
        readsFrontMatter: Bool = true,
        minimumTextBytes: Int = largeParagraphBytes
    ) -> MarkdownDocument? {
        // A preview found the front matter already: an unclosed `---` is a scan of every line.
        let (frontMatter, bodyLines) = preview.map { ($0.frontMatter, $0.bodyLines) }
            ?? (readsFrontMatter ? frontMatter(of: source) : (nil, 0..<source.lineCount))
        // A cut preview's blocks stop inside one: the whole parse reads the body again from its start.
        let start = preview?.safeStart
        let restLines = start.map { $0.lines.upperBound..<bodyLines.upperBound } ?? bodyLines
        let isLarge = source.bytes.count >= parallelThreshold
        var chunks = isLarge
            ? SafeSplitScanner.chunks(source, lines: restLines, minimumChunkBytes: minimumChunkBytes, stop: stop)
            : (restLines.isEmpty ? [] : [restLines])
        let firstBlock = start == nil ? 0 : 1
        let walks = parseChunks(chunks, source: source, firstIdentifierBlock: firstBlock, stop: stop, minimumTextBytes: minimumTextBytes)
        guard var walked = walks else {
            return nil
        }
        if let start {
            chunks.insert(start.lines, at: 0)
            walked.insert(start.walker, at: 0)
        }
        var references = ReferenceTable()
        walked.forEach { references.add($0.definitions) }

        var assembler = DocumentAssembler(source: source)
        frontMatter.map { assembler.add($0) }
        // Each chunk's walk let go of once its leaves are in, rather than all of them held to the end beside the leaves.
        walked.reverse()
        while let walker = walked.popLast() {
            guard stop?.isSet != true else {
                return nil
            }
            assembler.add(walker)
        }
        let assembled = assembler.finish()
        guard stop?.isSet != true else {
            return nil
        }
        var document = MarkdownDocument(
            source: source,
            leaves: assembled.leaves,
            references: references,
            epilogue: assembled.epilogue,
            // Chunk containers draw identifiers from `(chunk + 1) << 40`; anything new starts above every chunk's range.
            nextIdentifier: UInt64(chunks.count + 1) << 40
        )
        document.readFootnoteLabels()
        document.keepParsedTexts(assembled.texts)
        guard document.remeasureFootnoteReferences(stop: stop) else {
            return nil
        }
        return document
    }

    /// The front matter's leaf, if the document opens with one, and the lines after it.
    private static func frontMatter(of source: SourceBuffer) -> (ParsedLeaf?, Range<Int>) {
        guard let frontMatter = FrontMatterScanner.scan(source) else {
            return (nil, 0..<source.lineCount)
        }
        let text = ContentExtractor(source: source).extract(kind: .frontMatter, containers: .root, range: source.range(ofLines: frontMatter)).text
        let leaf = ParsedLeaf(
            kind: .frontMatter,
            containers: .root,
            lines: frontMatter,
            summary: InlineMeasure.measureText(String(utf8: text), countsWords: false)
        )
        return (leaf, (frontMatter.upperBound + 1)..<source.lineCount)
    }

    /// Walks the chunks in parallel. A split only follows a blank line, so a chunk whose last leaf runs onto its final
    /// line was cut inside a block that spans blank lines (a fence or raw HTML block `SafeSplitScanner` misjudged):
    /// it's merged with the next chunk and walked again, so chunked parsing never differs from a single pass. `nil` once
    /// `stop` is set, checked before each walk.
    private static func parseChunks(
        _ chunks: [Range<Int>],
        source: SourceBuffer,
        firstIdentifierBlock: Int,
        stop: ParseStop?,
        minimumTextBytes: Int
    ) -> [BlockWalker]? {
        let results = ChunkResults(count: chunks.count)
        DispatchQueue.concurrentPerform(iterations: chunks.count) { index in
            guard stop?.isSet != true else {
                return
            }
            let walker = walk(chunks[index], identifierBlock: firstIdentifierBlock + index, source: source, minimumTextBytes: minimumTextBytes)
            results.store(walker, at: index)
        }
        guard stop?.isSet != true else {
            return nil
        }
        var walkers = results.all
        var ranges = chunks
        var blocks = chunks.indices.map { firstIdentifierBlock + $0 }
        var index = 0
        while index + 1 < ranges.count {
            guard stop?.isSet != true else {
                return nil
            }
            guard let last = walkers[index].leaves.last, last.lines.upperBound >= ranges[index].upperBound - 1 else {
                index += 1
                continue
            }
            ranges[index] = ranges[index].lowerBound..<ranges[index + 1].upperBound
            ranges.remove(at: index + 1)
            walkers.remove(at: index + 1)
            blocks.remove(at: index + 1)
            walkers[index] = walk(ranges[index], identifierBlock: blocks[index], source: source, minimumTextBytes: minimumTextBytes)
        }
        return walkers
    }

    /// Parses and walks one chunk, its containers drawing identifiers from block `identifierBlock`.
    private static func walk(_ lines: Range<Int>, identifierBlock: Int, source: SourceBuffer, minimumTextBytes: Int) -> BlockWalker {
        let tree = CMarkTree(parsing: source.bytes[source.range(ofLines: lines.lowerBound...(lines.upperBound - 1))])
        let identifiers = IdentifierAllocator(start: UInt64(identifierBlock + 1) << 40)
        var walker = BlockWalker(source: source, firstLine: lines.lowerBound, identifiers: identifiers, minimumTextBytes: minimumTextBytes)
        walker.walk(tree.root)
        return walker
    }
}

/// The start of a large document, parsed ahead of the rest (`MarkdownParser.preview(of:)`).
public struct ParsePreview: Sendable {
    /// The start's blocks, which are the whole document's first blocks, identities included. Only for showing: its leaves
    /// stop short of the file, and its link definitions are only the start's, so it's never edited or saved. For a start
    /// cut inside a block, the last stops short too, and the source is only the bytes before the cut.
    public let document: MarkdownDocument
    let source: SourceBuffer
    /// The document's front matter and the lines after it, then the body lines a start ending at a safe split covers and
    /// their walk (`nil` for one cut inside a block), which the whole parse reuses.
    let frontMatter: ParsedLeaf?
    let bodyLines: Range<Int>
    let safeStart: (lines: Range<Int>, walker: BlockWalker)?

    /// The whole file's size, past the end of `document`'s source when the start was cut inside a block.
    public var fileBytes: Int {
        source.bytes.count
    }
}

/// Set once a parse's task is cancelled, which its chunks, walked on other threads, read.
final class ParseStop: Sendable {
    private let stopped = Atomic(false)

    var isSet: Bool {
        stopped.load(ordering: .relaxed)
    }

    func set() {
        stopped.store(true, ordering: .relaxed)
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
