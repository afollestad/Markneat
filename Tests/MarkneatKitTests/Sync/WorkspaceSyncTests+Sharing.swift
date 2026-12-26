import Foundation
import Testing

@testable import MarkneatKit

/// A shared note's media, and what its share tells its owner's Macs.
extension WorkspaceSyncTests {
    /// Shares the synced note at `path`, as the share service does, and fetches the share on Mac A.
    func share(_ path: String) async throws -> (root: SyncRecordID, share: String) {
        let root = try #require(cloud.fileID(path))
        let share = try #require(await macA.share(root))
        await macA.sync()
        return (root, share)
    }

    @Test
    func aSharedNotesImageJoinsItsShareWithoutItsContentGoingAgain() async throws {
        try macA.write("![Map](Media/map.png)\n", "Plan.md")
        try macA.write("map", "Media/map.png")
        await syncBoth()
        let (root, _) = try await share("Plan.md")
        let image = try #require(cloud.fileID("Media/map.png"))

        await macA.sync.reconcile(.notes)
        let record = try #require(macA.sync.record(for: image))

        #expect(record.parent == root.name)
        #expect(record.content == nil)
        #expect(record.schemaVersion == SyncPayloads.sharedSchemaVersion)
        #expect(SyncPayloads.decode(SyncPayloads.File.self, from: record.payload)?.editedOn == cloud.userName)
        await macA.sync()
        #expect(cloud.record(image)?.parent == root.name)
        #expect(cloud.files(in: .notes)["Media/map.png"] == "map")
    }

    @Test
    func aNoteSharedOnAnotherMacLeavesItsImagesToThatMac() async throws {
        try macA.write("![Map](map.png)\n", "Plan.md")
        try macA.write("map", "map.png")
        await syncBoth()
        let root = try #require(cloud.fileID("Plan.md"))
        _ = try #require(await macB.share(root))

        await macA.sync()
        await macA.sync()
        #expect(cloud.fileID("map.png").flatMap { cloud.record($0)?.parent } == nil)

        await macB.sync.syncNow()
        await macB.sync.syncLocalChanges()
        #expect(cloud.fileID("map.png").flatMap { cloud.record($0)?.parent } == root.name)
    }

    @Test
    func theOwnersMacsKeepWhatTheShareSays() async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let (root, share) = try await share("Plan.md")
        cloud.invite("participant", to: share)
        cloud.setLink(.readOnly, of: share)
        await macA.sync()

        let people = cloud.shares[share].map { cloud.people(of: $0, readBy: cloud.account) }
        let kept = SyncBaseStore.Share(participantCount: 1, byLink: true, linkCanEdit: false, people: people)
        #expect(macA.sync.store?.shares(in: root.zone) == [share: kept])
        #expect(people?.count == 2)
        #expect(macA.sync.store?.state.userName == cloud.userName)

