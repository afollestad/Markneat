import Foundation
import Testing

@testable import MarkneatKit

/// What joins a locked note's share in the place of a picture it showed, whose name another file took while no key here
/// opened the note.
extension WorkspaceSyncTests {
    /// `compares`: again after what an unlock itself has compared.
    func unlock(_ phone: SyncTestMac, _ keys: NoteKeyring, with key: NoteKey, compares: Bool = true) async {
        // What the calls before left to compare, as the app's scheduled sync would have by now.
        await phone.sync.syncLocalChanges()
        await phone.sync.syncLocalChanges()
        keys.add(key)
        await phone.sync.notesWillOpen()
        phone.sync.notesUnlocked()
        await phone.sync.syncLocalChanges()
        if compares {
            await phone.sync()
            await phone.sync()
        }
    }

    func replace(_ path: String, on mac: SyncTestMac, with text: String) async throws {
        _ = try await trash(path, on: mac)
        try mac.write(text, path)
        await mac.sync()
        await mac.sync()
    }

    /// Shows `map.png` in the share of `Plan.md`.
    func addPicture(on mac: SyncTestMac, with key: NoteKey) async throws -> SyncRecordID {
        let root = try #require(cloud.fileID("Plan.md"))
        try seal("Plan\n\n![](map.png)\n", on: mac, with: key)
        await mac.sync()
        await mac.sync()
        #expect(pathsInShare(of: root) == ["map.png"])
        return root
    }

    func startTablet(_ key: NoteKey) async -> SyncTestMac {
        let tablet = SyncTestMac(cloud: cloud, name: "iPad", keys: NoteKeyring([key]))
        await tablet.start()
        await tablet.sync()
        return tablet
    }

    func isInShare(_ text: String, of root: SyncRecordID) -> Bool {
        cloud.records.values.contains { $0.parent == root.name && $0.content?.data() == Data(text.utf8) }
    }

    /// Pasted into the note just before it locked, the picture made way for one from another of this account's devices.
    @Test
    func aPictureThatTookThePlaceOfOnePastedBeforeALockStaysOut() async throws {
        let key = NoteKey.unstretched(salt: 1)
        let keys = NoteKeyring([key])
        let phone = try await phoneSharingALockedNote(key, keys)
        defer { phone.cleanUp() }
        let root = try #require(cloud.fileID("Plan.md"))
        try phone.write("pasted", "map.png")
        try seal("Plan\n\n![](map.png)\n", on: phone, with: key)
        keys.removeAll()
        cloud.plantPicture("file-0", at: "map.png", holding: "private")
        await phone.sync()
        await phone.sync()
        await unlock(phone, keys, with: key)

        #expect(phone.read("map.png") == "private")
        #expect(!isInShare("private", of: root))
    }

    /// The locked note may still show the one it took the name of; another, read since, doesn't.
    @Test
    func aPictureThatTookANameJoinsANoteShownItSinceWhileAnotherIsLocked() async throws {
        let key = NoteKey.unstretched(salt: 1)
        let keys = NoteKeyring([key])
        let phone = try await phoneSharingALockedNote(key, keys)
        defer { phone.cleanUp() }
        try phone.write("# Trip\n", "Trip.md")
        await phone.sync()
        _ = try await phone.sync.shareNote(at: "Trip.md", in: .notes, unsavedNotes: [], rewrites: phone.rewrites) { try shareLikeTheService($0) }
        await phone.sync()
        await phone.sync()
        let trip = try #require(cloud.fileID("Trip.md"))
        keys.removeAll()
        await phone.restart()
        await phone.sync()
        try phone.write("mine", "image.png")
        cloud.plantPicture("file-0", at: "image.png", holding: "chosen")
        await phone.sync()
        await phone.sync()
        try phone.write("# Trip\n\n![](image.png)\n", "Trip.md")
        await phone.sync()
        await phone.sync()

        #expect(isInShare("chosen", of: trip))
    }

    @Test(arguments: [false, true], [false, true])
    func aPictureReplacedWhileItsNoteIsLockedJoinsOnceItOpens(linkedOnTablet: Bool, relaunched: Bool) async throws {
        let key = NoteKey.unstretched(salt: 1)
        let keys = NoteKeyring([key])
        let phone = try await phoneSharingALockedNote(key, keys)
        defer { phone.cleanUp() }
        let tablet = await startTablet(key)
        defer { tablet.cleanUp() }
        let root = try await addPicture(on: linkedOnTablet ? tablet : phone, with: key)
        await phone.sync()
        await phone.sync()

        keys.removeAll()
        if relaunched {
            await phone.restart()
            await phone.sync()
        }
        try await replace("map.png", on: phone, with: "newer map")
        await unlock(phone, keys, with: key, compares: false)

        #expect(isInShare("newer map", of: root))
        #expect(phone.sync.store?.links(of: root)?.isSealed == true)
    }

