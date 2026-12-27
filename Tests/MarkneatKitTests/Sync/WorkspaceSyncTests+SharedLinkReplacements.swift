import Foundation
import Testing

@testable import MarkneatKit

/// What joins a note's share in the place of a picture it showed, whose name another file took.
extension WorkspaceSyncTests {
    /// How the picture's name came free.
    enum NameFreed: CaseIterable {
        case renamed, deleted

        @MainActor
        func callAsFunction(_ picture: SyncRecordID, in cloud: SyncTestCloud) throws {
            guard self == .renamed else {
                _ = cloud.delete(picture)
                return
            }
            let record = try #require(cloud.record(picture))
            var file = try #require(SyncPayloads.decode(SyncPayloads.File.self, from: record.payload))
            file.path = "beach.png"
            cloud.restamp(picture) { record in
                record.payload = SyncPayloads.encode(file)
                record.modifiedBy = .account("someone")
            }
        }
    }

    /// Shares `Plan.md`, to which `mac` then adds `map.png`.
    func shareWithAPicture(from mac: SyncTestMac) async throws -> (note: SyncRecordID, picture: SyncRecordID) {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        await settle()
        try mac.write("map", "map.png")
        try mac.write("![](map.png)\n", "Plan.md")
        await settle()
        #expect(pathsInShare(of: root) == ["map.png"])
        return (root, try #require(cloud.fileID("map.png")))
    }

    /// Pasted into another note, a screenshot takes the first name that's free.
    @Test(arguments: NameFreed.allCases, [false, true])
    func aFileThatTakesANameAnotherPersonFreedStaysOut(_ freed: NameFreed, linkedOnOtherMac: Bool) async throws {
        let (root, picture) = try await shareWithAPicture(from: linkedOnOtherMac ? macB : macA)
        try freed(picture, in: cloud)
        await settle()
        #expect(macA.read("map.png") == nil)

        try macA.write("private", "map.png")
        await settle()

        #expect(cloud.fileID("map.png") != nil)
        #expect(pathsInShare(of: root) == (freed == .renamed ? ["beach.png"] : []))
    }

    /// How a private file from Mac B takes the picture's place on Mac A.
    enum PlaceTaken: CaseIterable {
        /// Sync moves the picture aside for it.
        case pastedAtOnce, renamedAtOnce
        case pastedOnceTrashedHere
    }

    @Test(arguments: PlaceTaken.allCases)
    func aFileFromMyOtherMacStaysOut(_ taken: PlaceTaken) async throws {
        try macA.write("private", "old.png")
        let (root, _) = try await shareWithAPicture(from: macA)
        let old = try #require(cloud.fileID("old.png"))
        if taken == .pastedOnceTrashedHere {
            _ = try await trash("map.png", on: macA)
            await macB.sync()
            #expect(macB.read("map.png") == nil)
            try macB.write("private", "map.png")
        } else {
            var file = try #require(cloud.record(old).flatMap { SyncPayloads.decode(SyncPayloads.File.self, from: $0.payload) })
            file.path = "map.png"
            let payload = SyncPayloads.encode(file)
            if taken == .renamedAtOnce {
                cloud.restamp(old) { $0.payload = payload }
            } else {
                let content = Data("private".utf8)
                cloud.plant(SyncRecord(id: .make(.file, in: root.zone), type: .file, payload: payload, content: .inline(content)))
            }
        }
        await settle()

        #expect(macA.read("map.png") == "private")
        let inShare = cloud.records.values.filter { $0.parent == root.name }.map { $0.content?.data() }
        #expect(inShare == (taken == .pastedOnceTrashedHere ? [] : [Data("map".utf8)]))
    }

    @Test
    func aFileThatTakesANameFreedBeforeARelaunchStaysOut() async throws {
        let (root, picture) = try await shareWithAPicture(from: macA)
        try NameFreed.deleted(picture, in: cloud)
        await settle()

        await macA.restart()
        try macA.write("private", "map.png")
        await settle()

        #expect(cloud.fileID("map.png") != nil)
        #expect(pathsInShare(of: root).isEmpty)
    }

    @Test
    func aPictureAnotherPersonEditedJoinsOnceReplaced() async throws {
        let (root, picture) = try await shareWithAPicture(from: macA)
        try participantSaves(Data("their map".utf8), as: picture)
        await settle()
        #expect(macA.read("map.png") == "their map")

        _ = try await trash("map.png", on: macA)
        try macA.write("newer map", "map.png")
        await settle()

        #expect(pathsInShare(of: root) == ["map.png"])
    }

    @Test
    func aPictureAnotherPersonDeletedJoinsAgainOncePutBack() async throws {
        let (root, picture) = try await shareWithAPicture(from: macA)
        try NameFreed.deleted(picture, in: cloud)
        await settle()

        try macA.write("map", "map.png")
        await settle()

        #expect(pathsInShare(of: root) == ["map.png"])
    }

    /// Theirs sorts before it.
    @Test
    func aPictureReplacedJoinsThoughAnotherPersonShowsItToo() async throws {
        let (root, _) = try await shareWithAPicture(from: macA)
        try participantWrites("![](map.png)\n\n![](./map.png)\n", "Plan.md")
        await settle()

        _ = try await trash("map.png", on: macA)
        try macA.write("newer map", "map.png")
        await settle()

        #expect(pathsInShare(of: root) == ["map.png"])
    }

    /// Mac B, where the link was added, may not sync for a while.
    @Test
    func aPictureReplacedOnMyOtherMacJoinsThoughTheOldOneIsKept() async throws {
        let (root, _) = try await shareWithAPicture(from: macB)
        try macA.move("map.png", to: "map old.png")
        await macA.sync()
        await macA.sync()

        try macA.write("newer map", "map.png")
        await macA.sync()
        await macA.sync()

        #expect(pathsInShare(of: root) == ["map.png", "map old.png"])
    }

    /// Told by Markneat before any compare finds it. `anotherGoes`: another person deletes the note's other picture before
    /// one does, too.
    @Test(arguments: [false, true])
    func aPictureRenamedInMarkneatToTheOldOnesNameJoins(anotherGoes: Bool) async throws {
        try macA.write("newer map", "newer.png")
        let (root, _) = try await shareWithAPicture(from: macB)
        try macB.write("photo", "photo.png")
        try macB.write("![](map.png) ![](photo.png)\n", "Plan.md")
        await settle()
        #expect(pathsInShare(of: root) == ["map.png", "photo.png"])
        _ = try await trash("map.png", on: macA)

        try rename("newer.png", to: "map.png", following: "Plan.md", on: macA)
        if anotherGoes {
            _ = cloud.delete(try #require(cloud.fileID("photo.png")))
            await macA.sync.syncNow()
        }
        await macA.sync()
        await macA.sync()

        #expect(pathsInShare(of: root) == (anotherGoes ? ["map.png"] : ["map.png", "photo.png"]))
    }

    @Test
    func aNoteThatShowsNothingKeepsNoRecordOfFilesThatComeAndGo() async throws {
        try macA.write("# Plan\n", "Plan.md")
        try macA.write("![](map.png)\n", "Trip.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        _ = try await shareFromMacA("Trip.md")

        try macA.write("map", "map.png")
        await settle()
        #expect(macA.sync.store?.links(of: root)?.placed == [])
        _ = cloud.delete(try #require(cloud.fileID("map.png")))
        await settle()

        #expect(macA.read("map.png") == nil)
        #expect(macA.sync.store?.links(of: root)?.freed == [:])
    }

    /// The note was moved in Finder, so its link leads there without anyone having put the file in the picture's place.
    @Test
    func aFilePutHereBeforeTheNoteMovedToItStaysOut() async throws {
        let (root, _) = try await shareWithAPicture(from: macA)
        try macA.write("private", "Work/map.png")
        await settle()

        try macA.move("Plan.md", to: "Work/Plan.md")
        await settle()

        #expect(cloud.fileID("Work/Plan.md") == root)
        #expect(pathsInShare(of: root) == ["map.png"])
    }

    /// Mac A learns of it only as it shares the note.
    @Test
    func aPictureMyOtherMacReplacedJustBeforeTheNextShareJoins() async throws {
        let (root, _) = try await shareWithAPicture(from: macA)
        try cloud.stopSharing(#require(cloud.record(root)?.shareName))
        await settle()
        _ = try await trash("map.png", on: macB)
        try macB.write("newer map", "map.png")
        await macB.sync()
        await macB.sync()

        try await shareFromMacA("Plan.md")

        #expect(cloud.record(root)?.shareName != nil)
        #expect(pathsInShare(of: root) == ["map.png"])
    }

    @Test
    func aPictureMyOtherMacRenamedJoinsOnceReplacedHere() async throws {
        let (root, _) = try await shareWithAPicture(from: macA)
        try rename("map.png", to: "beach.png", following: "Plan.md", on: macB)
        await settle()
        #expect(macA.read("Plan.md") == "![](beach.png)\n")

        _ = try await trash("beach.png", on: macA)
        try macA.write("newer map", "beach.png")
        await settle()

        #expect(pathsInShare(of: root) == ["beach.png"])
    }

    /// Nobody else could have deleted it once the share was over.
    @Test
    func aPictureMyOtherMacDeletedBetweenSharesJoinsTheNextOnceReplacedHere() async throws {
        let (root, _) = try await shareWithAPicture(from: macA)
        try cloud.stopSharing(#require(cloud.record(root)?.shareName))
        await settle()
        _ = try await trash("map.png", on: macB)
        await settle()
        #expect(macA.read("map.png") == nil)

        try macA.write("newer map", "map.png")
        await settle()
        try await shareFromMacA("Plan.md")

        #expect(cloud.record(root)?.shareName != nil)
        #expect(pathsInShare(of: root) == ["map.png"])
    }

    @Test
    func aPictureReplacedOnceItsNotesMoveWasUndoneJoins() async throws {
        try macA.write("x\n", "Tour/x.md")
        let (root, _) = try await shareWithAPicture(from: macA)
        for (old, new) in [("Plan.md", "Tour/Plan.md"), ("Tour/Plan.md", "Plan.md")] {
            try macA.move(old, to: new)
            macA.sync.itemMoved(from: macA.folder().appendingPathComponent(old), to: macA.folder().appendingPathComponent(new))
        }
        await settle()

        try await replace("map.png", on: macA, with: "newer map")

        #expect(isInShare("newer map", of: root))
    }
}
