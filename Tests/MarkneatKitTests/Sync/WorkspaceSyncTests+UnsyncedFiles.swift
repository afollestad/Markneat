import Foundation
import MarkneatTestSupport
import Testing

@testable import MarkneatKit

/// Files here that never synced, where a record of a share arrives under their name.
extension WorkspaceSyncTests {
    /// Mac B, offline, has a picture of its own by the name Mac A pastes one under into a shared note. `isOthers`: someone
    /// the note is shared with replaces Mac A's before Mac B hears of it.
    @Test(arguments: [false, true])
    func aPictureNamedLikeOneInAShareStaysOutOfIt(isOthers: Bool) async throws {
        let root = try await sharePlanInTrip()
        try macB.write("private", "Trip/image.png")
        try macB.write("![](image.png)\n", "Trip/Mine.md")
        try macA.write("shared", "Trip/image.png")
        try macA.write("# Plan\n\n![](image.png)\n", "Trip/Plan.md")
        await macA.sync()
        await macA.sync()
        if isOthers {
            try participantSaves(Data("theirs".utf8), as: try #require(cloud.fileID("Trip/image.png")))
        }
        await macB.sync()
        await settle()

        let shared = isOthers ? "theirs" : "shared"
        #expect(contentsInShare(of: root) == [shared])
        for mac in [macA, macB] {
            #expect(mac.read(isOthers ? "Trip/image 2.png" : "Trip/image.png") == shared)
            #expect(mac.read(isOthers ? "Trip/image.png" : "Trip/image (Conflict).png") == "private")
        }
    }

    /// The picture goes up before the version of the note that shows it, and Mac B fetches in between, its first since the
    /// share began unless `isShareKnown`.
    @Test(arguments: [false, true])
    func aPictureNamedLikeOneAboutToJoinAShareStaysOutOfIt(isShareKnown: Bool) async throws {
        try macA.write("# Plan\n", "Trip/Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Trip/Plan.md")
        if isShareKnown {
            await settle()
        }
        try macB.write("private", "Trip/image.png")
        try macB.write("![](image.png)\n", "Trip/Mine.md")
        try macA.write("shared", "Trip/image.png")
        await macA.sync()
        await macB.sync()
        try macA.write("# Plan\n\n![](image.png)\n", "Trip/Plan.md")
        await macA.sync()
        await macA.sync()
        await macB.sync()
        await settle()

        #expect(!contentsInShare(of: root).contains("private"))
        #expect(macB.read("Trip/image (Conflict).png") == "private")
    }

    /// Mac A pastes one under its name before hearing of it; of the share too when it `forgets`, the picture coming before
    /// the note as "file-0" and after it as "file-z".
    @Test(arguments: [false, true], [(name: "file-0", fetchesFirst: false), ("file-0", true), ("file-z", false), ("file-z", true)])
    func aPrivatePictureStaysOutWhereOneIsPastedIntoASharedNote(forgets: Bool, picture: (name: String, fetchesFirst: Bool)) async throws {
        let root = try await sharePlanInTrip()
        if forgets {
            macA.sync.forgetToMerge(.notes, refetching: true)
        }
        cloud.plantPicture(picture.name, at: "Trip/image.png", holding: "private")
        try macA.write("pasted", "Trip/image.png")
        try macA.write("# Plan\n\n![](image.png)\n", "Trip/Plan.md")
        if picture.fetchesFirst {
            await macA.sync.syncNow()
        }
        await settle()

        #expect(!contentsInShare(of: root).contains("private"))
        for mac in [macA, macB] {
            #expect(mac.read("Trip/image.png") == "private")
            #expect(mac.read("Trip/image (Conflict).png") == "pasted")
        }
    }

    @Test
    func aPictureSomeoneAddedKeepsItsNameWhenTheAppEndsDuringTheFetch() async throws {
        let root = try await sharePlanInTrip()
        participantAdds("photo", at: "Trip/photo.png", to: root)
        let store = try #require(macA.sync.store).directory
        let saved = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: saved) }
        macA.transport.failsSends = true
        macA.transport.afterDelivering = { [transport = macA.transport] in
            transport.afterDelivering = nil
            try? FileManager.default.copyItem(at: store, to: saved)
        }
        await macA.sync.syncNow()
        await macA.restart { _ in
            _ = try? FileManager.default.replaceItemAt(store, withItemAt: saved)
        }
        await settle()

