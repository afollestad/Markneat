import Foundation
import Testing

@testable import MarkneatKit

/// A note of the person's own given the name of one shared with them, before sync looks.
extension SharedNotesSyncTests {
    @Test(arguments: [false, true])
    func theOwnersEditDoesntTakeInANoteGivenASharedOnesName(isTrashed: Bool) async throws {
        try await share(["Plan.md": "# Plan\n"], permission: .readWrite)
        let (macP, macA) = try (world.mac("Mac P"), world.mac("Mac A"))
        try macP.write("private\n", "Draft.md")
        #expect(await world.settle())

        try macA.write("# Plan\ntheirs\n", "Plan.md")
        await macA.sync()
        let plan = macP.folder().appendingPathComponent("Plan.md")
        if isTrashed {
            try FileManager.default.removeItem(at: plan)
        } else {
            try FileManager.default.moveItem(at: plan, to: macP.folder().appendingPathComponent("Party.md"))
        }
        try FileManager.default.moveItem(at: macP.folder().appendingPathComponent("Draft.md"), to: plan)
        await macP.sync.syncNow()
        #expect(await world.settle())

        #expect(macP.read("Plan.md") == "private\n")
        #expect(!macA.files().values.contains { $0.contains("private") })
        #expect(macA.files().values.contains("# Plan\ntheirs\n"))
        #expect(isTrashed || macP.read("Party.md") == "# Plan\ntheirs\n")
        expectNoViolations()
    }

    /// `compared`: long before the network is back, when the engine sends what it kept ahead of a fetch.
    @Test(arguments: [false, true], [false, true])
    func anEditLeftToSendDoesntTakeTheNoteGivenASharedOnesName(isTrashed: Bool, compared: Bool) async throws {
        let root = try await share(["Plan.md": "# Plan\n"], permission: .readWrite)
        let (macP, macA) = try (world.mac("Mac P"), world.mac("Mac A"))
        try macP.write("private\n", "Draft.md")
        #expect(await world.settle())
        let shared = try #require(macP.sharedTransport)
        (shared.failsFetch, shared.failsSaves) = (true, "Offline")
        try macP.write("# Plan\nmine\n", "Plan.md")
        await macP.sync()
        let plan = macP.folder().appendingPathComponent("Plan.md")
        if isTrashed {
            try FileManager.default.removeItem(at: plan)
        } else {
            try macP.move("Plan.md", to: "Party.md")
        }
        try macP.move("Draft.md", to: "Plan.md")
        if compared {
            await macP.sync()
            await macP.sync()
        }

        shared.failsSaves = nil
        shared.enqueue([.save(SyncRecordID(zone: .shared(owner: owner.ownerName, workspace: .notes), name: root.name))])
        await shared.sendChanges()
        #expect(!contentsShared().contains("private\n"))
        shared.failsFetch = false
        #expect(await world.settle())

        #expect(!macA.files().values.contains("private\n"))
        #expect(macP.read("Plan.md") == "private\n")
        #expect(isTrashed || macA.files().values.contains("# Plan\nmine\n"))
    }

    @Test
    func leavingASharedNoteKeepsTheNoteGivenItsName() async throws {
        try await share(["Plan.md": "# Plan\n"], permission: .readWrite)
        let macP = try world.mac("Mac P")
        try macP.write("private\n", "Draft.md")
        #expect(await world.settle())
        macP.sharedTransport?.failsFetch = true
        let plan = macP.folder().appendingPathComponent("Plan.md")
        try FileManager.default.removeItem(at: plan)
        try macP.move("Draft.md", to: "Plan.md")
        await macP.sync()

        _ = macP.sync.leaveSharedNote(at: plan)

        #expect(macP.read("Plan.md") == "private\n")
    }

