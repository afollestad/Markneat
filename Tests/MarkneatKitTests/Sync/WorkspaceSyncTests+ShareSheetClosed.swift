import Foundation
import Testing
@testable import MarkneatKit

/// The share sheet opened for a note on Mac A, then closed.
extension WorkspaceSyncTests {
    /// Mac B shares the note once it no longer shows the picture, and someone links it, or their own of the same name, all
    /// before Mac A syncs again; Mac B may rename the note too, which makes the last version this account's.
    @Test(arguments: [false, true], [false, true])
    func aLinkSomeoneAddsAfterTheShareSheetClosedBringsNothingIn(addsTheirs: Bool, renames: Bool) async throws {
        try macA.write("private", "Trip/image.png")
        try macA.write("# Plan\n\n![](image.png)\n", "Trip/Plan.md")
        await settle()
        _ = try #require(await macA.sync.noteToShare(at: "Trip/Plan.md", in: .notes))
        await settle()
        try macB.write("# Plan\n", "Trip/Plan.md")
        await macB.sync()
        _ = try await share("Trip/Plan.md", from: macB)
        let root = try #require(cloud.fileID("Trip/Plan.md"))
        if addsTheirs {
            participantAdds("theirs", at: "Trip/image.png", to: root)
        }
        try participantWrites("# Plan\n\n![](image.png)\n", "Trip/Plan.md")
        await macB.sync()
        if renames {
            await macB.sync()
            try macB.move("Trip/Plan.md", to: "Trip/Plan 2.md")
            await macB.sync()
            await macB.sync()
        }
        await macA.restart()
        await macA.sync()
        await settle()

        #expect(contentsInShare(of: root) == (addsTheirs ? ["theirs"] : []))
    }

    /// Mac B puts another picture in the place of the one the note showed.
    @Test
    func aPictureReplacedAfterTheShareSheetClosedJoinsOnceItsNoteIsShared() async throws {
        try macA.write("# Other\n", "Trip/Other.md")
        try macA.write("old", "Trip/map.png")
        try macA.write("# Plan\n\n![](map.png)\n", "Trip/Plan.md")
        await settle()
        _ = try await shareFromMacA("Trip/Other.md")
        await settle()
        _ = try #require(await macA.sync.noteToShare(at: "Trip/Plan.md", in: .notes))
        await settle()
        _ = try await trash("Trip/map.png", on: macB)
        await macB.sync()
        await macA.sync()
        try macB.write("new", "Trip/map.png")
        await settle()
        let root = try await shareFromMacA("Trip/Plan.md")
        await settle()

        #expect(contentsInShare(of: root) == ["new"])
    }

    /// Mac B shares it with someone who adds a link, then stops, all before Mac A syncs.
    @Test(arguments: [SyncEditor.thisAccount, .account("someone")], [false, true])
    func aLinkAddedInAShareThatEndedUnheardBringsNothingInLater(lastSavedBy: SyncEditor, failedHere: Bool) async throws {
        try macA.write("private", "Trip/image.png")
        try macA.write("# Plan\n", "Trip/Plan.md")
        await settle()
        let note = try #require(await macA.sync.noteToShare(at: "Trip/Plan.md", in: .notes))
        if failedHere {
            _ = try? await macA.sync.shareNote(note, unsavedNotes: [], rewrites: macA.rewrites) { _ in throw CancellationError() }
        }
        await settle()
        let root = try await share("Trip/Plan.md", from: macB)
        try participantWrites("# Plan\n\n![](image.png)\n", "Trip/Plan.md")
        await macB.sync()
        try cloud.stopSharing(#require(cloud.record(root)?.shareName))
        cloud.restamp(root) { $0.modifiedBy = lastSavedBy }
        await macB.sync()
        await macA.sync()
        _ = try await share("Trip/Plan.md", from: macB)
        await settle()

        #expect(contentsInShare(of: root).isEmpty)
    }

    /// iCloud makes the share though Mac A hears otherwise, then someone edits the note as Mac A links another picture.
    @Test
    func thePicturesOfANoteWhoseSharingOnlySeemedToFailJoin() async throws {
        try macA.write("map", "Trip/map.png")
        try macA.write("# Plan\n\n![](map.png)\n\nText\n", "Trip/Plan.md")
        await settle()
        let note = try #require(await macA.sync.noteToShare(at: "Trip/Plan.md", in: .notes))
        await #expect(throws: CancellationError.self) {
            try await macA.sync.shareNote(note, unsavedNotes: [], rewrites: macA.rewrites) {
                _ = try shareLikeTheService($0)
                throw CancellationError()
            }
        }
        await macA.restart()
        await settle()
        try macA.write("# Plan\n\n![](map.png)\n\nText\n\n![](photo.png)\n", "Trip/Plan.md")
        await macA.sync.reconcile(.notes)
        try participantWrites("# Their plan\n\n![](map.png)\n\nText\n", "Trip/Plan.md")
        await settle()
        try macA.write("photo", "Trip/photo.png")
        await settle()

        #expect(Set(contentsInShare(of: note.id)) == ["map", "photo"])
    }

