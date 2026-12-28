import Foundation
import Testing

@testable import MarkneatKit

/// What an earlier share held, and its note no longer shows, as the note is shared again.
extension WorkspaceSyncTests {
    /// `gone`: how the note stops showing the picture.
    @Test(arguments: ["unlinked", "only linked", "note moved away", "picture deleted"])
    func aPictureTheNoteNoLongerShowsStaysOutOfItsNextShare(gone: String) async throws {
        let root = try await shareOfBothPictures()
        try cloud.stopSharing(#require(cloud.record(root)?.shareName))
        await settle()
        var path = "Trip/Plan.md"
        switch gone {
        case "unlinked":
            try macA.write("# Plan\n\n![](map.png)\n", path)
        case "only linked":
            try macA.write("# Plan\n\n[passport](passport.jpg)\n\n![](map.png)\n", path)
        case "note moved away":
            path = "Plan.md"
            try macA.write("# Plan\n\n![](Trip/map.png)\n", path)
            try FileManager.default.removeItem(at: macA.folder().appendingPathComponent("Trip/Plan.md"))
        default:
            try FileManager.default.removeItem(at: macA.folder().appendingPathComponent("Trip/passport.jpg"))
        }
        await settle()

        let shared = try await shareFromMacA(path)
        await settle()

        #expect(contentsInShare(of: shared) == ["map"])
        #expect(macB.read("Trip/passport.jpg") == (gone == "picture deleted" ? nil : "passport"))
    }

    @Test
    func aNoteWhoseOldPictureCantBeTakenOutOfItsShareIsntShared() async throws {
        try macA.write("passport", "Trip/passport.jpg")
        try macA.write("# Plan\n\n![](passport.jpg)\n", "Trip/Plan.md")
        await settle()
        let root = try await shareFromMacA("Trip/Plan.md")
        await settle()
        try cloud.stopSharing(#require(cloud.record(root)?.shareName))
        try macA.write("# Plan\n", "Trip/Plan.md")
        await settle()

        macA.transport.failsSends = true
        await #expect(throws: (any Error).self) {
            try await share("Trip/Plan.md", from: macA)
        }
        #expect(cloud.record(root)?.shareName == nil)
        macA.transport.failsSends = false
        _ = try await shareFromMacA("Trip/Plan.md")
        #expect(contentsInShare(of: root).isEmpty)
    }

    /// Mac B last synced in the first share.
    @Test(arguments: ["compares first", "only fetches", "edited the picture", "restarted"])
    func aMacThatSleptThroughTheEndOfAShareKeepsItsPictureOutOfTheNext(how: String) async throws {
        let root = try await shareOfBothPictures()
        try cloud.stopSharing(#require(cloud.record(root)?.shareName))
        await macA.sync()
        try macA.write("# Plan\n\n![](map.png)\n", "Trip/Plan.md")
        await macA.sync()
        _ = try await shareFromMacA("Trip/Plan.md")
        switch how {
        case "compares first":
            await macB.sync()
        case "only fetches":
            await macB.sync.syncNow()
        case "restarted":
            await macB.restart()
        default:
            try macB.write("passport 2", "Trip/passport.jpg")
            await macB.sync()
        }
        #expect(contentsInShare(of: root) == ["map"])
        await settle()
        #expect(contentsInShare(of: root) == ["map"])
    }

    /// Its note's version went before Mac B lost the network, and the picture didn't.
    @Test(arguments: ["compares first", "only fetches", "restarted", "engine sends first"])
    func aPictureNotSentBeforeItsShareEndedStaysOutOfTheNext(how: String) async throws {
        try macA.write("# Plan\n", "Trip/Plan.md")
        await settle()
        let root = try await shareFromMacA("Trip/Plan.md")
        await settle()
        try macB.write("# Plan\n\n![](passport.jpg)\n", "Trip/Plan.md")
        await macB.sync()
        macB.transport.failsSends = true
        try macB.write("passport", "Trip/passport.jpg")
        await macB.sync()
        await macA.sync()
        try cloud.stopSharing(#require(cloud.record(root)?.shareName))
        await macA.sync()
        try macA.write("# Plan\n", "Trip/Plan.md")
        await macA.sync()
        _ = try await shareFromMacA("Trip/Plan.md")
        macB.transport.failsSends = false
        switch how {
        case "compares first":
            await macB.sync()
        case "only fetches":
            await macB.sync.syncNow(retryingFailures: true)
        case "engine sends first":
            await macB.transport.sendChanges()
        default:
            await macB.restart()
            await macB.sync()
        }
        #expect(contentsInShare(of: root).isEmpty)
        await settle()
        #expect(contentsInShare(of: root).isEmpty)
        #expect(macA.read("Trip/passport.jpg") == "passport")
    }

    /// Mac B's note, from before the picture was taken out, is being typed in as the next share arrives.
    @Test(arguments: [false, true])
    func aNoteStillTypedInKeepsItsOldPictureOutOfTheNextShare(pauses: Bool) async throws {
        let root = try await shareOfBothPictures()
        try cloud.stopSharing(#require(cloud.record(root)?.shareName))
        await macA.sync()
        try macA.write("# Plan\n\n![](map.png)\n", "Trip/Plan.md")
        await macA.sync()
        _ = try await shareFromMacA("Trip/Plan.md")
        macB.host.unsaved = [macB.folder().appendingPathComponent("Trip/Plan.md").standardizedFileURL.path]
        await macB.sync.syncNow()
        try macB.write("# Plan\n\n![](passport.jpg)\n\n![](map.png)\n\nMore\n", "Trip/Plan.md")
        if pauses {
            macB.host.unsaved = []
        }
        await macB.sync()
        #expect(contentsInShare(of: root) == ["map"])
        macB.host.unsaved = []
        await settle()
        #expect(contentsInShare(of: root) == ["map"])
    }

    /// Mac B's version of the deleted picture goes out ahead of a fetch, finding none in iCloud.
    @Test(arguments: ["edited", "folder renamed", "renamed"], [false, true])
    func aPictureDeletedBeforeTheNextShareStaysOutOfIt(change: String, reachesICloud: Bool) async throws {
        let root = try await shareOfBothPictures()
        macB.transport.failsFetch = !reachesICloud
        macB.transport.failsSends = true
        switch change {
        case "edited": try macB.write("passport 2", "Trip/passport.jpg")
        case "folder renamed": try macB.move("Trip", to: "Trips")
        default: try macB.move("Trip/passport.jpg", to: "Trip/id.jpg")
        }
        await macB.sync()
        try cloud.stopSharing(#require(cloud.record(root)?.shareName))
        await macA.sync()
        try macA.write("# Plan\n\n![](map.png)\n", "Trip/Plan.md")
        try FileManager.default.removeItem(at: macA.folder().appendingPathComponent("Trip/passport.jpg"))
        await macA.sync()
        await macA.sync()
        _ = try await shareFromMacA("Trip/Plan.md")
        macB.transport.failsFetch = false
        macB.transport.failsSends = false
        await macB.transport.sendChanges()
        await settle()
        #expect(contentsInShare(of: root) == ["map"])
    }

    /// Its save waits: as the shared note's version from Mac B waits here for unsaved typing, or after a send was cut.
    @Test(arguments: [false, true])
    func aFolderEmptiedIntoASharedNotesStaysDeleted(cut: Bool) async throws {
        try macA.write("photo", "Inbox/photo.jpg")
        try macA.write("# Plan\n", "Trip/Plan.md")
        await settle()
        let root = try await shareFromMacA("Trip/Plan.md")
        await settle()
        try macA.move("Inbox/photo.jpg", to: "Trip/photo.jpg")
        try FileManager.default.removeItem(at: macA.folder().appendingPathComponent("Inbox"))
        try macA.write("# Plan\n\n![](photo.jpg)\n", "Trip/Plan.md")
        if cut {
            macA.transport.failsSends = true
            await macA.sync()
            macA.transport.failsSends = false
            await macA.transport.sendChanges()
        } else {
            try macB.write("# Plan B\n", "Trip/Plan.md")
            await macB.sync()
            macA.host.unsaved = [macA.folder().appendingPathComponent("Trip/Plan.md").standardizedFileURL.path]
            await macA.sync()
        }
        await macB.sync()
        macA.host.unsaved = []
        await settle()
        #expect(cloud.folders(in: .notes) == ["Trip"])
        #expect(contentsInShare(of: root) == ["photo"])
    }

    /// The engine sends again once the network is back, without a fetch.
    @Test
    func aPictureWhoseSendWasCutStillJoinsItsShare() async throws {
        try macA.write("# Plan\n", "Trip/Plan.md")
        await settle()
        let root = try await shareFromMacA("Trip/Plan.md")
        await settle()
        try macA.write("photo", "Trip/photo.jpg")
        try macA.write("# Plan\n\n![](photo.jpg)\n", "Trip/Plan.md")
        macA.transport.failsSends = true
        await macA.sync()
        macA.transport.failsSends = false
        await macA.transport.sendChanges()
        for _ in 0..<1_000 where contentsInShare(of: root).isEmpty {
            await Task.yield()
        }
        #expect(contentsInShare(of: root) == ["photo"])
    }

    @Test
    func aPictureTakenOutOnAnotherMacAsTheNoteIsSharedStaysOut() async throws {
        let root = try await shareOfBothPictures()
        try cloud.stopSharing(#require(cloud.record(root)?.shareName))
        await settle()
        var tries = 0
        _ = try await macA.sync.shareNote(at: "Trip/Plan.md", in: .notes, unsavedNotes: [], rewrites: macA.rewrites) { note in
            tries += 1
            if tries == 1 {
                try macB.write("# Plan\n\n![](map.png)\n", "Trip/Plan.md")
                await macB.sync()
            }
            return try shareLikeTheService(note)
        }
        #expect(tries == 2)
        #expect(contentsInShare(of: root) == ["map"])
    }

    @Test
    func aPictureAddedAsSomeoneElseEditsJoinsAtOnce() async throws {
        try macA.write("One\n\nTwo\n\nThree\n", "Trip/Plan.md")
        await settle()
        let root = try await shareFromMacA("Trip/Plan.md")
        await settle()
        try participantSaves(Data("One\n\nTwo\n\nThree\n\ntheirs\n".utf8), as: root)
        try macA.write("photo", "Trip/photo.jpg")
        try macA.write("One\n\n![](photo.jpg)\n\nTwo\n\nThree\n", "Trip/Plan.md")
        await macA.sync.enterBackground()
        #expect(contentsInShare(of: root) == ["photo"])
    }

    /// It would go out ahead of the picture's move, and take another name on the other Mac.
    @Test(arguments: [false, true])
    func aFileWhereAPictureWaitingToJoinWasKeepsItsName(isNew: Bool) async throws {
        try macA.write("old", "Inbox/image.png")
        if !isNew {
            try macA.write("new", "Inbox/other.png")
        }
        try macA.write("# Plan\n", "Trip/Plan.md")
        await settle()
        _ = try await shareFromMacA("Trip/Plan.md")
        await settle()
        try macB.write("# Plan B\n", "Trip/Plan.md")
        await macB.sync()
        try macA.move("Inbox/image.png", to: "Trip/image.png")
        try macA.write("# Plan\n\n![](image.png)\n", "Trip/Plan.md")
        macA.host.unsaved = [macA.folder().appendingPathComponent("Trip/Plan.md").standardizedFileURL.path]
        await macA.sync()
        if isNew {
            try macA.write("new", "Inbox/image.png")
        } else {
            try macA.move("Inbox/other.png", to: "Inbox/image.png")
        }
        await macA.sync()
        await macB.sync()
        #expect(macB.read("Inbox/image.png") == "old")

        macA.host.unsaved = []
        await settle()
        await settle()
        #expect(macB.read("Inbox/image.png") == "new")
        #expect(macB.read("Trip/image.png") == "old")
        #expect(macB.files() == macA.files())
    }

    /// Its old folder waits with it, or another Mac still holding it there would keep that.
    @Test
    func aFolderEmptiedIntoAWaitingPicturesPlaceStaysDeleted() async throws {
        try macA.write("one", "Inbox/image.png")
        try macA.write("two", "Drafts/image.png")
        try macA.write("# Plan\n", "Trip/Plan.md")
        await settle()
        _ = try await shareFromMacA("Trip/Plan.md")
        await settle()
        try macB.write("# Plan B\n", "Trip/Plan.md")
        await macB.sync()
        macA.host.unsaved = [macA.folder().appendingPathComponent("Trip/Plan.md").standardizedFileURL.path]
        try macA.move("Inbox/image.png", to: "Trip/image.png")
        try macA.write("# Plan\n\n![](image.png)\n", "Trip/Plan.md")
        await macA.sync()
        try macA.move("Drafts/image.png", to: "Inbox/image.png")
        try FileManager.default.removeItem(at: macA.folder().appendingPathComponent("Drafts"))
        await macA.sync()
        await macB.sync()
        macA.host.unsaved = []
        await settle()
        await settle()
        #expect(!macA.folders().contains("Drafts"))
        #expect(!macB.folders().contains("Drafts"))
    }

    /// Mac B, asleep since, may hear of the note's new share before the picture's.
    @Test(arguments: [false, true])
    func aPictureMovedToAnotherNotesShareStaysInThatOne(noteFirst: Bool) async throws {
        try macA.write("passport", "Trip/passport.jpg")
        try macA.write("# Plan\n\n![](passport.jpg)\n", "Trip/Plan.md")
        try macA.write("# Visa\n", "Trip/Visa.md")
        await settle()
        let plan = try await shareFromMacA("Trip/Plan.md")
        await settle()
        try cloud.stopSharing(#require(cloud.record(plan)?.shareName))
        await macA.sync()
        try macA.write("# Plan\n", "Trip/Plan.md")
        try macA.write("# Visa\n\n![](passport.jpg)\n", "Trip/Visa.md")
        await macA.sync()
        let visa = try await shareFromMacA("Trip/Visa.md")
        _ = try await shareFromMacA("Trip/Plan.md")
        macB.transport.ordersDelivery = { records in
            records.filter { ($0.id == plan) == noteFirst } + records.filter { ($0.id == plan) != noteFirst }
        }
        await macB.sync.syncNow()
        #expect(contentsInShare(of: visa) == ["passport"])
        await macA.sync()
        await macB.sync()
        #expect(contentsInShare(of: plan).isEmpty)
    }

    /// Shares a plan that showed a passport and a visa, then stops sharing the plan, which still holds it by name.
    private func shareVisaBesideAnEndedPlan() async throws -> SyncRecordID {
        try macA.write("passport", "Trip/passport.jpg")
        try macA.write("# Plan\n\n![](passport.jpg)\n", "Trip/Plan.md")
        try macA.write("# Visa\n", "Trip/Visa.md")
        await settle()
        let plan = try await shareFromMacA("Trip/Plan.md")
        let visa = try await shareFromMacA("Trip/Visa.md")
        await settle()
        try cloud.stopSharing(#require(cloud.record(plan)?.shareName))
        try macA.write("# Plan\n", "Trip/Plan.md")
        await settle()
        return visa
    }

    /// Let go of by a share that was never made, or ended before Mac B heard of it.
    @Test(arguments: [false, true])
    func aPictureAddedAsAnotherShareLetsItGoStillJoins(isMade: Bool) async throws {
        let visa = try await shareVisaBesideAnEndedPlan()
        await macB.sync.syncLocalChanges()
        try #require(macB.sync.dirtyWorkspaces.isEmpty)
        try macB.write("# Visa\n\n![](passport.jpg)\n", "Trip/Visa.md")
        await macB.sync.reconcile(.notes)
        if isMade {
            let plan = try await shareFromMacA("Trip/Plan.md")
            try cloud.stopSharing(#require(cloud.record(plan)?.shareName))
        } else {
            let plan = try #require(macA.sync.seenNote(at: "Trip/Plan.md", in: .notes))
            _ = try? await macA.sync.shareNote(plan, unsavedNotes: [], rewrites: macA.rewrites) { _ in throw CancellationError() }
        }
        // Each compares only what asked for it.
        for _ in 0..<3 {
            await macB.sync.syncNow()
            await macB.sync.syncLocalChanges()
            await macA.sync()
        }
        #expect(contentsInShare(of: visa) == ["passport"])
    }

    @Test
    func aPictureThatJoinsAnotherShareAsItsLetGoStaysThere() async throws {
        let visa = try await shareVisaBesideAnEndedPlan()
        try macB.write("# Visa\n\n![](passport.jpg)\n", "Trip/Visa.md")
        macA.transport.beforeSending = { [macA, macB] in
            macA.transport.beforeSending = nil
            await macB.sync()
        }
        try macA.write("# Plan, more\n", "Trip/Plan.md")
        _ = try await shareFromMacA("Trip/Plan.md")
        #expect(contentsInShare(of: visa) == ["passport"])
    }

    @Test
    func aPictureInOneShareStaysThereAsAnotherMacAddsItToASecondNote() async throws {
        try macA.write("logo", "Trip/logo.png")
        try macA.write("# Plan\n", "Trip/Plan.md")
        try macA.write("# Visa\n", "Trip/Visa.md")
        await settle()
        let plan = try await shareFromMacA("Trip/Plan.md")
        _ = try await shareFromMacA("Trip/Visa.md")
        await settle()
        try macA.write("# Plan\n\n![](logo.png)\n", "Trip/Plan.md")
        await macA.sync()
        try macB.write("# Visa\n\n![](logo.png)\n", "Trip/Visa.md")
        await macB.sync()
        #expect(contentsInShare(of: plan) == ["logo"])
    }

    /// It goes to its share again, though that sync had fetched before.
    @Test
    func aPictureDeletedElsewhereAsItsSentGoesAgain() async throws {
        let root = try await shareOfBothPictures()
        try macB.write("passport 2", "Trip/passport.jpg")
        let id = try #require(cloud.fileID("Trip/passport.jpg"))
        macB.transport.beforeSending = { [cloud, macB] in
            macB.transport.beforeSending = nil
            _ = cloud.delete(id)
        }
        await macB.sync()
        #expect(contentsInShare(of: root) == ["map", "passport 2"])
    }

    /// Shares `Trip/Plan.md` from Mac A, showing a passport and a map.
    private func shareOfBothPictures() async throws -> SyncRecordID {
        try macA.write("passport", "Trip/passport.jpg")
        try macA.write("map", "Trip/map.png")
        try macA.write("# Plan\n\n![](passport.jpg)\n\n![](map.png)\n", "Trip/Plan.md")
        await settle()
        let root = try await shareFromMacA("Trip/Plan.md")
        await settle()
        try #require(contentsInShare(of: root) == ["map", "passport"])
        return root
    }
}
