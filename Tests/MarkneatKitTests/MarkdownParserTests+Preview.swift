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
    func aSmallDocumentOrOneWithNoCutHasNoPreview() {
        #expect(MarkdownParser.preview(of: SourceBuffer("# Title\n\nBody\n")) == nil)
        let fence = "```\n" + String(repeating: "code\n\n", count: 2_000) + "```\n"
        #expect(MarkdownParser.preview(of: SourceBuffer(fence), thresholdBytes: 0, bytes: 64) == nil)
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

    /// A document that can't be cut within the preview's limit (one long block at its start) gets no preview: it parses
    /// whole, sooner than a preview that covered most of it would.
    @Test
    func aDocumentThatCantBeCutSoonHasNoPreview() {
        let list = (0..<200).map { "- item \($0)\n" }.joined()
        let source = SourceBuffer(list + "\nAfter the list.\n\nMore.\n")
        #expect(MarkdownParser.preview(of: source, thresholdBytes: 0, bytes: 64, maximumBytes: 500) == nil)
        #expect(MarkdownParser.preview(of: source, thresholdBytes: 0, bytes: 64, maximumBytes: 10_000) != nil)
    }

    /// A chunk ending in a long blank line stays within the limit too: the line it would take in is counted first.
    @Test
    func aFirstChunkNeverRunsPastItsLimit() {
        let source = SourceBuffer("a\n" + String(repeating: " ", count: 1_000) + "\nb\n\nc\n")
        #expect(SafeSplitScanner.firstChunk(source, lines: 0..<source.lineCount, minimumChunkBytes: 1, maximumBytes: 100) == nil)
        #expect(SafeSplitScanner.firstChunk(source, lines: 0..<source.lineCount, minimumChunkBytes: 1) == 0..<2)
    }
}
