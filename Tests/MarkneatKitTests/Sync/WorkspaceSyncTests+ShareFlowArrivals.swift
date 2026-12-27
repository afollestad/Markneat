import Foundation
import Testing
@testable import MarkneatKit

/// Another Mac's files arriving as a note is shared.
extension WorkspaceSyncTests {
    /// Mac A last heard from iCloud before Mac B's note came, and hears of it before the person picks whom to share its own
    /// with, or as that syncs.
    @Test(arguments: [false, true], [false, true])
    func sharingANoteNamedLikeAnothersSharesThatNote(isSynced: Bool, hearsFirst: Bool) async throws {
        await syncBoth()
        for mac in [macA, macB] {
            try mac.write(mac === macA ? "for you\n" : "PIN 1234\n", "Meeting.md")
        }
        if isSynced {
            macA.transport.failsFetch = true
            await macA.sync()
            macA.transport.failsFetch = false
        }
        await macB.sync()
        let note = try #require(await macA.sync.noteToShare(at: "Meeting.md", in: .notes))
        if hearsFirst {
            await macA.sync()
        }
        let title = try await macA.sync.shareNote(note, unsavedNotes: [], rewrites: macA.rewrites) { note in
            _ = try shareLikeTheService(note)
            return note.title
        }
        await settle()

        // The people invited see it.
        #expect(!title.contains("Mac A"))
        let shared = cloud.records.values.filter { $0.shareName != nil }
        #expect(shared.map { $0.content?.data() } == [Data("for you\n".utf8)])
        #expect(macA.files().values.sorted().contains("PIN 1234\n"))
    }

    /// Both Macs made a note holding the same, so Mac A's becomes Mac B's record as it's shared.
    @Test
    func sharingANoteBothMacsMadeSharesTheOne() async throws {
        await syncBoth()
        for mac in [macA, macB] {
            try mac.write("for you\n", "Meeting.md")
        }
        await macB.sync()
        let root = try await shareFromMacA("Meeting.md")
        await settle()

        #expect(cloud.record(root)?.shareName != nil)
        #expect(cloud.files(in: .notes).count == 2)
    }

