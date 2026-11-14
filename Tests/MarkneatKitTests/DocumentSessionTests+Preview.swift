import Foundation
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
        let start = try #require(session.preview).leaves.map(\.id)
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

    /// Previews `session`'s file however small, and holds parsing the rest until `release` ends.
    private func holdRestParse(of session: DocumentSession, until release: AsyncStream<Void>) {
        session.parsePreview = { MarkdownParser.preview(of: $0, thresholdBytes: 0, bytes: 512) }
        session.parseRest = { source, preview in
            for await _ in release {}
            return MarkdownParser.parse(source, continuing: preview)
        }
    }
}
