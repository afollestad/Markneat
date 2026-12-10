import Foundation
import Testing

@testable import MarkneatKit

extension SharedNotesSyncTests {
    @Test
    func anEditHereReachesTheOwnerUnderThisAccountsName() async throws {
        let root = try await share(["Plan.md": "![Map](map.png)\n", "map.png": "map"], permission: .readWrite)
        let macP = try world.mac("Mac P")
        try macP.write("![Map](map.png) and more\n", "Plan.md")
        try macP.write("new map", "map.png")

        #expect(await world.settle())

        let macA = try world.mac("Mac A")
        #expect(macA.read("Plan.md") == "![Map](map.png) and more\n")
        #expect(macA.read("map.png") == "new map")
        let file = owner.record(root).flatMap { SyncPayloads.decode(SyncPayloads.File.self, from: $0.payload) }
        #expect(file?.editedOn == "Participant Appleseed")
        #expect(owner.record(root)?.shareName != nil)
        #expect(macP.claimedPaths() == ["Plan.md", "map.png"])
        expectNoViolations()
    }

    @Test
    func editsMadeAtOnceMergeByLines() async throws {
        try await share(["Plan.md": "One\nTwo\nThree\n"], permission: .readWrite)
        let macP = try world.mac("Mac P")
        try world.mac("Mac A").write("One A\nTwo\nThree\n", "Plan.md")
        try macP.write("One\nTwo\nThree P\n", "Plan.md")

        #expect(await world.settle())

        #expect(try world.mac("Mac A").read("Plan.md") == "One A\nTwo\nThree P\n")
        #expect(macP.read("Plan.md") == "One A\nTwo\nThree P\n")
        #expect(macP.files().count == 2, "No conflict copy")
        expectNoViolations()
    }

    @Test
    func aSaveTheOwnerBeatMergesAndGoesAgain() async throws {
        try await share(["Plan.md": "One\nTwo\nThree\n"], permission: .readWrite)
        let macP = try world.mac("Mac P")
        let macA = try world.mac("Mac A")
        try macP.write("One\nTwo\nThree P\n", "Plan.md")
        await macP.sync.reconcile(.notes)
        try macA.write("One A\nTwo\nThree\n", "Plan.md")
        await macA.sync()

        // Sent before fetching the owner's version, which the server holds.
        await macP.sync.shared?.send(retryingFailures: false)

        #expect(macP.read("Plan.md") == "One A\nTwo\nThree P\n")
        #expect(await world.settle())
        #expect(macA.read("Plan.md") == "One A\nTwo\nThree P\n")
        expectNoViolations()
    }

    @Test
    func overlappingEditsKeepTheOwnersAndACopyHere() async throws {
        try await share(["Plan.md": "One\n"], permission: .readWrite)
        let macP = try world.mac("Mac P")
        try world.mac("Mac A").write("One A\n", "Plan.md")
        try macP.write("One P\n", "Plan.md")

        #expect(await world.settle())

        #expect(macP.read("Plan.md") == "One A\n")
        #expect(macP.read("Plan (Conflict from Mac P).md") == "One P\n")
        #expect(macP.cloud.fileID("Plan (Conflict from Mac P).md") != nil, "The copy is this account's own")
        expectNoViolations()
    }

    @Test
    func aRenameHereRenamesTheNoteForEveryone() async throws {
        let root = try await share(["Trip/Plan.md": "# Plan\n"], note: "Trip/Plan.md", permission: .readWrite)
        let macP = try world.mac("Mac P")
        try macP.move("Plan.md", to: "Roadmap.md")

        #expect(await world.settle())

        #expect(owner.fileID("Trip/Roadmap.md") == root)
        #expect(try world.mac("Mac A").read("Trip/Roadmap.md") == "# Plan\n")
        #expect(macP.claimedPaths() == ["Roadmap.md"])
        expectNoViolations()
    }