    /// Named like an editor's backup of the shared one, but a note of the person's that iCloud has.
    @Test(arguments: ["Draft.txt", "Plan.markdown"], [false, true])
    func aNoteWithAnotherExtensionGivenASharedOnesNameStaysOutOfItsShare(name: String, closed: Bool) async throws {
        try await share(["Plan.md": "# Plan\n"], permission: .readWrite)
        let (macP, macA) = try (world.mac("Mac P"), world.mac("Mac A"))
        try macP.write("draft\n", name)
        #expect(await world.settle())
        if closed {
            macP.sync.stop()
        }
        let plan = macP.folder().appendingPathComponent("Plan.md")
        try FileManager.default.removeItem(at: plan)
        try macP.move(name, to: "Plan.md")
        try CoordinatedFiles.write(Data("draft\nprivate\n".utf8), to: plan)
        if closed {
            await macP.restart()
        }
        #expect(await world.settle())

        #expect(!macA.files().values.contains { $0.contains("private") })
        #expect(macP.files().values.contains("draft\nprivate\n"))
    }

    /// `copied`: the person keeps a copy of the note, created when it was, which stays where it is.
    @Test(arguments: [false, true])
    func anEditOfASharedNoteGoesOutBesideACopyOfIt(copied: Bool) async throws {
        try await share(["Plan.md": "# Plan\n"], permission: .readWrite)
        let (macP, macA) = try (world.mac("Mac P"), world.mac("Mac A"))
        let (plan, copy) = (macP.folder().appendingPathComponent("Plan.md"), macP.folder().appendingPathComponent("Plan copy.md"))
        if copied {
            try FileManager.default.copyItem(at: plan, to: copy)
        }
        #expect(await world.settle())
        try CoordinatedFiles.write(Data("# Plan\nedit\n".utf8), to: plan)
        #expect(await world.settle())

        #expect(macA.read("Plan.md") == "# Plan\nedit\n")
        #expect(macP.files().keys.filter { $0.hasPrefix("Plan") }.count == (copied ? 2 : 1))
    }

    /// The person's copy saved since, and given the name of the shared note, gone since, before a compare.
    @Test(arguments: [false, true])
    func anEditedCopyGivenATrashedSharedOnesNameDoesntJoinTheShare(fetches: Bool) async throws {
        let root = try await share(["Plan.md": "# Plan\n"], permission: .readWrite)
        let (macP, macA) = try (world.mac("Mac P"), world.mac("Mac A"))
        let (plan, copy) = (macP.folder().appendingPathComponent("Plan.md"), macP.folder().appendingPathComponent("Plan copy.md"))
        try FileManager.default.copyItem(at: plan, to: copy)
        #expect(await world.settle())
        let shared = try #require(macP.sharedTransport)
        if fetches {
            try macA.write("theirs\n# Plan\n", "Plan.md")
            await macA.sync()
        } else {
            (shared.failsFetch, shared.failsSaves) = (true, "Offline")
            try macP.write("# Plan\nmine\n", "Plan.md")
            await macP.sync()
        }
        try CoordinatedFiles.write(Data("private\n".utf8), to: copy)
        try FileManager.default.removeItem(at: plan)
        try FileManager.default.moveItem(at: copy, to: plan)
        if fetches {
            await macP.sync.syncNow()
        } else {
            (shared.failsFetch, shared.failsSaves) = (false, nil)
            shared.enqueue([.save(SyncRecordID(zone: .shared(owner: owner.ownerName, workspace: .notes), name: root.name))])
            await shared.sendChanges()
        }
        #expect(!contentsShared().contains { $0.contains("private") })
        #expect(await world.settle())

        #expect(!macA.files().values.contains { $0.contains("private") })
        #expect(macP.files().values.contains("private\n"))
    }

    /// A copy was created when its original was.
    @Test
    func theOwnersEditDoesntTakeInACopyGivenASharedOnesName() async throws {
        try await share(["Plan.md": "# Plan\n"], permission: .readWrite)
        let (macP, macA) = try (world.mac("Mac P"), world.mac("Mac A"))
        let (plan, copy) = (macP.folder().appendingPathComponent("Plan.md"), macP.folder().appendingPathComponent("Plan copy.md"))
        try FileManager.default.copyItem(at: plan, to: copy)
        try macP.write("# Plan\nprivate\n", "Plan copy.md")
        #expect(await world.settle())

        try macA.write("theirs\n# Plan\n", "Plan.md")
        await macA.sync()
        try FileManager.default.removeItem(at: plan)
        try FileManager.default.moveItem(at: copy, to: plan)
        await macP.sync.syncNow()
        #expect(await world.settle())

        #expect(!macA.files().values.contains { $0.contains("private") })
        #expect(macP.files().values.contains("# Plan\nprivate\n"))
    }

