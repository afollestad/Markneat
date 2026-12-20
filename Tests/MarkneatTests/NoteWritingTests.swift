import Foundation
@testable import MarkneatAppCore
import MarkneatKit
import MarkneatWidgetIntents
import Testing

@testable import Markneat

@MainActor
struct NoteWritingTests {
    @Test
    func aNoteGoesToTheNamedWorkspaceElseTheLastUsed() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let trips = try app.services.workspaces.create(named: "Trips")
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        let tripsFolder = try #require(app.services.workspaces.directory(for: trips.id))

        let lastUsed = try await app.services.writeNote("Buy milk\nand eggs", inWorkspace: nil)
        let named = try await app.services.writeNote("# Kyoto", inWorkspace: WorkspaceStateStore.key(for: .internal(trips.id)))
        let gone = try await app.services.writeNote("Buy milk", inWorkspace: "internal:gone")

        #expect(lastUsed.note == WrittenNote(name: "Buy milk", workspace: "Notes"))
        #expect(lastUsed.workspace == .internal(.notes))
        #expect(try String(contentsOf: notes.appendingPathComponent("Buy milk.md"), encoding: .utf8) == "Buy milk\nand eggs\n")
        #expect(named.note == WrittenNote(name: "Kyoto", workspace: "Trips"))
        #expect(named.workspace == .internal(trips.id))
        #expect(try String(contentsOf: tripsFolder.appendingPathComponent("Kyoto.md"), encoding: .utf8) == "# Kyoto\n")
        #expect(gone.note == WrittenNote(name: "Buy milk 2", workspace: "Notes"))
    }

    @Test
    func aNoteThatCantBeWrittenSaysWhy() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        try FileManager.default.removeItem(at: #require(app.services.workspaces.directory(for: .notes)))

        let error = await #expect(throws: NoteWritingError.self) {
            try await app.services.writeNote("Buy milk", inWorkspace: nil)
        }

        #expect(error?.message.hasPrefix("Markneat couldn't add the note to “Notes”. ") == true)
    }
}