        #expect(contentsInShare(of: root) == ["photo"])
        #expect(pathsInShare(of: root) == ["Trip/photo.png"])
        #expect(macA.read("Trip/photo 2.png") == nil)
    }

    @Test
    func thePictureBothMacsHaveStaysOne() async throws {
        await syncBoth()
        for mac in [macA, macB] {
            try mac.write("pic", "image.png")
        }
        await settle()

        #expect([macA, macB].map { $0.files().keys.sorted() } == [["Welcome.md", "image.png"], ["Welcome.md", "image.png"]])
        #expect(cloud.files(in: .notes).count == 2)
    }

    /// Mac B's sends fail as it hears of Mac A's note, or work before Mac A shares it.
    @Test(arguments: [false, true])
    func aNoteNamedLikeOneAboutToBeSharedStaysOutOfTheShare(sends: Bool) async throws {
        try macB.write("PIN 1234\n", "Meeting.md")
        try macA.write("for you\n", "Meeting.md")
        await macA.sync()
        macB.transport.failsSends = !sends
        await macB.sync()
        macB.transport.failsSends = false
        let root = try await shareFromMacA("Meeting.md")
        await settle()

        #expect(cloud.record(root)?.content?.data() == Data("for you\n".utf8))
        #expect([macA, macB].map { $0.read("Meeting (Conflict from Mac B).md") } == ["PIN 1234\n", "PIN 1234\n"])
    }

    /// What's typed once the names were settled stays out of Mac A's note.
    @Test
    func anOpenNoteSetAsideKeepsItsWindowAndItsPin() async throws {
        try macB.write("# Meeting\n\nmine\n", "Meeting.md")
        macB.host.pins[.notes] = ["Meeting.md"]
        macB.sync.setPinnedPaths(["Meeting.md"], in: .notes)
        let session = DocumentSession(url: macB.folder().appendingPathComponent("Meeting.md"))
        await session.open()
        try macA.write("for you\n", "Meeting.md")
        await macA.sync()
        await macB.sync()
        let copy = "Meeting (Conflict from Mac B).md"
        try await waitUntil { session.url.lastPathComponent == copy }
        session.edit { $0.setBody("mine, longer") }
        await session.flush()
        await settle()

        for mac in [macA, macB] {
            #expect(mac.read("Meeting.md") == "for you\n")
            #expect(mac.read(copy) == "# Meeting\n\nmine, longer\n")
            #expect(mac.host.pins[.notes] == [copy])
        }
        await session.close()
    }

    @Test
    func aNoteSetAsideForOneInOtherCapitalsKeepsItsPin() async throws {
        try macB.write("mine\n", "meeting.md")
        macB.host.pins[.notes] = ["meeting.md"]
        macB.sync.setPinnedPaths(["meeting.md"], in: .notes)
        try macA.write("theirs\n", "Meeting.md")
        await macA.sync()
        await macB.sync.syncNow()
        await settle()

        #expect(macB.read("Meeting.md") == "theirs\n")
        let copy = try #require(macB.files().first { $0.value == "mine\n" }?.key)
        #expect([macA, macB].map { $0.host.pins[.notes] } == [[copy], [copy]])
    }

    @Test
    func aWindowHearingItsNoteWasSetAsideTakesNothingOfTheOnesNowThere() async throws {
        for mac in [macA, macB] {
            try mac.write(mac === macA ? "for you\n" : "mine\n", "Meeting.md")
            mac.host.pins[.notes] = ["Meeting.md"]
            mac.sync.setPinnedPaths(["Meeting.md"], in: .notes)
        }
        await macA.sync()
        _ = try await shareFromMacA("Meeting.md")
        await macA.sync()
        await macB.sync()
        let copy = "Meeting (Conflict from Mac B).md"
        let pinned = macB.sync.store?.state.pinnedPaths
        #expect(macB.read(copy) == "mine\n")

        macB.sync.sharedItemMoved(from: "Meeting.md", to: copy, in: .notes)

        #expect(macB.sync.store?.state.pinnedPaths == pinned)
        #expect(macB.sync.sharedNotes[.notes]?.keys.sorted() == ["Meeting.md"])
    }

    /// Mac A made the workspace again in iCloud, where the note's old name is a shared one's now.
    @Test
    func aNoteChangedWhileItsWorkspaceWasKeptApartStaysOutOfTheShare() async throws {
        try macA.write("private\n", "Untitled.md")
        try await keepNotesApart()
        try macA.move("Untitled.md", to: "Money.md")
        await macA.sync()
        await macA.sync()
        try macA.write("for you\n", "Untitled.md")
        await macA.sync()
        let root = try await shareFromMacA("Untitled.md")
        try macB.write("private\nPIN 1234\n", "Untitled.md")
        await macB.sync.syncAgain(.notes)
        await settle()

        #expect(cloud.record(root)?.content?.data() == Data("for you\n".utf8))
        #expect(macB.files().values.contains("private\nPIN 1234\n"))
    }

    @Test
    func aPictureReplacedWhileItsWorkspaceWasKeptApartStaysOutOfTheShare() async throws {
        try macA.write("holiday", "Trip/image.png")
        try macA.write("# Plan\n\n![](image.png)\n", "Trip/Plan.md")
        try await keepNotesApart()
        let root = try await shareFromMacA("Trip/Plan.md")
        await macA.sync()
        try macB.write("passport", "Trip/image.png")
        await macB.sync()
        await macB.sync.syncAgain(.notes)
        await settle()

        #expect(contentsInShare(of: root) == ["holiday"])
        #expect(macB.files().values.contains("passport"))
    }

    /// Mac B's copy is the one before Mac A's last edit.
    @Test(arguments: ["Trip/Plan.md", "Trip/image.png"])
    func aCopyThatMissedAnEditLeavesTheSharedFileItsName(path: String) async throws {
        try macA.write("pic", "Trip/image.png")
        try macA.write("# Plan\n\n![](image.png)\n", "Trip/Plan.md")
        await syncBoth()
        let newer = "# Plan, newer\n\n![](image.png)\n"
        try await keepNotesApart {
            try macA.write(newer, path)
            await macA.sync()
        }
        _ = try await shareFromMacA("Trip/Plan.md")
        await macA.sync()
        let id = cloud.fileID(path)
        await macB.sync.syncAgain(.notes)
        await settle()

        #expect(cloud.fileID(path) == id)
        #expect([macA, macB].map { $0.read(path) } == [newer, newer])
    }

    /// iCloud loses the workspace, which both Macs keep, and Mac A syncs it again.
    private func keepNotesApart(once ready: () async throws -> Void = {}) async throws {
        _ = try macB.registry.create(named: "Work")
        await settle()
        try await ready()
        _ = cloud.deleteZone(.workspace(.notes))
        await macA.sync()
        await macB.sync()
        await macA.sync.syncAgain(.notes)
        await macA.sync()
        await macA.sync()
    }

    /// Mac B renamed the note Mac A shares since, and made one of its own under its old name.
    @Test
    func aNoteMadeWhereARenamedOneWasStaysOutOfTheShare() async throws {
        try macA.write("for you\n", "Meeting.md")
        try await keepNotesApart {
            macB.transport.failsSends = true
            macB.transport.failsFetch = true
            try macB.move("Meeting.md", to: "Party.md")
            await macB.sync()
            try macB.write("PIN 1234\n", "Meeting.md")
            await macB.sync()
            macB.transport.failsSends = false
            macB.transport.failsFetch = false
        }
        let root = try await shareFromMacA("Meeting.md")
        await macB.sync.syncAgain(.notes)
        await settle()

        #expect(cloud.record(root)?.content?.data() == Data("for you\n".utf8))
        #expect(macB.files().values.contains("PIN 1234\n"))
    }

    /// With the same contents too: taken for theirs, the note would send them what's typed in it later.
    @Test(arguments: ["guess\n", "secret\n"])
    func aNoteSomeoneElseNamesARecordAfterStaysOutOfTheShare(contents: String) async throws {
        let root = try await sharePlanInTrip()
        try macA.write("secret\n", "Trip/Diary.md")
        participantAdds(contents, at: "Trip/Diary.md", to: root)
        await macA.sync.syncNow()
        await settle()
        try macA.write("secret, more\n", "Trip/Diary.md")
        await settle()

        #expect(contentsInShare(of: root) == [contents])
        for mac in [macA, macB] {
            #expect(mac.read("Trip/Diary.md") == "secret, more\n")
            #expect(mac.read("Trip/Diary 2.md") == contents)
        }
    }

    /// Mac B once synced the note there, so it's the same one, edited since.
    @Test(arguments: [false, true])
    func aSharedNoteEditedAsItsMacForgotTheZoneStaysOne(isOthers: Bool) async throws {
        let root = try await sharePlanInTrip()
        if isOthers {
            try participantSaves(Data("# Plan\n\ntheirs\n".utf8), as: root)
            await settle()
        }
        macB.sync.forgetToMerge(.notes, refetching: true)
        let edited = (macB.read("Trip/Plan.md") ?? "") + "\nmine\n"
        try macB.write(edited, "Trip/Plan.md")
        await settle()

        #expect(cloud.fileID("Trip/Plan.md") == root)
        for mac in [macA, macB] {
            #expect(mac.files().keys.filter { $0.hasPrefix("Trip/") } == ["Trip/Plan.md"])
            #expect(mac.read("Trip/Plan.md") == edited)
        }
    }

    /// Mac B's next fetch comes before its next compare, as when the person comes back to Markneat.
    @Test(arguments: ["Trip/Plan.md", "Trip/image.png"])
    func aSharedFilePutBackAsAnEditArrivesStaysOne(path: String) async throws {
        try macA.write("pic", "Trip/image.png")
        try macA.write("# Plan\n\n![](image.png)\n", "Trip/Plan.md")
        await syncBoth()
        _ = try await shareFromMacA("Trip/Plan.md")
        await settle()
        let id = try #require(cloud.fileID(path))
        let aside = macB.profile.applicationSupportDirectory.appendingPathComponent("aside")
        try FileManager.default.moveItem(at: macB.folder().appendingPathComponent(path), to: aside)
        macB.transport.failsSends = true
        await macB.sync()
        macB.transport.failsSends = false
        try participantSaves(Data("theirs\n".utf8), as: id)
        try putBack(aside, path, on: macB)
        await macB.sync.syncNow()
        await settle()

        #expect(cloud.fileID(path) == id)
        #expect(macB.files().keys.filter { $0.hasPrefix("Trip/") }.sorted() == ["Trip/Plan.md", "Trip/image.png"])
        #expect(macB.read(path) == "theirs\n")
    }

    /// The person agreed to stop sharing it, which hasn't gone out as an edit to it arrives.
    @Test(arguments: [false, true])
    func aNoteMadeWhereATrashedSharedOneWasStaysOutOfTheShare(isOthers: Bool) async throws {
        try macA.write("# Plan\n", "Untitled.md")
        await syncBoth()
        let root = try await shareFromMacA("Untitled.md")
        await settle()
        macB.transport.failsSends = true
        macB.transport.failsFetch = true
        _ = try await trash("Untitled.md", on: macB)
        macB.transport.failsSends = false
        macB.transport.failsFetch = false
        try macB.write("PIN 1234\n", "Untitled.md")
        if isOthers {
            try participantWrites("# Plan\n\ntheirs\n", "Untitled.md")
        } else {
            try macA.write("# Plan\n\nmine\n", "Untitled.md")
            await macA.sync()
        }
        await macB.sync.syncNow()
        await settle()

        #expect(cloud.record(root)?.content?.data() != Data("PIN 1234\n".utf8))
        #expect(macB.files().values.contains("PIN 1234\n"))
    }

    /// Too large to be sent with its record, so nothing else reads it again before it goes.
    @Test
    func aNoteEditedSinceItWasComparedIsSentAsItIsOnceMovedAside() async throws {
        let rest = String(repeating: "x line\n", count: 90_000)
        await syncBoth()
        try macB.write("one\n" + rest, "Meeting.md")
        await macB.sync.reconcile(.notes)
        try macA.write("A\n", "Meeting.md")
        await macA.sync()
        try macB.write("two\n" + rest, "Meeting.md")
        await macB.sync.syncNow()
        await settle()

        let moved = try #require(cloud.fileID("Meeting (Conflict from Mac B).md"))
        let sent = cloud.record(moved).flatMap { SyncPayloads.decode(SyncPayloads.File.self, from: $0.payload) }
        #expect(sent?.digest == SyncDigest.of(Data(("two\n" + rest).utf8)))
    }

    @Test
    func aPictureEditedAsItsMacForgotTheZoneStaysOne() async throws {
        try macA.write("pic", "image.png")
        await syncBoth()
        macB.sync.forgetToMerge(.notes, refetching: true)
        try macB.write("pic, cropped", "image.png")
        await settle()

        for mac in [macA, macB] {
            #expect(mac.files().filter { $0.key != "Welcome.md" } == ["image.png": "pic, cropped"])
        }
    }

    /// Mac B once synced its note there as another record, which arrives after theirs.
    @Test
    func aPrivateNoteItsMacForgotTheZoneOfStaysOutOfTheShare() async throws {
        try macA.write("secret\n", "Trip/Diary.md")
        let root = try await sharePlanInTrip()
        let diary = try #require(cloud.fileID("Trip/Diary.md"))
        macB.sync.forgetToMerge(.notes, refetching: true)
        try macB.write("secret, more\n", "Trip/Diary.md")
        participantAdds("guess\n", at: "Trip/Diary.md", to: root, name: "file-0")
        await macB.sync()
        await settle()

        #expect(contentsInShare(of: root) == ["guess\n"])
        #expect(cloud.record(diary)?.content?.data() == Data("secret, more\n".utf8))
        for mac in [macA, macB] {
            #expect(mac.files().values.filter { $0.hasPrefix("secret") } == ["secret, more\n"])
        }
    }

    /// The picture there once was another record as Mac B forgot the zone, agreed as a new one since, then deleted.
    @Test
    func aPictureMadeWhereAForgottenOneWasStaysOutOfTheShare() async throws {
        let root = try await sharePlanInTrip()
        let image = macA.folder().appendingPathComponent("Trip/image.png")
        try macA.write("old", "Trip/image.png")
        await settle()
        let forgotten = cloud.fileID("Trip/image.png")
        try FileManager.default.removeItem(at: image)
        await macA.sync()
        try macA.write("old", "Trip/image.png")
        await macA.sync()
        #expect(cloud.fileID("Trip/image.png") != forgotten)
        macB.sync.forgetToMerge(.notes, refetching: true)
        await settle()
        try FileManager.default.removeItem(at: image)
        await settle()
        #expect(macB.read("Trip/image.png") == nil)

        try macB.write("private", "Trip/image.png")
        try macA.write("shared", "Trip/image.png")
        try macA.write("# Plan\n\n![](image.png)\n", "Trip/Plan.md")
        await macA.sync()
        await macA.sync()
        await macB.sync()
        await settle()

        #expect(contentsInShare(of: root) == ["shared"])
        #expect(macB.files().values.contains("private"))
    }

    @Test
    func aSharedNoteStaysOneOnceItsMacsRecordsAreDamaged() async throws {
        let root = try await sharePlanInTrip()
        try participantSaves(Data("# Plan\n\ntheirs\n".utf8), as: root)
        await settle()
        await restartWithDamagedRecords(macB)
        await settle()

        #expect(cloud.fileID("Trip/Plan.md") == root)
        #expect(macB.files().keys.filter { $0.hasPrefix("Trip/") } == ["Trip/Plan.md"])
    }

    /// Its files were there before its first sync, as on one set up from a backup.
    @Test
    func aNewMacTakesTheSharedNoteItHasForTheSameOne() async throws {
        let root = try await sharePlanInTrip()
        try participantSaves(Data("# Plan\n\ntheirs\n".utf8), as: root)
        await settle()
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        try macC.write("# Plan\n\ntheirs\n", "Trip/Plan.md")
        await macC.start()
        await macC.sync()
        await macC.sync()

        #expect(macC.files().keys.filter { $0.hasPrefix("Trip/") } == ["Trip/Plan.md"])
        #expect(cloud.fileID("Trip/Plan.md") == root)
    }

    func sharePlanInTrip() async throws -> SyncRecordID {
        try macA.write("# Plan\n", "Trip/Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Trip/Plan.md")
        await settle()
        return root
    }

    /// What the files in `root`'s share hold, but for the note's own text.
    func contentsInShare(of root: SyncRecordID) -> [String] {
        cloud.records.values.filter { $0.parent == root.name }
            .compactMap { $0.content?.data().flatMap { String(bytes: $0, encoding: .utf8) } }.sorted()
    }
}