    @Test
    func aPictureReplacedWhileItsNoteIsLockedBetweenSharesJoinsTheNext() async throws {
        let key = NoteKey.unstretched(salt: 1)
        let keys = NoteKeyring([key])
        let phone = try await phoneSharingALockedNote(key, keys)
        defer { phone.cleanUp() }
        let root = try await addPicture(on: phone, with: key)
        try cloud.stopSharing(#require(cloud.record(root)?.shareName))
        await phone.sync()

        keys.removeAll()
        try await replace("map.png", on: phone, with: "newer map")
        await unlock(phone, keys, with: key)
        try await share(on: phone, keys)

        #expect(cloud.record(root)?.shareName != nil)
        #expect(isInShare("newer map", of: root))
    }

    @Test
    func aFileThatTakesTheNameOfAPictureReplacedWhileLockedStaysOutOnceAnotherPersonDeletedThat() async throws {
        let key = NoteKey.unstretched(salt: 1)
        let keys = NoteKeyring([key])
        let phone = try await phoneSharingALockedNote(key, keys)
        defer { phone.cleanUp() }
        let root = try await addPicture(on: phone, with: key)
        keys.removeAll()
        try await replace("map.png", on: phone, with: "newer map")
        await unlock(phone, keys, with: key)
        #expect(isInShare("newer map", of: root))

        _ = cloud.delete(try #require(cloud.fileID("map.png")))
        await phone.sync()
        await phone.sync()
        #expect(phone.read("map.png") == nil)
        await phone.restart()
        try phone.write("private", "map.png")
        await phone.sync()
        await phone.sync()

        #expect(cloud.fileID("map.png") != nil)
        #expect(pathsInShare(of: root).isEmpty)
    }

    /// The phone, its note locked, followed the link to neither the replacement nor its going.
    @Test(arguments: ["", "Trips/"])
    func aFileThatTakesTheNameOfAPictureMyOtherDeviceReplacedStaysOutOnceAnotherPersonDeletedThat(folder: String) async throws {
        let key = NoteKey.unstretched(salt: 1)
        let keys = NoteKeyring([key])
        let phone = try await phoneSharingALockedNote(key, keys)
        defer { phone.cleanUp() }
        let tablet = await startTablet(key)
        defer { tablet.cleanUp() }
        let root = try await addPicture(on: phone, with: key)
        await tablet.sync()
        if !folder.isEmpty {
            try phone.write("other", folder + "Other.md")
            for name in ["map.png", "Plan.md"] {
                try phone.move(name, to: folder + name)
            }
            await phone.sync()
            await phone.sync()
            await tablet.sync()
        }
        keys.removeAll()
        try tablet.move(folder + "map.png", to: folder + "map old.png")
        await tablet.sync()
        try tablet.write("newer map", folder + "map.png")
        await tablet.sync()
        await tablet.sync()
        #expect(isInShare("newer map", of: root))
        await phone.sync()
        await phone.sync()
        #expect(phone.read(folder + "map.png") == "newer map")

        _ = cloud.delete(try #require(cloud.fileID(folder + "map.png")))
        await phone.sync()
        #expect(phone.read(folder + "map.png") == nil)
        try phone.write("private", folder + "map.png")
        await phone.sync()
        await phone.sync()
        await unlock(phone, keys, with: key)

        #expect(cloud.fileID(folder + "map.png") != nil)
        #expect(pathsInShare(of: root) == [folder + "map old.png"])
    }

    /// The phone, locked since the picture was added, still holds the text that showed it.
    @Test
    func aPictureTakenOutOnMyOtherDeviceStaysOutOfTheNextShareWhileTheNoteIsLockedHere() async throws {
        let key = NoteKey.unstretched(salt: 1)
        let keys = NoteKeyring([key])
        let phone = try await phoneSharingALockedNote(key, keys)
        defer { phone.cleanUp() }
        let tablet = await startTablet(key)
        defer { tablet.cleanUp() }
        let root = try #require(cloud.fileID("Plan.md"))
        try cloud.stopSharing(#require(cloud.record(root)?.shareName))
        await phone.sync()
        try seal("Plan\n\n![](map.png)\n", on: phone, with: key)
        await phone.sync()
        await phone.sync()
        keys.removeAll()

        await tablet.sync()
        try seal("Plan\n", on: tablet, with: key)
        await tablet.sync()
        try await share(on: tablet, NoteKeyring([key]))
        await phone.sync()
        await phone.sync()

        #expect(cloud.record(root)?.shareName != nil)
        #expect(pathsInShare(of: root).isEmpty)
    }

    @Test
    func aPictureReplacedOnceMyOtherDeviceReplacedItWhileTheNoteWasLockedJoins() async throws {
        let key = NoteKey.unstretched(salt: 1)
        let keys = NoteKeyring([key])
        let phone = try await phoneSharingALockedNote(key, keys)
        defer { phone.cleanUp() }
        let tablet = await startTablet(key)
        defer { tablet.cleanUp() }
        let root = try await addPicture(on: tablet, with: key)
        await phone.sync()
        await phone.sync()
        keys.removeAll()
        try tablet.move("map.png", to: "map old.png")
        await tablet.sync()
        try tablet.write("newer map", "map.png")
        try seal("Plan, edited\n\n![](map.png)\n", on: tablet, with: key)
        await tablet.sync()
        await tablet.sync()
        #expect(isInShare("newer map", of: root))
        await phone.sync()
        await phone.sync()
        await unlock(phone, keys, with: key)

        try await replace("map.png", on: phone, with: "newest map")

        #expect(isInShare("newest map", of: root))
    }

    @Test
    func aFileUnderALinkAnotherPersonPutBackWhileTheNoteWasLockedStaysOut() async throws {
        let key = NoteKey.unstretched(salt: 1)
        let keys = NoteKeyring([key])
        let phone = try await phoneSharingALockedNote(key, keys)
        defer { phone.cleanUp() }
        let tablet = await startTablet(key)
        defer { tablet.cleanUp() }
        let root = try await addPicture(on: phone, with: key)
        await tablet.sync()
        keys.removeAll()
        try seal("Plan\n", on: tablet, with: key)
        await tablet.sync()
        await phone.sync()

        try participantSaves(LockedNoteEnvelope.seal(Data("Plan\n\n![](map.png)\n".utf8), with: key), as: root)
        await phone.sync()
        try await replace("map.png", on: phone, with: "private")
        await unlock(phone, keys, with: key)
        #expect(cloud.fileID("map.png") != nil)
        #expect(!isInShare("private", of: root))

        try cloud.stopSharing(#require(cloud.record(root)?.shareName))
        await phone.sync()
        await phone.sync()
        try await share(on: phone, keys)
        #expect(cloud.record(root)?.shareName != nil)
        #expect(!isInShare("private", of: root), "Shared again")
    }

    enum LockedNoteChange: CaseIterable {
        case none, mine, theirs, theirsToAnotherPicture
    }

    /// The phone, where the picture was linked and then trashed, still holds the note's links as they were.
    @Test(arguments: LockedNoteChange.allCases)
    func aFileMyOtherDevicePutsInAPicturesPlaceStaysOutWhileTheNoteIsLockedHere(_ change: LockedNoteChange) async throws {
        let key = NoteKey.unstretched(salt: 1)
        let keys = NoteKeyring([key])
        let phone = try await phoneSharingALockedNote(key, keys)
        defer { phone.cleanUp() }
        let tablet = await startTablet(key)
        defer { tablet.cleanUp() }
        let root = try #require(cloud.fileID("Plan.md"))
        try phone.write("photo", "photo.png")
        try seal("Plan\n\n![](map.png) ![](photo.png)\n", on: phone, with: key)
        await phone.sync()
        await phone.sync()
        #expect(pathsInShare(of: root) == ["map.png", "photo.png"])
        _ = try await trash("map.png", on: phone)
        keys.removeAll()
        await tablet.sync()
        #expect(tablet.read("map.png") == nil)

        switch change {
        case .none: break
        case .mine: try seal("Plan\n\n![](photo.png)\n", on: tablet, with: key)
        case .theirs: try participantSaves(LockedNoteEnvelope.seal(Data("Edited\n\n![](map.png) ![](photo.png)\n".utf8), with: key), as: root)
        case .theirsToAnotherPicture: _ = cloud.delete(try #require(cloud.fileID("photo.png")))
        }
        await tablet.sync()
        try tablet.write("private", "map.png")
        await tablet.sync()
        await tablet.sync()
        await phone.sync()
        await phone.sync()
        #expect(phone.read("map.png") == "private")
        #expect(!isInShare("private", of: root), "Locked")
        await unlock(phone, keys, with: key)

        #expect(!isInShare("private", of: root), "Unlocked")
    }
}
