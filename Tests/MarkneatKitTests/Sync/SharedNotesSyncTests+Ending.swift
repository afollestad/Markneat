import Foundation
import Testing

@testable import MarkneatKit

extension SharedNotesSyncTests {
    @Test(arguments: [SyncTestSharedTransport.Loss.zoneDeletion, .recordDeletions, .both])
    func aLostShareGoesToTheTrashWithANotice(_ loss: SyncTestSharedTransport.Loss) async throws {
        let root = try await share(["Trip/Plan.md": "![Map](Media/map.png)\n", "Trip/Media/map.png": "map"], note: "Trip/Plan.md")
        let macP = try world.mac("Mac P")
        try #require(macP.sharedTransport).lossArrives = loss
        // As Finder leaves in a folder it shows.
        try macP.write("", "Media/.DS_Store")
        try owner.stopSharing(#require(owner.record(root)?.shareName))
        world.expectedTrash["Mac P"] = ["Plan.md", "map.png"]

        #expect(await world.settle())

        #expect(macP.claimedPaths().isEmpty)
        #expect(macP.trashed.sorted() == ["Plan.md", "map.png"])
        #expect(!macP.folders().contains("Media"), "Nothing is left to go up as the participant's own")
        #expect(macP.cloud.files(in: .notes).keys.sorted() == ["Welcome.md"])
        #expect(macP.sync.placements.isEmpty)
        #expect(macP.sync.issues == ["“Plan.md” is no longer shared with you, so it was moved to the Trash."])
        expectNoViolations()
    }

    @Test
    func theOwnerDeletingASharedNoteTakesItHere() async throws {
        try await share(["Plan.md": "# Plan\n"])
        let macP = try world.mac("Mac P")
        let macA = try world.mac("Mac A")
        try FileManager.default.removeItem(at: macA.folder().appendingPathComponent("Plan.md"))
        try await SharingScenario.answer(on: macA, stopSharing: true, in: world)
        world.expectedTrash = ["Mac P": ["Plan.md"], "Mac B": ["Plan.md"]]

        #expect(await world.settle())

        #expect(macP.read("Plan.md") == nil)
        #expect(macP.sync.issues.count == 1)
        expectNoViolations()
    }

    @Test
    func aNoteOpenWithUnsavedEditsOutlivesTheLossOfItsShare() async throws {
        let root = try await share()
        let macP = try world.mac("Mac P")
        macP.host.unsaved.insert(macP.folder().appendingPathComponent("Plan.md").standardizedFileURL.path)
        try owner.stopSharing(#require(owner.record(root)?.shareName))

        #expect(await world.settle())

        #expect(macP.claimedPaths().isEmpty)
        #expect(macP.read("Plan.md") == "# Plan\n")
        #expect(macP.sync.issues == ["“Plan.md” is no longer shared with you. Your changes to it stay on this device."])
        expectNoViolations()
    }

    @Test(arguments: [SyncTestSharedTransport.Loss.zoneDeletion, .recordDeletions])
    func aShareEndingWhileWorkspacesDontSyncGoesOnceTheyDo(_ loss: SyncTestSharedTransport.Loss) async throws {
        let root = try await share()
        let macP = try world.mac("Mac P")
        try #require(macP.sharedTransport).lossArrives = loss
        macP.settings.update { $0.syncsWorkspaces = false }
        await macP.sync.optionsChanged()
        try owner.stopSharing(#require(owner.record(root)?.shareName))
        // On a push, as the engine fetches on its own.
        await macP.sharedTransport?.fetchChanges()
        world.expectedTrash["Mac P"] = ["Plan.md"]

        macP.settings.update { $0.syncsWorkspaces = true }
        await macP.sync.optionsChanged()
        #expect(await world.settle())

        #expect(macP.read("Plan.md") == nil)
        #expect(macP.sync.issues.count == 1)
        expectNoViolations()
    }

    @Test
    func aChangeMadeHereOutlivesTheLossOfItsShare() async throws {
        let root = try await share(["Plan.md": "![Map](map.png)\n", "map.png": "map"])
        let macP = try world.mac("Mac P")
        // Made while the share was view only, so it never went.
        try macP.write("![Map](map.png)\n\nMine\n", "Plan.md")
        try owner.stopSharing(#require(owner.record(root)?.shareName))

        #expect(await world.settle())

        let files = macP.cloud.files(in: .notes)
        #expect(files["Plan.md"] == "![Map](map.png)\n\nMine\n", "It's the participant's own now")
        #expect(files["map.png"] == "map", "With the image it shows")
        #expect(macP.sync.issues == ["“Plan.md” is no longer shared with you. Your changes to it stay on this device."])
        expectNoViolations()
    }

    @Test(arguments: [false, true])
    func aShareAWholeFetchMissesStaysDetachedUntilItsNoteComesAgain(_ zoneStaysShared: Bool) async throws {
        let root = try await share(["Plan.md": "![Map](map.png)\n", "map.png": "map"], permission: .readWrite)
        if zoneStaysShared {
            try await share(["Trip.md": "# Trip\n"], note: "Trip.md")
        }
        let macP = try world.mac("Mac P")
        let sharedRoot = SyncRecordID(zone: .shared(owner: owner.ownerName, workspace: .notes), name: root.name)
        try owner.stopSharing(#require(owner.record(root)?.shareName))
        macP.sharedTransport?.resetState()
        #expect(await world.settle())

        #expect(macP.claimedPaths().isSuperset(of: ["Plan.md", "map.png"]))
        #expect(macP.cloud.files(in: .notes).keys.sorted() == ["Welcome.md"], "None goes up as the participant's own")
        #expect(macP.sync.shared?.isDetached(sharedRoot) == true)
        #expect(macP.sync.sharingAvailability(ofNoteAt: "Plan.md", in: .notes)
            == .unavailable("iCloud no longer lists “Plan” as shared with you, so it can't be shared on."))
        #expect(macP.sync.issues.isEmpty)
        #expect(macP.sync.assetClaim(for: macP.folder().appendingPathComponent("Plan.md")) == nil, "Nothing joins it")
        try macP.write("# Mine\n", "Plan.md")
        #expect(await world.settle())
        #expect(owner.files(in: .notes)["Plan.md"] == "![Map](map.png)\n", "A detached note sends nothing")

        let share = try #require(owner.share(root))
        owner.invite("participant", to: share, permission: .readWrite)
        owner.accept(share, by: "participant")
        #expect(await world.settle())

        #expect(macP.sync.shared?.isDetached(sharedRoot) == false)
        #expect(macP.sync.receivedNotes[.notes]?["Plan.md"]?.isDetached == false)
        #expect(owner.files(in: .notes)["Plan.md"] == "# Mine\n")
        expectNoViolations()
    }

    @Test(arguments: [false, true])
    func leavingTrashesTheNoteOnEveryMacOfTheAccount(_ fetchesWholeElsewhere: Bool) async throws {
        let root = try await share(["Plan.md": "![Map](assets/map.png)\n", "assets/map.png": "map"])
        let macP = try world.mac("Mac P")
        let macQ = await world.addMac("Mac Q", account: "participant")
        #expect(await world.settle())
        #expect(macQ.claimedPaths() == ["Plan.md", "assets/map.png"])
        let shareName = try #require(owner.record(root)?.shareName)

        #expect(macP.sync.leaveSharedNote(at: macP.folder().appendingPathComponent("Plan.md")))
        world.expectedTrash = ["Mac P": ["Plan.md", "map.png"], "Mac Q": ["Plan.md", "map.png"]]
        if fetchesWholeElsewhere {
            macQ.sharedTransport?.resetState()
        }
        #expect(await world.settle())

        #expect(owner.shares[shareName]?.participants["participant"]?.state == .left)
        for mac in [macP, macQ] {
            #expect(mac.claimedPaths().isEmpty)
            #expect(mac.trashed.sorted() == ["Plan.md", "map.png"])
            #expect(Set(mac.files().keys) == ["Welcome.md"])
            #expect(!mac.folders().contains("assets"))
            #expect(mac.sync.issues.isEmpty, "Leaving tells no one")
        }
        expectNoViolations()
    }

    @Test
    func aDetachedNoteDeletedHereLeavesItsMediaThePersonsOwn() async throws {
        let root = try await share(["Plan.md": "![Map](map.png)\n", "map.png": "map"])
        let macP = try world.mac("Mac P")
        try owner.stopSharing(#require(owner.record(root)?.shareName))
        macP.sharedTransport?.resetState()
        #expect(await world.settle())
        try FileManager.default.removeItem(at: macP.folder().appendingPathComponent("Plan.md"))
        macP.sync.dirtyWorkspaces = []
        await macP.sync.reconcile(.notes)
        await Task.yield()
        #expect(macP.sync.dirtyWorkspaces.contains(.notes), "Its media's claims went, which the next compare takes up")
        #expect(await world.settle())

        try macP.write("# New\n", "Plan.md")
        #expect(await world.settle())

        #expect(macP.claimedPaths().isEmpty)
        #expect(macP.cloud.files(in: .notes)["map.png"] == "map")
        #expect(macP.cloud.files(in: .notes)["Plan.md"] == "# New\n")
        expectNoViolations()
    }

    @Test(arguments: [false, true])
    func aNoteDetachedHereGoesOnceAnotherMacLosesItsShare(_ workspacesOffMeanwhile: Bool) async throws {
        let root = try await share()
        let macP = try world.mac("Mac P")
        let macQ = await world.addMac("Mac Q", account: "participant")
        #expect(await world.settle())
        try owner.stopSharing(#require(owner.record(root)?.shareName))
        // P fetches whole before Q hears of the loss.
        macP.sharedTransport?.resetState()
        await macP.sync()
        #expect(macP.read("Plan.md") == "# Plan\n")
        world.expectedTrash = ["Mac P": ["Plan.md"], "Mac Q": ["Plan.md"]]
        if workspacesOffMeanwhile {
            macP.settings.update { $0.syncsWorkspaces = false }
            await macP.sync.optionsChanged()
            #expect(await world.settle())
            #expect(macP.read("Plan.md") == "# Plan\n", "Nothing ends while workspaces don't sync")
            macP.settings.update { $0.syncsWorkspaces = true }
            await macP.sync.optionsChanged()
        }

        #expect(await world.settle())

        #expect(macP.read("Plan.md") == nil)
        #expect(macP.sync.issues.isEmpty, "Q told of it")
        #expect(macQ.sync.issues.count == 1)
        expectNoViolations()
    }

    @Test
    func aDetachedNoteLeftIsForgottenOnceItsShareShowsGone() async throws {
        let root = try await share()
        let macP = try world.mac("Mac P")
        try owner.stopSharing(#require(owner.record(root)?.shareName))
        macP.sharedTransport?.resetState()
        #expect(await world.settle())
        #expect(macP.read("Plan.md") == "# Plan\n")

        macP.sync.leaveSharedNote(at: macP.folder().appendingPathComponent("Plan.md"))
        world.expectedTrash["Mac P"] = ["Plan.md"]
        #expect(await world.settle())

        #expect(macP.sync.shared?.store?.state.leaving.isEmpty == true)
        expectNoViolations()
    }

    @Test
    func aLeaveOutlivesARelaunchAndTheOwnersEdits() async throws {
        let root = try await share()
        let macP = try world.mac("Mac P")
        let shareName = try #require(owner.record(root)?.shareName)
        #expect(macP.sync.leaveSharedNote(at: macP.folder().appendingPathComponent("Plan.md")))
        world.expectedTrash["Mac P"] = ["Plan.md"]
        // Fetched before the leave goes out, with the relaunch's first sync.
        let macA = try world.mac("Mac A")
        try macA.write("# Plan 2\n", "Plan.md")
        await macA.sync()
        await macP.restart()

        #expect(await world.settle())

        #expect(owner.shares[shareName]?.participants["participant"]?.state == .left)
        #expect(macP.read("Plan.md") == nil, "The owner's edit didn't bring it back")
        #expect(macP.sync.shared?.store?.state.leaving.isEmpty == true)
        expectNoViolations()
    }

    @Test
    func aNoteLeftAndAcceptedAgainComesBack() async throws {
        let root = try await share()
        let macP = try world.mac("Mac P")
        let shareName = try #require(owner.record(root)?.shareName)
        macP.sync.leaveSharedNote(at: macP.folder().appendingPathComponent("Plan.md"))
        world.expectedTrash["Mac P"] = ["Plan.md"]
        #expect(await world.settle())

        owner.setLink(.readOnly, of: shareName)
        macP.accept(root, of: owner, into: .notes)
        owner.acceptByLink(shareName, by: "participant")
        #expect(await world.settle())

        #expect(macP.read("Plan.md") == "# Plan\n")
        expectNoViolations()
    }

    @Test
    func aNoteAcceptedAgainBeforeItsLeaveWentStays() async throws {
        let root = try await share()
        let macP = try world.mac("Mac P")
        let shareName = try #require(owner.record(root)?.shareName)
        macP.sync.leaveSharedNote(at: macP.folder().appendingPathComponent("Plan.md"))
        world.expectedTrash["Mac P"] = ["Plan.md"]
        macP.accept(root, of: owner, into: .notes)

        #expect(await world.settle())

        #expect(owner.shares[shareName]?.participants["participant"]?.state == .accepted)
        #expect(macP.read("Plan.md") == "# Plan\n")
        expectNoViolations()
    }

    enum OtherMac: CaseIterable {
        case heardOfTheLeave, didNotHear, failedItsNextFetch
    }

    @Test(arguments: OtherMac.allCases)
    func aNoteLeftOnOneMacAndAcceptedAgainOnAnotherStays(_ otherMac: OtherMac) async throws {
        let root = try await share()
        let macP = try world.mac("Mac P")
        let macQ = await world.addMac("Mac Q", account: "participant")
        #expect(await world.settle())
        let shareName = try #require(owner.record(root)?.shareName)
        macP.sync.leaveSharedNote(at: macP.folder().appendingPathComponent("Plan.md"))
        // P sends its leave, then sleeps before any fetch shows the share gone.
        await macP.sync()
        world.expectedTrash = otherMac == .heardOfTheLeave ? ["Mac P": ["Plan.md"], "Mac Q": ["Plan.md"]] : ["Mac P": ["Plan.md"]]
        if otherMac == .heardOfTheLeave {
            await macQ.sync()
        }
        owner.invite("participant", to: shareName)
        macQ.accept(root, of: owner, into: .notes)
        owner.accept(shareName, by: "participant")
        if otherMac != .heardOfTheLeave {
            await macP.sync()
        }
        if otherMac == .failedItsNextFetch {
            macQ.transport.failsFetch = true
            macQ.sharedTransport?.failsFetch = true
            await macQ.sync()
            macQ.transport.failsFetch = false
            macQ.sharedTransport?.failsFetch = false
        }
        await macQ.sync()

        #expect(await world.settle())

        #expect(owner.shares[shareName]?.participants["participant"]?.state == .accepted)
        #expect(macQ.read("Plan.md") == "# Plan\n")
        #expect(macP.read("Plan.md") == "# Plan\n")
        expectNoViolations()
    }

    @Test
    func aNoteAcceptedAgainAfterASyncsOwnFetchOutlivesALeaveThatFetchMissed() async throws {
        let root = try await share()
        let macP = try world.mac("Mac P")
        let macQ = await world.addMac("Mac Q", account: "participant")
        #expect(await world.settle())
        let shareName = try #require(owner.record(root)?.shareName)
        world.expectedTrash = ["Mac P": ["Plan.md"]]
        macQ.transport.afterDelivering = { [owner, macP, macQ] in
            macQ.transport.afterDelivering = nil
            macP.sync.leaveSharedNote(at: macP.folder().appendingPathComponent("Plan.md"))
            await macP.sync()
            owner.invite("participant", to: shareName)
            macQ.accept(root, of: owner, into: .notes)
            owner.accept(shareName, by: "participant")
        }
        await macQ.sync()

        #expect(await world.settle())

        #expect(macQ.read("Plan.md") == "# Plan\n")
        #expect(macP.read("Plan.md") == "# Plan\n")
        expectNoViolations()
    }

    @Test
    func aLeaveAfterAcceptingAHeldNoteAgainTakesIt() async throws {
        let root = try await share()
        let macP = try world.mac("Mac P")
        let macQ = await world.addMac("Mac Q", account: "participant")
        #expect(await world.settle())
        macQ.accept(root, of: owner, into: .notes)
        #expect(await world.settle())
        world.expectedTrash = ["Mac P": ["Plan.md"], "Mac Q": ["Plan.md"]]

        macP.sync.leaveSharedNote(at: macP.folder().appendingPathComponent("Plan.md"))
        #expect(await world.settle())

        #expect(macQ.read("Plan.md") == nil)
        #expect(macQ.sync.issues.isEmpty, "Left, not lost")
        expectNoViolations()
    }

    @Test
    func aFolderOfTheParticipantsOwnOutlivesTheSharedNoteInIt() async throws {
        let root = try await share()
        let macP = try world.mac("Mac P")
        try FileManager.default.createDirectory(at: macP.folder().appendingPathComponent("Projects"), withIntermediateDirectories: true)
        #expect(await world.settle())
        try macP.move("Plan.md", to: "Projects/Plan.md")
        #expect(await world.settle())
        try owner.stopSharing(#require(owner.record(root)?.shareName))
        world.expectedTrash["Mac P"] = ["Plan.md"]

        #expect(await world.settle())

        #expect(macP.folders().contains("Projects"))
        expectNoViolations()
    }

    @Test
    func aFolderTheOwnerRenamesLeavesNothingBehindHere() async throws {
        try await share(["Plan.md": "![Map](assets/map.png)\n", "assets/map.png": "map"])
        let macP = try world.mac("Mac P")
        let macA = try world.mac("Mac A")
        try macA.move("assets", to: "media")
        try macA.write("![Map](media/map.png)\n", "Plan.md")

        #expect(await world.settle())

        #expect(macP.claimedPaths() == ["Plan.md", "media/map.png"])
        #expect(!macP.folders().contains("assets"))
        #expect(macP.cloud.records.values.allSatisfy { $0.type != .folder }, "No folder went up as the participant's own")
        expectNoViolations()
    }

    @Test
    func aMediumMovingToANotePlacedInAnotherWorkspaceMovesThere() async throws {
        let macP = await world.addMac("Mac P", account: "participant")
        let work = try macP.registry.create(named: "Work")
        try await share(["Plan.md": "![Map](map.png)\n", "map.png": "map", "Trip.md": "![Map](map.png)\n"])
        let trip = try await share(["Trip.md": "![Map](map.png)\n"], note: "Trip.md") { macP, root in
            macP.accept(root, of: self.owner, into: work.id)
        }
        #expect(macP.claimedPaths(in: work.id) == ["Trip.md"])
        let macA = try world.mac("Mac A")
        let map = try #require(owner.fileID("map.png"))
        // The image joins Trip's share in one batch and Plan goes in the next, which fails: Mac P sees both shares meanwhile.
        macA.transport.whileSending = { [owner] in
            if owner.record(map)?.parent == trip.name {
                macA.transport.failsSends = true
                macA.transport.whileSending = nil
            }
        }
        try FileManager.default.removeItem(at: macA.folder().appendingPathComponent("Plan.md"))
        try await SharingScenario.answer(on: macA, stopSharing: true, in: world)
        await macA.sync()
        await macP.sync()
        #expect(macP.claimedPaths(in: work.id) == ["Trip.md", "map.png"])
        macA.transport.failsSends = false
        world.expectedTrash["Mac P"] = ["Plan.md", "map.png"]
        world.expectedTrash["Mac B"] = ["Plan.md"]

        #expect(await world.settle())

        #expect(macP.claimedPaths().isEmpty)
        #expect(macP.claimedPaths(in: work.id) == ["Trip.md", "map.png"])
        #expect(macP.read("map.png", in: work.id) == "map")
        #expect(macP.read("map.png") == nil, "The copy in Notes went to the Trash, not to the participant's own")
        expectNoViolations()
    }

    @Test
    func aRecordFromANewerMarkneatInAZoneNoLongerSharedIsForgotten() async throws {
        await world.addMac("Mac A", account: "owner")
        let macP = await world.addMac("Mac P", account: "participant")
        try world.mac("Mac A").write("# Plan\n", "Plan.md")
        #expect(await world.settle())
        let root = try #require(owner.fileID("Plan.md"))
        let share = try #require(owner.share(root))
        owner.restamp(root) { $0.schemaVersion = SyncBaseStore.version + 1 }
        owner.invite("participant", to: share)
        owner.accept(share, by: "participant")
        await macP.sync()
        #expect(macP.sync.shared?.newer.isEmpty == false)

        owner.stopSharing(share)
        macP.sharedTransport?.resetState()
        await macP.sync()

        #expect(macP.sync.shared?.newer.isEmpty == true)
    }

}
