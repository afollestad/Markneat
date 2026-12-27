import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// Sharing a note from the share sheet, as its owner's Mac does it.
extension WorkspaceSyncTests {
    /// Shares `note` as `CloudKitShareService.prepareShare` does.
    func shareLikeTheService(_ note: ShareableNote) throws -> String {
        if let live = cloud.record(note.root)?.shareName, cloud.shareID(live) != nil {
            return live
        }
        let server = cloud.record(note.root).flatMap { SyncPayloads.decode(SyncPayloads.File.self, from: $0.payload) }
        guard note.share == nil, server?.digest == note.digest else {
            throw CloudKitShareError.notSynced
        }
        return try #require(cloud.share(note.root, as: note.newShare))
    }

    @Test
    func aNoteSharedFirstSendsTheCopiesOfImagesItsShareCantHold() async throws {
        try macA.write("![Map](../map.png)\n", "Trips/Plan.md")
        try macA.write("map", "map.png")
        await syncBoth()

        var shared: [ShareableNote] = []
        _ = try await macA.sync.shareNote(at: "Trips/Plan.md", in: .notes, unsavedNotes: [], rewrites: nil) { note in
            shared.append(note)
            #expect(cloud.files(in: .notes)["Trips/assets/map.png"] == "map")
            return try shareLikeTheService(note)
        }

        #expect(shared.count == 1)
        #expect(cloud.files(in: .notes)["Trips/Plan.md"] == "![Map](assets/map.png)\n")
        #expect(cloud.files(in: .notes)["map.png"] == "map")
    }

    @Test
    func aNoteIsSharedThoughTheNotesLockMeanwhile() async throws {
        let key = NoteKey.unstretched(salt: 1)
        let url = macA.folder().appendingPathComponent("Plan.md")
        try LockedNoteEnvelope.seal(Data("# Plan\n".utf8), with: key).write(to: url)
        let keys = NoteKeyring([key])
        let plan = try #require(await macA.sync.noteToShare(at: "Plan.md", in: .notes))
        let sharing = Task { @MainActor in
            try await macA.sync.shareNote(plan, unsavedNotes: [], rewrites: RewriteExpectations(keys: keys)) { note in
                try shareLikeTheService(note)
            }
        }
        await Task.yield()
        keys.removeAll()
        _ = try await sharing.value
    }

    @Test
    func anotherMacsChangeArrivesBeforeTheNoteIsShared() async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        try macB.write("# Plan\n\nFrom B\n", "Plan.md")
        await macB.sync()

        var tries = 0
        _ = try await macA.sync.shareNote(at: "Plan.md", in: .notes, unsavedNotes: [], rewrites: nil) { note in
            tries += 1
            return try shareLikeTheService(note)
        }

