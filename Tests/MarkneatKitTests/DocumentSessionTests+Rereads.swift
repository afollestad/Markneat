import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// Saves the file reads back as other blocks than the document's, which keep an editor's undo
/// (`DocumentSession.rereadGeneration`).
extension DocumentSessionTests {
    /// A save the file reads back as other blocks (an HTML block's text edited out of reading as HTML) marks the
    /// generation it makes, which an editor keeps undo through; an ordinary save makes none, and a reload isn't one.
    @Test
    func aSaveReadBackAsOtherBlocksMarksItsGeneration() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let (session, url) = try await open("<div>\nhi\n</div>\n\nAfter.\n", in: folder, clock: ManualClock())
        session.edit { $0.replaceContent(at: 0, with: .text("</d#iv>\nhi\n</div>")) }
        let edited = session.contentGeneration
        await session.save()
        #expect(try contents(of: url) == "</d#iv>\nhi\n</div>\n\nAfter.\n")
        #expect(session.document?.leaves.first?.kind == .paragraph)
        #expect(session.contentGeneration == edited + 1)
        #expect(session.rereadGeneration == session.contentGeneration)

        session.edit { $0.replaceContent(at: 2, with: .inline(InlineContent(plain: "Later."))) }
        await session.save()
        #expect(session.contentGeneration == edited + 2)
        #expect(session.rereadGeneration == edited + 1)

        try coordinatedWrite("# Other\n", to: url)
        try await waitUntil { session.reloadCount == 1 }
        #expect(session.rereadGeneration != session.contentGeneration)
        await session.close()
    }

    /// Read back while an input method composed, the save's blocks wait for the composition, and mark the generation
    /// they make then.
    @Test
    func aReadBackHeldForACompositionMarksItsGeneration() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let (session, _) = try await open("<div>\nhi\n</div>\n\nAfter.\n", in: folder, clock: ManualClock())
        session.edit { $0.replaceContent(at: 0, with: .text("</d#iv>\nhi\n</div>")) }
        let edited = session.contentGeneration
        session.hasUncommittedEdits = true
        await session.save()
        #expect(session.document?.leaves.first?.kind == .htmlBlock)
        #expect(session.contentGeneration == edited)
        session.hasUncommittedEdits = false
        #expect(session.document?.leaves.first?.kind == .paragraph)
        #expect(session.rereadGeneration == session.contentGeneration)
        #expect(session.contentGeneration == edited + 1)
        await session.close()
    }
}
