import Foundation
import Testing

@testable import MarkneatKit

/// Whose links bring files into a locked note's share, whose text sync can read only while it's unlocked, and what of them
/// is kept (`SyncBaseStore.KeptLinks`).
extension WorkspaceSyncTests {
    /// A phone with the locked note `Plan.md`, shared from it.
    func phoneSharingALockedNote(_ key: NoteKey, _ keys: NoteKeyring) async throws -> SyncTestMac {
        let phone = SyncTestMac(cloud: cloud, name: "iPhone", keys: keys)
        await phone.start()
        try phone.write("private", "Taxes.pdf")
        try phone.write("map", "map.png")
        try seal("Plan\n", on: phone, with: key)
        await phone.sync()
        try await share(on: phone, keys)
        return phone
    }

    func seal(_ text: String, on phone: SyncTestMac, with key: NoteKey, at path: String = "Plan.md") throws {
        try LockedNoteEnvelope.seal(Data(text.utf8), with: key).write(to: phone.folder().appendingPathComponent(path))
    }

    func share(on phone: SyncTestMac, _ keys: NoteKeyring) async throws {
        _ = try await phone.sync.shareNote(at: "Plan.md", in: .notes, unsavedNotes: [], rewrites: phone.rewrites) { note in
            try shareLikeTheService(note)
        }
        await phone.sync()
        await phone.sync()
    }

    /// Mac B's version is locked, over a plain one here, then another locked one.
    @Test
    func theAppHearsOfANoteLockedOnAnotherMacOnce() async throws {
        try macA.write("Plan\n", "Trip/Plan.md")
        await syncBoth()
        await syncBoth()
        for text in ["Plan\n", "Plan again\n"] {
            try LockedNoteEnvelope.seal(Data(text.utf8), with: .unstretched(salt: 1))
                .write(to: macB.folder().appendingPathComponent("Trip/Plan.md"))
            await macB.sync()
            await macA.sync()
        }

        #expect(macA.host.locked == ["Trip/Plan.md"])
        #expect(macB.host.locked.isEmpty)
    }

    /// A file moved alone, one in a renamed folder, and one moved here before a compare.
    @Test
    func theAppHearsOfEachFileThatMoves() async throws {
        for path in ["A.md", "Trip/B.md", "C.md"] {
            try macA.write(path + "\n", path)
        }
        await syncBoth()
        await syncBoth()
        try macB.move("A.md", to: "A2.md")
        try macB.move("Trip", to: "Journey")
        try macA.move("C.md", to: "C2.md")
        await macB.sync()
        await macA.sync()

        #expect(macA.host.moved.sorted() == ["A.md > A2.md", "C.md > C2.md", "Trip/B.md > Journey/B.md"])
    }

    /// Locked, the note keeps no agreed text to compare with, and a version that arrives can't be read until it opens.
    @Test
    func aLinkArrivingInALockedNoteBringsNoFileInOnceItOpens() async throws {
        let key = NoteKey.unstretched(salt: 1)
        let keys = NoteKeyring([key])
        let phone = try await phoneSharingALockedNote(key, keys)
        defer { phone.cleanUp() }
        let root = try #require(cloud.fileID("Plan.md"))

        keys.removeAll()
        try participantSaves(LockedNoteEnvelope.seal(Data("Plan\n\n![](Taxes.pdf)\n".utf8), with: key), as: root)
        await phone.sync()
        keys.add(key)
        await phone.sync.notesWillOpen()
        phone.sync.notesUnlocked()
        await phone.sync()
        #expect(parent(of: "Taxes.pdf") == nil)

        try seal("Plan\n\n![](Taxes.pdf) ![](map.png)\n", on: phone, with: key)
        await phone.sync()
        await phone.sync()
        #expect(parent(of: "Taxes.pdf") == nil)
        #expect(parent(of: "map.png") == root.name)
    }

