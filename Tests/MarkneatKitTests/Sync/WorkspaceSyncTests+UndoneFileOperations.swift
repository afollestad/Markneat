import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// File operations undone in a synced workspace (`FileOperations.putBack`, `AssetAwareMover.undo(_:trash:)`): every
/// Mac ends up where the undo left this one, without duplicates, and nothing another Mac deleted since comes back.
extension WorkspaceSyncTests {
    /// A note put back from the Trash comes back on the other Mac once, at its place, whether its deletion went out first
    /// or not.
    @Test(arguments: [false, true])
    func aNotePutBackFromTheTrashComesBackOnceEverywhere(deletionWentOut: Bool) async throws {
        let note = try macA.write("# Trip\n", "Trip.md")
        await syncBoth()
        let operations = FileOperations(trash: macA.profile.trash)
        let trashed = try #require(try operations.moveToTrash(note, root: nil, unsaved: []))
        if deletionWentOut {
            await syncBoth()
            #expect(macB.files()["Trip.md"] == nil)
        }

        try operations.putBack(trashed, to: note)
        await syncBoth()
        await syncBoth()

        #expect(macA.files()["Trip.md"] == "# Trip\n")
        #expect(macB.files()["Trip.md"] == "# Trip\n")
        #expect(macB.files().count == macA.files().count, "Once, with no copy beside it")
        #expect(cloud.files(in: .notes).filter { $0.key.hasPrefix("Trip") }.count == 1)
    }

    @Test
    func aNotesImagesLeaveAndComeBackWithItEverywhere() async throws {
        let note = try macA.write("![p](assets/p.png)\n", "Trip.md")
        try macA.write("p", "assets/p.png")
        await syncBoth()
        let operations = FileOperations(trash: macA.profile.trash)
        let trashed = try #require(try operations.moveToTrash(note, root: macA.folder(), unsaved: []))
        await syncBoth()
        #expect(macB.files()["assets/p.png"] == nil)

        try operations.putBack(trashed, to: note)
        await syncBoth()
        await syncBoth()

        #expect(macB.files()["assets/p.png"] == "p")
        #expect(macA.files() == macB.files())
    }

    /// A move undone lands back at its path on the other Mac too, its note as it was.
    @Test
    func anUndoneMoveLandsBackEverywhere() async throws {
        let note = try macA.write("[o](Other.md)\n", "Trip.md")
        try macA.write("# Other\n", "Other.md")
        _ = try macA.write("", "Archive/.keep")
        await syncBoth()
        let request = AssetAwareMover.Request(
            item: note, folder: macA.folder().appendingPathComponent("Archive"), mode: .move, crossesWorkspaces: false
        )
        let outcome = try AssetAwareMover.transfer(request)
        await syncBoth()
        #expect(macB.files()["Archive/Trip.md"] == "[o](../Other.md)\n")

        try AssetAwareMover.undo(try #require(outcome.undo), trash: macA.profile.trash)
        await syncBoth()
        await syncBoth()

        #expect(macB.files()["Trip.md"] == "[o](Other.md)\n")
        #expect(macB.files()["Archive/Trip.md"] == nil)
        #expect(macA.files() == macB.files())
    }

    /// A moved note another Mac deleted since isn't brought back by undoing the move: the undo is refused.
    @Test
    func anUndoDoesntBringBackWhatAnotherMacDeleted() async throws {
        let note = try macA.write("# Trip\n", "Trip.md")
        _ = try macA.write("", "Archive/.keep")
        await syncBoth()
        let request = AssetAwareMover.Request(
            item: note, folder: macA.folder().appendingPathComponent("Archive"), mode: .move, crossesWorkspaces: false
        )
        let outcome = try AssetAwareMover.transfer(request)
        await syncBoth()
        try FileManager.default.removeItem(at: macB.folder().appendingPathComponent("Archive/Trip.md"))
        await syncBoth()
        await syncBoth()
        #expect(macA.files()["Archive/Trip.md"] == nil)

        #expect(throws: FileUndoError.gone(outcome.destination)) {
            try AssetAwareMover.undo(try #require(outcome.undo), trash: macA.profile.trash)
        }
        await syncBoth()
        #expect(macA.files()["Trip.md"] == nil)
        #expect(macB.files()["Trip.md"] == nil)
    }

    /// An edit from another Mac lands in the note it changes rather than a new file in its place: a rename here still
    /// finds the item it left, to undo (`FileIdentity`), and the note keeps what this Mac gave it, its permissions say.
    @Test
    func anEditFromAnotherMacKeepsItsNoteTheSameFile() async throws {
        let note = try macA.write("# Trip\n", "Trip.md")
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: note.path)
        await syncBoth()
        let identity = try #require(FileIdentity(of: note))

        try macB.write("# Trip\n\nMore.\n", "Trip.md")
        await syncBoth()

        #expect(macA.files()["Trip.md"] == "# Trip\n\nMore.\n")
        #expect(identity.isSame(as: FileIdentity(of: note)))
        #expect(try FileManager.default.attributesOfItem(atPath: note.path)[.posixPermissions] as? Int == 0o600)
    }

    /// A move's links followed in other notes arrive on the other Mac as edits to those notes, not as conflict copies.
    @Test
    func linksAMoveFollowedArriveAsEdits() async throws {
        let note = try macA.write("# Trip\n", "Trip.md")
        try macA.write("[t](Trip.md)\n", "Index.md")
        _ = try macA.write("", "Archive/.keep")
        await syncBoth()
        let archive = macA.folder().appendingPathComponent("Archive")
        let outcome = try AssetAwareMover.transfer(.init(item: note, folder: archive, mode: .move, crossesWorkspaces: false))
        let notes = [macA.folder().appendingPathComponent("Index.md")]
        _ = LinkFollower.follow(from: note, to: outcome.destination, in: notes, rewrites: nil)
        await syncBoth()
        await syncBoth()

        #expect(macB.files()["Index.md"] == "[t](Archive/Trip.md)\n")
        #expect(macB.files()["Archive/Trip.md"] == "# Trip\n")
        #expect(macA.files() == macB.files(), "No conflict copies")
    }
}
