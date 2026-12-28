import Foundation
@testable import MarkneatAppCore
import MarkneatTestSupport
@testable import MarkneatUI
import Testing

@testable import Markneat
@testable import MarkneatKit

extension WorkspaceWindowModelTests {
    @Test(arguments: [false, true])
    func whatSyncKeepsOfANotesLinksGoesWithItToAnotherWorkspaceAndBack(copying: Bool) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let (sync, notes) = try await placeSharedNote(in: app)
        let work = try app.services.workspaces.create(named: "Work")
        try Data("![](passport.png)\n".utf8).write(to: notes.appendingPathComponent("Mine.md"))
        let store = try #require(sync.store)
        let mine = SyncRecordID(zone: .workspace(.notes), name: "file-mine")
        store.setEntry(mine, SyncBaseStore.Entry(path: "Mine.md", isFolder: false))
        store.setLinks(of: mine, SyncBaseStore.KeptLinks(data: Data("links".utf8)))
        let window = await app.window(.internal(.notes))
        let manager = undoable(window)
        let kept = { (workspace: WorkspaceID) -> Data? in
            let zone = SyncZone.workspace(workspace)
            let recorded = store.entries(in: zone).first { $0.value.path == "Mine.md" }.flatMap { store.links(of: $0.key) }
            return (recorded ?? store.travelled(in: zone)["mine.md"])?.data
        }

        await asOneEvent(manager) { await window.transfer("Mine.md", to: .workspace(.internal(work.id)), copying: copying) }
        #expect(window.error == nil)
        #expect(kept(work.id) == Data("links".utf8))

        // As a compare would have.
        if !copying {
            store.setEntry(mine, nil)
        }
        await settle(window) { manager.undo() }
        #expect(FileManager.default.fileExists(atPath: notes.appendingPathComponent("Mine.md").path))
        #expect(kept(.notes) == Data("links".utf8))
        await window.deactivate()
        sync.stop()
    }
}
