import Foundation
import Testing

@testable import MarkneatKit

/// Two Macs syncing their iCloud workspaces through one in-memory iCloud database.
@MainActor
@Suite(.serialized)
final class WorkspaceSyncTests {
    let cloud = SyncTestCloud()
    let macA: SyncTestMac
    let macB: SyncTestMac

    init() async {
        macA = SyncTestMac(cloud: cloud, name: "Mac A")
        macB = SyncTestMac(cloud: cloud, name: "Mac B")
        await macA.start()
        await macB.start()
    }

    isolated deinit {
        macA.cleanUp()
        macB.cleanUp()
    }

    func isUpToDate(_ mac: SyncTestMac) -> Bool {
        if case .upToDate = mac.sync.status {
            return true
        }
        return false
    }

    /// Syncs A, then B, then A again, so each has the other's changes.
    func syncBoth() async {
        await macA.sync()
        await macB.sync()
        await macA.sync()
    }

    // MARK: - Arriving

    @Test
    func notesAndItsWelcomeMeetAsOneOnEveryMac() async {
        await syncBoth()

        #expect(macA.files() == ["Welcome.md": WelcomeTemplate.markdown])
        #expect(macB.files() == ["Welcome.md": WelcomeTemplate.markdown])
        #expect(cloud.files(in: .notes) == ["Welcome.md": WelcomeTemplate.markdown])
        #expect(isUpToDate(macA))
        #expect(isUpToDate(macB))
        #expect(macB.registry.workspaces.map(\.id) == [.notes])
    }

    @Test
    func aNewFileArrivesInItsFolder() async throws {
        try macA.write("# Trip\n", "Plans/Trip.md")
        try FileManager.default.createDirectory(at: macA.folder().appendingPathComponent("Empty"), withIntermediateDirectories: true)

        await syncBoth()

        #expect(macB.read("Plans/Trip.md") == "# Trip\n")
        #expect(macB.folders() == ["Plans", "Empty"])
    }

    @Test
    func anEditArrives() async throws {
        try macA.write("one\n", "Note.md")
        await syncBoth()

        try macA.write("one\ntwo\n", "Note.md")
        await syncBoth()

        #expect(macB.read("Note.md") == "one\ntwo\n")
    }

