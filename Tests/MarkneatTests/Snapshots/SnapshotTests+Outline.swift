import AppKit
@testable import MarkneatKit
import MarkneatTestSupport
import Testing

@testable import Markneat

/// The outline inspector following the open file.
extension SnapshotTests {
    /// A file switched to whose session is already open (switching back to one still saving) shows its own headings,
    /// though its generation matches the file before's, which would leave the outline's reading as it was.
    @Test
    @MainActor
    func theOutlineReadsAFileWhoseSessionIsAlreadyOpen() async throws {
        let hosted = try await HostedWorkspace(files: ["A.md": "# Alpha\n\nText.\n", "B.md": "# Beta\n\nMore.\n"], open: "A.md")
        defer { hosted.close() }
        hosted.window.toggleOutline()
        let first = try #require(hosted.window.document)
        #expect(await hosted.settle { first.headings.map(\.title) == ["Alpha"] })
        let claim = hosted.app.services.sessions.claim(hosted.notes.appendingPathComponent("B.md"), by: hosted.window.owner)
        guard case .session(let other) = claim else {
            Issue.record("B.md is open elsewhere")
            return
        }
        try await waitUntil { other.phase == .ready }
        #expect(other.contentGeneration == first.session?.contentGeneration)

        await hosted.window.open("B.md")
        let second = try #require(hosted.window.document)
        #expect(second.session === other)
        #expect(await hosted.settle { second.headings.map(\.title) == ["Beta"] })
        await hosted.window.deactivate()
    }
}
