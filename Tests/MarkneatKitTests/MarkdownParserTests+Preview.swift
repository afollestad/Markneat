import Foundation
import Testing

@testable import MarkneatKit

/// A large file's start, parsed ahead of the rest (`MarkdownParser.preview(of:)`), and the whole parse that goes on from
/// it.
extension MarkdownParserTests {
    /// The preview's blocks are the whole document's first ones, identities included, so the view keeps its place as one
    /// replaces the other; going on from it makes exactly the document one parse makes.
    @Test
    func aPreviewIsTheStartOfTheDocumentItContinuesTo() throws {
        let corpus = Fixtures.files.map { String(utf8: $0.source.bytes) }.joined(separator: "\n\n")
        let source = SourceBuffer("---\ntitle: Preview\n---\n\n" + String(repeating: corpus + "\n\n", count: 6))
        let whole = MarkdownParser.parse(source, minimumChunkBytes: 2_048, parallelThreshold: 0)
        let preview = try #require(MarkdownParser.preview(of: source, thresholdBytes: 0, bytes: 4_096))
        let start = Array(preview.document.leaves)
        let all = Array(whole.leaves)
        #expect(!start.isEmpty)
        #expect(start.count < all.count)
        #expect(start.first?.kind == .frontMatter)
        #expect(start.map(\.id) == all.prefix(start.count).map(\.id))
        #expect(start.map(\.trivia) == all.prefix(start.count).map(\.trivia))
        #expect(signature(of: preview.document) == Array(signature(of: whole).prefix(start.count)))

        let continued = MarkdownParser.parse(source, minimumChunkBytes: 2_048, parallelThreshold: 0, continuing: preview)
        #expect(signature(of: continued) == signature(of: whole))
        #expect(continued.leaves.map(\.id) == all.map(\.id))
        #expect(continued.epilogue == whole.epilogue)
        #expect(continued.references == whole.references)
    }