    /// A copy was created when its original, a file of the person's own, was.
    @Test
    func aPictureOfThePersonsOwnBroughtIntoASharedNoteJoinsItsShare() async throws {
        try await share(["Plan.md": "# Plan\n"], permission: .readWrite)
        let (macP, macA) = try (world.mac("Mac P"), world.mac("Mac A"))
        let photo = try macP.write("photo", "Pictures/photo.png")
        #expect(await world.settle())

        let claim = try #require(macP.sync.assetClaim(for: macP.folder().appendingPathComponent("Plan.md")))
        let copied = try AssetImporter.importFile(photo, into: macP.folder(), claim: claim).source
        try macP.write("# Plan\n![](\(copied))\n", "Plan.md")
        #expect(await world.settle())

        #expect(macA.read(copied) == "photo")
        #expect(macP.cloud.fileID(copied) == nil)
        #expect(macP.read("Pictures/photo.png") == "photo")
    }

    /// Before a compare sees either: another of the person's Macs moved the note. A new note at a deleted one's place isn't
    /// here: many editors save that way.
    @Test(arguments: [(false, false), (false, true), (true, true)])
    func aNoteGivenASharedOnesNameStaysAsItMovesToAnotherWorkspace(isTrashed: Bool, isSynced: Bool) async throws {
        try await share(["Plan.md": "# Plan\n"], permission: .readWrite)
        let macP = try world.mac("Mac P")
        let macQ = await world.addMac("Mac Q", account: "participant")
        let work = try macP.registry.create(named: "Work")
        if isSynced {
            try macP.write("private\n", "Draft.md")
        }
        #expect(await world.settle())
        _ = macQ.sync.moveSharedNote(at: macQ.folder().appendingPathComponent("Plan.md"), into: macQ.folder(work.id))
        await macQ.sync()

        if isTrashed {
            try FileManager.default.removeItem(at: macP.folder().appendingPathComponent("Plan.md"))
        } else {
            try macP.move("Plan.md", to: "Party.md")
        }
        if isSynced {
            try macP.move("Draft.md", to: "Plan.md")
        } else {
            try macP.write("private\n", "Plan.md")
        }
        await macP.sync.syncNow()
        #expect(await world.settle())

        #expect(!owner.records.values.contains { $0.content?.data() == Data("private\n".utf8) })
        #expect(macP.read("Plan.md") == "private\n")
        #expect(macP.files(in: work.id).values.contains("# Plan\n"))
    }

    /// A script numbers its pictures anew, with one more in front.
    @Test
    func picturesOfOneShareWrittenAnewUnderEachOthersNamesStayInIt() async throws {
        let pictures = ["fig-1.png": "one", "fig-2.png": "two"]
        try await share(pictures.merging(["Plan.md": "![](fig-1.png) ![](fig-2.png)\n"]) { $1 }, permission: .readWrite)
        let (macP, macA) = try (world.mac("Mac P"), world.mac("Mac A"))
        for path in pictures.keys {
            try FileManager.default.removeItem(at: macP.folder().appendingPathComponent(path))
        }
        try macP.write("new", "fig-1.png")
        try macP.write("one", "fig-2.png")
        #expect(await world.settle())

        #expect(macP.read("fig-1.png") == "new" && macP.read("fig-2.png") == "one")
        #expect(macA.read("fig-1.png") == "new" && macA.read("fig-2.png") == "one")
        expectNoViolations()
    }

