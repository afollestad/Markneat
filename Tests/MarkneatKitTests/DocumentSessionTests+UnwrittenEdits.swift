import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// Edits the file holds nothing of (`DocumentSession.edit(_:changesFile:)`).
extension DocumentSessionTests {
    /// An edit the file holds nothing of (an empty paragraph made at the end for the caret) leaves nothing unsaved and
    /// schedules no save; made while edits wait for one, it goes with them, as it does while an input method composes.
    @Test
    func anEditTheFileHoldsNothingOfLeavesNothingUnsaved() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let clock = ManualClock()
        let (session, url) = try await open(Self.original, in: folder, clock: clock)
        let addEmptyParagraph: (inout MarkdownDocument) -> Void = { document in
            document.insert([(kind: .paragraph, content: .inline(.empty))], at: document.leaves.count, containers: .root)
        }
        session.edit(addEmptyParagraph, changesFile: false)
        #expect(session.document?.leaves.count == 3)
        #expect(!session.hasUnsavedChanges)
        #expect(clock.pendingSleepers == 0)

        session.edit { $0.setBody("Changed") }
        session.edit(addEmptyParagraph, changesFile: false)
        #expect(session.hasUnsavedChanges)
        await clock.waitForSleepers(2)
        clock.advance(by: .milliseconds(1_000))
        try await waitUntil { !session.hasUnsavedChanges }
        #expect(try contents(of: url) == "# Title\n\nChanged\n")
        #expect(session.document?.leaves.count == 4)

        // A save read back while composing waits for the composition with the generation it was made at, which this
        // edit moves on: the edit's own save reads the file back instead.
        session.hasUncommittedEdits = true
        session.edit(addEmptyParagraph, changesFile: false)
        session.hasUncommittedEdits = false
        #expect(session.hasUnsavedChanges)
        await session.flush()
        #expect(!session.hasUnsavedChanges)
        await session.close()
    }

    /// Undoing the paragraph made for the caret puts back the document from before it, and from before a save since,
    /// whose bytes are the file's as they were: that's unsaved all the same, since source mode would show those bytes,
    /// and an edit there write them over what was saved.
    @Test
    func puttingBackADocumentFromBeforeASaveIsUnsaved() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let clock = ManualClock()
        let (session, url) = try await open(Self.original, in: folder, clock: clock)
        session.edit { $0.setBody("Changed") }
        let beforeSave = try #require(session.document)
        await session.flush()
        #expect(!session.hasUnsavedChanges)
        #expect(try contents(of: url) == "# Title\n\nChanged\n")

        session.edit({ $0 = beforeSave }, changesFile: false)
        #expect(session.hasUnsavedChanges)
        await session.flush()
        #expect(try contents(of: url) == "# Title\n\nChanged\n")
        #expect(session.document.map { String(utf8: $0.source.bytes) } == "# Title\n\nChanged\n")
        await session.close()
    }
}
