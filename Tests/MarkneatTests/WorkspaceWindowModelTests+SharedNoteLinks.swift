import Foundation
import MarkneatTestSupport
import Testing

@testable import Markneat
@testable import MarkneatKit

extension WorkspaceWindowModelTests {
    @Test
    func aSharedNoteFollowsARenameOfItsOwnImage() async throws {
        let app = TestApp(sharesNotes: true)
        defer { app.cleanUp() }
        let (sync, notes) = try await placeSharedNote(in: app)
        let window = await app.window(.internal(.notes))

        window.beginRename("Trips/assets/p.png")
        await window.endRename("Trips/assets/p.png", to: "q.png")
        #expect(try contents(of: notes.appendingPathComponent("Trips/Plan.md")) == "![p](assets/q.png)\n")
        #expect(window.error == nil)
        await window.deactivate()
        sync.stop()
    }

    @Test
    func aFolderHoldingASharedNoteRenamedOrMovedLeavesItsLinksAsWritten() async throws {
        let app = TestApp(sharesNotes: true)
        defer { app.cleanUp() }
        let (sync, notes) = try await placeSharedNote(in: app)
        let plan = "![[Trips/assets/p.png]] [m](../Mine.md)\n"
        try Data(plan.utf8).write(to: notes.appendingPathComponent("Trips/Plan.md"))
        try Data("mine\n".utf8).write(to: notes.appendingPathComponent("Mine.md"))
        let window = await app.window(.internal(.notes))

        window.beginRename("Trips")
        await window.endRename("Trips", to: "Voyages")
        #expect(try contents(of: notes.appendingPathComponent("Voyages/Plan.md")) == plan)
        await window.transfer("Voyages", into: "Archive", copying: false)
        #expect(try contents(of: notes.appendingPathComponent("Archive/Voyages/Plan.md")) == plan)
        #expect(window.error == nil)
        await window.deactivate()
        sync.stop()
    }

    @Test
    func aSharedNotesImagesStayWhereItLinksToThem() async throws {
        let app = TestApp(sharesNotes: true)
        defer { app.cleanUp() }
        let (sync, notes) = try await placeSharedNote(in: app)
        let window = await app.window(.internal(.notes))

        await window.transfer("Trips/assets/p.png", into: "Archive", copying: false)
        #expect(window.error?.message == "“Plan.md”, which is shared with you, links to it where it is.")
        window.error = nil
        window.beginRename("Trips/assets")
        await window.endRename("Trips/assets", to: "images")
        #expect(window.error?.message == "“Plan.md”, which is shared with you, links into it where it is.")
        #expect(FileManager.default.fileExists(atPath: notes.appendingPathComponent("Trips/assets/p.png").path))
        await window.deactivate()
        sync.stop()
    }

    @Test(arguments: ["Archive", "Trips", ""])
    func aCopyOfASharedNoteTakesCopiesOfItsImages(into folder: String) async throws {
        let app = TestApp(sharesNotes: true)
        defer { app.cleanUp() }
        let (sync, notes) = try await placeSharedNote(in: app)
        let window = await app.window(.internal(.notes))

        await window.transfer("Trips/Plan.md", into: folder, copying: true)
        let landing = notes.appendingPathComponent(folder)
        let copy = try FileManager.default.contentsOfDirectory(atPath: landing.path)
            .first { folder == "Trips" ? $0.hasPrefix("Plan ") : $0 == "Plan.md" }
        let text = try contents(of: landing.appendingPathComponent(try #require(copy)))
        let image = try #require(text.firstMatch(of: /\]\((.+)\)/)).1
        #expect(!image.contains(".."))
        #expect(landing.appendingPathComponent(String(image)).standardizedFileURL.path != notes.appendingPathComponent("Trips/assets/p.png").path)
        #expect(FileManager.default.fileExists(atPath: landing.appendingPathComponent(String(image)).path), "\(text)")
        #expect(window.error == nil)
        await window.deactivate()
        sync.stop()
    }

    @Test
    func aSharedNoteRenamedFollowsItsLinksToItself() async throws {
        let app = TestApp(sharesNotes: true)
        defer { app.cleanUp() }
        let (sync, notes) = try await placeSharedNote(in: app)
        try Data("[[Plan#Top]] [s](Plan.md#top)\n".utf8).write(to: notes.appendingPathComponent("Trips/Plan.md"))
        let window = await app.window(.internal(.notes))

        window.beginRename("Trips/Plan.md")
        await window.endRename("Trips/Plan.md", to: "Itinerary.md")
        #expect(try contents(of: notes.appendingPathComponent("Trips/Itinerary.md")) == "[[Itinerary#Top]] [s](Itinerary.md#top)\n")
        await window.deactivate()
        sync.stop()
    }

    @Test
    func aSharedNoteRenamedThatSyncHeardOfStillFollowsItsLinksToItself() async throws {
        let app = TestApp(sharesNotes: true)
        defer { app.cleanUp() }
        let (sync, notes) = try await placeSharedNote(in: app)
        let (old, new) = (notes.appendingPathComponent("Trips/Plan.md"), notes.appendingPathComponent("Trips/Itinerary.md"))
        try FileManager.default.moveItem(at: old, to: new)
        app.services.iCloud.itemMoved(from: "Trips/Plan.md", to: "Trips/Itinerary.md", in: .internal(.notes))
        #expect(sync.sharedNoteFiles().map(\.standardizedFileURL) == [new.standardizedFileURL])
        let window = await app.window(.internal(.notes))

        #expect(!window.sharedNotesKept(from: old, to: new).contains(new.standardizedFileURL.path.lowercased()))
        await window.deactivate()
        sync.stop()
    }
}