        #expect(tries == 1)
        #expect(try String(contentsOf: macA.folder().appendingPathComponent("Plan.md"), encoding: .utf8) == "# Plan\n\nFrom B\n")
    }

    @Test
    func anotherMacsEditToALinkArrivesBeforeTheLinkIsRewritten() async throws {
        try macA.write("![Map](../map.png)\n", "Trips/Plan.md")
        try macA.write("map", "map.png")
        await syncBoth()
        try macB.write("![The map](../map.png)\n", "Trips/Plan.md")
        await macB.sync()

        _ = try await macA.sync.shareNote(at: "Trips/Plan.md", in: .notes, unsavedNotes: [], rewrites: nil) { note in
            try shareLikeTheService(note)
        }

        #expect(cloud.files(in: .notes).keys.sorted() == ["Trips/Plan.md", "Trips/assets/map.png", "Welcome.md", "map.png"])
        #expect(cloud.files(in: .notes)["Trips/Plan.md"] == "![The map](assets/map.png)\n")
    }

    @Test
    func aNoteRefusedAsNotSyncedIsSyncedAndTriedOnceMore() async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()

        var tries = 0
        let root = try await macA.sync.shareNote(at: "Plan.md", in: .notes, unsavedNotes: [], rewrites: nil) { note in
            tries += 1
            if tries == 1 {
                throw CloudKitShareError.notSynced
            }
            return note.root
        }
        #expect(tries == 2)
        #expect(root == cloud.fileID("Plan.md"))

        tries = 0
        await #expect(throws: CloudKitShareError.notSynced) {
            try await macA.sync.shareNote(at: "Plan.md", in: .notes, unsavedNotes: [], rewrites: nil) { _ in
                tries += 1
                throw CloudKitShareError.notSynced
            }
        }
        #expect(tries == 2)
    }

    @Test
    func anotherMacsChangeMeantimeIsFetchedBeforeTheNextTry() async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()

        var tries = 0
        _ = try await macA.sync.shareNote(at: "Plan.md", in: .notes, unsavedNotes: [], rewrites: nil) { note in
            tries += 1
            if tries == 1 {
                try macB.write("# Plan\n\nFrom B\n", "Plan.md")
                await macB.sync()
            }
            return try shareLikeTheService(note)
        }

        #expect(tries == 2)
    }

    @Test
    func aShareTriedAgainAfterItFailedMakesNoMoreCopies() async throws {
        try macA.write("![P](p.png)\n", "Trips/Plan.md")
        try macA.write("p", "Trips/p.png")
        try macA.write("# Draft\n", "Draft.md")
        await syncBoth()
        let draft = macA.folder().appendingPathComponent("Draft.md")

        await #expect(throws: URLError.self) {
            try await macA.sync.shareNote(at: "Trips/Plan.md", in: .notes, unsavedNotes: [draft], rewrites: nil) { _ in
                throw URLError(.notConnectedToInternet)
            }
        }
        _ = try await macA.sync.shareNote(at: "Trips/Plan.md", in: .notes, unsavedNotes: [draft], rewrites: nil) { note in
            try shareLikeTheService(note)
        }

        #expect(cloud.files(in: .notes)["Trips/Plan.md"] == "![P](assets/p.png)\n")
        #expect(cloud.files(in: .notes).keys.filter { $0.hasPrefix("Trips/assets/") } == ["Trips/assets/p.png"])
        #expect(macA.sync.sharingCopies.isEmpty)
    }

    @Test
    func aSharedNoteIsHandedItsShareAsItIs() async throws {
        try macA.write("![Map](../map.png)\n", "Trips/Plan.md")
        try macA.write("map", "map.png")
        await syncBoth()
        let (_, share) = try await share("Trips/Plan.md")

        let found = try await macA.sync.shareNote(at: "Trips/Plan.md", in: .notes, unsavedNotes: [], rewrites: nil) { note in
            note.share?.name
        }

        #expect(found == share)
        #expect(cloud.files(in: .notes)["Trips/Plan.md"] == "![Map](../map.png)\n")
        #expect(cloud.files(in: .notes)["Trips/assets/map.png"] == nil)
    }

    @Test
    func aWorkspaceOnlyWhileSyncingCanShareItsNotes() async throws {
        await syncBoth()

        #expect(macA.sync.sharingAvailability(in: .notes) == .available)
        macA.sync.store?.update { $0.rejoining.insert(.notes) }
        #expect(macA.sync.sharingAvailability(in: .notes)
            == .unavailable("This workspace is still catching up with iCloud. Try again once it syncs."))
        macA.sync.store?.update { $0.rejoining.remove(.notes) }
        macA.sync.store?.update { $0.deferred.insert(.notes) }
        #expect(macA.sync.sharingAvailability(in: .notes)
            == .unavailable("A newer Markneat syncs this workspace. Update Markneat to share its notes."))
        macA.sync.store?.update { $0.deferred.remove(.notes) }
        macA.settings.update { $0.syncsWorkspaces = false }
        #expect(macA.sync.sharingAvailability(in: .notes)
            == .unavailable("Turn on iCloud sync for workspaces in Settings to share notes with people."))
    }

    @Test
    func aNoteJustWrittenOrRenamedIsSentAsItsShared() async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let (_, share) = try await share("Plan.md")
        try macA.write("# Trip\n", "Trip.md")
        try FileManager.default.moveItem(at: macA.folder().appendingPathComponent("Plan.md"), to: macA.folder().appendingPathComponent("Plans.md"))

        let found = try await macA.sync.shareNote(at: "Plans.md", in: .notes, unsavedNotes: [], rewrites: nil) { $0.share?.name }
        let made = try await macA.sync.shareNote(at: "Trip.md", in: .notes, unsavedNotes: [], rewrites: nil) { note in
            try shareLikeTheService(note)
        }

        #expect(found == share)
        #expect(made != share)
        #expect(cloud.files(in: .notes)["Trip.md"] == "# Trip\n")
    }

    @Test
    func aNoteWhoseShareEndedElsewhereIsSharedAnewWithItsCopies() async throws {
        try macA.write("# Plan\n", "Trips/Plan.md")
        try macA.write("map", "map.png")
        await syncBoth()
        let (_, share) = try await share("Trips/Plan.md")
        cloud.stopSharing(share)
        try macA.write("![Map](../map.png)\n", "Trips/Plan.md")

        var shares: [SyncRecordID?] = []
        let made = try await macA.sync.shareNote(at: "Trips/Plan.md", in: .notes, unsavedNotes: [], rewrites: nil) { note in
            shares.append(note.share)
            return try shareLikeTheService(note)
        }

        #expect(shares.count == 2)
        #expect(shares.last == .some(nil))
        #expect(made != share)
        #expect(cloud.files(in: .notes)["Trips/Plan.md"] == "![Map](assets/map.png)\n")
    }

    @Test
    func aKnownShareIsFetchedAsItIsAndOneThatEndedIsNoneOfIts() async throws {
        try macA.write("![Map](../map.png)\n", "Trips/Plan.md")
        try macA.write("map", "map.png")
        try macA.write("# Trip\n", "Trip.md")
        await syncBoth()
        let (_, share) = try await share("Trips/Plan.md")

        #expect(try await macA.sync.knownShare(try #require(cloud.fileID("Trips/Plan.md"))) { $0.share?.name } == share)
        #expect(try await macA.sync.knownShare(try #require(cloud.fileID("Trip.md"))) { $0.share?.name } == nil)
        cloud.stopSharing(share)
        #expect(try await macA.sync.knownShare(try #require(cloud.fileID("Trips/Plan.md"))) { try shareLikeTheService($0) } == nil)

        #expect(cloud.files(in: .notes)["Trips/Plan.md"] == "![Map](../map.png)\n")
        #expect(try FileManager.default.contentsOfDirectory(atPath: macA.folder().appendingPathComponent("Trips").path) == ["Plan.md"], "No copies")
    }

    @Test
    func theSharedNotesFollowTheirShareAndTheirName() async throws {
        try macA.write("# Plan\n", "Plan.md")
        try macA.write("# Trip\n", "Trip.md")
        await syncBoth()
        #expect(macA.sync.sharedNotes.isEmpty)

        let (_, share) = try await share("Plan.md")
        let owner = SharePerson(name: cloud.userName, role: .owner, canEdit: true, hasAccepted: true, isCurrentUser: true)
        let invited = SharePerson(name: nil, contact: "participant@example.com", role: .participant, canEdit: true, hasAccepted: false)
        let audience = ShareAudience(people: 1, byLink: true, members: [owner, invited])
        #expect(macA.sync.sharedNotes == [.notes: ["Plan.md": ShareAudience(people: 0, byLink: false, members: [owner])]])
        cloud.invite("participant", to: share)
        cloud.setLink(.readOnly, of: share)
        await macA.sync()
        #expect(macA.sync.sharedNotes == [.notes: ["Plan.md": audience]])

        try FileManager.default.moveItem(at: macA.folder().appendingPathComponent("Plan.md"), to: macA.folder().appendingPathComponent("Plans.md"))
        await macA.sync.reconcile(.notes)
        #expect(macA.sync.sharedNotes == [.notes: ["Plans.md": audience]])
        let sync: WorkspaceSync = macA.sync
        let heard = sync.movesHeard
        _ = try FileOperations(trash: macA.profile.trash).rename(macA.folder().appendingPathComponent("Plans.md"), to: "Plan")
        try await waitUntil { sync.movesHeard > heard }
        #expect(sync.sharedNotes == [.notes: ["Plan.md": audience]], "Followed as heard, before a compare")
        #expect(sync.shareEdits(ofNoteAt: "Plan.md", in: .notes).map(\.isCurrentUser) == [true], "The last edit before it was shared")

        let work = try macA.registry.create(named: "Work")
        try macA.write("# Trip\n", "Trip.md", in: work.id)
        await macA.sync()
        await macA.sync.reconcile(work.id)
        #expect(macA.sync.sharedNotes == [.notes: ["Plan.md": audience]], "Another workspace's compare keeps it")

        cloud.stopSharing(share)
        await macA.sync()
        #expect(macA.sync.sharedNotes.isEmpty)
    }

    @Test
    func aSyncWaitedForWhileOneRunsEndsWithAnotherAfterIt() async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let fetches = macA.transport.fetches
        var waiter: Task<Int, Never>?
        macA.transport.afterDelivering = { [macA] in
            macA.transport.afterDelivering = nil
            waiter = Task {
                await macA.sync.syncAndWait()
                return macA.transport.fetches
            }
            for _ in 0..<100 where macA.sync.syncWaiters.isEmpty {
                await Task.yield()
            }
            #expect(!macA.sync.syncWaiters.isEmpty)
        }

        await macA.sync.syncNow()

        #expect(macA.sync.syncWaiters.isEmpty)
        #expect(await waiter?.value == fetches + 2)
    }
}
