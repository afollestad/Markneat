import Foundation
import Testing

@testable import MarkneatKit

/// What joins once a locked note's links are read again, after the note, its pictures or their folders moved.
extension WorkspaceSyncTests {
    enum PrivatePicture: CaseIterable {
        case movedAPastedOneAside
        /// The note was compared as it locked, as the app does.
        case movedAComparedOneAside
        case tookTheNameOfATrashedOne
    }

    enum MoveHere: CaseIterable {
        case renamesTheFolder
        case renamesTheFolderInMarkneat
        case recapitalizesTheFolder
        case movesTheFolderIntoAnother
        case movesBothFiles
        case movesBothFilesInMarkneat
        case movesThePictureAwayAndBack
    }

    @Test(arguments: PrivatePicture.allCases, MoveHere.allCases)
    func aPrivatePictureWhereALockedNotesLinkLeadsStaysOutHoweverItMoves(_ picture: PrivatePicture, _ move: MoveHere) async throws {
        let key = NoteKey.unstretched(salt: 1)
        let keys = NoteKeyring([key])
        let phone = SyncTestMac(cloud: cloud, name: "iPhone", keys: keys)
        defer { phone.cleanUp() }
        await phone.start()
        try phone.write("Plan\n", "Trip/Plan.md")
        try seal("Plan\n", on: phone, with: key, at: "Trip/Plan.md")
        await phone.sync()
        await phone.sync()
        let root = try await share("Trip/Plan.md", from: phone)
        try await put(picture, on: phone, with: key, keys)
        #expect(phone.read("Trip/map.png") == "private")

        let folder = try await make(move, on: phone)
        await phone.sync()
        await phone.sync()
        await unlock(phone, keys, with: key)

        #expect(phone.read(folder + "/map.png") == "private")
        #expect(!isInShare("private", of: root))
    }

    @Test
    func aPictureFromAnotherDeviceJoinsOnceItsRenamedToWhereALockedNotesLinkLeads() async throws {
        let key = NoteKey.unstretched(salt: 1)
        let keys = NoteKeyring([key])
        let phone = SyncTestMac(cloud: cloud, name: "iPhone", keys: keys)
        defer { phone.cleanUp() }
        await phone.start()
        try phone.write("map", "map.png")
        try seal("Plan\n\n![](map.png)\n", on: phone, with: key)
        await phone.sync()
        await phone.sync()
        let root = try await share("Plan.md", from: phone)
        await phone.sync.notesWillLock()
        keys.removeAll()
        cloud.plantPicture("file-0", at: "better.png", holding: "better")
        await phone.sync()
        _ = try await trash("map.png", on: phone)
        try phone.move("better.png", to: "map.png")
        await phone.sync()
        await phone.sync()
        await unlock(phone, keys, with: key)

        #expect(isInShare("better", of: root))
    }

    @Test(arguments: [false, true])
    func aPictureFromAnotherDeviceJoinsOnceMovedToWhereAnOpenNotesLinkLeadsWhileAnotherIsLocked(inMarkneat: Bool) async throws {
        let key = NoteKey.unstretched(salt: 1)
        let keys = NoteKeyring([key])
        let phone = try await phoneSharingALockedNote(key, keys)
        defer { phone.cleanUp() }
        try phone.write("old", "map.png")
        try phone.write("Trip\n\n![](map.png)\n", "Trip.md")
        await phone.sync()
        await phone.sync()
        let root = try await share("Trip.md", from: phone)
        keys.removeAll()
        cloud.plantPicture("file-0", at: "New/map.png", holding: "chosen")
        await phone.sync()
        await phone.sync()
        _ = try await trash("map.png", on: phone)
        await phone.sync()
        try phone.move("New/map.png", to: "map.png")
        if inMarkneat {
            phone.sync.itemMoved(from: phone.folder().appendingPathComponent("New/map.png"), to: phone.folder().appendingPathComponent("map.png"))
        }
        await phone.sync()
        await phone.sync()

        #expect(isInShare("chosen", of: root))
    }

    enum NextToTheNote: CaseIterable {
        case pastedBefore
        case itsFolderRenamedBefore
        case itsFolderRenamedAfter
    }