    @Test
    func aRenameHereGoesOutOverTheOwnersEditArrivingFirst() async throws {
        let root = try await share(permission: .readWrite)
        let macP = try world.mac("Mac P")
        try macP.move("Plan.md", to: "Roadmap.md")
        await macP.sync.reconcile(.notes)
        try world.mac("Mac A").write("# Plan 2\n", "Plan.md")
        try await world.mac("Mac A").sync()

        #expect(await world.settle())

        #expect(owner.fileID("Roadmap.md") == root)
        #expect(macP.read("Roadmap.md") == "# Plan 2\n")
        expectNoViolations()
    }

    @Test
    func aMoveHereStaysHere() async throws {
        let root = try await share(permission: .readWrite)
        let macP = try world.mac("Mac P")
        try FileManager.default.createDirectory(at: macP.folder().appendingPathComponent("Later"), withIntermediateDirectories: true)
        try macP.move("Plan.md", to: "Later/Plan.md")
        try world.mac("Mac A").write("# Plan 2\n", "Plan.md")

        #expect(await world.settle())

        #expect(owner.fileID("Plan.md") == root)
        #expect(macP.read("Later/Plan.md") == "# Plan 2\n")
        #expect(macP.claimedPaths() == ["Later/Plan.md"])
    }

    @Test
    func aFilePlacedBesideOneHereKeepsItsNameForItsOwner() async throws {
        try await share(["Plan.md": "# Plan\n"], permission: .readWrite)
        let macP = try world.mac("Mac P")
        try macP.write("mine", "map.png")
        #expect(await world.settle())
        let macA = try world.mac("Mac A")
        try macA.write("map", "map.png")
        try macA.write("![Map](map.png)\n", "Plan.md")

        #expect(await world.settle())

        #expect(macP.read("map 2.png") == "map")
        #expect(macA.read("map.png") == "map")
        #expect(macA.read("map 2.png") == nil)
        expectNoViolations()
    }

    @Test
    func anEditTheShareRefusesGoesBesideTheOwnersVersion() async throws {
        let root = try await share()
        let macP = try world.mac("Mac P")
        try macP.write("# Mine\n", "Plan.md")
        await macP.sync()
        #expect(macP.read("Plan.md") == "# Plan\n", "Within the sync that sent it")

        #expect(await world.settle())

        #expect(macP.read("Plan.md") == "# Plan\n")
        #expect(macP.read("Plan (Your Changes).md") == "# Mine\n")
        #expect(macP.cloud.fileID("Plan (Your Changes).md") != nil)
        #expect(owner.record(root)?.content?.data() == Data("# Plan\n".utf8))
        #expect(macP.sharedTransport?.refused.count == 1, "Refused once")
        expectNoViolations()
    }

    @Test
    func aRefusedEditIsntSentAgainWhileTheOwnersVersionCantBeFetched() async throws {
        try await share()
        let macP = try world.mac("Mac P")
        let transport = try #require(macP.sharedTransport)
        try macP.write("# Mine\n", "Plan.md")
        transport.failsFetch = true
        await macP.sync()
        await macP.sync()
        #expect(transport.refused.count == 1)

        transport.failsFetch = false
        #expect(await world.settle())
        #expect(macP.read("Plan (Your Changes).md") == "# Mine\n")
        expectNoViolations()
    }

    @Test
    func aRefusedEditWaitsForUnsavedEditsToKeepThemToo() async throws {
        let root = try await share(permission: .readWrite)
        let macP = try world.mac("Mac P")
        let share = try #require(owner.record(root)?.shareName)
        owner.setPermission(.readOnly, of: "participant", in: share)
        let note = try macP.write("# Mine\n", "Plan.md").standardizedFileURL.path
        macP.host.unsaved.insert(note)

        #expect(await world.settle())
        #expect(macP.read("Plan.md") == "# Mine\n")

        try macP.write("# Mine, saved\n", "Plan.md")
        macP.host.unsaved = []
        #expect(await world.settle())

        #expect(macP.read("Plan.md") == "# Plan\n")
        #expect(macP.read("Plan (Your Changes).md") == "# Mine, saved\n")
        expectNoViolations()
    }

