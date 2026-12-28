import Foundation
@testable import MarkneatAppCore
@testable import MarkneatKit
import MarkneatTestSupport
@testable import MarkneatUI
import Testing

@testable import Markneat

/// The lines kept of notes as they move between workspaces.
extension WorkspaceWindowModelTests {
    @Test(arguments: [false, true])
    func aNoteMovedToAnotherWorkspaceAndBackTakesItsLineAlong(inFolder: Bool) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let item = inFolder ? "Trip" : "Secret.md"
        let path = inFolder ? "Trip/Secret.md" : "Secret.md"
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try FileManager.default.createDirectory(at: notes.appendingPathComponent("Trip"), withIntermediateDirectories: true)
        try Data("PIN 1234\n".utf8).write(to: notes.appendingPathComponent(path))
        let work = try app.services.workspaces.create(named: "Work")
        let there = try #require(app.services.workspaces.directory(for: work.id))
        let window = await app.window(.internal(.notes))
        let manager = undoable(window)
        let summaries = app.services.summaries
        let (old, new) = (FileTreeLister.realPath(of: notes) + "/" + path, FileTreeLister.realPath(of: there) + "/" + path)
        summaries.entries[old] = DocumentSummaries.Entry(SummaryStore.Kept(digest: "digest", line: "PIN 1234", isDeclined: false, lastUsed: 1))

        await asOneEvent(manager) { await window.transfer(item, to: .workspace(.internal(work.id), folder: ""), copying: false) }
        #expect(summaries.entries[old] == nil)
        #expect(summaries.entries[new]?.summary == "PIN 1234")
        await settle(window) { manager.undo() }
        #expect(summaries.entries[new] == nil)
        #expect(summaries.entries[old]?.summary == "PIN 1234")
        await window.deactivate()
    }
}
