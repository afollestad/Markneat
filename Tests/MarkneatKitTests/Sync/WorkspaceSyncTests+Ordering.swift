import Foundation
import Testing

@testable import MarkneatKit

/// Changes that reach a Mac in an order its compares and fetches don't expect: another Mac's change pushed before a move
/// here is compared, or placed by a folder this Mac moved; `+FolderMoves` has another Mac's moves arriving together.
extension WorkspaceSyncTests {
    // MARK: - Pushed before a compare

    /// A pushed fetch applies with no compare before it (`syncNow` alone), as FSEvents brings a rename here to one only
    /// after its delay.
    @Test
    func aRenameHereNotYetComparedKeepsItsNameUnderAnotherMacsEdit() async throws {
        try macA.write("v1\n", "Draft.md")
        await syncBoth()

        try macB.move("Draft.md", to: "Final.md")
        try macA.write("v2\n", "Draft.md")
        await macA.sync()
        await macB.sync.syncNow()
        await syncBoth()

        let expected = ["Welcome.md": WelcomeTemplate.markdown, "Final.md": "v2\n"]
        #expect(macB.files() == expected)
        #expect(macA.files() == expected)
        #expect(cloud.files(in: .notes) == expected)
    }

    @Test
    func aFolderRenamedHereNotYetComparedTakesAnotherMacsEditInside() async throws {
        try macA.write("v1\n", "Folder/Note.md")
        await syncBoth()

        try macB.move("Folder", to: "Renamed")
        try macA.write("v2\n", "Folder/Note.md")
        await macA.sync()
        await macB.sync.syncNow()
        await syncBoth()

        let expected = ["Welcome.md": WelcomeTemplate.markdown, "Renamed/Note.md": "v2\n"]
        #expect(macB.files() == expected)
        #expect(macA.files() == expected)
        #expect(macB.folders() == ["Renamed"])
        #expect(macA.folders() == ["Renamed"])
    }

    /// Taken for a note never synced, the renamed one kept the name with the arriving one beside it as a conflict copy,
    /// and its own record went as deleted.
    @Test
    func aRenameHereToAnArrivingNotesNameKeepsBoth() async throws {
        try macA.write("mine\n", "Old.md")
        await syncBoth()

        try macB.move("Old.md", to: "Taken.md")
        try macA.write("theirs\n", "Taken.md")
        await macA.sync()
        await macB.sync.syncNow()
        await syncBoth()
        await syncBoth()

        for files in [macA.files(), macB.files()] {
            #expect(files.values.sorted() == [WelcomeTemplate.markdown, "mine\n", "theirs\n"].sorted())
            #expect(!files.keys.contains { $0.contains("Conflict") })
        }
        #expect(macA.files() == macB.files())
        #expect(macA.trashed.isEmpty, "Old.md's record moved rather than going as deleted")
    }

    /// B made a folder and moved the note into it before comparing: the folder goes out with the note, in the same sync,
    /// rather than being made on A without its record, as a second folder record would then claim it.
    @Test
    func aNoteMovedHereIntoANewFolderGoesOutWithIt() async throws {
        try macA.write("v1\n", "Note.md")
        await syncBoth()

        try FileManager.default.createDirectory(at: macB.folder().appendingPathComponent("Projects"), withIntermediateDirectories: false)
        try macB.move("Note.md", to: "Projects/Note.md")
        try macA.write("v2\n", "Note.md")
        await macA.sync()
        await macB.sync.syncNow()

        #expect(cloud.folders(in: .notes) == ["Projects"])
        #expect(cloud.files(in: .notes) == ["Welcome.md": WelcomeTemplate.markdown, "Projects/Note.md": "v2\n"])
        await syncBoth()
        #expect(macA.files() == ["Welcome.md": WelcomeTemplate.markdown, "Projects/Note.md": "v2\n"])
        #expect(macA.folders() == ["Projects"])
    }

    /// The held change applies where the file is now: saved as Markneat saves, replacing the file, then compared, then
    /// renamed before the next compare.
    @Test
    func aHeldChangeSavedOverAndRenamedHereFollowsTheRename() async throws {
        try macA.write("one\ntwo\nthree\n", "Draft.md")
        await syncBoth()

        let draft = macB.folder().appendingPathComponent("Draft.md")
        macB.host.unsaved = [draft.standardizedFileURL.path]
        try macA.write("ONE\ntwo\nthree\n", "Draft.md")
        await macA.sync()
        await macB.sync()
        #expect(macB.read("Draft.md") == "one\ntwo\nthree\n", "Held for the unsaved edits")

        try Data("one\ntwo\nTHREE\n".utf8).write(to: draft, options: .atomic)
        macB.host.unsaved = []
        await macB.sync.reconcile(.notes)
        try macB.move("Draft.md", to: "Final.md")
        await macB.sync.syncNow()
        await syncBoth()

        let expected = ["Welcome.md": WelcomeTemplate.markdown, "Final.md": "ONE\ntwo\nTHREE\n"]
        #expect(macB.files() == expected)
        #expect(macA.files() == expected)
    }