    @Test
    func aLargeFileTravelsAsAnAsset() async throws {
        let text = String(repeating: "A line of a long note.\n", count: 40_000)
        try macA.write(text, "Long.md")
        await syncBoth()

        #expect(macB.read("Long.md") == text)
        let staged = macB.profile.syncDirectory.appendingPathComponent("Staging/Incoming")
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: staged.path)) ?? []).isEmpty, "Applying a staged file removes it")
    }

    // MARK: - Both Macs

    @Test
    func editsToDifferentLinesMerge() async throws {
        try macA.write("first\nmiddle\nlast\n", "Note.md")
        await syncBoth()

        try macA.write("FIRST\nmiddle\nlast\n", "Note.md")
        try macB.write("first\nmiddle\nLAST\n", "Note.md")
        await syncBoth()
        await macB.sync()

        #expect(macA.read("Note.md") == "FIRST\nmiddle\nLAST\n")
        #expect(macB.read("Note.md") == "FIRST\nmiddle\nLAST\n")
        #expect(macA.files().count == 2)
    }

    @Test
    func editsToTheSameLineKeepAConflictCopy() async throws {
        try macA.write("draft\n", "Note.md")
        await syncBoth()

        try macA.write("A's version\n", "Note.md")
        try macB.write("B's version\n", "Note.md")
        await syncBoth()
        await syncBoth()

        let expected = ["Welcome.md": WelcomeTemplate.markdown, "Note.md": "B's version\n", "Note (Conflict from Mac A).md": "A's version\n"]
        #expect(macB.files() == expected)
        #expect(macA.files() == expected)
    }

    @Test
    func theSameNewNoteOnBothMacsKeepsBothVersions() async throws {
        try macA.write("from A\n", "Ideas.md")
        try macB.write("from B\n", "Ideas.md")
        await syncBoth()
        await syncBoth()

        let expected = ["Welcome.md": WelcomeTemplate.markdown, "Ideas.md": "from B\n", "Ideas (Conflict from Mac A).md": "from A\n"]
        #expect(macA.files() == expected)
        #expect(macB.files() == expected)
    }

    // MARK: - Renames and deletions

    @Test
    func aRenameMovesTheFileRatherThanCopyingIt() async throws {
        try macA.write("text\n", "Old.md")
        await syncBoth()

        try FileManager.default.moveItem(at: macA.folder().appendingPathComponent("Old.md"), to: macA.folder().appendingPathComponent("New.md"))
        await syncBoth()

        #expect(macB.read("New.md") == "text\n")
        #expect(macB.read("Old.md") == nil)
        #expect(cloud.files(in: .notes).keys.sorted() == ["New.md", "Welcome.md"])
    }

    @Test
    func aMovedFolderTakesItsFilesAlong() async throws {
        try macA.write("a\n", "Folder/A.md")
        try macA.write("b\n", "Folder/Inner/B.md")
        await syncBoth()

        try FileManager.default.moveItem(at: macA.folder().appendingPathComponent("Folder"), to: macA.folder().appendingPathComponent("Renamed"))
        await syncBoth()

        #expect(macB.files() == ["Welcome.md": WelcomeTemplate.markdown, "Renamed/A.md": "a\n", "Renamed/Inner/B.md": "b\n"])
        #expect(macB.folders() == ["Renamed", "Renamed/Inner"])
    }

    @Test
    func aDeletionMovesTheFileToTheTrash() async throws {
        try macA.write("bye\n", "Gone.md")
        await syncBoth()

        try FileManager.default.removeItem(at: macA.folder().appendingPathComponent("Gone.md"))
        await syncBoth()

        #expect(macB.read("Gone.md") == nil)
        #expect(macB.trashed == ["Gone.md"])
        #expect(cloud.files(in: .notes).keys.sorted() == ["Welcome.md"])
    }

    @Test
    func anEditWinsOverADeletion() async throws {
        try macA.write("v1\n", "Kept.md")
        await syncBoth()

        try FileManager.default.removeItem(at: macA.folder().appendingPathComponent("Kept.md"))
        try macB.write("v2\n", "Kept.md")
        await macB.sync()
        await macA.sync()
        await macB.sync()

        #expect(macA.read("Kept.md") == "v2\n")
        #expect(macB.read("Kept.md") == "v2\n")
        #expect(cloud.files(in: .notes)["Kept.md"] == "v2\n")
    }

    @Test
    func aDeletionWaitsForAFetch() async throws {
        try macA.write("x\n", "File.md")
        await syncBoth()

        try FileManager.default.removeItem(at: macA.folder().appendingPathComponent("File.md"))
        for workspace in macA.registry.workspaces {
            await macA.sync.reconcile(workspace.id)
        }
        await macA.transport.sendChanges()
        #expect(cloud.files(in: .notes)["File.md"] == "x\n", "Nothing fetched since the deletion")

        await macA.sync.syncNow()
        #expect(cloud.files(in: .notes)["File.md"] == nil)
    }

    // MARK: - Unsaved edits

    @Test
    func aChangeToAFileWithUnsavedEditsWaitsForThem() async throws {
        try macA.write("one\ntwo\nthree\n", "Open.md")
        await syncBoth()

        let open = macB.folder().appendingPathComponent("Open.md").standardizedFileURL.path
        macB.host.unsaved = [open]
        try macA.write("ONE\ntwo\nthree\n", "Open.md")
        await macA.sync()
        await macB.sync()
        #expect(macB.read("Open.md") == "one\ntwo\nthree\n", "Held while the document has unsaved edits")

        try macB.write("one\ntwo\nTHREE\n", "Open.md")
        macB.host.unsaved = []
        await macB.sync()
        await macA.sync()

        #expect(macB.read("Open.md") == "ONE\ntwo\nTHREE\n")
        #expect(macA.read("Open.md") == "ONE\ntwo\nTHREE\n")
    }
}
