import Foundation
import Testing

@testable import MarkneatKit

/// Notes whose share began or ended in a version only a newer Markneat reads: `isNewer`, or the same with one this Mac
/// reads at once.
extension WorkspaceSyncTests {
    private func raise(_ id: SyncRecordID, _ isNewer: Bool) {
        if isNewer {
            cloud.restamp(id) { $0.schemaVersion = SyncBaseStore.version + 1 }
        }
    }

    /// The picture was to join as the share sheet opened here, or was added here once an earlier share had ended.
    @Test(arguments: [false, true], [false, true])
    func aPictureTakenOutBeforeAnotherDeviceSharedTheNoteStaysOut(hadShare: Bool, isNewer: Bool) async throws {
        try macA.write("# Plan\n", "Trip/Plan.md")
        await settle()
        if hadShare {
            let root = try await shareFromMacA("Trip/Plan.md")
            await settle()
            try cloud.stopSharing(#require(cloud.record(root)?.shareName))
            await settle()
        }
        try macA.write("private", "Trip/image.png")
        try macA.write("# Plan\n\n![](image.png)\n", "Trip/Plan.md")
        await settle()
        if !hadShare {
            _ = try #require(await macA.sync.noteToShare(at: "Trip/Plan.md", in: .notes))
            await settle()
        }
        try macB.write("# Plan\n", "Trip/Plan.md")
        await macB.sync()
        _ = try await share("Trip/Plan.md", from: macB)
        let root = try #require(cloud.fileID("Trip/Plan.md"))
        raise(root, isNewer)
        await settle()
        await settle()
        #expect(contentsInShare(of: root).isEmpty)
    }

    /// Nothing goes out for the picture until an update: it was changed by a newer version, or another device's has its name.
    @Test(arguments: [false, true])
    func aPictureThatWaitsForAnUpdateIsCopiedIntoAShare(isAnothers: Bool) async throws {
        let theirs = Data("another map".utf8)
        try macA.write("![](map.png)\n", "Plan.md")
        if isAnothers {
            let file = SyncPayloads.File(path: "map.png", digest: SyncDigest.of(theirs), size: theirs.count)
            cloud.plant(SyncRecord(
                id: .make(.file, in: .workspace(.notes)), type: .file, payload: SyncPayloads.encode(file), content: .inline(theirs),
                schemaVersion: SyncBaseStore.version + 1, modifiedBy: .thisAccount
            ))
            await settle()
            try macA.write("map", "map.png")
        } else {
            try macA.write("map", "map.png")
            await settle()
            try newerSaves("another map", as: #require(cloud.fileID("map.png")), by: .thisAccount)
        }
        await settle()
        let root = try await shareFromMacA("Plan.md")
        await settle()
        #expect(contentsInShare(of: root) == ["map"])
        try await updateBoth(toRead: [#require(cloud.records.first { $0.value.content?.data() == theirs }?.key)])
        await settle()
        #expect(contentsInShare(of: root) == ["map"])
        #expect(macB.files().values.contains("another map"))
    }

    @Test(arguments: [false, true], [SyncEditor.thisAccount, .account("someone")])
    func aFileNamedInAWaitingVersionStaysOutOfTheNextShare(isNewer: Bool, lastSavedBy: SyncEditor) async throws {
        try macA.write("# Plan\n", "Plan.md")
        try macA.write("private", "Taxes.pdf")
        await settle()
        let root = try await shareFromMacA("Plan.md")
        await settle()
        try participantWrites("# Plan\n\n![](Taxes.pdf)\n", "Plan.md")
        raise(root, isNewer)
        await settle()
        try cloud.stopSharing(#require(cloud.record(root)?.shareName))
        cloud.restamp(root) { $0.modifiedBy = lastSavedBy }
        await settle()
        if isNewer {
            await update(macA, toRead: root)
            await update(macB, toRead: root)
        }
        await settle()
        _ = try await shareFromMacA("Plan.md")
        await settle()
        #expect(contentsInShare(of: root).isEmpty)
    }

    @Test
    func aPictureAddedHereToANoteSharedElsewhereWhileItWaitsJoinsOnceUpdated() async throws {
        try macA.write("# Plan\n\none\n\ntwo\n", "Plan.md")
        await settle()
        let root = try #require(cloud.fileID("Plan.md"))
        newerSaves("# Plan, phone\n\none\n\ntwo\n", as: root, by: .thisAccount)
        await macA.sync()
        cloud.tick(5)
        try macA.write("photo", "photo.png")
        try macA.write("# Plan\n\none\n\ntwo\n\n![](photo.png)\n", "Plan.md")
        await macA.sync()
        _ = try #require(cloud.share(root))
        raise(root, true)
        await macA.sync()
        await update(macA, toRead: root)
        await settle()
        #expect(contentsInShare(of: root) == ["photo"])
    }

    /// The person let its share stop, which had ended elsewhere already, unheard of here.
    @Test
    func aNoteTrashedAfterItsShareEndedGoesNotOverItsNewerVersion() async throws {
        try macA.write("v1\n", "Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        await settle()
        cloud.stopSharing(try #require(cloud.record(root)?.shareName))
        newerSaves("mine, on the phone\n", as: root, by: .thisAccount)
        cloud.tick(5)
        _ = try await trash("Plan.md", on: macA)
        await settle()
        #expect(cloud.record(root) != nil)
    }

    /// The person let the share before it stop.
    @Test(arguments: [false, true])
    func aNoteSharedAgainElsewhereIsAskedAboutAgain(relaunched: Bool) async throws {
        try macA.write("v1\n", "Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        await settle()
        cloud.stopSharing(try #require(cloud.record(root)?.shareName))
        newerSaves("mine, on the phone\n", as: root, by: .thisAccount)
        cloud.tick(5)
        _ = try await trash("Plan.md", on: macA)
        await macA.sync()
        if relaunched {
            macA.sync.flush()
            await macA.restart()
        }
        _ = try #require(cloud.share(root))
        raise(root, true)
        await settle()
        #expect(cloud.record(root) != nil)
        #expect(macA.sync.stopSharingQuestions.count == 1)
    }

    /// `trashed`: the shared note, rather than renamed.
    @Test(arguments: [false, true])
    func aPrivateNoteGivenAWaitingSharedNotesNameStaysPrivate(trashed: Bool) async throws {
        try macA.write("# Plan\n", "Plan.md")
        try macA.write("private\n", "Private.md")
        await settle()
        let root = try #require(cloud.fileID("Plan.md"))
        _ = try #require(cloud.share(root))
        raise(root, true)
        await settle()
        cloud.tick(5)
        if trashed {
            let gone = macA.profile.applicationSupportDirectory.appendingPathComponent("Gone")
            try FileManager.default.moveItem(at: macA.folder().appendingPathComponent("Plan.md"), to: gone)
        } else {
            try macA.move("Plan.md", to: "Old.md")
        }
        try macA.move("Private.md", to: "Plan.md")
        await settle()
        await update(macA, toRead: root)
        await update(macB, toRead: root)
        await settle()
        #expect(cloud.record(root)?.content?.data() != Data("private\n".utf8))
    }

    @Test
    func aWorkspaceDeletedWithASharedNoteOnlyHeardOfAsks() async throws {
        let work = try macA.registry.create(named: "Work")
        try macA.write("# Plan\n", "Plan.md", in: work.id)
        await syncBoth()
        let root = try #require(cloud.fileID("Plan.md", in: work.id))
        _ = try #require(cloud.share(root))
        raise(root, true)
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        await macC.start()
        await macC.sync()
        try macC.registry.delete(work.id)
        await macC.sync()
        await macC.sync()
        #expect(macC.sync.stopSharingQuestions.count == 1)
        #expect(cloud.record(root) != nil)
    }

    @Test
    func aPictureOfAWaitingNoteSharedNoMoreJoinsAnother() async throws {
        let (root, _) = try await shareWithAPicture(from: macA)
        try macA.write("# Other\n", "Other.md")
        await settle()
        let other = try await shareFromMacA("Other.md")
        cloud.stopSharing(try #require(cloud.record(root)?.shareName))
        raise(root, true)
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        await macC.start()
        await macC.sync()
        try macC.write("# Other\n\n![](map.png)\n", "Other.md")
        for _ in 0..<3 {
            await macC.sync()
        }
        #expect(contentsInShare(of: other) == ["map"])
    }

    private func updateBoth(toRead ids: [SyncRecordID]) async {
        ids.forEach { cloud.restamp($0) { $0.schemaVersion = SyncBaseStore.version } }
        await update(macA, toRead: ids[0])
        await update(macB, toRead: ids[0])
        await settle()
    }

    /// On another device, in versions that wait here.
    @Test(arguments: [false, true])
    func aPrivatePictureGivenTheNameOfOneThatJoinedElsewhereStaysOut(renamed: Bool) async throws {
        try macA.write("# Plan\n", "Plan.md")
        try macA.write("map", "map.png")
        try macA.write("private", "Old/map.png")
        await settle()
        let root = try await shareFromMacA("Plan.md")
        await settle()
        let picture = try #require(cloud.fileID("map.png"))
        newerSaves("# Plan\n\n![](map.png)\n", as: root, by: .thisAccount)
        cloud.setParent(of: picture, to: root)
        raise(picture, true)
        await settle()
        cloud.tick(5)
        if renamed {
            try macA.move("map.png", to: "map old.png")
        } else {
            try FileManager.default.removeItem(at: macA.folder().appendingPathComponent("map.png"))
        }
        try macA.move("Old/map.png", to: "map.png")
        await settle()
        await updateBoth(toRead: [root, picture])
        #expect(!contentsInShare(of: root).contains("private"))
    }

    @Test
    func aPictureThatJoinedElsewhereStaysInItsShare() async throws {
        try macA.write("![](map.png)\n", "Plan.md")
        try macA.write("map", "map.png")
        try macA.write("# Other\n", "Other.md")
        await settle()
        let (root, picture) = try (#require(cloud.fileID("Plan.md")), #require(cloud.fileID("map.png")))
        _ = try #require(cloud.share(root))
        cloud.setParent(of: picture, to: root)
        raise(root, true)
        raise(picture, true)
        await settle()
        cloud.tick(5)
        _ = try await shareFromMacA("Other.md")
        await settle()
        try macA.write("# Other\n\n![](map.png)\n", "Other.md")
        await settle()
        await updateBoth(toRead: [root, picture])
        #expect(contentsInShare(of: root) == ["map"])
    }
}