    /// The rest of a large file parses in the background to the whole document, or to nothing once its task is cancelled
    /// (its file closed) or its stop is set, here before it starts.
    @Test
    func aCancelledRestParseStops() async throws {
        let source = SourceBuffer(String(repeating: "A paragraph of the long file.\n\n", count: 40_000))
        let preview = try #require(MarkdownParser.preview(of: source, thresholdBytes: 0, bytes: 4_096))
        let whole = MarkdownParser.parse(source)
        let finished = await Task { await MarkdownParser.parseInBackground(source, continuing: preview) }.value
        #expect(finished.map { signature(of: $0) } == signature(of: whole))
        let cancelled = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await MarkdownParser.parseInBackground(source, continuing: preview)
        }.value
        #expect(cancelled == nil)
        let stop = ParseStop()
        stop.set()
        #expect(MarkdownParser.parse(source, minimumChunkBytes: 2_048, parallelThreshold: 0, continuing: preview, stop: stop) == nil)
        #expect(MarkdownParser.parse(source, minimumChunkBytes: 2_048, parallelThreshold: 0, continuing: preview, stop: ParseStop()) != nil)
        // Finding the chunks, a scan of every line, stops too.
        let lines = 0..<source.lineCount
        #expect(SafeSplitScanner.chunks(source, lines: lines, minimumChunkBytes: 2_048, stop: stop) == [lines])
        #expect(SafeSplitScanner.chunks(source, lines: lines, minimumChunkBytes: 2_048, stop: ParseStop()).count > 100)
    }

    @Test
    func aSmallDocumentHasNoPreview() {
        #expect(MarkdownParser.preview(of: SourceBuffer("# Title\n\nBody\n")) == nil)
    }

    /// A fence the splitter misreads (one opened after a list marker) can't leave the preview cut inside a later fence:
    /// the preview takes in the next chunk instead.
    @Test
    func aPreviewCutInsideAFenceTakesInTheNextChunk() throws {
        let unit = "- ```\n  x\n  ```\n\n```\ncode\n\nnot a split point\n```\n\nafter\n\n"
        let source = SourceBuffer(String(repeating: unit, count: 20))
        let whole = MarkdownParser.parse(source, minimumChunkBytes: .max, parallelThreshold: .max)
        let preview = try #require(MarkdownParser.preview(of: source, thresholdBytes: 0, bytes: 1))
        let start = Array(preview.document.leaves)
        #expect(signature(of: preview.document) == Array(signature(of: whole).prefix(start.count)))
        let continued = MarkdownParser.parse(source, minimumChunkBytes: 1, parallelThreshold: 0, continuing: preview)
        #expect(signature(of: continued) == signature(of: whole))
    }

    @Test(arguments: cutStarts)
    func aStartWithNoSafeSplitIsCutInsideABlock(_ markdown: String) throws {
        let source = SourceBuffer(markdown)
        let preview = try #require(MarkdownParser.preview(of: source, thresholdBytes: 0, bytes: 1_000, maximumBytes: 4_000))
        let whole = MarkdownParser.parse(source, minimumChunkBytes: .max, parallelThreshold: .max)
        var bodyStart = 0
        if let first = whole.leaves.first, first.kind == .frontMatter, case .source(let range) = first.body {
            bodyStart = range.upperBound
        }
        let cut = preview.document.source.bytes.count
        #expect((bodyStart + 1_000..<bodyStart + 1_100).contains(cut))
        #expect(preview.document.source.bytes[...] == source.bytes[..<cut])
        let start = Array(preview.document.leaves)
        let all = Array(whole.leaves)
        let last = try #require(start.last)
        #expect(start.map(\.id) == all.prefix(start.count).map(\.id))
        #expect(signature(of: preview.document).dropLast() == signature(of: whole).prefix(start.count - 1))
        #expect(last.kind == all[start.count - 1].kind)
        let text = LeafContentReader.displayText(of: last, in: preview.document)
        #expect(!text.isEmpty && LeafContentReader.displayText(of: all[start.count - 1], in: whole).hasPrefix(text))

        let continued = MarkdownParser.parse(source, minimumChunkBytes: 1_024, parallelThreshold: 0, continuing: preview)
        #expect(signature(of: continued) == signature(of: whole))
        #expect(continued.leaves.map(\.id) == all.map(\.id))
        #expect(continued.epilogue == whole.epilogue)
    }

    @Test
    func aParagraphCutAfterOtherBlocksIsCutLongEnoughToShowInSegments() throws {
        let source = SourceBuffer("# Title\n\n" + Self.words(300_000) + "\n")
        let preview = try #require(MarkdownParser.preview(
            of: source,
            thresholdBytes: 0,
            bytes: MarkdownParser.previewBytes,
            maximumBytes: MarkdownParser.previewMaximumBytes
        ))
        let paragraph = try #require(preview.document.leaves.last)
        guard case .source(let range) = paragraph.body else {
            Issue.record("A parsed leaf's body is its source")
            return
        }
        #expect(range.count >= MarkdownParser.largeParagraphBytes)
        #expect(preview.document.parsedText(of: paragraph) != nil)
    }

    @Test(arguments: uncutStarts)
    func aStartWithNoPlaceToCutHasNoPreview(_ markdown: String) {
        #expect(MarkdownParser.preview(of: SourceBuffer(markdown), thresholdBytes: 0, bytes: 1_000, maximumBytes: 4_000) == nil)
    }

    /// A chunk ending in a long blank line stays within the limit too: the line it would take in is counted first.
    @Test
    func aFirstChunkNeverRunsPastItsLimit() {
        let source = SourceBuffer("a\n" + String(repeating: " ", count: 1_000) + "\nb\n\nc\n")
        #expect(SafeSplitScanner.firstChunk(source, lines: 0..<source.lineCount, minimumChunkBytes: 1, maximumBytes: 100) == nil)
        #expect(SafeSplitScanner.firstChunk(source, lines: 0..<source.lineCount, minimumChunkBytes: 1) == 0..<2)
    }

    private static let cutStarts: [String] = {
        let line = "# Title\n\n" + words(2_000) + "\n\nAfter.\n"
        let list = (0..<400).map { "- item \($0)\n" }.joined() + "\nAfter the list.\n"
        let fence = "```\n" + String(repeating: "code\n\n", count: 1_000) + "```\n\nAfter.\n"
        let frontMatter = "---\n" + String(repeating: "key: value\n", count: 200) + "---\n\n" + words(2_000) + "\n"
        return [line, list, fence, frontMatter]
    }()

    private static let uncutStarts: [String] = {
        let frontMatter = "---\n" + String(repeating: "key: value\n", count: 500) + "---\n\n" + words(2_000) + "\n"
        let unspaced = String(repeating: "x", count: 10_000) + "\n"
        let short = "# Title\n\n" + words(500) + "\n"
        return [frontMatter, unspaced, short]
    }()

    private static func words(_ count: Int) -> String {
        Array(repeating: "word", count: count).joined(separator: " ")
    }
}
