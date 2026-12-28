import Foundation
import Testing
@testable import MarkneatKit

/// A note or picture that waits for an update of Markneat, deleted here and put back, or its folder deleted.
extension WorkspaceSyncTests {
    /// `renamed`: by the newer Markneat, too.
    @Test(arguments: [false, true])
    func aWaitingFilePutBackIsStillTheSame(renamed: Bool) async throws {
        let (_, picture) = try await shareWithAPicture(from: macA)
        newerSaves("map, marked up", as: picture)
        if renamed {
            cloud.restamp(picture) { record in
                var file = SyncPayloads.decode(SyncPayloads.File.self, from: record.payload)
                file?.path = "renamed.png"
                record.payload = file.map(SyncPayloads.encode) ?? record.payload
            }
        }
        await settle()
        cloud.tick(5)
        let count = cloud.records.values.filter { $0.type == .file }.count
        let trashed = macA.profile.applicationSupportDirectory.appendingPathComponent("map")
        try FileManager.default.moveItem(at: macA.folder().appendingPathComponent("map.png"), to: trashed)
        await macA.sync()
        #expect(!macA.sync.owesADeletion, "It would ask for a fetch at every compare")
        try putBack(trashed, "map.png", on: macA)
        await settle()

        #expect(cloud.records.values.filter { $0.type == .file }.count == count)
        await update(macA, toRead: picture)
        await settle()
        #expect(macA.files().values.filter { $0.hasPrefix("map") } == ["map, marked up"])
    }