    @Test
    func aFailedSaveGoesAgainOnlyWithSyncNowOrAnotherEdit() async throws {
        try await share(permission: .readWrite)
        let macP = try world.mac("Mac P")
        let transport = try #require(macP.sharedTransport)
        transport.failsSaves = "Full"
        try macP.write("# Mine\n", "Plan.md")
        await macP.sync()
        #expect(macP.sync.status == .failed("Full"))
        let saves = transport.saves

        transport.failsSaves = nil
        await macP.sync()
        #expect(transport.saves == saves)

        await macP.sync.syncNow(retryingFailures: true)
        #expect(owner.files(in: .notes)["Plan.md"] == "# Mine\n")
    }

    @Test
    func aRenameTheShareRefusesIsUndone() async throws {
        try await share()
        let macP = try world.mac("Mac P")
        try macP.move("Plan.md", to: "Roadmap.md")

        #expect(await world.settle())

        #expect(macP.read("Plan.md") == "# Plan\n")
        #expect(macP.read("Roadmap.md") == nil)
        #expect(macP.sharedTransport?.refused.count == 1)
        expectNoViolations()
    }

    @Test
    func aRenameHereSurvivesTheOwnerMovingTheNote() async throws {
        let root = try await share(["Trip/Plan.md": "# Plan\n"], note: "Trip/Plan.md", permission: .readWrite)
        let macP = try world.mac("Mac P")
        try macP.move("Plan.md", to: "Roadmap.md")
        await macP.sync.reconcile(.notes)
        let macA = try world.mac("Mac A")
        try FileManager.default.createDirectory(at: macA.folder().appendingPathComponent("Archive"), withIntermediateDirectories: true)
        try macA.move("Trip/Plan.md", to: "Archive/Plan.md")
        await macA.sync()

        #expect(await world.settle())

        #expect(owner.fileID("Archive/Roadmap.md") == root)
        #expect(macP.read("Roadmap.md") == "# Plan\n")
        expectNoViolations()
    }

    @Test
    func aRenameHereOntoAnotherOfTheOwnersFilesGoesBesideIt() async throws {
        try await share(["Trip/Plan.md": "# Plan\n"], note: "Trip/Plan.md", permission: .readWrite)
        // A greater ID than the note's, which two of the owner's Macs moving files onto one path would move aside.
        let ideas = SyncPayloads.File(path: "Trip/Ideas.md", digest: SyncDigest.of(Data("Ideas\n".utf8)), size: 6)
        owner.plant(SyncRecord(
            id: SyncRecordID(zone: .workspace(.notes), name: "file-~"), type: .file, payload: SyncPayloads.encode(ideas),
            content: .inline(Data("Ideas\n".utf8))
        ))
        #expect(await world.settle())
        let macP = try world.mac("Mac P")
        try macP.move("Plan.md", to: "Ideas.md")

        #expect(await world.settle())

        let macA = try world.mac("Mac A")
        #expect(macA.read("Trip/Ideas.md") == "Ideas\n")
        #expect(macA.read("Trip/Ideas 2.md") == "# Plan\n")
        #expect(macP.read("Ideas 2.md") == "# Plan\n")
        expectNoViolations()
    }

    @Test
    func aConflictWhoseServerVersionCantApplyHereWaits() async throws {
        try await share(["Trip/Plan.md": "![Map](map.png)\n", "Trip/map.png": "map"], note: "Trip/Plan.md", permission: .readWrite)
        let macA = try world.mac("Mac A")
        try macA.move("Trip/map.png", to: "map.png")
        #expect(await world.settle())
        let macP = try world.mac("Mac P")
        try macP.write("new map", "map.png")

        #expect(await world.settle())

        #expect(macA.read("map.png") == "map")
        #expect(macP.read("map.png") == "new map")
    }

    @Test
    func aRefusedEditTakesTheOwnersRenameToo() async throws {
        try await share()
        let macP = try world.mac("Mac P")
        try macP.write("# Mine\n", "Plan.md")
        await macP.sync.reconcile(.notes)
        let macA = try world.mac("Mac A")
        try macA.move("Plan.md", to: "Roadmap.md")
        await macA.sync()
        await macP.sync.shared?.send(retryingFailures: false)

        #expect(await world.settle())

        #expect(macP.read("Roadmap.md") == "# Plan\n")
        #expect(macP.read("Roadmap (Your Changes).md") == "# Mine\n")
        expectNoViolations()
    }