    /// Renamed while it was open, but not compared before it locked.
    @Test
    func aFileAddedWhereAnotherPersonsLinkInALockedNoteLeadsStaysOutOnceItsFolderIsRenamed() async throws {
        let key = NoteKey.unstretched(salt: 1)
        let keys = NoteKeyring([key])
        let phone = try await phoneSharingALockedNote(key, keys)
        defer { phone.cleanUp() }
        let root = try #require(cloud.fileID("Plan.md"))
        try phone.write("other", "Receipts/Other.txt")
        try participantSaves(LockedNoteEnvelope.seal(Data("![](Receipts/Taxes.pdf)\n".utf8), with: key), as: root)
        await phone.sync()
        await phone.sync()

        try rename("Receipts", to: "2026", following: "Plan.md", on: phone)
        keys.removeAll()
        await phone.sync()
        keys.add(key)
        await phone.sync.notesWillOpen()
        phone.sync.notesUnlocked()
        await phone.sync()
        try phone.write("private", "2026/Taxes.pdf")
        await phone.sync()
        await phone.sync()

        #expect(cloud.record(root)?.shareName != nil)
        #expect(cloud.fileID("2026/Taxes.pdf") != nil)
        #expect(pathsInShare(of: root).isEmpty)
    }

    /// Another note's `image.png` was renamed so too, as each folder's pictures get the same names.
    @Test
    func aLinkArrivingInALockedNoteBringsNoFileInThoughAnotherNotesTookItsName() async throws {
        let key = NoteKey.unstretched(salt: 1)
        let keys = NoteKeyring([key])
        let phone = try await phoneSharingALockedNote(key, keys)
        defer { phone.cleanUp() }
        let root = try #require(cloud.fileID("Plan.md"))
        for (path, text) in [
            ("assets/image.png", "mine"), ("assets/image-2.png", "private"), ("Inbox/assets/image.png", "one"), ("Home/assets/image.png", "two"),
            ("Inbox/Errands.md", "![](assets/image.png)\n"), ("Home/List.md", "![](assets/image.png)\n")
        ] {
            try phone.write(text, path)
        }
        try seal("Plan\n\n![](assets/image.png)\n", on: phone, with: key)
        await phone.sync()
        await phone.sync()
        try moveInMarkneat("Inbox/Errands.md", to: "Home", on: phone)
        await phone.sync()
        #expect(phone.read("Home/Errands.md") == "![](assets/image-2.png)\n")

        keys.removeAll()
        let text = "Plan\n\n![](assets/image.png) ![](assets/image-2.png)\n"
        try participantSaves(LockedNoteEnvelope.seal(Data(text.utf8), with: key), as: root)
        await phone.sync()
        keys.add(key)
        await phone.sync.notesWillOpen()
        phone.sync.notesUnlocked()
        await phone.sync()
        await phone.sync()

        #expect(pathsInShare(of: root) == ["assets/image.png"])
    }