    @Test
    func aSharedNotesTextTakenFromOneGoneGoesToItsOwner() async throws {
        try await share(["Plan.md": "# Plan\n"], permission: .readWrite)
        let (macP, macA) = try (world.mac("Mac P"), world.mac("Mac A"))
        try macP.write("draft\n", "Draft.md")
        #expect(await world.settle())

        let folder = macP.folder()
        try CoordinatedFiles.write(Data("draft\n".utf8), to: folder.appendingPathComponent("Plan.md"))
        try FileManager.default.removeItem(at: folder.appendingPathComponent("Draft.md"))
        #expect(await world.settle())

        #expect(macP.claimedPaths(in: .notes) == ["Plan.md"])
        #expect(macA.read("Plan.md") == "draft\n")
        expectNoViolations()
    }

    enum Given: CaseIterable {
        case savedAndRenamed
        case writtenAnew
    }

    /// The person's own note, `Plan.md`, is shared with someone else.
    @Test(arguments: Given.allCases, [false, true])
    func aReceivedNoteGivenTheNameOfOnesOwnSharedOneStaysOutOfItsShare(_ given: Given, closed: Bool) async throws {
        try await share(["Team.md": "team\n"], note: "Team.md", permission: .readWrite)
        let macP = try world.mac("Mac P")
        try macP.write("# Plan\n", "Plan.md")
        #expect(await world.settle())
        let plan = try #require(macP.cloud.fileID("Plan.md"))
        _ = try #require(await macP.share(plan, editor: macP.sync.sharingName))
        #expect(await world.settle())

        try await give("Team.md", to: "Plan.md", given, closed: closed, on: macP)

        #expect(macP.cloud.record(plan)?.content?.data().map { String(bytes: $0, encoding: .utf8)?.contains("team") } != true)
    }

    /// Another of the person's devices edits their own shared note, `Plan.md`, before a compare here.
    @Test
    func aReceivedNoteGivenATrashedSharedOnesNameTakesNoEditOfIt() async throws {
        try await share(["Team.md": "team\n"], note: "Team.md", permission: .readWrite)
        let macP = try world.mac("Mac P")
        let macQ = await world.addMac("Mac Q", account: "participant")
        try macP.write("# Plan\n", "Plan.md")
        #expect(await world.settle())
        let plan = try #require(macP.cloud.fileID("Plan.md"))
        _ = try #require(await macP.share(plan, editor: macP.sync.sharingName))
        #expect(await world.settle())

        try CoordinatedFiles.write(Data("from q\n# Plan\n".utf8), to: macQ.folder().appendingPathComponent("Plan.md"))
        await macQ.sync()
        try FileManager.default.removeItem(at: macP.folder().appendingPathComponent("Plan.md"))
        try macP.move("Team.md", to: "Plan.md")
        await macP.sync.syncNow()
        #expect(await world.settle())
        #expect(macP.cloud.record(plan)?.content?.data() != Data("team\n".utf8))
        expectNoViolations()
    }

    /// The person shares a copy of it with someone else, trashes that, and gives its name to the received one, since edited.
    @Test(arguments: [false, true])
    func aReceivedNoteGivenATrashedCopysNameStaysOutOfThatOnesShare(fetches: Bool) async throws {
        try await share(["Team.md": "team\n"], note: "Team.md", permission: .readWrite)
        let macP = try world.mac("Mac P")
        let macQ = await world.addMac("Mac Q", account: "participant")
        let folder = macP.folder()
        let (team, copy) = (folder.appendingPathComponent("Team.md"), folder.appendingPathComponent("Copy.md"))
        try FileManager.default.copyItem(at: team, to: copy)
        #expect(await world.settle())
        let id = try #require(macP.cloud.fileID("Copy.md"))
        _ = try #require(await macP.share(id, editor: macP.sync.sharingName))
        #expect(await world.settle())

        if fetches {
            try CoordinatedFiles.write(Data("from q\n".utf8), to: macQ.folder().appendingPathComponent("Copy.md"))
            await macQ.sync()
        } else {
            macP.transport.failsFetch = true
            macP.transport.failsSends = true
            try CoordinatedFiles.write(Data("copy\n".utf8), to: copy)
            await macP.sync()
        }
        try CoordinatedFiles.write(Data("secret\n".utf8), to: team)
        try FileManager.default.removeItem(at: copy)
        try macP.move("Team.md", to: "Copy.md")
        if fetches {
            await macP.sync.syncNow()
        } else {
            macP.transport.failsFetch = false
            macP.transport.failsSends = false
            macP.transport.sendBatch()
        }
        #expect(await world.settle())
        #expect(macP.cloud.record(id)?.content?.data() != Data("secret\n".utf8))
        expectNoViolations()
    }