    @Test
    func aRenameBackAfterTheSameRenameArrivedGoesOut() async throws {
        let root = try await share(permission: .readWrite)
        let macP = try world.mac("Mac P")
        try macP.move("Plan.md", to: "Roadmap.md")
        await macP.sync.reconcile(.notes)
        let macA = try world.mac("Mac A")
        try macA.move("Plan.md", to: "Roadmap.md")
        await macA.sync()
        #expect(await world.settle())

        try macP.move("Roadmap.md", to: "Plan.md")
        #expect(await world.settle())

        #expect(owner.fileID("Plan.md") == root)
        expectNoViolations()
    }

    @Test
    func aFailedSaveStaysForTheEnginesRetry() async throws {
        try await share(permission: .readWrite)
        let macP = try world.mac("Mac P")
        let transport = try #require(macP.sharedTransport)
        transport.failsSaves = "Offline"
        try macP.write("# Mine\n", "Plan.md")
        await macP.sync()
        let note = try #require(macP.sync.shared?.store?.entries(in: .shared(owner: owner.ownerName, workspace: .notes)).keys.first)

        #expect(macP.sync.shared?.record(for: note) != nil)
    }

    /// `offlineAgain`: the next save fails too, by a Sync Now while still offline.
    @Test(arguments: [false, true])
    func aSaveWhoseReplyWasLostComesBackUnderNewerTyping(_ offlineAgain: Bool) async throws {
        try await share(permission: .readWrite)
        let macP = try world.mac("Mac P")
        let transport = try #require(macP.sharedTransport)
        transport.losesReplies = true
        try macP.write("# Mine\n", "Plan.md")
        await macP.sync()
        transport.losesReplies = false
        try macP.write("# Mine, more\n", "Plan.md")
        if offlineAgain {
            (transport.failsFetch, transport.failsSaves) = (true, "Offline")
            await macP.sync.syncNow(retryingFailures: true)
            (transport.failsFetch, transport.failsSaves) = (false, nil)
        }

        #expect(await world.settle())

        #expect(macP.read("Plan.md") == "# Mine, more\n")
        #expect(try world.mac("Mac A").read("Plan.md") == "# Mine, more\n")
        #expect(macP.files().keys.sorted() == ["Plan.md", "Welcome.md"])
    }

    @Test
    func aSaveWhoseReplyWasLostComesBackRenamedByTheOwner() async throws {
        try await share(permission: .readWrite)
        let (macA, macP) = (try world.mac("Mac A"), try world.mac("Mac P"))
        let transport = try #require(macP.sharedTransport)
        transport.losesReplies = true
        try macP.write("# Mine\n", "Plan.md")
        await macP.sync()
        transport.losesReplies = false
        await macA.sync()
        try macA.move("Plan.md", to: "Trip.md")
        await macA.sync()
        try macP.write("# Mine, more\n", "Plan.md")

        #expect(await world.settle())

        #expect(macP.files().keys.sorted() == ["Trip.md", "Welcome.md"])
        #expect(macA.read("Trip.md") == "# Mine, more\n")
    }

    @Test(arguments: ["Final.md", "Plan.md"])
    func aRenameWhoseReplyWasLostComesBackUnderANewerName(_ newer: String) async throws {
        try await share(permission: .readWrite)
        let macP = try world.mac("Mac P")
        let transport = try #require(macP.sharedTransport)
        transport.losesReplies = true
        try macP.move("Plan.md", to: "Notes.md")
        await macP.sync()
        transport.losesReplies = false
        try macP.move("Notes.md", to: newer)

        #expect(await world.settle())

        #expect(macP.files().keys.sorted() == [newer, "Welcome.md"])
        #expect(try world.mac("Mac A").read(newer) == "# Plan\n")
    }

