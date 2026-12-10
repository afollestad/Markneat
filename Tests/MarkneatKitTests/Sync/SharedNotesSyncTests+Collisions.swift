import Foundation
import Testing

@testable import MarkneatKit

/// Shared files moving onto a name another file holds, on the owner's Macs.
extension SharedNotesSyncTests {
    @Test
    func ofTwoFilesTheOwnersMacsMoveOntoOneNameTheSharedOneYields() async throws {
        let macA = await world.addMac("Mac A", account: "owner")
        let macB = await world.addMac("Mac B", account: "owner")
        #expect(await world.settle())
        plantPlanAndIdeas()
        #expect(await world.settle())
        _ = try #require(owner.share(SyncRecordID(zone: .workspace(.notes), name: "file-0")))
        #expect(await world.settle())

        try macA.move("Plan.md", to: "Notes.md")
        try macB.move("Ideas.md", to: "Notes.md")
        await macA.sync()
        // Both moves go before either Mac fetches the other's.
        macB.transport.failsFetch = true
        await macB.sync()
        macB.transport.failsFetch = false
        #expect(await world.settle())

        for mac in [macA, macB] {
            #expect(mac.read("Notes.md") == "Ideas\n")
            #expect(mac.read("Notes 2.md") == "# Plan\n")
        }
    }

    @Test
    func twoSharesNotesTheOwnersMacsMoveOntoOneNameSettleAlike() async throws {
        let macA = await world.addMac("Mac A", account: "owner")
        let macB = await world.addMac("Mac B", account: "owner")
        #expect(await world.settle())
        plantPlanAndIdeas()
        #expect(await world.settle())
        for name in ["file-0", "file-~"] {
            _ = try #require(owner.share(SyncRecordID(zone: .workspace(.notes), name: name)))
        }
        #expect(await world.settle())

        try macA.move("Plan.md", to: "Notes.md")
        try macB.move("Ideas.md", to: "Notes.md")
        // Each Mac sends its own move before fetching the other's, round after round.
        for mac in [macA, macB] {
            await mac.sync.reconcile(.notes)
            await mac.transport.sendChanges()
        }
        for _ in 0..<3 {
            for mac in [macA, macB] {
                await mac.transport.sendChanges()
            }
            for mac in [macA, macB] {
                await mac.transport.fetchChanges()
            }
        }
        #expect(await world.settle())

        #expect(macA.read("Notes.md") == "# Plan\n")
        #expect(macA.read("Notes 2.md") == "Ideas\n")
        #expect(macB.read("Notes.md") == "# Plan\n")
        #expect(macB.read("Notes 2.md") == "Ideas\n")
    }

    @Test(arguments: [false, true])
    func aRenameHereOntoANoteInAnotherShareGoesBesideIt(_ whileEdited: Bool) async throws {
        let macA = await world.addMac("Mac A", account: "owner")
        let macP = await world.addMac("Mac P", account: "participant")
        #expect(await world.settle())
        plantPlanAndIdeas()
        #expect(await world.settle())
        _ = try #require(owner.share(SyncRecordID(zone: .workspace(.notes), name: "file-~")))
        let share = try #require(owner.share(SyncRecordID(zone: .workspace(.notes), name: "file-0")))
        owner.invite("participant", to: share, permission: .readWrite)
        owner.accept(share, by: "participant")
        #expect(await world.settle())

        let ideas = macA.folder().appendingPathComponent("Ideas.md").standardizedFileURL.path
        if whileEdited {
            macA.host.unsaved.insert(ideas)
        }
        try macP.move("Plan.md", to: "Ideas.md")
        await macP.sync()
        await macA.sync()
        if whileEdited {
            // An autosave goes out while the rename waits for the owner to stop typing.
            try macA.write("Ideas\nMore\n", "Ideas.md")
            await macA.sync()
            macA.host.unsaved = []
        }
        #expect(await world.settle())

        #expect(macA.read("Ideas.md") == (whileEdited ? "Ideas\nMore\n" : "Ideas\n"))
        #expect(macA.read("Ideas 2.md") == "# Plan\n")
    }

    @Test
    func aRenameHereHeldWhileTheOtherShareEditsItsNoteStillGoesBesideIt() async throws {
        let macA = await world.addMac("Mac A", account: "owner")
        let macP = await world.addMac("Mac P", account: "participant")
        let macQ = await world.addMac("Mac Q", account: "other")
        #expect(await world.settle())
        plantPlanAndIdeas()
        #expect(await world.settle())
        for (name, account) in [("file-0", "participant"), ("file-~", "other")] {
            let share = try #require(owner.share(SyncRecordID(zone: .workspace(.notes), name: name)))
            owner.invite(account, to: share, permission: .readWrite)
            owner.accept(share, by: account)
        }
        #expect(await world.settle())

        // The owner is writing in Plan, so its rename waits while the other share's edit of Ideas applies.
        let plan = macA.folder().appendingPathComponent("Plan.md").standardizedFileURL.path
        macA.host.unsaved.insert(plan)
        try macP.move("Plan.md", to: "Ideas.md")
        await macP.sync()
        try macQ.write("Ideas\nMore\n", "Ideas.md")
        await macQ.sync()
        await macA.sync()
        macA.host.unsaved = []
        #expect(await world.settle())

        #expect(macA.read("Ideas.md") == "Ideas\nMore\n")
        #expect(macA.read("Ideas 2.md") == "# Plan\n")
    }

    @Test(arguments: [false, true])
    func aNewOwnerMacPlacesARenameHereBesideTheNoteThere(_ ideasShared: Bool) async throws {
        let macA = await world.addMac("Mac A", account: "owner")
        let macP = await world.addMac("Mac P", account: "participant")
        #expect(await world.settle())
        plantPlanAndIdeas()
        #expect(await world.settle())
        if ideasShared {
            _ = try #require(owner.share(SyncRecordID(zone: .workspace(.notes), name: "file-~")))
        }
        let share = try #require(owner.share(SyncRecordID(zone: .workspace(.notes), name: "file-0")))
        owner.invite("participant", to: share, permission: .readWrite)
        owner.accept(share, by: "participant")
        #expect(await world.settle())

        // Mac A holds the rename while the owner types in Ideas, so a new Mac places both files first.
        macA.host.unsaved.insert(macA.folder().appendingPathComponent("Ideas.md").standardizedFileURL.path)
        try macP.move("Plan.md", to: "Ideas.md")
        await macP.sync()
        await macA.sync()
        let macC = await world.addMac("Mac C", account: "owner")
        await macC.sync()
        macA.host.unsaved = []
        #expect(await world.settle())

        for mac in [macA, macC] {
            #expect(mac.read("Ideas.md") == "Ideas\n")
            #expect(mac.read("Ideas 2.md") == "# Plan\n")
        }
    }

    /// `Plan.md` and `Ideas.md` with IDs either side of every made one's, so Plan's is the lesser.
    private func plantPlanAndIdeas() {
        for (name, path, text) in [("file-0", "Plan.md", "# Plan\n"), ("file-~", "Ideas.md", "Ideas\n")] {
            let file = SyncPayloads.File(path: path, digest: SyncDigest.of(Data(text.utf8)), size: text.utf8.count)
            owner.plant(SyncRecord(
                id: SyncRecordID(zone: .workspace(.notes), name: name), type: .file, payload: SyncPayloads.encode(file),
                content: .inline(Data(text.utf8))
            ))
        }
    }
}
