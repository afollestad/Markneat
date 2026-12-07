import Foundation
import Synchronization
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// A large file shows its start while the rest parses (`DocumentSession.preview`), which nothing can edit or save.
extension DocumentSessionTests {
    nonisolated static let longText = String(repeating: "A paragraph of the long file.\n\n", count: 400)

    @Test
    func aLargeFileShowsItsStartUntilTheRestHasParsed() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let url = try folder.write(Self.longText, to: "Note.md")
        let session = DocumentSession(url: url, clock: ManualClock())
        let (release, releasing) = AsyncStream.makeStream(of: Void.self)
        holdRestParse(of: session, until: release)
        let opening = Task { await session.open() }

        try await waitUntil { session.preview != nil }
        let start = try #require(session.preview).document.leaves.map(\.id)
        #expect(session.phase == .loading)
        #expect(session.document == nil)
        #expect(!session.isEditable)
        session.edit { $0.setBody("Changed") }
        #expect(!session.hasUnsavedChanges)

        releasing.finish()
        await opening.value
        #expect(session.phase == .ready)
        #expect(session.preview == nil)
        let leaves = try #require(session.document).leaves.map(\.id)
        #expect(leaves.count > start.count)
        #expect(Array(leaves.prefix(start.count)) == start)
        #expect(try contents(of: url) == Self.longText)
        await session.close()
    }

    @Test
    func closingWhileTheRestParsesEndsTheLoad() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let url = try folder.write(Self.longText, to: "Note.md")
        let session = DocumentSession(url: url, clock: ManualClock())
        let (release, releasing) = AsyncStream.makeStream(of: Void.self)
        holdRestParse(of: session, until: release)
        let opening = Task { await session.open() }

        try await waitUntil { session.preview != nil }
        #expect(await session.close())
        #expect(session.preview == nil)
        releasing.finish()
        await opening.value
        #expect(session.phase == .closed)
        #expect(session.document == nil)
    }

    /// Closing while the rest parses cancels that parse, which would otherwise run on to the end for nothing.
    @Test
    func closingCancelsTheRestsParse() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let url = try folder.write(Self.longText, to: "Note.md")
        let session = DocumentSession(url: url, clock: ManualClock())
        let (release, releasing) = AsyncStream.makeStream(of: Void.self)
        let cancelled = Mutex<Bool?>(nil)
        session.parsePreview = { MarkdownParser.preview(of: $0, thresholdBytes: 0, bytes: 512) }
        session.parseRest = { _, _ in
            for await _ in release {}
            cancelled.withLock { $0 = Task.isCancelled }
            return nil
        }
        let opening = Task { await session.open() }

        try await waitUntil { session.preview != nil }
        #expect(await session.close())
        releasing.finish()
        await opening.value
        #expect(cancelled.withLock { $0 } == true)
        #expect(session.phase == .closed)
    }

    /// Through the session's own background parse.
    @Test
    func aFileWhoseStartIsCutInsideABlockOpensWhole() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let text = "# Title\n\n" + Array(repeating: "word", count: 5_000).joined(separator: " ") + "\n"
        let url = try folder.write(text, to: "Note.md")
        let session = DocumentSession(url: url, clock: ManualClock())
        let wasCut = Mutex(false)
        session.parsePreview = { source in
            let preview = MarkdownParser.preview(of: source, thresholdBytes: 0, bytes: 1_000, maximumBytes: 4_000)
            wasCut.withLock { $0 = preview != nil && preview?.safeStart == nil }
            return preview
        }
        await session.open()
        #expect(wasCut.withLock { $0 })
        #expect(session.phase == .ready)
        let document = try #require(session.document)
        #expect(document.leaves.map(\.id) == MarkdownParser.parse(SourceBuffer(text)).leaves.map(\.id))
        #expect(document.leaves.last.map { LeafContentReader.displayText(of: $0, in: document).count } == text.count - 10)
        await session.close()
    }

    /// Previews `session`'s file however small, and holds parsing the rest until `release` ends.
    private func holdRestParse(of session: DocumentSession, until release: AsyncStream<Void>) {
        session.parsePreview = { MarkdownParser.preview(of: $0, thresholdBytes: 0, bytes: 512) }
        session.parseRest = { source, preview in
            for await _ in release {}
            return MarkdownParser.parse(source, continuing: preview)
        }
    }
}