    @Test(arguments: [false, true])
    func anEditBackToAFailedSavesTextApplies(_ byOwner: Bool) async throws {
        try await share(permission: .readWrite)
        let (macA, macP) = (try world.mac("Mac A"), try world.mac("Mac P"))
        let transport = try #require(macP.sharedTransport)
        transport.failsSaves = "Offline"
        try macP.write("# Plan\none\n", "Plan.md")
        await macP.sync()
        transport.failsSaves = nil
        try macP.write("# Plan\none\ntwo\n", "Plan.md")
        #expect(await world.settle())

        try (byOwner ? macA : macP).write("# Plan\none\n", "Plan.md")
        #expect(await world.settle())

        #expect(macP.read("Plan.md") == "# Plan\none\n")
        #expect(macA.read("Plan.md") == "# Plan\none\n")
    }

    @Test
    func aFailedSaveGoesOnceAVersionFromTheOwnerApplies() async throws {
        try await share(permission: .readWrite)
        let macP = try world.mac("Mac P")
        let transport = try #require(macP.sharedTransport)
        transport.failsSaves = "Full"
        try macP.write("# Mine\n", "Plan.md")
        await macP.sync()
        transport.failsSaves = nil
        try world.mac("Mac A").move("Plan.md", to: "Trip.md")

        #expect(await world.settle())

        #expect(try world.mac("Mac A").read("Trip.md") == "# Mine\n")
    }

    @Test(arguments: [false, true])
    func anImageTheOwnerAddsOrMovesGoesBesideTheNoteMovedHere(_ adds: Bool) async throws {
        try await share(["Plan.md": "![Map](map.png)\n", "map.png": "map"], permission: .readWrite)
        let macP = try world.mac("Mac P")
        try FileManager.default.createDirectory(at: macP.folder().appendingPathComponent("Later"), withIntermediateDirectories: true)
        try macP.move("Plan.md", to: "Later/Plan.md")
        try macP.move("map.png", to: "Later/map.png")
        #expect(await world.settle())
        let macA = try world.mac("Mac A")
        if adds {
            try macA.write("chart", "chart.png")
            try macA.write("![Map](map.png) ![Chart](chart.png)\n", "Plan.md")
        } else {
            try FileManager.default.createDirectory(at: macA.folder().appendingPathComponent("Media"), withIntermediateDirectories: true)
            try macA.move("map.png", to: "Media/map.png")
            try macA.write("![Map](Media/map.png)\n", "Plan.md")
        }

        #expect(await world.settle())

        #expect(Set(macP.claimedPaths()) == (adds ? ["Later/Plan.md", "Later/map.png", "Later/chart.png"] : ["Later/Plan.md", "Later/Media/map.png"]))
        expectNoViolations()
    }

    @Test(arguments: [false, true])
    func aMoveHereStaysAsTheOwnerRenamesOrMovesTheNote(_ renames: Bool) async throws {
        try await share(["Trip/Plan.md": "# Plan\n"], note: "Trip/Plan.md", permission: .readWrite)
        let macP = try world.mac("Mac P")
        try FileManager.default.createDirectory(at: macP.folder().appendingPathComponent("Later"), withIntermediateDirectories: true)
        try macP.move("Plan.md", to: "Later/Plan.md")
        #expect(await world.settle())
        let macA = try world.mac("Mac A")
        try FileManager.default.createDirectory(at: macA.folder().appendingPathComponent("Archive"), withIntermediateDirectories: true)
        try macA.move("Trip/Plan.md", to: renames ? "Trip/Roadmap.md" : "Archive/Plan.md")

        #expect(await world.settle())

        #expect(macP.claimedPaths() == [renames ? "Later/Roadmap.md" : "Later/Plan.md"])
        expectNoViolations()
    }

    @Test
    func aMediumTheOwnerMovesInItsNotesFolderMovesHere() async throws {
        try await share(["Plan.md": "![Map](map.png)\n", "map.png": "map"], permission: .readWrite)
        let macA = try world.mac("Mac A")
        try FileManager.default.createDirectory(at: macA.folder().appendingPathComponent("Media"), withIntermediateDirectories: true)
        try macA.move("map.png", to: "Media/map.png")
        try macA.write("![Map](Media/map.png)\n", "Plan.md")

        #expect(await world.settle())

        #expect(try world.mac("Mac P").claimedPaths() == ["Plan.md", "Media/map.png"])
        expectNoViolations()
    }
}
