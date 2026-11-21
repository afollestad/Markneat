import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// `DocumentSession.onDocumentReplaced`: an editor showing the document hears of each one it didn't make, once the
/// session has taken it.
extension DocumentSessionTests {
    @Test
    func editorsHearOfEveryDocumentTheyDidntMake() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let (session, url) = try await open("<div>\nhi\n</div>\n\nAfter.\n", in: folder, clock: ManualClock())
        let heard = Heard()
        session.onDocumentReplaced = { [unowned session] in
            heard.generations.append(session.contentGeneration)
        }
        // An edit is the editor's own.
        session.edit { $0.replaceContent(at: 0, with: .text("</d#iv>\nhi\n</div>")) }
        #expect(heard.generations.isEmpty)

        // A save the file reads back as other blocks.
        await session.save()
        #expect(session.rereadGeneration == session.contentGeneration)
        #expect(heard.generations == [session.contentGeneration])

        // A reload.
        try coordinatedWrite("# Other\n", to: url)
        await session.checkDisk()
        #expect(session.reloadCount == 1)
        #expect(heard.generations.last == session.contentGeneration)

        // Use Theirs, not the conflict before it.
        session.edit { $0.replaceContent(at: 0, with: .inline(InlineContent(plain: "Mine"))) }
        try coordinatedWrite("<div>\nhi\n</div>\n\nTheirs.\n", to: url)
        await session.checkDisk()
        #expect(session.hasConflict)
        #expect(heard.generations.count == 2)
        await session.useTheirs()
        #expect(heard.generations.count == 3)
        #expect(heard.generations.last == session.contentGeneration)

        // A read-back held for a composition, once taken up.
        session.edit { $0.replaceContent(at: 0, with: .text("</d#iv>\nhi\n</div>")) }
        session.hasUncommittedEdits = true
        await session.save()
        #expect(heard.generations.count == 3)
        session.hasUncommittedEdits = false
        #expect(session.rereadGeneration == session.contentGeneration)
        #expect(heard.generations.count == 4)
        #expect(heard.generations.last == session.contentGeneration)
        await session.close()
    }
}

@MainActor
private final class Heard {
    var generations: [Int] = []
}