    /// B renamed the folder, and A, not having seen that, adds to it: what A adds goes into the renamed folder, and goes
    /// out from there with the rename, whether B compared before the fetch or not.
    @Test(arguments: [false, true])
    func whatAnotherMacAddsToAFolderRenamedHereGoesInIt(comparedFirst: Bool) async throws {
        try macA.write("note\n", "Folder/Note.md")
        await syncBoth()

        try macB.move("Folder", to: "Renamed")
        try macA.write("new\n", "Folder/New.md")
        try macA.write("deep\n", "Folder/Sub/Deep.md")
        await macA.sync()
        if comparedFirst {
            await macB.sync()
        } else {
            await macB.sync.syncNow()
        }

        let expected = [
            "Welcome.md": WelcomeTemplate.markdown, "Renamed/Note.md": "note\n", "Renamed/New.md": "new\n", "Renamed/Sub/Deep.md": "deep\n"
        ]
        #expect(cloud.files(in: .notes) == expected, "Sent again from the renamed folder, in the same sync")
        #expect(cloud.folders(in: .notes) == ["Renamed", "Renamed/Sub"])
        await syncBoth()
        #expect(macB.files() == expected)
        #expect(macA.files() == expected)
        #expect(macB.folders() == ["Renamed", "Renamed/Sub"])
        #expect(macA.folders() == ["Renamed", "Renamed/Sub"])
    }

    /// As above, with B's rename compared but not sent, while A deletes the folder and makes a new one at its name: what
    /// A adds there stays in A's new folder.
    @Test
    func whatAnotherMacAddsToANewFolderAtTheOldNameStaysThere() async throws {
        try macA.write("note\n", "Folder/Note.md")
        await syncBoth()

        try macB.move("Folder", to: "Renamed")
        await macB.sync.reconcile(.notes)
        try FileManager.default.removeItem(at: macA.folder().appendingPathComponent("Folder"))
        await macA.sync()
        try macA.write("new\n", "Folder/New.md")
        try macA.write("deep\n", "Folder/Sub/Deep.md")
        await macA.sync()
        await macB.sync.syncNow()
        await syncBoth()

        // B's rename is a change made here, which wins over A's deletion.
        let expected = [
            "Welcome.md": WelcomeTemplate.markdown, "Renamed/Note.md": "note\n", "Folder/New.md": "new\n", "Folder/Sub/Deep.md": "deep\n"
        ]
        #expect(macB.files() == expected)
        #expect(macA.files() == expected)
        #expect(macB.folders() == ["Folder", "Folder/Sub", "Renamed"])
        #expect(macA.folders() == ["Folder", "Folder/Sub", "Renamed"])
    }

    /// B renamed the folder, then made one of its own at the old name: what A adds still follows the folder A put it in,
    /// as B's rename carries it on A.
    @Test
    func whatAnotherMacAddsFollowsAFolderRenamedHerePastANewOneAtItsOldName() async throws {
        try macA.write("note\n", "Folder/Note.md")
        await syncBoth()

        try macB.move("Folder", to: "Archive")
        await macB.sync.reconcile(.notes)
        try FileManager.default.createDirectory(at: macB.folder().appendingPathComponent("Folder"), withIntermediateDirectories: false)
        try macA.write("new\n", "Folder/New.md")
        await macA.sync()
        await macB.sync.syncNow()
        await syncBoth()

        let expected = ["Welcome.md": WelcomeTemplate.markdown, "Archive/Note.md": "note\n", "Archive/New.md": "new\n"]
        #expect(macB.files() == expected)
        #expect(macA.files() == expected)
        #expect(macB.folders() == ["Archive", "Folder"])
        #expect(macA.folders() == ["Archive", "Folder"])
    }