    /// Pasted pictures share a name, so the link leads to the one there; Markneat can't take its own along without the key.
    @Test(arguments: NextToTheNote.allCases)
    func aPrivatePictureStaysOutOnceALockedNoteIsMovedBesideIt(_ picture: NextToTheNote) async throws {
        let key = NoteKey.unstretched(salt: 1)
        let keys = NoteKeyring([key])
        let phone = SyncTestMac(cloud: cloud, name: "iPhone", keys: keys)
        defer { phone.cleanUp() }
        await phone.start()
        try phone.write("map", "Trip/assets/image.png")
        try phone.write("Other\n", "Tour/Other.md")
        if picture != .pastedBefore {
            try phone.write("private", "Tour/assets/image.png")
        }
        try seal("Plan\n\n![](assets/image.png)\n", on: phone, with: key, at: "Trip/Plan.md")
        await phone.sync()
        await phone.sync()
        let root = try await share("Trip/Plan.md", from: phone)
        await phone.sync()
        await phone.sync.notesWillLock()
        keys.removeAll()
        if picture == .pastedBefore {
            try phone.write("private", "Tour/assets/image.png")
            await phone.sync()
        }
        if picture == .itsFolderRenamedBefore {
            try await rename("Tour", to: "Year", on: phone)
        }
        let folder = picture == .itsFolderRenamedBefore ? "Year" : "Tour"
        try moveInMarkneat("Trip/Plan.md", to: folder, on: phone)
        await phone.sync()
        await phone.sync()
        if picture == .itsFolderRenamedAfter {
            try await rename("Tour", to: "Year", on: phone)
        }
        await unlock(phone, keys, with: key)

        #expect(phone.read((picture == .pastedBefore ? "Tour" : "Year") + "/assets/image.png") == "private")
        #expect(!isInShare("private", of: root))
    }

    @Test(arguments: [false, true], [false, true])
    func aPrivatePictureStaysOutOnceItsFolderTakesTheNameOfTheOneALockedNoteLeft(noteMovesFirst: Bool, relaunched: Bool) async throws {
        let key = NoteKey.unstretched(salt: 1)
        let keys = NoteKeyring([key])
        let phone = SyncTestMac(cloud: cloud, name: "iPhone", keys: keys)
        defer { phone.cleanUp() }
        await phone.start()
        try phone.write("map", "Trip/assets/image.png")
        try phone.write("Other\n", "Tour/Other.md")
        try phone.write("private", "Tour/assets/image.png")
        try seal("Plan\n\n![](assets/image.png)\n", on: phone, with: key, at: "Trip/Plan.md")
        await phone.sync()
        await phone.sync()
        let root = try await share("Trip/Plan.md", from: phone)
        await phone.sync()
        await phone.sync.notesWillLock()
        keys.removeAll()
        if noteMovesFirst {
            try moveInMarkneat("Trip/Plan.md", to: "Tour", on: phone)
            await phone.sync()
        }
        try await rename("Trip", to: "Old", on: phone)
        try await rename("Tour", to: "Trip", on: phone)
        if !noteMovesFirst {
            try moveInMarkneat("Old/Plan.md", to: "Trip", on: phone)
            await phone.sync()
        }
        await phone.sync()
        if relaunched {
            await phone.restart()
        }
        await unlock(phone, keys, with: key)

        #expect(phone.read("Trip/assets/image.png") == "private")
        #expect(!isInShare("private", of: root))
    }

    @Test
    func aPrivatePictureStaysOutOnceAnotherDeviceRenamesItsFolderToWhereALockedNotesLinkLeads() async throws {
        let key = NoteKey.unstretched(salt: 1)
        let keys = NoteKeyring([key])
        let phone = SyncTestMac(cloud: cloud, name: "iPhone", keys: keys)
        defer { phone.cleanUp() }
        await phone.start()
        try phone.write("map", "Pics/map.png")
        try seal("Plan\n\n![](Pics/map.png)\n", on: phone, with: key)
        await phone.sync()
        await phone.sync()
        let root = try await share("Plan.md", from: phone)
        await phone.sync.notesWillLock()
        keys.removeAll()
        try phone.write("private", "Work/map.png")
        await phone.sync()
        await phone.sync()
        let tablet = await startTablet(key)
        defer { tablet.cleanUp() }
        for (old, new) in [("Pics", "Old"), ("Work", "Pics")] {
            try await rename(old, to: new, on: tablet)
            await phone.sync()
        }
        await phone.sync()
        await unlock(phone, keys, with: key)

        #expect(phone.read("Pics/map.png") == "private")
        #expect(!isInShare("private", of: root))
    }