    /// Mac B trashed it and made another, which Mac A hears of only as it shares.
    @Test
    func sharingANoteThatWentSharesNoneThatTookItsName() async throws {
        await syncBoth()
        try macA.write("for you\n", "Meeting.md")
        await settle()
        let note = try #require(await macA.sync.noteToShare(at: "Meeting.md", in: .notes))
        _ = try await trash("Meeting.md", on: macB)
        try macB.write("PIN 1234\n", "Meeting.md")
        await macB.sync()

        await #expect(throws: CloudKitShareError.self) {
            _ = try await macA.sync.shareNote(note, unsavedNotes: [], rewrites: macA.rewrites) { try shareLikeTheService($0) }
        }
        #expect(macA.read("Meeting.md") == "PIN 1234\n")
        #expect(cloud.records.values.allSatisfy { $0.shareName == nil })
    }

    /// Mac B's picture takes the name of one a note shows as that's shared from Mac A, or just after a shared one shows it;
    /// outside the note's folder, a copy of it would join.
    @Test(arguments: [false, true], ["Trip/image.png", "image.png"])
    func aPictureThatTakesTheNameOfOneANoteShowsStaysOutOfItsShare(isShared: Bool, picture: String) async throws {
        let text = "# Plan\n\n![](\(picture == "image.png" ? "../" : "")image.png)\n"
        try macA.write("# Plan\n", "Trip/Plan.md")
        await syncBoth()
        let shared = isShared ? try await shareFromMacA("Trip/Plan.md") : nil
        await settle()
        try macA.write("pasted", picture)
        if !isShared {
            try macA.write(text, "Trip/Plan.md")
        }
        await macA.sync()
        // As one synced before either Mac heard of the other's does.
        let taking = cloud.plantPicture("file-0", at: picture, holding: "private")
        if isShared {
            try macA.write(text, "Trip/Plan.md")
            await macA.sync.syncNow()
        }
        let root = if let shared { shared } else { try await shareFromMacA("Trip/Plan.md") }
        await settle()

        #expect(macA.read(picture) == "private")
        #expect(cloud.record(taking)?.parent == nil)
        #expect(!contentsInShare(of: root).contains("private"))
        #expect(cloud.record(root)?.shareName != nil)
    }

    /// Mac B renamed it so before hearing of the one Mac A pasted.
    @Test
    func aPictureRenamedAsOneJustPastedIntoASharedNoteStaysOut() async throws {
        let root = try await sharePlanInTrip()
        cloud.plantPicture("file-0", at: "Trip/other.png", holding: "private")
        await settle()
        try macA.write("pasted", "Trip/image.png")
        await macA.sync()
        cloud.plantPicture("file-0", at: "Trip/image.png", holding: "private")
        try macA.write("# Plan\n\n![](image.png)\n", "Trip/Plan.md")
        await macA.sync.syncNow()
        await settle()

        #expect(macA.read("Trip/image.png") == "private")
        #expect(!contentsInShare(of: root).contains("private"))
    }

    /// Mac B's picture took the name of one Mac A had, which no shared note shows until later.
    @Test
    func aPictureThatTookANameEarlierJoinsANoteShownItSince() async throws {
        let root = try await sharePlanInTrip()
        try macA.write("mine", "Trip/image.png")
        cloud.plantPicture("file-0", at: "Trip/image.png", holding: "chosen")
        await settle()
        try macA.write("# Plan\n\n![](image.png)\n", "Trip/Plan.md")
        await settle()

        #expect(contentsInShare(of: root).contains("chosen"))
    }

    /// Autosave writes the note a while after the paste wrote the picture.
    @Test
    func aPictureThatTakesTheNameOfOnePastedBeforeItsNoteSavesStaysOut() async throws {
        let root = try await sharePlanInTrip()
        try macA.write("pasted", "Trip/image.png")
        macA.host.unsaved = [macA.folder().appendingPathComponent("Trip/Plan.md").standardizedFileURL.path]
        cloud.plantPicture("file-0", at: "Trip/image.png", holding: "private")
        await macA.sync()
        await macA.sync.reconcile(.notes)
        try macA.write("# Plan\n\n![](image.png)\n", "Trip/Plan.md")
        macA.host.unsaved = []
        await settle()

        #expect(macA.read("Trip/image.png") == "private")
        #expect(!contentsInShare(of: root).contains("private"))
    }

    /// Autosave writes the note once the compare listed the folder.
    @Test
    func aPictureThatTakesTheNameOfOnePastedStaysOutAsItsNoteSavesDuringACompare() async throws {
        let root = try await sharePlanInTrip()
        try macA.write("pasted", "Trip/image.png")
        macA.host.unsaved = [macA.folder().appendingPathComponent("Trip/Plan.md").standardizedFileURL.path]
        cloud.plantPicture("file-0", at: "Trip/image.png", holding: "private")
        await macA.sync.syncNow()
        macA.host.beforeAnswering = { [macA] in
            macA.host.beforeAnswering = nil
            macA.host.unsaved = []
            _ = try? macA.write("# Plan\n\n![](image.png)\n", "Trip/Plan.md")
        }
        await macA.sync.reconcile(.notes)
        #expect(macA.host.beforeAnswering == nil)
        await settle()

        #expect(macA.read("Trip/image.png") == "private")
        #expect(!contentsInShare(of: root).contains("private"))
    }

    @Test(arguments: [false, true])
    func aPictureThatTakesTheNameOfOneANoteShowsWhileItsShareSheetIsOpenStaysOut(isSynced: Bool) async throws {
        try macA.write("# Plan\n", "Trip/Plan.md")
        await syncBoth()
        try macA.write("pasted", "Trip/image.png")
        try macA.write("# Plan\n\n![](image.png)\n", "Trip/Plan.md")
        if isSynced {
            await macA.sync()
        }
        let note = try #require(await macA.sync.noteToShare(at: "Trip/Plan.md", in: .notes))
        cloud.plantPicture("file-0", at: "Trip/image.png", holding: "private")
        await macA.sync()
        _ = try await macA.sync.shareNote(note, unsavedNotes: [], rewrites: macA.rewrites) { try shareLikeTheService($0) }
        await settle()

        #expect(cloud.record(note.id)?.shareName != nil)
        #expect(!contentsInShare(of: note.id).contains("private"))
    }

    /// Autosave writes the link while the sheet is open, once the picture pasted for it has made way.
    @Test
    func aPictureThatTakesTheNameOfOneLinkedWhileTheShareSheetIsOpenStaysOut() async throws {
        try macA.write("# Plan\n", "Trip/Plan.md")
        await syncBoth()
        let note = try #require(await macA.sync.noteToShare(at: "Trip/Plan.md", in: .notes))
        try macA.write("pasted", "Trip/image.png")
        cloud.plantPicture("file-0", at: "Trip/image.png", holding: "private")
        await macA.sync()
        try macA.write("# Plan\n\n![](image.png)\n", "Trip/Plan.md")
        _ = try await macA.sync.shareNote(note, unsavedNotes: [], rewrites: macA.rewrites) { try shareLikeTheService($0) }
        await settle()

        #expect(macA.read("Trip/image.png") == "private")
        #expect(cloud.record(note.id)?.shareName != nil)
        #expect(!contentsInShare(of: note.id).contains("private"))
    }

    /// Both Macs' had synced, so neither was taken for the other.
    @Test
    func aPictureThatTakesTheNameOfTheSameOneJoinsAsItsNoteIsShared() async throws {
        await syncBoth()
        try macA.write("map", "Trip/image.png")
        try macA.write("# Plan\n\n![](image.png)\n", "Trip/Plan.md")
        await macA.sync()
        cloud.plantPicture("file-0", at: "Trip/image.png", holding: "map")
        let root = try await shareFromMacA("Trip/Plan.md")
        await settle()

        #expect(contentsInShare(of: root) == ["map"])
    }

    /// The shared note has a link to nothing by a name like those Markneat gives.
    @Test
    func aPictureSetAsideIsNotWhereALinkToNothingLeads() async throws {
        try macA.write("# Plan\n\n![](image%202.png)\n", "Trip/Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Trip/Plan.md")
        await settle()
        try macB.write("private", "Trip/image.png")
        try macA.write("mine", "Trip/image.png")
        await macA.sync()
        await macB.sync()
        await settle()

        #expect(contentsInShare(of: root) == [])
        #expect(macB.files().values.contains("private"))
    }

    /// Both of the shared note's pictures reach Mac B at once, where one of its own has the first one's name.
    @Test
    func aPictureSetAsideLeavesTheNextArrivingItsName() async throws {
        let root = try await sharePlanInTrip()
        try macB.write("private", "Trip/image.png")
        try macA.write("mine", "Trip/image.png")
        try macA.write("# Plan\n\n![](image.png)\n", "Trip/Plan.md")
        await macA.sync()
        await macA.sync()
        participantAdds("theirs", at: "Trip/image 2.png", to: root)
        macB.transport.ordersDelivery = { records in
            records.sorted { (WorkspaceSync.path(of: $0) ?? "").count < (WorkspaceSync.path(of: $1) ?? "").count }
        }
        await macB.sync()
        await settle()

        #expect(pathsInShare(of: root) == ["Trip/image.png", "Trip/image 2.png"])
        #expect(contentsInShare(of: root) == ["mine", "theirs"])
        for mac in [macA, macB] {
            #expect(mac.read("Trip/image 2.png") == "theirs")
        }
    }
}