    /// B renamed the folder, then moved another onto its old name, each compared before the next: what A adds follows the
    /// folder A put it in, not the one B moved there. On A, B's two moves arrive as a chain, the one onto the old name
    /// first, and go in the order that frees each place.
    @Test
    func whatAnotherMacAddsFollowsAFolderRenamedHerePastAnotherMovedOntoItsOldName() async throws {
        try macA.write("note\n", "Folder/Note.md")
        try macA.write("draft\n", "Drafts/Draft.md")
        try macA.write("sub\n", "Drafts/Sub/Inner.md")
        await syncBoth()
        let ontoOldName = { (record: SyncRecord) in
            record.type == .folder && SyncPayloads.decode(SyncPayloads.Folder.self, from: record.payload)?.path == "Folder"
        }
        macA.transport.ordersDelivery = { $0.filter(ontoOldName) + $0.filter { !ontoOldName($0) } }

        try macB.move("Folder", to: "Archive")
        await macB.sync.reconcile(.notes)
        try macB.move("Drafts", to: "Folder")
        await macB.sync.reconcile(.notes)
        try macA.write("new\n", "Folder/New.md")
        await macA.sync()
        await macB.sync.syncNow()
        await syncBoth()

        let expected = [
            "Welcome.md": WelcomeTemplate.markdown, "Archive/Note.md": "note\n", "Archive/New.md": "new\n", "Folder/Draft.md": "draft\n",
            "Folder/Sub/Inner.md": "sub\n"
        ]
        #expect(macB.files() == expected)
        #expect(macA.files() == expected)
        #expect(macB.folders() == ["Archive", "Folder", "Folder/Sub"])
        #expect(macA.folders() == ["Archive", "Folder", "Folder/Sub"])
        #expect(macA.trashed.isEmpty, "Each folder moved whole, what it holds inside it")
    }

    /// Both Macs renamed the folder, and A added a folder to it: B's name wins, as a move made on both Macs does here, and
    /// what A added goes into it.
    @Test
    func whatAnotherMacAddsToAFolderBothMacsRenamedGoesWhereThisMacsNameIs() async throws {
        try macA.write("note\n", "Folder/Note.md")
        await syncBoth()

        try macB.move("Folder", to: "Mine")
        await macB.sync.reconcile(.notes)
        try macA.move("Folder", to: "Theirs")
        try macA.write("x\n", "Theirs/Sub/x.md")
        await macA.sync()
        await macB.sync.syncNow()
        await syncBoth()

        let expected = ["Welcome.md": WelcomeTemplate.markdown, "Mine/Note.md": "note\n", "Mine/Sub/x.md": "x\n"]
        #expect(macB.files() == expected)
        #expect(macA.files() == expected)
        #expect(macB.folders() == ["Mine", "Mine/Sub"])
        #expect(macA.folders() == ["Mine", "Mine/Sub"])
    }

    /// Both Macs renamed the folder, which holds a folder of its own: B's name wins for the folder, and what it holds
    /// stays in it, rather than going where A's name put it.
    @Test
    func aFolderBothMacsRenamedKeepsWhatItHolds() async throws {
        try macA.write("note\n", "Folder/Note.md")
        try macA.write("x\n", "Folder/Sub/x.md")
        await syncBoth()

        try macB.move("Folder", to: "Mine")
        await macB.sync.reconcile(.notes)
        try macA.move("Folder", to: "Theirs")
        await macA.sync()
        await macB.sync()
        await syncBoth()

        let expected = ["Welcome.md": WelcomeTemplate.markdown, "Mine/Note.md": "note\n", "Mine/Sub/x.md": "x\n"]
        #expect(macB.files() == expected)
        #expect(macA.files() == expected)
        #expect(macB.folders() == ["Mine", "Mine/Sub"])
        #expect(macA.folders() == ["Mine", "Mine/Sub"])
    }

    /// B renamed a folder, and A moved the one holding it and added to it: what A adds follows both moves.
    @Test
    func whatAnotherMacAddsToAFolderRenamedHereInsideOneItMovedFollowsBothMoves() async throws {
        try macA.write("note\n", "Parent/Sub/Note.md")
        await syncBoth()

        try macB.move("Parent/Sub", to: "Parent/Renamed")
        await macB.sync.reconcile(.notes)
        try macA.move("Parent", to: "Moved")
        try macA.write("new\n", "Moved/Sub/New.md")
        await macA.sync()
        await macB.sync.syncNow()
        await syncBoth()

        let expected = ["Welcome.md": WelcomeTemplate.markdown, "Moved/Renamed/Note.md": "note\n", "Moved/Renamed/New.md": "new\n"]
        #expect(macB.files() == expected)
        #expect(macA.files() == expected)
        #expect(macB.folders() == ["Moved", "Moved/Renamed"])
        #expect(macA.folders() == ["Moved", "Moved/Renamed"])
    }