    /// Its share ended, its picture still names it as `parent`, and only the picture waits.
    @Test
    func aNoteWhosePictureWaitsPutBackIsStillTheSame() async throws {
        let (root, picture) = try await shareWithAPicture(from: macA)
        cloud.stopSharing(try #require(cloud.record(root)?.shareName))
        await settle()
        newerSaves("map, marked up", as: picture, by: .thisAccount)
        await settle()
        cloud.tick(5)
        let trashed = macA.profile.applicationSupportDirectory.appendingPathComponent("Plan")
        try FileManager.default.moveItem(at: macA.folder().appendingPathComponent("Plan.md"), to: trashed)
        await settle()
        #expect(!macA.sync.owesADeletion, "It would ask for a fetch at every compare")
        try putBack(trashed, "Plan.md", on: macA)
        await settle()

        #expect(cloud.fileID("Plan.md") == root)
        #expect(macB.read("Plan 2.md") == nil)
    }

    /// Its base goes on naming where the server has it. `folder`: its folder was renamed, not the note.
    @Test(arguments: [false, true])
    func aWaitingNoteMovedHerePutBackIsStillTheSame(folder: Bool) async throws {
        try macA.write("v1\n", "Trip/Plan.md")
        await syncBoth()
        newerSaves("v2\n", as: try #require(cloud.fileID("Trip/Plan.md")), by: .thisAccount)
        await settle()
        cloud.tick(5)
        let here = folder ? "Journey/Plan.md" : "Trip/Plan B.md"
        let (old, new) = folder ? ("Trip", "Journey") : ("Trip/Plan.md", here)
        try FileManager.default.moveItem(at: macA.folder().appendingPathComponent(old), to: macA.folder().appendingPathComponent(new))
        await settle()
        let trashed = macA.profile.applicationSupportDirectory.appendingPathComponent("Plan")
        try FileManager.default.moveItem(at: macA.folder().appendingPathComponent(here), to: trashed)
        await settle()
        try putBack(trashed, here, on: macA)
        await settle()

        // The note and the Welcome.
        #expect(cloud.records.values.filter { $0.type == .file }.count == 2)
    }

    /// The other Mac still holds the note there, and would save the folder again.
    @Test(arguments: [false, true])
    func aFolderRenamedAndTrashedWaitsWithItsNote(sent: Bool) async throws {
        try macA.write("v1\n", "Trip/Plan.md")
        await syncBoth()
        newerSaves("v2\n", as: try #require(cloud.fileID("Trip/Plan.md")), by: .thisAccount)
        await settle()
        cloud.tick(5)
        try FileManager.default.moveItem(
            at: macA.folder().appendingPathComponent("Trip"), to: macA.folder().appendingPathComponent("Journey")
        )
        await macA.sync.syncLocalChanges()
        if sent {
            await settle()
        }
        try FileManager.default.removeItem(at: macA.folder().appendingPathComponent("Journey"))
        await settle()

        #expect(cloud.records.values.contains { $0.type == .folder })
        #expect(cloud.records.values.filter { $0.type == .file }.count == 2)
    }

    /// `name`: the note's here as it goes.
    @Test(arguments: [(false, "Plan"), (true, "Plan"), (false, "Plan B")])
    func aWaitingNotesFolderRenamedElsewhereIsFollowed(deletesFolder: Bool, name: String) async throws {
        try macA.write("v1\n", "Trip/Plan.md")
        await syncBoth()
        newerSaves("v2\n", as: try #require(cloud.fileID("Trip/Plan.md")), by: .thisAccount)
        await settle()
        cloud.tick(5)
        if name != "Plan" {
            try macA.move("Trip/Plan.md", to: "Trip/\(name).md")
            await settle()
        }
        let trashed = macA.profile.applicationSupportDirectory.appendingPathComponent("Plan")
        try FileManager.default.moveItem(at: macA.folder().appendingPathComponent("Trip/\(name).md"), to: trashed)
        await settle()
        try macB.move("Trip", to: "Journey")
        await settle()
        if deletesFolder {
            try FileManager.default.removeItem(at: macA.folder().appendingPathComponent("Journey"))
            await macA.sync()
            await macA.sync()
            #expect(cloud.folders(in: .notes) == ["Journey"])
        } else {
            try putBack(trashed, "Journey/\(name).md", on: macA)
            await settle()
            #expect(cloud.records.values.filter { $0.type == .file }.count == 2)
        }
    }

    /// Both undone before a compare, so the note is back where the server has it, not where it left from.
    @Test
    func aSharedNoteRenamedAndTrashedOfflineKeepsItsShareOncePutBack() async throws {
        try macA.write("v1\n", "Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        await settle()
        cloud.tick(5)
        let trashed = macA.profile.applicationSupportDirectory.appendingPathComponent("Plan")
        macA.transport.failsSends = true
        try macA.move("Plan.md", to: "Plan B.md")
        await macA.sync()
        try FileManager.default.moveItem(at: macA.folder().appendingPathComponent("Plan B.md"), to: trashed)
        await macA.sync()
        try putBack(trashed, "Plan.md", on: macA)
        await macA.sync()
        macA.transport.failsSends = false
        await settle()

        #expect(cloud.fileID("Plan.md") == root)
    }

    @Test(arguments: [false, true])
    func aNewNoteGivenATrashedWaitingNotesNameStaysPrivate(renamed: Bool) async throws {
        try macA.write("v1\n", "Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        await settle()
        newerSaves("v2\n", as: root)
        await settle()
        if renamed {
            try macA.move("Plan.md", to: "Old.md")
            await settle()
        }
        try FileManager.default.removeItem(at: macA.folder().appendingPathComponent(renamed ? "Old.md" : "Plan.md"))
        await settle()
        try macA.write("private\n", "Plan.md")
        await settle()
        await update(macA, toRead: root)
        await settle()

        #expect(cloud.record(root)?.content?.data() == Data("v2\n".utf8))
    }

    /// Its picture, which another note shows too, joined the share while this Mac took the note for one of the person's own.
    @Test
    func aNoteSharedElsewhereWhileItWaitsKeepsItsPicture() async throws {
        try macA.write("![](map.png)\n", "Plan.md")
        try macA.write("map", "map.png")
        try macA.write("![](map.png)\n", "Other.md")
        await settle()
        let (root, picture) = try (#require(cloud.fileID("Plan.md")), #require(cloud.fileID("map.png")))
        newerSaves("![](map.png)\n\nmore\n", as: root, by: .thisAccount)
        await settle()
        _ = try #require(cloud.share(root))
        cloud.restamp(root) { $0.schemaVersion = SyncBaseStore.version + 1 }
        cloud.setParent(of: picture, to: root)
        await settle()
        #expect(macA.sync.sharedNotes[.notes]?["Plan.md"] != nil)

        cloud.tick(5)
        try FileManager.default.removeItem(at: macA.folder().appendingPathComponent("Plan.md"))
        await settle()
        #expect(cloud.record(root) != nil)
        #expect(cloud.record(picture)?.parent == root.name)
    }

    @Test
    func aWaitingNoteNoLongerSharedIsntDeletedOverItsNewerVersion() async throws {
        try macA.write("v1\n", "Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        newerSaves("theirs\n", as: root)
        await settle()
        cloud.stopSharing(try #require(cloud.record(root)?.shareName))
        await settle()
        #expect(macA.sync.sharedNotes[.notes]?["Plan.md"] == nil)

        newerSaves("mine, on the phone\n", as: root, by: .thisAccount)
        await settle()
        cloud.tick(5)
        _ = try await trash("Plan.md", on: macA)
        await settle()
        #expect(cloud.record(root) != nil)
        await update(macA, toRead: root)
        await settle()
        #expect(macA.read("Plan.md") == "mine, on the phone\n")
    }
}