    /// iCloud makes the share though Mac A hears otherwise, and the person tries again, from the sheet still open or anew.
    @Test(arguments: [false, true], [false, true])
    func thePicturesOfANoteSharedAgainAfterSharingSeemedToFailJoin(reopens: Bool, syncsBetween: Bool) async throws {
        try macA.write("map", "Trip/map.png")
        try macA.write("# Plan\n\n![](map.png)\n", "Trip/Plan.md")
        await settle()
        var note = try #require(await macA.sync.noteToShare(at: "Trip/Plan.md", in: .notes))
        await #expect(throws: CancellationError.self) {
            try await macA.sync.shareNote(note, unsavedNotes: [], rewrites: macA.rewrites) {
                _ = try shareLikeTheService($0)
                throw CancellationError()
            }
        }
        if reopens {
            note = try #require(await macA.sync.noteToShare(at: "Trip/Plan.md", in: .notes))
        }
        if syncsBetween {
            await macA.sync()
        }
        _ = try await macA.sync.shareNote(note, unsavedNotes: [], rewrites: macA.rewrites) { try shareLikeTheService($0) }
        await settle()

        #expect(contentsInShare(of: note.id) == ["map"])
    }

    /// Mac B edits the note as Mac A sends the copy its share needs.
    @Test
    func thePicturesOfANoteEditedAsItsCopiesAreSentJoin() async throws {
        try macA.write("map", "Trip/map.png")
        try macA.write("out", "out.png")
        try macA.write("# Plan\n\n![](map.png)\n\n![](../out.png)\n\nText\n\nEnd\n", "Trip/Plan.md")
        await settle()
        let note = try #require(await macA.sync.noteToShare(at: "Trip/Plan.md", in: .notes))
        var isEdited = false
        macA.transport.beforeSending = { [macA, macB] in
            guard !isEdited, macA.read("Trip/assets/out.png") != nil else {
                return
            }
            isEdited = true
            _ = try? macB.write((macB.read("Trip/Plan.md") ?? "") + "\nEnd, by B\n", "Trip/Plan.md")
            await macB.sync()
        }
        _ = try await macA.sync.shareNote(note, unsavedNotes: [], rewrites: macA.rewrites) { try shareLikeTheService($0) }
        await settle()

        #expect(isEdited)
        #expect(contentsInShare(of: note.id) == ["map", "out"])
    }

    /// Mac B edits it just before the request, which is refused, then fetched for and made again.
    @Test(arguments: ["# Plan B\n\n![](map.png)\n", "# Plan\n\n![](map.png)\n\nMore\n"])
    func thePicturesOfANoteEditedBeforeTheRequestJoin(edit: String) async throws {
        try macA.write("map", "Trip/map.png")
        try macA.write("# Plan\n\n![](map.png)\n", "Trip/Plan.md")
        await settle()
        let note = try #require(await macA.sync.noteToShare(at: "Trip/Plan.md", in: .notes))
        var asked = 0
        _ = try await macA.sync.shareNote(note, unsavedNotes: [], rewrites: macA.rewrites) { shareable in
            asked += 1
            if asked == 1 {
                try macB.write(edit, "Trip/Plan.md")
                await macB.sync()
            }
            return try shareLikeTheService(shareable)
        }
        await settle()

        #expect(asked == 2)
        #expect(contentsInShare(of: note.id) == ["map"])
    }

    /// iCloud makes the share only as Mac A, having heard that failed, asks again.
    @Test
    func thePicturesOfANoteWhoseShareWasMadeLateJoin() async throws {
        try macA.write("map", "Trip/map.png")
        try macA.write("# Plan\n\n![](map.png)\n", "Trip/Plan.md")
        await settle()
        var late: ShareableNote?
        for _ in 0..<2 {
            let note = try #require(await macA.sync.noteToShare(at: "Trip/Plan.md", in: .notes))
            _ = try? await macA.sync.shareNote(note, unsavedNotes: [], rewrites: macA.rewrites) { note in
                guard let first = late else {
                    late = note
                    throw CancellationError()
                }
                _ = try shareLikeTheService(first)
                _ = try shareLikeTheService(note)
            }
        }
        await settle()

        #expect(contentsInShare(of: try #require(late).root) == ["map"])
    }

    /// Mac B's picture takes the name of Mac A's as they sync, with the sheet closed.
    @Test
    func thePictureOfANotePutBackAfterTheShareSheetClosedJoinsOnceItsShared() async throws {
        await settle()
        try macB.write("theirs", "Trip/image.png")
        await macB.sync()
        try macA.write("mine", "Trip/image.png")
        try macA.write("# Plan\n\n![](image.png)\n", "Trip/Plan.md")
        _ = try #require(await macA.sync.noteToShare(at: "Trip/Plan.md", in: .notes))
        await settle()
        try #require(macA.read("Trip/image.png") == "theirs")
        try putBack(await trash("Trip/Plan.md", on: macA), "Trip/Plan.md", on: macA)
        await settle()

        #expect(try await contentsInShare(of: shareFromMacA("Trip/Plan.md")) == ["theirs"])
    }

    /// Mac B locks it with a picture added, which Mac A hears of before it has the key.
    @Test
    func aPictureAddedToANoteLockedAfterTheShareSheetClosedJoinsOnceItsShared() async throws {
        let (key, keys) = (NoteKey.unstretched(salt: 1), NoteKeyring([]))
        let phone = SyncTestMac(cloud: cloud, name: "iPhone", keys: keys)
        defer { phone.cleanUp() }
        await phone.start()
        try phone.write("Plan\n", "Plan.md")
        await phone.sync()
        await macB.sync()
        _ = try #require(await phone.sync.noteToShare(at: "Plan.md", in: .notes))
        try macB.write("map", "map.png")
        try seal("Plan\n\n![](map.png)\n", on: macB, with: key)
        await macB.sync()
        await phone.sync()
        await phone.sync()
        await unlock(phone, keys, with: key)
        try await share(on: phone, keys)

        #expect(pathsInShare(of: try #require(cloud.fileID("Plan.md"))) == ["map.png"])
    }

    /// Mac B locks it with a picture added, which the iPhone hears of before it has the key. The note goes then or once
    /// it opens, and is put back, or another shows the picture.
    @Test(arguments: [false, true], ["Plan.md", "Other.md"])
    func aPictureOfALockedNoteThatWentAfterTheShareSheetClosedJoins(opensFirst: Bool, shared: String) async throws {
        let (key, keys) = (NoteKey.unstretched(salt: 1), NoteKeyring([]))
        let phone = SyncTestMac(cloud: cloud, name: "iPhone", keys: keys)
        defer { phone.cleanUp() }
        await phone.start()
        try phone.write("Plan\n", "Plan.md")
        await phone.sync()
        await macB.sync()
        _ = try #require(await phone.sync.noteToShare(at: "Plan.md", in: .notes))
        try macB.write("map", "map.png")
        try seal("Plan\n\n![](map.png)\n", on: macB, with: key)
        await macB.sync()
        await phone.sync()
        await phone.sync()
        if opensFirst {
            await unlock(phone, keys, with: key)
        }
        let trashed = try await trash("Plan.md", on: phone)
        if shared == "Plan.md" {
            try putBack(trashed, "Plan.md", on: phone)
        } else {
            try phone.write("Other\n\n![](map.png)\n", "Other.md")
        }
        await phone.sync()
        if !opensFirst {
            await unlock(phone, keys, with: key)
        }
        _ = try await phone.sync.shareNote(at: shared, in: .notes, unsavedNotes: [], rewrites: phone.rewrites) { try shareLikeTheService($0) }
        await phone.sync()
        await phone.sync()

        #expect(pathsInShare(of: try #require(cloud.fileID(shared))) == ["map.png"])
    }

    /// Mac B opens the sheet, and may go on to share, before it hears that Mac A shared the note.
    @Test(arguments: [false, true])
    func aPictureAddedBeforeMyOtherMacsShareArrivesJoins(shares: Bool) async throws {
        try macA.write("# Plan\n\nText\n", "Trip/Plan.md")
        await settle()
        let root = try await shareFromMacA("Trip/Plan.md")
        try macB.write("photo", "Trip/photo.png")
        try macB.write("# Plan\n\nText\n\n![](photo.png)\n", "Trip/Plan.md")
        await macB.sync.reconcile(.notes)
        let note = try #require(await macB.sync.noteToShare(at: "Trip/Plan.md", in: .notes))
        if shares {
            _ = try await macB.sync.shareNote(note, unsavedNotes: [], rewrites: macB.rewrites) { try shareLikeTheService($0) }
        }
        await settle()

        #expect(contentsInShare(of: root) == ["photo"])
    }

    /// Mac B shows another picture, by a new name or the same one, before the person picks whom to share the note with.
    @Test(arguments: [false, true], ["Trip/a.png", "Trip/b.png"])
    func aPictureMyOtherMacPutThereWhileTheShareSheetIsOpenJoins(hearsFirst: Bool, picture: String) async throws {
        try macA.write("# Other\n", "Trip/Other.md")
        try macA.write("old", "Trip/a.png")
        try macA.write("# Plan\n\n![](a.png)\n", "Trip/Plan.md")
        await settle()
        _ = try await shareFromMacA("Trip/Other.md")
        await settle()
        let note = try #require(await macA.sync.noteToShare(at: "Trip/Plan.md", in: .notes))
        if picture == "Trip/a.png" {
            _ = try await trash("Trip/a.png", on: macB)
        }
        try macB.write("new", picture)
        if picture == "Trip/b.png" {
            try macB.write("# Plan\n\n![](b.png)\n", "Trip/Plan.md")
        }
        await macB.sync()
        if hearsFirst {
            await macA.sync()
            await macA.sync()
        }
        _ = try await macA.sync.shareNote(note, unsavedNotes: [], rewrites: macA.rewrites) { try shareLikeTheService($0) }
        await settle()

        #expect(contentsInShare(of: note.id) == ["new"])
    }

    /// `renames`: Mac B renames the note then, which makes the last version this account's.
    @Test(arguments: [false, true])
    func aLinkSomeoneAddsAfterSharingFailedBringsNothingIn(renames: Bool) async throws {
        try macA.write("private", "Trip/image.png")
        try macA.write("# Plan\n\n![](image.png)\n", "Trip/Plan.md")
        await settle()
        let note = try #require(await macA.sync.noteToShare(at: "Trip/Plan.md", in: .notes))
        await #expect(throws: CancellationError.self) {
            try await macA.sync.shareNote(note, unsavedNotes: [], rewrites: macA.rewrites) { _ in throw CancellationError() }
        }
        await settle()
        try macB.write("# Plan\n", "Trip/Plan.md")
        await macB.sync()
        _ = try await share("Trip/Plan.md", from: macB)
        let root = try #require(cloud.fileID("Trip/Plan.md"))
        try participantWrites("# Plan\n\n![](image.png)\n", "Trip/Plan.md")
        await macB.sync()
        if renames {
            await macB.sync()
            try macB.move("Trip/Plan.md", to: "Trip/Plan 2.md")
            await macB.sync()
            await macB.sync()
        }
        await macA.sync()
        await settle()

        #expect(contentsInShare(of: root).isEmpty)
    }
}
