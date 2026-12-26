import Foundation
import Testing

@testable import MarkneatKit

/// What joins a note's share from a place emptied elsewhere, as the note or its share changes too.
extension WorkspaceSyncTests {
    enum TheirEdit: CaseIterable {
        case none, elsewhere, removesPicture, renamesPicture
    }

    /// My text keeps the note's name, and theirs goes beside it when the two can't be merged, as in a locked note.
    @Test(arguments: [false, true], TheirEdit.allCases)
    func aFileThatTakesTheNameOfAPictureAnotherPersonFreedStaysOutThoughWeBothEditedTheNote(isLocked: Bool, edit: TheirEdit) async throws {
        let key = NoteKey.unstretched(salt: 1)
        let phone = try await phoneSharingALockedNote(key, NoteKeyring([key]))
        defer { phone.cleanUp() }
        let root = try #require(cloud.fileID("Plan.md"))
        let note = { (text: String) in
            isLocked ? try LockedNoteEnvelope.seal(Data(text.utf8), with: key) : Data(text.utf8)
        }
        let mine = phone.folder().appendingPathComponent("Plan.md")
        try note("Plan\n\n![](map.png)\n\nEnd\n").write(to: mine)
        await phone.sync()
        await phone.sync()
        #expect(pathsInShare(of: root) == ["map.png"])

        try note("Plan\n\n![](map.png) by me\n\nEnd\n").write(to: mine)
        let theirs: String? = switch edit {
        case .none: nil
        case .elsewhere: "Plan\n\n![](map.png) by them\n\nEnd\n"
        case .removesPicture: "Plan\n\nEnd\n"
        case .renamesPicture: "Plan\n\n![](beach.png)\n\nEnd\n"
        }
        try theirs.map { try participantSaves(note($0), as: root) }
        try (edit == .renamesPicture ? NameFreed.renamed : .deleted)(#require(cloud.fileID("map.png")), in: cloud)
        await phone.sync()
        await phone.sync()
        #expect(phone.read("map.png") == nil)
        try phone.write("private", "map.png")
        await phone.sync()
        await phone.sync()

        #expect(cloud.fileID("map.png") != nil)
        #expect(!isInShare("private", of: root))
    }

    /// Nothing compares the note between their two versions.
    @Test
    func aFileUnderALinkAnotherPersonTookOutAndPutBackStaysOut() async throws {
        let (root, picture) = try await shareWithAPicture(from: macA)
        _ = cloud.delete(picture)
        try participantWrites("# Plan\n", "Plan.md")
        await macA.sync.syncNow()
        try participantWrites("# Plan\n\n![](map.png)\n", "Plan.md")
        await macA.sync.syncNow()
        await macA.sync()
        try macA.write("private", "map.png")
        await settle()

        #expect(cloud.fileID("map.png") != nil)
        #expect(!isInShare("private", of: root))
    }

    enum Fetch: CaseIterable {
        case nothing, picture, all
    }

    /// `fetched`: what my other Mac has of the rename by then.
    @Test(arguments: Fetch.allCases)
    func aFileThatTakesTheNameOfAPictureRenamedOnMyOtherMacStaysOutOnceAnotherPersonDeletedThat(fetched: Fetch) async throws {
        let (root, picture) = try await shareWithAPicture(from: macA)
        try rename("map.png", to: "beach.png", following: "Plan.md", on: macA)
        let note = try #require(cloud.record(root))
        await macA.sync()
        await macA.sync()
        #expect(pathsInShare(of: root) == ["beach.png"])
        if fetched == .picture {
            let renamed = try #require(cloud.record(root))
            cloud.restamp(root) { $0 = note }
            await macB.sync.syncNow()
            #expect(macB.read("beach.png") != nil)
            cloud.restamp(root) { $0 = renamed }
        } else if fetched == .all {
            await macB.sync()
            await macB.sync()
        }
        _ = cloud.delete(picture)
        await macB.sync()
        await macB.sync()
        #expect(macB.read("map.png") == nil && macB.read("beach.png") == nil)
        try macB.write("private", "beach.png")
        await settle()

        #expect(cloud.fileID("beach.png") != nil)
        #expect(!isInShare("private", of: root))
    }

    /// Mac A last heard of the picture in the share of a note that ended since.
    @Test(arguments: NameFreed.allCases)
    func aFileThatTakesTheNameOfAPictureAnotherPersonFreedOnceItChangedSharesStaysOut(_ freed: NameFreed) async throws {
        try macA.write("map", "map.png")
        try macA.write("![](map.png)\n", "Trip.md")
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let trip = try await shareFromMacA("Trip.md")
        let root = try await shareFromMacA("Plan.md")
        try macB.write("![](map.png)\n", "Plan.md")
        await settle()
        try cloud.stopSharing(#require(cloud.record(trip)?.shareName))
        await macA.sync()
        await macB.sync()
        await macB.sync()
        #expect(pathsInShare(of: root) == ["map.png"])

        try freed(#require(cloud.fileID("map.png")), in: cloud)
        await macA.sync()
        #expect(macA.read("map.png") == nil)
        try macA.write("private", "map.png")
        await settle()

        #expect(cloud.fileID("map.png") != nil)
        #expect(!isInShare("private", of: root))
    }

    /// Mac A hears of the new share only with what someone did in it.
    @Test(arguments: NameFreed.allCases)
    func aFileThatTakesTheNameOfAPictureAnotherPersonFreedInAShareBegunOnMyOtherMacStaysOut(_ freed: NameFreed) async throws {
        let (root, picture) = try await shareWithAPicture(from: macA)
        try cloud.stopSharing(#require(cloud.record(root)?.shareName))
        await settle()
        _ = try await share("Plan.md", from: macB)
        await macB.sync()
        #expect(pathsInShare(of: root) == ["map.png"])

        try freed(picture, in: cloud)
        await macA.sync()
        #expect(macA.read("map.png") == nil)
        try macA.write("private", "map.png")
        await settle()

        #expect(cloud.fileID("map.png") != nil)
        #expect(!isInShare("private", of: root))
    }

    /// My other Mac ended the share after they renamed the picture, and Mac A hears of both at once, in either order.
    @Test(arguments: [true, false])
    func aFileThatTakesTheNameOfAPictureAnotherPersonRenamedAsTheShareEndedStaysOutOfTheNext(noteFirst: Bool) async throws {
        let (root, picture) = try await shareWithAPicture(from: macA)
        try NameFreed.renamed(picture, in: cloud)
        try cloud.stopSharing(#require(cloud.record(root)?.shareName))
        macA.transport.ordersDelivery = { records in
            records.sorted { first, second in (first.id == root) == noteFirst && first.id != second.id }
        }
        await macA.sync()
        await macA.sync()
        #expect(macA.read("map.png") == nil)
        try macA.write("private", "map.png")
        await macA.sync()
        _ = try await shareFromMacA("Plan.md")
        await settle()

        #expect(cloud.record(root)?.shareName != nil)
        #expect(!isInShare("private", of: root))
    }

    /// Mac B hears of both at once, so where the note's links led there is all that tells the trashed one from the note's own.
    @Test(arguments: [true, false])
    func aPictureReplacedJoinsThoughItsNoteMovedToWhereITrashedAnotherOfItsName(asFolder: Bool) async throws {
        try macA.write("old", "Trip/map.png")
        try macA.write("# Plan\n", "Trip 2/Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Trip 2/Plan.md")
        await settle()
        try macA.write("map", "Trip 2/map.png")
        try macA.write("![](map.png)\n", "Trip 2/Plan.md")
        await settle()

        if asFolder {
            _ = try await trash("Trip", on: macA)
            try macA.move("Trip 2", to: "Trip")
        } else {
            _ = try await trash("Trip/map.png", on: macA)
            try macA.move("Trip 2/map.png", to: "Trip/map.png")
            try macA.move("Trip 2/Plan.md", to: "Trip/Plan.md")
        }
        await settle()
        #expect(pathsInShare(of: root) == ["Trip/map.png"])
        try await replace("Trip/map.png", on: macB, with: "newer")

        #expect(isInShare("newer", of: root))
    }

    /// My other Mac trashed the first one, which the note no longer showed.
    @Test(arguments: [false, true])
    func aPictureReplacedJoinsOnceItTookTheNameOfAnotherTrashedOnMyOtherMac(fetchedBetween: Bool) async throws {
        let (root, _) = try await shareWithAPicture(from: macA)
        try macA.write("new", "new.png")
        try macA.write("# Plan\n\n![](new.png)\n", "Plan.md")
        await settle()
        _ = try await trash("map.png", on: macA)
        if fetchedBetween {
            await macB.sync()
            await macB.sync()
        }
        try rename("new.png", to: "map.png", following: "Plan.md", on: macA)
        await settle()
        #expect(isInShare("new", of: root))
        try await replace("map.png", on: macB, with: "newer")
        await settle()

        #expect(isInShare("newer", of: root))
    }
}
