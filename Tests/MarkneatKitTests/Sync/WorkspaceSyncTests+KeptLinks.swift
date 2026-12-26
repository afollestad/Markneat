import Foundation
import Testing

@testable import MarkneatKit

/// Whose links bring files into a share once what sync keeps of the note goes, or could have (`SyncBaseStore.KeptLinks`,
/// `SyncBaseStore.Records.keptOut`).
extension WorkspaceSyncTests {
    @Test
    func aNoteKeptThroughItsDeletionKeepsWhoseItsLinksAre() async throws {
        try macA.write("# Plan\n", "Plan.md")
        try macA.write("private", "Taxes.pdf")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        try participantWrites("# Plan\n\n![](Taxes.pdf)\n", "Plan.md")
        await settle()

        try macA.write("# Plan, edited\n\n![](Taxes.pdf)\n", "Plan.md")
        _ = cloud.delete(root)
        await macA.sync()
        await settle()
        let again = try await shareFromMacA("Plan.md")
        await settle()

        #expect(cloud.record(again)?.shareName != nil)
        #expect(parent(of: "Taxes.pdf") == nil)
    }

    @Test
    func aForgottenZoneKeepsWhoseItsLinksAre() async throws {
        try macA.write("# Plan\n", "Plan.md")
        try macA.write("private", "Taxes.pdf")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        try participantWrites("![](Taxes.pdf)\n", "Plan.md")
        await settle()
        try cloud.stopSharing(#require(cloud.record(root)?.shareName))
        await settle()

        macA.sync.forgetToMerge(.notes, refetching: true)
        await settle()
        try await shareFromMacA("Plan.md")
        await settle()

        #expect(cloud.record(root)?.shareName != nil)
        #expect(parent(of: "Taxes.pdf") == nil)
    }

    @Test
    func aLinkArrivingAsAForgottenZoneMergesBringsNoFileIn() async throws {
        try macA.write("# Plan\n", "Plan.md")
        try macA.write("private", "Taxes.pdf")
        await syncBoth()
        _ = try await shareFromMacA("Plan.md")
        await settle()

        macA.sync.forgetToMerge(.notes, refetching: true)
        await macA.sync.reconcile(.notes)
        try participantWrites("# Plan\n\n![](Taxes.pdf)\n", "Plan.md")
        await settle()

        #expect(macA.read("Plan.md") == "# Plan\n\n![](Taxes.pdf)\n")
        #expect(parent(of: "Taxes.pdf") == nil)
    }

    /// Edited and renamed before it's back, with another note at its path. `zoneGoes`: its workspace's zone goes, not the
    /// note.
    @Test(arguments: [true, false])
    func aNoteThatGetsANewRecordLeavesOutWhatAnotherPersonNamed(zoneGoes: Bool) async throws {
        try macA.write("# Plan\n", "Plan.md")
        try macA.write("private", "Taxes.pdf")
        try macA.write("map", "map.png")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        try participantWrites("![](Taxes.pdf)\n", "Plan.md")
        await settle()
        if zoneGoes {
            _ = cloud.deleteZone(.workspace(.notes))
            await macA.sync()
        }

        try macA.write("![](Taxes.pdf) ![](map.png)\n", "Plan.md")
        let trashed = try await trash("Plan.md", on: macA)
        try macA.write("# New plan\n", "Plan.md")
        await macA.sync()
        try putBack(trashed, "Old plan.md", on: macA)
        if zoneGoes {
            await macA.sync.syncAgain(.notes)
        }
        await macA.sync()
        await macA.sync()
        let again = try await shareFromMacA("Old plan.md")
        await macA.sync()

        #expect(again != root)
        #expect(pathsInShare(of: again) == ["map.png"])
    }

    /// The other Mac gets them as new files, under new records. `sharesOnOther`: the note is shared again from there first.
    @Test(arguments: [true, false])
    func aFileAnotherPersonNamedStaysOutOnceItAndTheNoteArePutBack(sharesOnOther: Bool) async throws {
        try macA.write("# Plan\n", "Plan.md")
        try macA.write("private", "Taxes.pdf")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        await settle()
        try participantWrites("![](Taxes.pdf)\n", "Plan.md")
        await settle()
        let (note, file) = (try await trash("Plan.md", on: macA), try await trash("Taxes.pdf", on: macA))
        await settle()
        try putBack(note, "Plan.md", on: macA)
        try putBack(file, "Taxes.pdf", on: macA)
        await settle()

        let again = try await share("Plan.md", from: sharesOnOther ? macB : macA)
        await settle()
        #expect(again != root)
        #expect(pathsInShare(of: again).isEmpty)

        try cloud.stopSharing(#require(cloud.record(again)?.shareName))
        await settle()
        _ = try await share("Plan.md", from: sharesOnOther ? macA : macB)
        await settle()
        #expect(cloud.record(again)?.shareName != nil)
        #expect(pathsInShare(of: again).isEmpty)
    }

    /// It showed the file, and was shared, itself: that lets no one else name it in the next note.
    @Test
    func aFileOfATrashedNoteStaysOutOfANewOneAtItsPath() async throws {
        try macA.write("![](Taxes.pdf)\n", "Meeting.md")
        try macA.write("private", "Taxes.pdf")
        await syncBoth()
        let root = try await shareFromMacA("Meeting.md")
        #expect(pathsInShare(of: root) == ["Taxes.pdf"])
        _ = try await trash("Meeting.md", on: macA)
        await settle()
        #expect(parent(of: "Taxes.pdf") == nil)

        try macA.write("# Next meeting\n", "Meeting.md")
        await settle()
        let again = try await shareFromMacA("Meeting.md")
        await settle()
        try participantWrites("# Next meeting\n\n![](Taxes.pdf)\n", "Meeting.md")
        await settle()

        #expect(pathsInShare(of: again).isEmpty)
    }

    /// Added while the note was in no share.
    @Test
    func aPictureOfANotePutBackJoinsItsNextShare() async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        try cloud.stopSharing(#require(cloud.record(root)?.shareName))
        await settle()
        try macA.write("map", "map.png")
        try macA.write("![](map.png)\n", "Plan.md")
        await settle()

        try putBack(await trash("Plan.md", on: macA), "Plan.md", on: macA)
        await settle()
        let again = try await shareFromMacA("Plan.md")
        await settle()

        #expect(again != root)
        #expect(pathsInShare(of: again) == ["map.png"])
    }

    /// Its picture has the name of the one another person added to the former note.
    @Test
    func aNewNoteAtATrashedOnesPathBringsItsPictureIn() async throws {
        try macA.write("# Meeting\n", "Meeting.md")
        await syncBoth()
        let root = try await shareFromMacA("Meeting.md")
        participantAdds("theirs", at: "assets/image.png", to: root)
        try participantWrites("![](assets/image.png)\n", "Meeting.md")
        await settle()
        _ = try await trash("Meeting.md", on: macA)
        _ = try await trash("assets/image.png", on: macA)
        await settle()

        try macA.write("mine", "assets/image.png")
        try macA.write("![](assets/image.png)\n", "Meeting.md")
        await settle()
        let again = try await shareFromMacA("Meeting.md")
        await settle()

        #expect(pathsInShare(of: again) == ["assets/image.png"])
    }

    /// Undone before its deletion was sent, so it's the same record, still shared. `isAddedBefore`: the trash.
    @Test(arguments: [true, false])
    func aPictureAddedToANoteTrashedAndPutBackJoins(isAddedBefore: Bool) async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        await settle()
        let addPicture = {
            try self.macA.write("map", "map.png")
            try self.macA.write("![](map.png)\n", "Plan.md")
            await self.macA.sync()
        }
        (macA.transport.failsFetch, macA.transport.failsSends) = (true, true)
        if isAddedBefore {
            try await addPicture()
        }

        let trashed = macA.profile.applicationSupportDirectory.appendingPathComponent("trashed.md")
        let answer = macA.sync.letTrashStopSharing(at: "Plan.md", in: .notes)
        try FileManager.default.moveItem(at: macA.folder().appendingPathComponent("Plan.md"), to: trashed)
        await macA.sync.trashed(answering: answer)
        await macA.sync()
        macA.sync.keepAskingToStopSharing(answer)
        try putBack(trashed, "Plan.md", on: macA)
        await macA.sync()
        (macA.transport.failsFetch, macA.transport.failsSends) = (false, false)
        await settle()
        if !isAddedBefore {
            try await addPicture()
        }
        await settle()

        #expect(cloud.record(root)?.shareName != nil)
        #expect(pathsInShare(of: root) == ["map.png"])
    }

    @Test
    func aNotePutBackIntoItsShareLeavesOutWhatAnotherPersonNamed() async throws {
        try macA.write("# Plan\n", "Plan.md")
        try macA.write("private", "Taxes.pdf")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        try participantWrites("![](Taxes.pdf)\n", "Plan.md")
        await settle()
        let trashed = macA.profile.applicationSupportDirectory.appendingPathComponent("trashed.md")
        let url = macA.folder().appendingPathComponent("Plan.md")

        // In Finder, so it waits for the person.
        try FileManager.default.moveItem(at: url, to: trashed)
        await macA.sync()
        #expect(macA.sync.stopSharingQuestions.count == 1)
        #expect(macA.sync.store?.links(of: root)?.data == Data(), "It may be locked anywhere since")
        try FileManager.default.moveItem(at: trashed, to: url)
        await settle()

        #expect(cloud.record(root)?.shareName != nil)
        #expect(pathsInShare(of: root).isEmpty)
    }

    /// The owner's own, trashed since, held the same.
    @Test
    func aCopyOfATrashedPictureThatAnotherPersonNamesStaysOut() async throws {
        try macA.write("![](Blank.pdf)\n", "Plan.md")
        try macA.write("blank form", "Blank.pdf")
        try macA.write("blank form", "Form.pdf")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        await settle()
        #expect(pathsInShare(of: root) == ["Blank.pdf"])
        _ = try await trash("Blank.pdf", on: macA)
        await settle()

        try participantWrites("![](Blank.pdf) ![](Form.pdf)\n", "Plan.md")
        await settle()

        #expect(pathsInShare(of: root).isEmpty)
    }

    @Test(arguments: [true, false])
    func whatOutlivesAZonesNotesGoesWithItsWorkspace(isUnread: Bool) async throws {
        let work = try macA.registry.create(named: "Work")
        let store = try #require(macA.sync.store)
        store.changeRecords(in: .workspace(work.id)) { records in
            records.keptOut = isUnread ? [:] : ["file-1": .init(joins: false)]
            records.unreadNotes = isUnread ? ["digest"] : []
        }
        #expect(store.zonesWithHistory == [.workspace(work.id)])

        store.dropHistory(in: .workspace(work.id))

        #expect(store.zonesWithHistory.isEmpty)
    }

    /// Ended before sync saved what it keeps, though the version was written.
    @Test
    func aLinkThatArrivedJustBeforeACrashBringsNoFileIn() async throws {
        try macA.write("# Plan\n", "Plan.md")
        try macA.write("private", "Taxes.pdf")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        await settle()
        try participantWrites("# Plan\n\n![](Taxes.pdf)\n", "Plan.md")
        macA.sync.apply(try SyncFetchedZone(zone: root.zone, changed: [#require(cloud.record(root))], deleted: []))
        let directory = macA.profile.syncDirectory
        let kept = macA.profile.applicationSupportDirectory.appendingPathComponent("kept")
        try FileManager.default.copyItem(at: directory, to: kept)

        // What the stop saves goes, as a crash saves nothing.
        await macA.restart { _ in
            try? FileManager.default.removeItem(at: directory)
            try? FileManager.default.moveItem(at: kept, to: directory)
        }
        await settle()

        #expect(macA.read("Plan.md") == "# Plan\n\n![](Taxes.pdf)\n")
        #expect(parent(of: "Taxes.pdf") == nil)
    }

    /// Back from the Trash, where another record is made for it, the image is still the one the others had.
    @Test(arguments: [true, false])
    func anImageInTheSharePutBackJoinsAgain(deletedElsewhere: Bool) async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        participantAdds("map", at: "map.png", to: root)
        try participantWrites("![](map.png)\n", "Plan.md")
        await settle()
        let old = try #require(cloud.fileID("map.png"))
        let url = macA.folder().appendingPathComponent("map.png")
        let trashed = macA.profile.applicationSupportDirectory.appendingPathComponent("trashed.png")

        if deletedElsewhere {
            try FileManager.default.linkItem(at: url, to: trashed)
            try FileManager.default.removeItem(at: macB.folder().appendingPathComponent("map.png"))
        } else {
            try FileManager.default.moveItem(at: url, to: trashed)
        }
        await settle()
        #expect(cloud.fileID("map.png") == nil)
        try FileManager.default.moveItem(at: trashed, to: url)
        await settle()

        #expect(cloud.fileID("map.png") != old)
        #expect(parent(of: "map.png") == root.name)
    }

    /// The rename wrote the link here, so only what was settled of the file keeps it out.
    @Test(arguments: [true, false])
    func aFileAnotherPersonNamedStaysOutOnceItsRenamedAndPutBack(onOtherMac: Bool) async throws {
        try macA.write("# Plan\n", "Plan.md")
        try macA.write("private", "Taxes.pdf")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        try participantWrites("![](Taxes.pdf)\n", "Plan.md")
        await settle()
        try macA.move("Taxes.pdf", to: "Taxes 2026.pdf")
        try macA.write("![](Taxes%202026.pdf)\n", "Plan.md")
        await settle()
        let old = try #require(cloud.fileID("Taxes 2026.pdf"))
        let mac = onOtherMac ? macB : macA

        let trashed = try await trash("Taxes 2026.pdf", on: mac)
        await settle()
        try putBack(trashed, "Taxes 2026.pdf", on: mac)
        await settle()
        #expect(cloud.fileID("Taxes 2026.pdf").map { $0 != old } == true)
        #expect(pathsInShare(of: root).isEmpty)

        try cloud.stopSharing(#require(cloud.record(root)?.shareName))
        await settle()
        _ = try await share("Plan.md", from: macB)
        await settle()
        #expect(pathsInShare(of: root).isEmpty)
    }

    /// Private again, whoever named it while it was in the share.
    @Test(arguments: [true, false])
    func aFileTakenOutOfTheShareStaysOutOnceAnotherPersonNamesIt(theyNamedItFirst: Bool) async throws {
        try macA.write(theyNamedItFirst ? "# Plan\n" : "![](Taxes.pdf)\n", "Plan.md")
        try macA.write("2025", "Taxes.pdf")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        if theyNamedItFirst {
            cloud.restamp(try #require(cloud.fileID("Taxes.pdf"))) { $0.parent = root.name }
            try participantWrites("![](Taxes.pdf)\n", "Plan.md")
        }
        await settle()
        #expect(parent(of: "Taxes.pdf") == root.name)
        let url = macA.folder().appendingPathComponent("Taxes.pdf")
        let trashed = macA.profile.applicationSupportDirectory.appendingPathComponent("trashed.pdf")

        try macA.write("# Plan\n", "Plan.md")
        try FileManager.default.moveItem(at: url, to: trashed)
        await settle()
        try FileManager.default.moveItem(at: trashed, to: url)
        await settle()
        try participantWrites("# Plan\n\n![](Taxes.pdf)\n", "Plan.md")
        await settle()

        #expect(cloud.fileID("Taxes.pdf") != nil)
        #expect(parent(of: "Taxes.pdf") == nil)
    }

    /// Mac A sees only the version Mac B saved over theirs. `isKnownHere`: it had one from before they named the file.
    @Test(arguments: [true, false])
    func aNoteAnotherPersonAddedBringsNoFileInOnceMyOtherMacEditsIt(isKnownHere: Bool) async throws {
        try macA.write("# Plan\n", "Plan.md")
        try macA.write("private", "Taxes.pdf")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        await settle()
        participantAdds(isKnownHere ? "Packing\n" : "![](Taxes.pdf)\n", at: "Packing.md", to: root)
        if isKnownHere {
            await settle()
            try participantWrites("![](Taxes.pdf)\n", "Packing.md")
        }
        await macB.sync()
        try macB.write("![](Taxes.pdf)\n\nSocks\n", "Packing.md")
        await macB.sync()
        await settle()
        try cloud.stopSharing(#require(cloud.record(root)?.shareName))
        await settle()

        let note = try await shareFromMacA("Packing.md")
        await settle()

        #expect(macA.read("Packing.md") == "![](Taxes.pdf)\n\nSocks\n")
        #expect(pathsInShare(of: note).isEmpty)
    }

    /// Anyone who may edit a shared note can put another beside it.
    @Test
    func aNoteAnotherPersonAddedBringsNoFileInOnceItsShared() async throws {
        try macA.write("# Plan\n", "Plan.md")
        try macA.write("private", "Taxes.pdf")
        try macA.write("map", "map.png")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        participantAdds("![](Taxes.pdf)\n", at: "Packing.md", to: root)
        await settle()
        try cloud.stopSharing(#require(cloud.record(root)?.shareName))
        await settle()

        try macA.write("![](Taxes.pdf) ![](map.png)\n", "Packing.md")
        let note = try await shareFromMacA("Packing.md")

        #expect(pathsInShare(of: note) == ["map.png"])
    }

    /// Another note shows the image by then, so the next share gets one of its own.
    @Test
    func anImageFromAnEarlierShareIsCopiedForTheNext() async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        participantAdds("map", at: "map.png", to: root)
        try participantWrites("![](map.png)\n", "Plan.md")
        await settle()
        try cloud.stopSharing(#require(cloud.record(root)?.shareName))
        try macA.write("![](map.png)\n", "Diary.md")
        await settle()

        try await shareFromMacA("Plan.md")

        #expect(macA.read("Plan.md") == "![](assets/map.png)\n")
        #expect(parent(of: "assets/map.png") == root.name)
    }

    /// The first version to come back after sharing already names the copies sharing made.
    @Test
    func aCopySharingMadeJoinsThoughAnotherPersonEditsAtOnce() async throws {
        try macA.write("![Map](../map.png)\n", "Trips/Plan.md")
        try macA.write("map", "map.png")
        await syncBoth()

        _ = try await macA.sync.shareNote(at: "Trips/Plan.md", in: .notes, unsavedNotes: [], rewrites: nil) { note in
            let shared = try shareLikeTheService(note)
            try participantWrites("![Map](assets/map.png)\n\nThanks\n", "Trips/Plan.md")
            return shared
        }
        await settle()

        #expect(parent(of: "Trips/assets/map.png") == cloud.fileID("Trips/Plan.md")?.name)
    }
}