    private func rename(_ old: String, to new: String, on mac: SyncTestMac) async throws {
        try mac.move(old, to: new)
        await mac.sync()
        await mac.sync()
    }

    /// The listing spells its folder as it is on disk, which looks like a move of it.
    @Test
    func aPrivatePictureSentToAFolderAsCapitalizedBeforeStaysOut() async throws {
        try macA.write("Plan\n", "Trip/Plan.md")
        await syncBoth()
        let root = try await share("Trip/Plan.md", from: macA)
        await macB.sync()
        try macA.move("Trip", to: "TRIP")
        await macA.sync()
        await macA.sync()
        try macA.write("pasted", "TRIP/map.png")
        try macA.write("Plan\n\n![](map.png)\n", "TRIP/Plan.md")
        await macA.sync.reconcile(.notes)
        cloud.plantPicture("file-0", at: "Trip/map.png", holding: "private")
        await macA.sync.syncNow()
        await macA.sync()
        await macA.sync()

        #expect(macA.read("TRIP/map.png") == "private")
        #expect(!isInShare("private", of: root))
    }

    private func put(_ picture: PrivatePicture, on phone: SyncTestMac, with key: NoteKey, _ keys: NoteKeyring) async throws {
        try phone.write("map", "Trip/map.png")
        try seal("Plan\n\n![](map.png)\n", on: phone, with: key, at: "Trip/Plan.md")
        switch picture {
        case .movedAPastedOneAside:
            break
        case .movedAComparedOneAside:
            await phone.sync.notesWillLock()
        case .tookTheNameOfATrashedOne:
            await phone.sync()
            await phone.sync()
            _ = try await trash("Trip/map.png", on: phone)
            await phone.sync()
        }
        keys.removeAll()
        cloud.plantPicture("file-0", at: "Trip/map.png", holding: "private")
        await phone.sync()
        await phone.sync()
    }

    /// The folder the note and picture end up in.
    private func make(_ move: MoveHere, on phone: SyncTestMac) async throws -> String {
        let tell = { (old: String, new: String) in
            phone.sync.itemMoved(from: phone.folder().appendingPathComponent(old), to: phone.folder().appendingPathComponent(new))
        }
        switch move {
        case .renamesTheFolder, .renamesTheFolderInMarkneat:
            try phone.move("Trip", to: "Tour")
            if move == .renamesTheFolderInMarkneat {
                tell("Trip", "Tour")
            }
            return "Tour"
        case .recapitalizesTheFolder:
            try phone.move("Trip", to: "TRIP")
            return "TRIP"
        case .movesTheFolderIntoAnother:
            try makeFolder("Year", on: phone)
            try phone.move("Trip", to: "Year/Trip")
            return "Year/Trip"
        case .movesBothFiles, .movesBothFilesInMarkneat:
            try makeFolder("Tour", on: phone)
            for name in ["Plan.md", "map.png"] {
                try phone.move("Trip/" + name, to: "Tour/" + name)
                if move == .movesBothFilesInMarkneat {
                    tell("Trip/" + name, "Tour/" + name)
                }
            }
            return "Tour"
        case .movesThePictureAwayAndBack:
            try phone.move("Trip/map.png", to: "Trip/other.png")
            await phone.sync()
            await phone.sync()
            try phone.move("Trip/other.png", to: "Trip/map.png")
            return "Trip"
        }
    }

    private func makeFolder(_ name: String, on phone: SyncTestMac) throws {
        try FileManager.default.createDirectory(at: phone.folder().appendingPathComponent(name), withIntermediateDirectories: true)
    }
}