    /// Deleted while no key here opens what's kept of the links. `staysLocked`: until after the file is compared.
    @Test(arguments: [true, false])
    func aFileThatTakesANameAnotherPersonFreedInALockedNoteStaysOut(staysLocked: Bool) async throws {
        let key = NoteKey.unstretched(salt: 1)
        let keys = NoteKeyring([key])
        let phone = try await phoneSharingALockedNote(key, keys)
        defer { phone.cleanUp() }
        let root = try #require(cloud.fileID("Plan.md"))
        try seal("Plan\n\n![](map.png)\n", on: phone, with: key)
        await phone.sync()
        await phone.sync()
        #expect(pathsInShare(of: root) == ["map.png"])

        keys.removeAll()
        _ = cloud.delete(try #require(cloud.fileID("map.png")))
        await phone.sync()
        #expect(phone.read("map.png") == nil)
        try phone.write("private", "map.png")
        if staysLocked {
            await phone.sync()
            await phone.sync()
        }
        keys.add(key)
        await phone.sync.notesWillOpen()
        phone.sync.notesUnlocked()
        await phone.sync()
        await phone.sync()

        #expect(cloud.fileID("map.png") != nil)
        #expect(pathsInShare(of: root).isEmpty)
    }

    /// The keys are back, but the version that came without them isn't read yet when the next one arrives.
    @Test
    func aLinkThatArrivedWithNoKeyStaysOutOnceMyOtherMacSavesTheNote() async throws {
        let key = NoteKey.unstretched(salt: 1)
        let keys = NoteKeyring([key])
        let phone = try await phoneSharingALockedNote(key, keys)
        defer { phone.cleanUp() }
        let root = try #require(cloud.fileID("Plan.md"))
        keys.removeAll()
        try participantSaves(LockedNoteEnvelope.seal(Data("Plan\n\n![](Taxes.pdf)\n".utf8), with: key), as: root)
        await phone.sync()
        await macB.start()
        await macB.sync()
        try seal("Plan, edited\n\n![](Taxes.pdf)\n", on: macB, with: key)
        await macB.sync()

        keys.add(key)
        await phone.sync.syncNow()
        await phone.sync()
        try phone.move("Taxes.pdf", to: "Taxes 2026.pdf")
        try seal("Plan, edited\n\n![](Taxes%202026.pdf)\n", on: phone, with: key)
        await phone.sync()
        await phone.sync()

        #expect(cloud.fileID("Taxes 2026.pdf") != nil)
        #expect(parent(of: "Taxes 2026.pdf") == nil)
    }

    /// The version that arrives while the note is locked is read as the keys come, before the person can add anything.
    @Test(arguments: [true, false])
    func anImageAddedRightAfterUnlockingJoins(shareEnds: Bool) async throws {
        let key = NoteKey.unstretched(salt: 1)
        let keys = NoteKeyring([key])
        let phone = try await phoneSharingALockedNote(key, keys)
        defer { phone.cleanUp() }
        let root = try #require(cloud.fileID("Plan.md"))
        keys.removeAll()
        try participantSaves(LockedNoteEnvelope.seal(Data("Plan\n\n![](Taxes.pdf)\n".utf8), with: key), as: root)
        await phone.sync()
        if shareEnds {
            try cloud.stopSharing(#require(cloud.record(root)?.shareName))
            await phone.sync()
        }

        keys.add(key)
        await phone.sync.notesWillOpen()
        try seal("Plan\n\n![](Taxes.pdf) ![](map.png)\n", on: phone, with: key)
        await phone.sync()
        if shareEnds {
            try await share(on: phone, keys)
        }
        await phone.sync()

        #expect(cloud.record(root)?.shareName != nil)
        #expect(parent(of: "map.png") == root.name)
        #expect(parent(of: "Taxes.pdf") == nil)
    }

    @Test
    func aLockedNotesLinksAreKeptSealed() async throws {
        let key = NoteKey.unstretched(salt: 1)
        let keys = NoteKeyring([key])
        let phone = try await phoneSharingALockedNote(key, keys)
        defer { phone.cleanUp() }
        let root = try #require(cloud.fileID("Plan.md"))
        let store = try #require(phone.sync.store)
        try seal("Plan\n\n![](map.png)\n", on: phone, with: key)
        await phone.sync()
        #expect(store.links(of: root)?.isSealed == true)
        #expect(store.openLinks(of: root, keys: keys)?.links.origins == ["map.png": .here])
        #expect(store.openLinks(of: root, keys: nil) == nil)

        try phone.write("Plan\n\n![](map.png)\n", "Plan.md")
        await phone.sync()
        #expect(store.links(of: root)?.isSealed == false, "As the note is, its lock removed")
        try seal("Plan\n\n![](map.png)\n", on: phone, with: key)
        await phone.sync.notesLocked([phone.folder().appendingPathComponent("Plan.md")], keys: keys)
        #expect(store.links(of: root)?.isSealed == true)
        #expect(store.openLinks(of: root, keys: keys)?.links.origins == ["map.png": .here])
    }

    /// Locked on another device, with no key here to seal them.
    @Test
    func aNoteThatArrivesLockedDropsItsReadableLinks() async throws {
        try macA.write("![](map.png)\n", "Plan.md")
        try macA.write("map", "map.png")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        let store = try #require(macA.sync.store)
        #expect(store.links(of: root)?.data.isEmpty == false)

        try participantSaves(LockedNoteEnvelope.seal(Data("![](map.png)\n".utf8), with: .unstretched(salt: 1)), as: root)
        await settle()

        #expect(store.links(of: root)?.data == Data())
        #expect(parent(of: "map.png") == root.name)
    }

    @Test
    func aNoteLockedElsewhereOnceItsShareEndsKeepsNoReadableLinks() async throws {
        try macA.write("![](map.png)\n", "Plan.md")
        try macA.write("map", "map.png")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        try cloud.stopSharing(#require(cloud.record(root)?.shareName))
        await settle()
        let store = try #require(macA.sync.store)
        #expect(store.links(of: root)?.data.isEmpty == false)

        try LockedNoteEnvelope.seal(Data("![](map.png)\n".utf8), with: .unstretched(salt: 1))
            .write(to: macB.folder().appendingPathComponent("Plan.md"))
        await settle()

        #expect(MarkdownFileStore.isLocked(macA.folder().appendingPathComponent("Plan.md")))
        #expect(store.links(of: root)?.data == Data())
    }

    /// Locked on the other Mac, with no key here, the note leaves nothing that says which link showed the picture. Once it's
    /// plain again, the picture is still this person's.
    @Test
    func aPictureJoinsTheNextShareThoughTheNoteWasLockedMeanwhile() async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        try cloud.stopSharing(#require(cloud.record(root)?.shareName))
        await settle()
        try macA.write("map", "map.png")
        try macA.write("![](map.png)\n", "Plan.md")
        await settle()

        try seal("![](map.png)\n", on: macB, with: .unstretched(salt: 1))
        await settle()
        #expect(macA.sync.store?.links(of: root)?.data == Data())
        try macB.write("![](map.png)\n", "Plan.md")
        await settle()
        _ = try await shareFromMacA("Plan.md")
        await settle()

        #expect(cloud.record(root)?.shareName != nil)
        #expect(pathsInShare(of: root) == ["map.png"])
    }

    /// The person took it out while the note was locked, and put it back as their own, then another names it.
    @Test
    func aFileTakenOutOfALockedNoteStaysOutOnceAnotherPersonNamesIt() async throws {
        try macA.write("![](Taxes.pdf)\n", "Plan.md")
        try macA.write("private", "Taxes.pdf")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        await settle()
        #expect(pathsInShare(of: root) == ["Taxes.pdf"])

        try seal("# Plan\n", on: macB, with: .unstretched(salt: 1))
        await settle()
        try macB.write("# Plan\n", "Plan.md")
        await settle()
        try putBack(await trash("Taxes.pdf", on: macA), "Taxes.pdf", on: macA)
        await settle()
        #expect(pathsInShare(of: root).isEmpty)
        try participantWrites("![](Taxes.pdf)\n", "Plan.md")
        await settle()

        #expect(pathsInShare(of: root).isEmpty)
    }

    /// The person's notes were locked as the link came, and still as the note went, or its zone (`zoneGoes`), so nothing
    /// says who added it.
    @Test(arguments: [true, false])
    func aLinkThatCameLockedBringsNoFileInOnceTheNoteGetsANewRecord(zoneGoes: Bool) async throws {
        let key = NoteKey.unstretched(salt: 1)
        let keys = NoteKeyring([key])
        let phone = SyncTestMac(cloud: cloud, name: "iPhone", keys: keys)
        defer { phone.cleanUp() }
        await phone.start()
        try phone.write("private", "Taxes.pdf")
        try LockedNoteEnvelope.seal(Data("Plan\n".utf8), with: key).write(to: phone.folder().appendingPathComponent("Plan.md"))
        await phone.sync()
        let root = try await share("Plan.md", from: phone)
        keys.removeAll()
        try participantSaves(LockedNoteEnvelope.seal(Data("![](Taxes.pdf)\n".utf8), with: key), as: root)
        await phone.sync()
        await phone.sync()

        if zoneGoes {
            _ = cloud.deleteZone(root.zone)
            await phone.sync()
            await phone.sync.syncAgain(.notes)
        } else {
            try putBack(await trash("Plan.md", on: phone), "Plan.md", on: phone)
        }
        await phone.sync()
        keys.add(key)
        await phone.sync.notesWillOpen()
        phone.sync.notesUnlocked()
        await phone.sync()
        let again = try await share("Plan.md", from: phone)

        #expect(again != root)
        #expect(cloud.record(again)?.shareName != nil)
        #expect(parent(of: "Taxes.pdf") == nil)
    }

    /// The note may be locked anywhere from then on, as in the workspace it moved to. `isDeleted`: it, not its zone.
    @Test(arguments: [true, false])
    func aNoteThatGoesLeavesNoReadableLinks(isDeleted: Bool) async throws {
        try macA.write("![](map.png)\n", "Plan.md")
        try macA.write("map", "map.png")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        try cloud.stopSharing(#require(cloud.record(root)?.shareName))
        await settle()
        let store = try #require(macA.sync.store)
        #expect(store.links(of: root)?.data.isEmpty == false)

        if isDeleted {
            try FileManager.default.removeItem(at: macA.folder().appendingPathComponent("Plan.md"))
        } else {
            _ = cloud.deleteZone(root.zone)
        }
        await macA.sync()

        #expect(store.entry(root) == nil)
        #expect(store.linkIDs(in: root.zone).isEmpty)
    }

    /// Locked here while offline, and shared, still plain, from another device.
    @Test
    func aNoteLockedHereBeforeItsShareArrivesKeepsNoReadableLinks() async throws {
        let key = NoteKey.unstretched(salt: 1)
        let keys = NoteKeyring([key])
        let phone = SyncTestMac(cloud: cloud, name: "iPhone", keys: keys)
        defer { phone.cleanUp() }
        try macA.write("![](map.png)\n", "Plan.md")
        try macA.write("map", "map.png")
        await syncBoth()
        await phone.start()
        await phone.sync()
        let root = try await shareFromMacA("Plan.md")

        try seal("![](map.png)\n", on: phone, with: key)
        await phone.sync.notesLocked([phone.folder().appendingPathComponent("Plan.md")], keys: keys)
        keys.removeAll()
        for _ in 0..<3 {
            await phone.sync()
        }

        #expect(LockedNoteEnvelope.isLocked(try #require(cloud.record(root)?.content?.data())))
        #expect(phone.sync.store?.links(of: root)?.data == Data())
    }

    /// Plain again, the note is used while the others stay locked. `isRemovedHere`: with its key, before those lock.
    @Test(arguments: [true, false])
    func anImageAddedOnceTheLockIsRemovedJoinsTheNextShare(isRemovedHere: Bool) async throws {
        let key = NoteKey.unstretched(salt: 1)
        let keys = NoteKeyring([key])
        let phone = try await phoneSharingALockedNote(key, keys)
        defer { phone.cleanUp() }
        let root = try #require(cloud.fileID("Plan.md"))
        let share = try #require(cloud.record(root)?.shareName)
        if isRemovedHere {
            cloud.stopSharing(share)
            await phone.sync()
            await phone.sync()
            try phone.write("Plan\n", "Plan.md")
            await phone.sync()
            await phone.sync.notesWillLock()
            keys.removeAll()
        } else {
            keys.removeAll()
            try participantSaves(Data("Plan\n".utf8), as: root)
            cloud.stopSharing(share)
            await phone.sync()
            await phone.sync()
        }

        try phone.write("Plan\n\n![](map.png)\n", "Plan.md")
        await phone.sync()
        try await self.share(on: phone, keys)

        #expect(cloud.record(root)?.shareName != nil)
        #expect(parent(of: "map.png") == root.name)
    }
}
