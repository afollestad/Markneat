import Foundation
@testable import MarkneatAppCore
@testable import MarkneatKit
import MarkneatTestSupport
@testable import MarkneatUI
import Testing

@testable import Markneat

extension WorkspaceWindowModelTests {
    /// The sidebar, which let go of the folder, takes it back, with what's in it. `changed`: elsewhere, before it went.
    @Test(arguments: [false, true], [false, true])
    func restoringANoteThatWentWithItsFolderListsIt(rootWent: Bool, changed: Bool) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let root = try folder.folder("Notes")
        try folder.write("# A\n", to: "Notes/Trips/A.md")
        try folder.write("# B\n", to: "Notes/B.md")
        let window = await app.window(.folder(FolderLocation(url: root)))
        let path = rootWent ? "B.md" : "Trips/A.md"
        await window.reveal(path).value
        await window.open(path)
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }
        if changed {
            document.session?.edit { $0 = MarkdownParser.parse(SourceBuffer("Mine\n")) }
            try folder.write("Theirs, longer\n", to: "Notes/\(path)")
            await document.session?.checkDisk()
            try await waitUntil { document.session?.hasConflict == true }
        }

        let going = rootWent ? root : root.appendingPathComponent("Trips")
        let trash = try folder.folder(".Trash").appendingPathComponent(going.lastPathComponent)
        try await Task.detached { try CoordinatedFiles.move(going, to: trash) }.value
        await document.session?.checkDisk()
        try await waitUntil { document.session?.isDeleted == true }
        await window.load("")
        await (changed ? window.keepMyVersion() : window.restoreDeletedFile())

        #expect(document.session?.isDeleted == false)
        #expect(!window.rootUnreadable)
        #expect(window.children(of: rootWent ? "" : "Trips").map(\.name) == [rootWent ? "B.md" : "A.md"])
        await window.deactivate()
    }

    /// Its folder couldn't be written to the first time.
    @Test
    func retryingAFailedRestorePutsTheNoteBack() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let url = try folder.write("# A\n", to: "A.md")
        let window = await app.window(.folder(FolderLocation(url: folder.url)))
        await window.open("A.md")
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }
        try FileManager.default.removeItem(at: url)
        await document.session?.checkDisk()
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.url.path)
        await window.restoreDeletedFile()
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.url.path)
        #expect(document.session?.saveFailure != nil)

        await window.retrySaving()

        #expect(document.session?.saveFailure == nil)
        #expect(try String(contentsOf: url, encoding: .utf8) == "# A\n")
        await window.deactivate()
    }

    @Test
    func aNoteRestoredOnceItsWorkspaceIsRenamedGoesBackInIt() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let work = try app.services.workspaces.create(named: "Work")
        let trips = try #require(app.services.workspaces.directory(for: work.id)).appendingPathComponent("Trips")
        try FileManager.default.createDirectory(at: trips, withIntermediateDirectories: true)
        try Data("# A\n".utf8).write(to: trips.appendingPathComponent("A.md"))
        let window = await app.window(.internal(work.id))
        await window.open("Trips/A.md")
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let trash = try folder.folder(".Trash").appendingPathComponent("Trips")
        try await Task.detached { try CoordinatedFiles.move(trips, to: trash) }.value
        try await waitUntil { document.session?.isDeleted == true }

        #expect(app.services.renameICloudWorkspace(work.id, to: "Job") == nil)
        await window.restoreDeletedFile()

        #expect(document.session?.isDeleted == false)
        let now = try #require(app.services.workspaces.directory(for: work.id))
        #expect(FileManager.default.fileExists(atPath: now.appendingPathComponent("Trips/A.md").path))
        #expect(!FileManager.default.fileExists(atPath: trips.path))
        await window.deactivate()
    }
}