    /// B renamed the folder, and A, not having seen that, moved a note or folder of its own into it: it goes into the
    /// renamed folder, as what A adds there does.
    @Test(arguments: ["Idea.md", "Ideas"])
    func whatAnotherMacMovesIntoAFolderRenamedHereGoesInIt(item: String) async throws {
        try macA.write("note\n", "Folder/Note.md")
        try macA.write("idea\n", item == "Ideas" ? "Ideas/Idea.md" : item)
        await syncBoth()

        try macB.move("Folder", to: "Renamed")
        await macB.sync.reconcile(.notes)
        try macA.move(item, to: "Folder/\(item)")
        await macA.sync()
        await macB.sync.syncNow()
        await syncBoth()

        let moved = item == "Ideas" ? "Renamed/Ideas/Idea.md" : "Renamed/Idea.md"
        let expected = ["Welcome.md": WelcomeTemplate.markdown, "Renamed/Note.md": "note\n", moved: "idea\n"]
        #expect(macB.files() == expected)
        #expect(macA.files() == expected)
        let folders: Set<String> = item == "Ideas" ? ["Renamed", "Renamed/Ideas"] : ["Renamed"]
        #expect(macB.folders() == folders)
        #expect(macA.folders() == folders)
    }

    /// B renamed the folder, and A renamed a note inside it: both stand, rather than B's place for the note undoing A's
    /// rename as a move made on both Macs would.
    @Test(arguments: [("Note.md", "Final.md"), ("Sub", "Done")])
    func aRenameInsideAFolderRenamedHereStands(item: String, renamed: String) async throws {
        try macA.write("note\n", item == "Sub" ? "Folder/Sub/Note.md" : "Folder/Note.md")
        await syncBoth()

        try macB.move("Folder", to: "Renamed")
        await macB.sync.reconcile(.notes)
        try macA.move("Folder/\(item)", to: "Folder/\(renamed)")
        await macA.sync()
        await macB.sync.syncNow()
        await syncBoth()

        let path = item == "Sub" ? "Renamed/Done/Note.md" : "Renamed/Final.md"
        let expected = ["Welcome.md": WelcomeTemplate.markdown, path: "note\n"]
        #expect(macB.files() == expected)
        #expect(macA.files() == expected)
        let folders: Set<String> = item == "Sub" ? ["Renamed", "Renamed/Done"] : ["Renamed"]
        #expect(macB.folders() == folders)
        #expect(macA.folders() == folders)
    }

    /// A folder with the workspace's own name, renamed on another Mac: the workspace's record isn't taken for an item in
    /// it, so a rename of the workspace that comes next still stands.
    @Test
    func aFolderNamedAsItsWorkspaceMovesWithoutTheWorkspace() async throws {
        try macA.write("x\n", "Notes/x.md")
        await syncBoth()
        try macA.move("Notes", to: "Other")
        await syncBoth()

        try macA.registry.rename(.notes, to: "Journal")
        await macA.sync()
        await macB.restart()
        await macA.sync()

        #expect(macB.registry.workspace(.notes)?.name == "Journal")
        #expect(macA.registry.workspace(.notes)?.name == "Journal")
        #expect(macB.files() == ["Welcome.md": WelcomeTemplate.markdown, "Other/x.md": "x\n"])
    }

    /// B's rename compared, then the folder renamed again before the next compare: what A adds goes where it is now.
    @Test(arguments: ["Folder", "Final"])
    func whatAnotherMacAddsToAFolderRenamedTwiceHereFollowsTheLastName(lastName: String) async throws {
        try macA.write("note\n", "Folder/Note.md")
        await syncBoth()

        try macB.move("Folder", to: "Renamed")
        await macB.sync.reconcile(.notes)
        try macB.move("Renamed", to: lastName)
        try macA.write("new\n", "Folder/New.md")
        await macA.sync()
        await macB.sync.syncNow()
        await syncBoth()

        let expected = ["Welcome.md": WelcomeTemplate.markdown, "\(lastName)/Note.md": "note\n", "\(lastName)/New.md": "new\n"]
        #expect(macB.files() == expected)
        #expect(macA.files() == expected)
        #expect(macB.folders() == [lastName])
        #expect(macA.folders() == [lastName])
    }

    @Test
    func aNoteMovedAsideOnceItsEditsWereSavedStaysOneWhenTheAppEndsDuringTheSend() async throws {
        await syncBoth()
        try macB.write("theirs\n", "Note.md")
        await macB.sync()
        let url = try macA.write("mine\n", "Note.md")
        macA.host.unsaved = [url.standardizedFileURL.path]
        await macA.sync()
        macA.host.unsaved = []
        try macA.write("mine, longer\n", "Note.md")
        let store = try #require(macA.sync.store).directory
        let saved = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: saved) }
        macA.transport.whileSending = { [transport = macA.transport] in
            transport.whileSending = nil
            try? FileManager.default.copyItem(at: store, to: saved)
        }
        await macA.sync()
        await macA.restart { _ in
            _ = try? FileManager.default.replaceItemAt(store, withItemAt: saved)
        }
        await settle()

        for mac in [macA, macB] {
            #expect(mac.files().filter { $0.key != "Welcome.md" }
                == ["Note.md": "theirs\n", "Note (Conflict from Mac A).md": "mine, longer\n"])
        }
    }
}