        cloud.stopSharing(share)
        await macA.sync()
        #expect(macA.sync.store?.shares(in: root.zone).isEmpty == true)
    }

    @Test
    func aWholeFetchForgetsASharesEndItMissed() async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let (root, share) = try await share("Plan.md")
        cloud.stopSharing(share)

        macA.transport.resetState()
        await macA.sync()

        #expect(macA.sync.store?.shares(in: root.zone).isEmpty == true)
    }

    @Test
    func anImageAlreadyInALiveShareStaysThere() async throws {
        try macA.write("map", "map.png")
        try macA.write("![Map](map.png)\n", "Plan.md")
        try macA.write("![Map](map.png)\n", "Trip.md")
        await syncBoth()
        // The note whose record sorts last is shared first, so only the rule keeps the image there.
        let notes = try [#require(cloud.fileID("Plan.md")), #require(cloud.fileID("Trip.md"))].sorted(by: >)
        _ = try #require(await macA.share(notes[0]))
        await macA.sync()
        await macA.sync()
        _ = try #require(await macA.share(notes[1]))
        await macA.sync()
        await macA.sync()

        #expect(cloud.fileID("map.png").flatMap { cloud.record($0)?.parent } == notes[0].name)
    }

    @Test
    func anImageOfANoteNoLongerSharedJoinsTheNextNoteShared() async throws {
        try macA.write("map", "map.png")
        try macA.write("![Map](map.png)\n", "Plan.md")
        try macA.write("![Map](map.png)\n", "Trip.md")
        await syncBoth()
        let (plan, share) = try await share("Plan.md")
        await macA.sync()
        #expect(cloud.fileID("map.png").flatMap { cloud.record($0)?.parent } == plan.name)

        cloud.stopSharing(share)
        let trip = try #require(cloud.fileID("Trip.md"))
        _ = try #require(await macA.share(trip))
        await macA.sync()
        await macA.sync()

        #expect(cloud.fileID("map.png").flatMap { cloud.record($0)?.parent } == trip.name)
    }

    @Test
    func aNoteMovedWithoutAChangeReadsItsImagesFromItsNewFolder() async throws {
        try macA.write("map", "map.png")
        try macA.write("![Map](map.png)\n", "Trip/Plan.md")
        await syncBoth()
        let root = try #require(cloud.fileID("Trip/Plan.md"))
        _ = try #require(await macA.share(root))
        await macA.sync()
        await macA.sync()
        #expect(cloud.fileID("map.png").flatMap { cloud.record($0)?.parent } == nil)

        try macA.move("Trip/Plan.md", to: "Plan.md")
        await macA.sync()
        await macA.sync()

        #expect(cloud.fileID("map.png").flatMap { cloud.record($0)?.parent } == root.name)
    }

    @Test
    func aDeletedNotesImageLeavesItsShareWhenItChanges() async throws {
        try macA.write("![Map](map.png)\n", "Plan.md")
        try macA.write("map", "map.png")
        await syncBoth()
        _ = try await share("Plan.md")
        await syncBoth()
        try FileManager.default.removeItem(at: macA.folder().appendingPathComponent("Plan.md"))
        await macA.sync()
        let question = try #require(macA.sync.stopSharingQuestions.first)
        await macA.sync.answer(question, stopSharing: true)
        await syncBoth()

        try macB.write("new map", "map.png")
        await macB.sync()

        #expect(cloud.files(in: .notes)["map.png"] == "new map")
        #expect(cloud.fileID("map.png").flatMap { cloud.record($0)?.parent } == nil)
    }

    @Test
    func onlyASyncedNoteNotOnItsWayOutCanBeShared() async throws {
        try macA.write("# Plan\n", "Trips/Plan.md")
        await syncBoth()
        try macA.write("# Draft\n", "Draft.md")
        await macA.sync.reconcile(.notes)

        let note = try #require(macA.sync.shareableNote(at: "trips/plan.md", in: .notes))
        #expect(note.root == cloud.fileID("Trips/Plan.md"))
        #expect(note.title == "Plan")
        #expect(note.share == nil)
        #expect(macA.sync.shareableNote(at: "Draft.md", in: .notes) == nil, "Not synced yet")
        #expect(macA.sync.shareableNote(at: "Trips", in: .notes) == nil)

        let (_, share) = try await share("Trips/Plan.md")
        #expect(macA.sync.shareableNote(at: "Trips/Plan.md", in: .notes)?.share?.name == share)
        #expect(macA.sync.shareableNote(at: "Trips/Plan.md", in: .notes)?.editor == cloud.userName)
        let server = try #require(cloud.record(note.root).flatMap { SyncPayloads.decode(SyncPayloads.File.self, from: $0.payload) })
        #expect(note.digest == server.digest)
        try macA.write("# Plan, rewritten\n", "Trips/Plan.md")
        await macA.sync.reconcile(.notes)
        #expect(macA.sync.shareableNote(at: "Trips/Plan.md", in: .notes)?.digest != server.digest, "Its changes not yet sent")

        try FileManager.default.removeItem(at: macA.folder().appendingPathComponent("Trips/Plan.md"))
        await macA.sync.reconcile(.notes)
        #expect(macA.sync.shareableNote(at: "Trips/Plan.md", in: .notes) == nil)
    }

    @Test
    func theFilesAnotherNotesShareHoldsAreKnownToANewOne() async throws {
        try macA.write("![Map](map.png) ![Own](own.png)\n", "Plan.md")
        try macA.write("![Map](map.png)\n", "Trip.md")
        try macA.write("map", "map.png")
        try macA.write("own", "own.png")
        await syncBoth()
        let (_, share) = try await share("Plan.md")
        await macA.sync()
        let plan = try #require(macA.sync.shareableNote(at: "Plan.md", in: .notes))
        let trip = try #require(macA.sync.shareableNote(at: "Trip.md", in: .notes))

        #expect(macA.sync.filesInOtherShares(than: trip) == ["map.png", "own.png"])
        #expect(macA.sync.filesInOtherShares(than: plan).isEmpty)

        cloud.stopSharing(share)
        await macA.sync()
        #expect(macA.sync.filesInOtherShares(than: trip).isEmpty)
    }
}
