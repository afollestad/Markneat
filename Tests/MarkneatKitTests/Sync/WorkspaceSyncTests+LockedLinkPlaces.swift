import Foundation
import Testing

@testable import MarkneatKit

/// What joins a locked note's share from a place another person emptied, in it or another's, and once the note is moved or shared as it locks.
extension WorkspaceSyncTests {
    enum FreedPicture: CaseIterable {
        case asLinked, linkedOnTablet, replaced, replacedOnTablet
    }

    @Test(arguments: FreedPicture.allCases, [false, true])
    func aFileThatTakesTheNameOfAPictureAnotherPersonDeletedFromAnotherNotesShareStaysOut(
        _ picture: FreedPicture,
        deletedAsItOpens: Bool
    ) async throws {
        let key = NoteKey.unstretched(salt: 1)
        let keys = NoteKeyring([key])
        let phone = try await phoneSharingALockedNote(key, keys)
        defer { phone.cleanUp() }
        let tablet = SyncTestMac(cloud: cloud, name: "iPad", keys: NoteKeyring([key]))
        defer { tablet.cleanUp() }
        let root = try #require(cloud.fileID("Plan.md"))
        try phone.write("![](map.png)\n", "Trip.md")
        await phone.sync()
        let trip = try await share("Trip.md", from: phone)
        if picture == .linkedOnTablet {
            await tablet.start()
            await tablet.sync()
            try seal("Plan\n\n![](./map.png)\n", on: tablet, with: key)
            await tablet.sync()
        } else {
            try seal("Plan\n\n![](./Trips/../map.png)\n", on: phone, with: key)
        }
        await phone.sync()
        await phone.sync()
        keys.removeAll()
        if picture == .replaced {
            try await replace("map.png", on: phone, with: "newer map")
        } else if picture == .replacedOnTablet {
            // Not there as the locked note's link was added, it brings the new picture into the other's share.
            await tablet.start()
            await tablet.sync()
            try tablet.move("map.png", to: "map old.png")
            await tablet.sync()
            try tablet.write("newer map", "map.png")
            try tablet.write("![](./map.png)\n", "Trip.md")
            await tablet.sync()
            await tablet.sync()
            await phone.sync()
        }
        await phone.sync()
        #expect(pathsInShare(of: trip).contains("map.png"))

        if deletedAsItOpens {
            keys.add(key)
            await phone.sync.notesWillOpen()
        }
        _ = cloud.delete(try #require(cloud.fileID("map.png")))
        await phone.sync.syncNow()
        #expect(phone.read("map.png") == nil)
        try phone.write("private", "map.png")
        await phone.sync()
        await unlock(phone, keys, with: key)

        #expect(cloud.fileID("map.png") != nil)
        #expect(!isInShare("private", of: root))
        #expect(!isInShare("private", of: trip))
    }

    @Test
    func aFileThatTakesTheNameOfAPictureAnotherPersonDeletedStaysOutOnceTheirFolderIsRenamed() async throws {
        let key = NoteKey.unstretched(salt: 1)
        let keys = NoteKeyring([key])
        let phone = SyncTestMac(cloud: cloud, name: "iPhone", keys: keys)
        defer { phone.cleanUp() }
        await phone.start()
        try phone.write("map", "Trips/map.png")
        try LockedNoteEnvelope.seal(Data("![](map.png)\n".utf8), with: key).write(to: phone.folder().appendingPathComponent("Trips/Plan.md"))
        await phone.sync()
        let root = try await share("Trips/Plan.md", from: phone)
        #expect(pathsInShare(of: root) == ["Trips/map.png"])

        keys.removeAll()
        _ = cloud.delete(try #require(cloud.fileID("Trips/map.png")))
        await phone.sync()
        try phone.move("Trips", to: "Journeys")
        await phone.sync()
        try phone.write("private", "Journeys/map.png")
        await phone.sync()
        await unlock(phone, keys, with: key)

        #expect(cloud.fileID("Journeys/map.png") != nil)
        #expect(pathsInShare(of: root).isEmpty)
    }

    /// Another note shows the picture too, so the move makes a copy, which the phone never followed the link to.
    @Test(arguments: NameFreed.allCases)
    func aFileThatTakesTheNameOfAPictureAnotherPersonFreedWhereMyOtherDeviceMovedTheNoteStaysOut(_ freed: NameFreed) async throws {
        let key = NoteKey.unstretched(salt: 1)
        let keys = NoteKeyring([key])
        let phone = SyncTestMac(cloud: cloud, name: "iPhone", keys: keys)
        defer { phone.cleanUp() }
        await phone.start()
        try phone.write("map", "Trips/map.png")
        try phone.write("other", "Work/Other.md")
        try LockedNoteEnvelope.seal(Data("![](map.png)\n".utf8), with: key).write(to: phone.folder().appendingPathComponent("Trips/Plan.md"))
        await phone.sync()
        let root = try await share("Trips/Plan.md", from: phone)
        try phone.write("![](map.png)\n", "Trips/Diary.md")
        await phone.sync()
        let tablet = await startTablet(key)
        defer { tablet.cleanUp() }
        keys.removeAll()

        try moveInMarkneat("Trips/Plan.md", to: "Work", on: tablet)
        await tablet.sync()
        await tablet.sync()
        await phone.sync()
        await phone.sync()
        #expect(phone.read("Trips/map.png") == "map")
        #expect(phone.read("Work/map.png") == "map")
        try freed(#require(cloud.fileID("Work/map.png")), in: cloud)
        await phone.sync()
        #expect(phone.read("Work/map.png") == nil)
        try phone.write("private", "Work/map.png")
        await phone.sync()
        await unlock(phone, keys, with: key)

        #expect(cloud.fileID("Work/map.png") != nil)
        #expect(!isInShare("private", of: root))
    }

    /// The phone hears of both at once, in either order: with the note moved first, only the picture's record tells it was the note's.
    @Test(arguments: [true, false])
    func aFileThatTakesTheNameOfAPictureAnotherPersonRenamedAsMyOtherDeviceMovedTheNoteStaysOut(noteFirst: Bool) async throws {
        let key = NoteKey.unstretched(salt: 1)
        let keys = NoteKeyring([key])
        let phone = SyncTestMac(cloud: cloud, name: "iPhone", keys: keys)
        defer { phone.cleanUp() }
        await phone.start()
        try phone.write("map", "Trips/map.png")
        try phone.write("other", "Work/Other.md")
        try LockedNoteEnvelope.seal(Data("![](map.png)\n".utf8), with: key).write(to: phone.folder().appendingPathComponent("Trips/Plan.md"))
        await phone.sync()
        let root = try await share("Trips/Plan.md", from: phone)
        let tablet = await startTablet(key)
        defer { tablet.cleanUp() }
        keys.removeAll()

        try moveInMarkneat("Trips/Plan.md", to: "Work", on: tablet)
        await tablet.sync()
        await tablet.sync()
        try NameFreed.renamed(#require(cloud.fileID("Work/map.png")), in: cloud)
        phone.transport.ordersDelivery = { records in
            records.sorted { first, second in (first.id == root) == noteFirst && first.id != second.id }
        }
        await phone.sync()
        await phone.sync()
        #expect(phone.read("Work/map.png") == nil)
        try phone.write("private", "Work/map.png")
        await phone.sync()
        await unlock(phone, keys, with: key)

        #expect(cloud.fileID("Work/map.png") != nil)
        #expect(!isInShare("private", of: root))
    }

    /// The other note's picture is one the locked note never showed, though its own may have the same name in another folder.
    @Test(arguments: ["beach.png", "Trips/photo.png"], [false, true])
    func aPictureOfALockedNoteJoinsThoughAnotherNotesWasDeletedMeanwhile(_ deleted: String, addedWhileLocked: Bool) async throws {
        let key = NoteKey.unstretched(salt: 1)
        let keys = NoteKeyring([key])
        let phone = try await phoneSharingALockedNote(key, keys)
        defer { phone.cleanUp() }
        let root = try #require(cloud.fileID("Plan.md"))
        try seal("Plan\n\n![](photo.png)\n", on: phone, with: key)
        try phone.write("photo", "photo.png")
        try phone.write("Trip\n", "Trip.md")
        await phone.sync()
        let trip = try await share("Trip.md", from: phone)
        #expect(pathsInShare(of: root) == ["photo.png"])

        if addedWhileLocked {
            keys.removeAll()
        }
        try phone.write("other", deleted)
        try phone.write("![](\(deleted))\n", "Trip.md")
        await phone.sync()
        await phone.sync()
        #expect(pathsInShare(of: trip) == [deleted])
        keys.removeAll()
        _ = cloud.delete(try #require(cloud.fileID(deleted)))
        await phone.sync()
        #expect(phone.read(deleted) == nil)
        await unlock(phone, keys, with: key)
        try await replace("photo.png", on: phone, with: "newer photo")

        #expect(isInShare("newer photo", of: root))
    }

    /// The picture waits for its share offline, and in another folder, the note no longer shows it.
    @Test(arguments: [("Plan 2.md", ["map.png"]), ("Trips/Plan.md", [])] as [(String, Set<String>)])
    func aPictureOfALockedNoteJoinsThoughTheNoteIsRenamedMeanwhile(_ path: String, joining: Set<String>) async throws {
        let key = NoteKey.unstretched(salt: 1)
        let keys = NoteKeyring([key])
        let phone = try await phoneSharingALockedNote(key, keys)
        defer { phone.cleanUp() }
        let root = try #require(cloud.fileID("Plan.md"))
        try phone.write("other", "Trips/Other.md")
        await phone.sync()
        (phone.transport.failsSends, phone.transport.failsFetch) = (true, true)
        try seal("Plan\n\n![](map.png)\n", on: phone, with: key)
        await phone.sync.notesWillLock()
        keys.removeAll()
        try phone.move("Plan.md", to: path)
        await phone.sync()
        (phone.transport.failsSends, phone.transport.failsFetch) = (false, false)
        await phone.sync()
        await phone.sync()

        #expect(cloud.fileID(path) == root)
        #expect(pathsInShare(of: root) == joining)
    }

    /// Sharing makes a copy of the picture above the note's folder, and rewrites the note to show that.
    @Test
    func aNoteThatLocksAsItsSharedBringsItsPicturesAndTheirCopies() async throws {
        let key = NoteKey.unstretched(salt: 1)
        let keys = NoteKeyring([key])
        let phone = SyncTestMac(cloud: cloud, name: "iPhone", keys: keys)
        defer { phone.cleanUp() }
        await phone.start()
        try phone.write("map", "Trips/map.png")
        try phone.write("logo", "logo.png")
        try LockedNoteEnvelope.seal(Data("![](map.png) ![](../logo.png)\n".utf8), with: key)
            .write(to: phone.folder().appendingPathComponent("Trips/Plan.md"))
        await phone.sync()
        let plan = try #require(await phone.sync.noteToShare(at: "Trips/Plan.md", in: .notes))
        let sharing = Task { @MainActor in
            try await phone.sync.shareNote(plan, unsavedNotes: [], rewrites: phone.rewrites) { try shareLikeTheService($0) }
        }
        await Task.yield()
        await phone.sync.notesWillLock()
        keys.removeAll()
        _ = try await sharing.value
        await phone.sync()
        await phone.sync()
        let root = plan.id

        #expect(pathsInShare(of: root) == ["Trips/map.png", "Trips/assets/logo.png"])
    }
}