    @Test(arguments: Given.allCases, [false, true])
    func aReceivedNoteOfAnotherExtensionGivenAnothersNameStaysOutOfItsShare(_ given: Given, closed: Bool) async throws {
        let root = try await share(["Plan.md": "# Plan\n"], permission: .readWrite)
        try await share(["Team.markdown": "team\n"], note: "Team.markdown", permission: .readWrite)
        try await give("Team.markdown", to: "Plan.md", given, closed: closed, on: world.mac("Mac P"))
        #expect(owner.record(root)?.content?.data().map { String(bytes: $0, encoding: .utf8)?.contains("team") } != true)
    }

    @Test(arguments: [false, true])
    func aNoteMadeAtAReceivedOnesPlaceStaysPrivateOnceThatTookATrashedOnesName(closed: Bool) async throws {
        let party = try await share(["Party.md": "party\n"], note: "Party.md", permission: .readWrite)
        let macP = try world.mac("Mac P")
        try macP.write("diary\n", "Diary.md")
        #expect(await world.settle())
        let (old, new) = (macP.folder().appendingPathComponent("Party.md"), macP.folder().appendingPathComponent("Diary.md"))
        if closed {
            macP.sync.stop()
        }
        try FileManager.default.removeItem(at: new)
        try CoordinatedFiles.write(Data("party\nmore\n".utf8), to: old)
        try CoordinatedFiles.move(old, to: new)
        try macP.write("private\n", "Party.md")
        if closed {
            await macP.restart()
        }
        #expect(await world.settle())
        #expect(owner.record(party)?.content?.data() != Data("private\n".utf8))
    }

    /// Heard as Markneat makes it, as `give` never is.
    @Test(arguments: [false, true])
    func aReceivedNoteRenamedHereToOnesOwnSharedOnesNameStaysOutOfItsShare(editedAfter: Bool) async throws {
        try await share(["Party.md": "party\n"], note: "Party.md", permission: .readWrite)
        let macP = try world.mac("Mac P")
        try macP.write("mine\n", "Mine.md")
        #expect(await world.settle())
        let mine = try #require(macP.cloud.fileID("Mine.md"))
        _ = try #require(await macP.share(mine, editor: macP.sync.sharingName))
        #expect(await world.settle())
        let (old, new) = (macP.folder().appendingPathComponent("Party.md"), macP.folder().appendingPathComponent("Mine.md"))
        try FileManager.default.removeItem(at: new)
        if !editedAfter {
            try CoordinatedFiles.write(Data("party\nmore\n".utf8), to: old)
        }
        try CoordinatedFiles.move(old, to: new)
        macP.sync.itemMoved(from: old, to: new)
        if editedAfter {
            try CoordinatedFiles.write(Data("party\nmore\n".utf8), to: new)
        }
        #expect(await world.settle())
        #expect(macP.cloud.record(mine)?.content?.data() != Data("party\nmore\n".utf8))
        #expect(macP.files().values.contains("party\nmore\n"))
    }

    private func give(_ note: String, to path: String, _ given: Given, closed: Bool, on mac: SyncTestMac) async throws {
        if closed {
            mac.sync.stop()
        }
        let folder = mac.folder()
        try FileManager.default.removeItem(at: folder.appendingPathComponent(path))
        switch given {
        case .savedAndRenamed:
            try CoordinatedFiles.write(Data("team\nedit\n".utf8), to: folder.appendingPathComponent(note))
            try mac.move(note, to: path)
        case .writtenAnew:
            try FileManager.default.removeItem(at: folder.appendingPathComponent(note))
            try mac.write("team\n", path)
        }
        if closed {
            await mac.restart()
        }
        #expect(await world.settle())
    }
}
