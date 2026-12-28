import Foundation
import Testing

@testable import MarkneatKit

/// Whose links bring files into a share of a note another person shared with this account before, once it's this account's own.
extension SharedNotesSyncTests {
    enum LetGo: CaseIterable {
        /// Changed here, so it stays.
        case edited
        /// Changed further before sync compares it.
        case beingEdited
        /// Its workspace's folder was elsewhere as the share ended.
        case editedAndAway
        case putBack
        case leftAndPutBack
        /// Changed before any compare finds it, as when it was open, typed in and restored.
        case putBackEdited
        /// A whole fetch didn't bring its share, before it went to the Trash here.
        case detachedAndPutBack
    }

    private func shareOn(_ path: String, from mac: SyncTestMac) async throws -> SyncRecordID {
        _ = try await mac.sync.shareNote(at: path, in: .notes, unsavedNotes: [], rewrites: mac.rewrites) { note in
            try #require(mac.cloud.share(note.root, as: note.newShare))
        }
        #expect(await world.settle())
        let note = try #require(mac.cloud.fileID(path))
        #expect(mac.cloud.record(note)?.shareName != nil)
        return note
    }

    private func parent(of path: String, on mac: SyncTestMac) throws -> String? {
        try mac.cloud.record(#require(mac.cloud.fileID(path)))?.parent
    }

    private func stopSharing(_ root: SyncRecordID) throws {
        try owner.stopSharing(#require(owner.record(root)?.shareName))
    }

    /// The owner of the first share named the file.
    @Test(arguments: LetGo.allCases)
    func aFileAnotherPersonNamedStaysOutOnceTheirNoteIsMine(_ how: LetGo) async throws {
        let text = "# Plan\n\n![](Taxes.pdf)\n"
        let root = try await share(permission: .readWrite)
        let macP = try world.mac("Mac P")
        try macP.write("private", "Taxes.pdf")
        try world.mac("Mac A").write(text, "Plan.md")
        #expect(await world.settle())
        #expect(macP.read("Plan.md") == text)

        switch how {
        case .edited:
            try macP.write(text + "Mine\n", "Plan.md")
            try stopSharing(root)
        case .beingEdited:
            try macP.write(text + "Mine\n", "Plan.md")
            try stopSharing(root)
            await macP.sharedTransport?.fetchChanges()
            try macP.write(text + "Mine, and more\n", "Plan.md")
        case .editedAndAway:
            try macP.write(text + "Mine\n", "Plan.md")
            #expect(await world.settle())
            let (folder, away) = (macP.folder(), macP.profile.applicationSupportDirectory.appendingPathComponent("Away"))
            try FileManager.default.moveItem(at: folder, to: away)
            try stopSharing(root)
            #expect(await world.settle())
            try FileManager.default.moveItem(at: away, to: folder)
        case .putBack, .leftAndPutBack, .putBackEdited:
            world.expectedTrash["Mac P"] = ["Plan.md"]
            if how == .leftAndPutBack {
                #expect(macP.sync.leaveSharedNote(at: macP.folder().appendingPathComponent("Plan.md")))
            } else {
                try stopSharing(root)
            }
            #expect(await world.settle())
            #expect(macP.read("Plan.md") == nil)
            try macP.write(how == .putBackEdited ? text + "Mine\n" : text, "Plan.md")
        case .detachedAndPutBack:
            try stopSharing(root)
            macP.sharedTransport?.resetState()
            #expect(await world.settle())
            try FileManager.default.removeItem(at: macP.folder().appendingPathComponent("Plan.md"))
            #expect(await world.settle())
            try macP.write(text, "Plan.md")
        }
        #expect(await world.settle())
        #expect(macP.claimedPaths().isEmpty)
        try macP.write("added here", "map.png")
        try macP.write(#require(macP.read("Plan.md")) + "![](map.png)\n", "Plan.md")
        #expect(await world.settle())
        let note = try await shareOn("Plan.md", from: macP)

        #expect(try parent(of: "map.png", on: macP) == note.name)
        #expect(try parent(of: "Taxes.pdf", on: macP) == nil)
    }

    /// Sync keeps no agreed text of such a note.
    @Test
    func aFileNamedByANoteInAnOlderEncodingStaysOut() async throws {
        let text = Data("![](Taxes.pdf)\nCaf".utf8) + [0xE9]
        let root = try await share()
        let macP = try world.mac("Mac P")
        let note = macP.folder().appendingPathComponent("Plan.md")
        try macP.write("private", "Taxes.pdf")
        try text.write(to: world.mac("Mac A").folder().appendingPathComponent("Plan.md"))
        #expect(await world.settle())
        #expect(try Data(contentsOf: note) == text)
        world.expectedTrash["Mac P"] = ["Plan.md"]
        try stopSharing(root)
        #expect(await world.settle())
        try text.write(to: note)
        #expect(await world.settle())

        _ = try await shareOn("Plan.md", from: macP)

        #expect(try parent(of: "Taxes.pdf", on: macP) == nil)
    }

    /// As a share made before only media joined one can hold.
    @Test
    func aFileNamedByANoteTakenOutOfAShareStaysOut() async throws {
        let text = Data("![](Taxes.pdf)\n".utf8)
        let root = try await share(permission: .readWrite)
        let macP = try world.mac("Mac P")
        try macP.write("private", "Taxes.pdf")
        let list = SyncRecordID.make(.file, in: root.zone)
        owner.plant(SyncRecord(
            id: list, type: .file,
            payload: SyncPayloads.encode(SyncPayloads.File(path: "List.md", digest: SyncDigest.of(text), size: text.count)),
            content: .inline(text), parent: root.name, modifiedBy: .account("owner")
        ))
        #expect(await world.settle())
        #expect(macP.claimedPaths() == ["Plan.md", "List.md"])

        try macP.write("![](Taxes.pdf)\nMine\n", "List.md")
        owner.restamp(list) { $0.parent = nil }
        #expect(await world.settle())
        #expect(macP.claimedPaths() == ["Plan.md"])
        _ = try await shareOn("List.md", from: macP)

        #expect(try parent(of: "Taxes.pdf", on: macP) == nil)
    }

    /// Changed here, so the note and its picture stay.
    @Test
    func aPictureSharedWithMeGoesOnWithItsNote() async throws {
        let root = try await share(["Plan.md": "![](map.png)\n", "map.png": "map"])
        let macP = try world.mac("Mac P")
        try macP.write("![](map.png)\nMine\n", "Plan.md")
        try stopSharing(root)
        #expect(await world.settle())

        let note = try await shareOn("Plan.md", from: macP)

        #expect(try parent(of: "map.png", on: macP) == note.name)
    }

    /// A third person's note and picture come to "Mac P".
    private func receiveTrip() async throws -> SyncTestMac {
        let macT = await world.addMac("Mac T", account: "third")
        let macP = await world.addMac("Mac P", account: "participant")
        try macT.write("theirs", "photo.png")
        try macT.write("![](photo.png)\n", "Trip.md")
        #expect(await world.settle())
        let note = try #require(macT.cloud.fileID("Trip.md"))
        let trip = try #require(await macT.share(note))
        macT.cloud.invite("participant", to: trip, permission: .readOnly)
        macT.cloud.accept(trip, by: "participant")
        #expect(await world.settle())
        #expect(macP.claimedPaths() == ["Trip.md", "photo.png"])
        return macP
    }

    /// Their note named it, but a third person shared it. A move of the note makes a copy of it, as that person's note shows
    /// it too.
    @Test(arguments: [false, true])
    func aPictureAnotherPersonSharedStaysOut(isMoved: Bool) async throws {
        let macP = try await receiveTrip()
        let folder = macP.folder()
        let root = try await share(["Plan.md": "![](photo.png)\n"])
        try macP.write("# Other\n", "Work/Other.md")
        try macP.write("# Other\n", "Trips/Other.md")
        #expect(await world.settle())
        for name in ["Trip.md", "Plan.md"] {
            #expect(macP.sync.moveSharedNote(at: folder.appendingPathComponent(name), into: folder.appendingPathComponent("Trips")) != nil)
        }
        #expect(await world.settle())
        #expect(macP.claimedPaths() == ["Trips/Trip.md", "Trips/photo.png", "Trips/Plan.md"])
        world.expectedTrash["Mac P"] = ["Plan.md"]
        try stopSharing(root)
        #expect(await world.settle())
        try macP.write("![](photo.png)\nMine\n", "Trips/Plan.md")
        #expect(await world.settle())
        if isMoved {
            _ = try AssetAwareMover.transfer(.init(
                item: folder.appendingPathComponent("Trips/Plan.md"), folder: folder.appendingPathComponent("Work"), mode: .move,
                crossesWorkspaces: false, rewrites: macP.rewrites, root: folder
            ))
            #expect(await world.settle())
            #expect(macP.read("Work/photo.png") == "theirs")
        }

        let note = try await shareOn(isMoved ? "Work/Plan.md" : "Trips/Plan.md", from: macP)

        #expect(!macP.cloud.records.values.contains { $0.parent == note.name })
    }

    /// Someone named it in a note of this account's own.
    @Test
    func aPictureAnotherPersonSharedStaysOutOnceMyNoteIsPutBack() async throws {
        let macP = try await receiveTrip()
        try macP.write("# Mine\n", "Mine.md")
        #expect(await world.settle())
        let first = try await shareOn("Mine.md", from: macP)
        let text = Data("![](photo.png)\n".utf8)
        macP.cloud.restamp(first) { record in
            record.payload = SyncPayloads.encode(SyncPayloads.File(path: "Mine.md", digest: SyncDigest.of(text), size: text.count))
            record.content = .inline(text)
            record.modifiedBy = .account("someone")
        }
        #expect(await world.settle())
        #expect(macP.read("Mine.md") == "![](photo.png)\n")

        let note = macP.folder().appendingPathComponent("Mine.md")
        let trashed = macP.profile.applicationSupportDirectory.appendingPathComponent("Mine.md")
        let answer = macP.sync.letTrashStopSharing(at: "Mine.md", in: .notes)
        try FileManager.default.moveItem(at: note, to: trashed)
        await macP.sync.trashed(answering: answer)
        #expect(await world.settle())
        try FileManager.default.moveItem(at: trashed, to: note)
        #expect(await world.settle())
        let again = try await shareOn("Mine.md", from: macP)

        #expect(again != first)
        #expect(!macP.cloud.records.values.contains { $0.parent == again.name })
    }

    /// It comes back holding the same, which the file it named doesn't tell.
    @Test
    func aFileAddedOnceTheirNoteIsBackStaysOut() async throws {
        let text = "![](Taxes.pdf)\n"
        let root = try await share(["Plan.md": text])
        let macP = try world.mac("Mac P")
        world.expectedTrash["Mac P"] = ["Plan.md"]
        try stopSharing(root)
        #expect(await world.settle())
        try macP.write(text, "Plan.md")
        #expect(await world.settle())

        _ = try await shareOn("Plan.md", from: macP)
        try macP.write("private", "Taxes.pdf")
        #expect(await world.settle())

        #expect(try parent(of: "Taxes.pdf", on: macP) == nil)
    }

    /// Their note only linked to it, which shows no one what it holds.
    @Test
    func aPictureTheirNoteOnlyLinkedToJoinsMine() async throws {
        let root = try await share(["Plan.md": "[map](map.png)\n"])
        let macP = try world.mac("Mac P")
        try macP.write("mine", "map.png")
        #expect(await world.settle())
        world.expectedTrash["Mac P"] = ["Plan.md"]
        try stopSharing(root)
        #expect(await world.settle())

        try macP.write("# Mine\n\n![](map.png)\n", "Mine.md")
        #expect(await world.settle())
        let note = try await shareOn("Mine.md", from: macP)

        #expect(try parent(of: "map.png", on: macP) == note.name)
    }

    /// Written on another of this account's Macs, it comes before this one compares where theirs was.
    @Test
    func aPictureOfMyNoteInTheirsPlaceJoins() async throws {
        let root = try await share(["Plan.md": "# Plan\n\n[Other](Other.md)\n"])
        let macP = try world.mac("Mac P")
        let macQ = await world.addMac("Mac Q", account: "participant")
        #expect(await world.settle())
        world.expectedTrash["Mac P"] = ["Plan.md"]
        world.expectedTrash["Mac Q"] = ["Plan.md"]
        try stopSharing(root)
        await macQ.sync()
        await macQ.sync()
        try macQ.write("mine", "assets/image.png")
        try macQ.write("# Mine\n\n![](assets/image.png)\n", "Plan.md")
        await macQ.sync()
        await macQ.sync()

        await macP.sharedTransport?.fetchChanges()
        await macP.transport.fetchChanges()
        #expect(await world.settle())
        let note = try await shareOn("Plan.md", from: macP)

        #expect(try parent(of: "assets/image.png", on: macP) == note.name)
    }

    /// Pasted images are named alike, so a note holding nothing else reads as the other did; or it takes the place of one
    /// that named another file.
    @Test(arguments: [("", "Untitled.md"), ("![](Taxes.pdf)\n", "Plan.md")])
    func aPictureOfMyNoteJoinsThoughOneSharedWithMeWasLikeIt(theirs: String, path: String) async throws {
        let text = "![](assets/image.png)\n"
        let root = try await share(["Plan.md": text + theirs, "assets/image.png": "theirs"])
        let macP = try world.mac("Mac P")
        world.expectedTrash["Mac P"] = ["Plan.md", "image.png"]
        try stopSharing(root)
        #expect(await world.settle())

        try macP.write("mine", "assets/image.png")
        try macP.write(text, path)
        #expect(await world.settle())
        try macP.write("# Bug\n\n" + text, path)
        #expect(await world.settle())
        let note = try await shareOn(path, from: macP)

        #expect(try parent(of: "assets/image.png", on: macP) == note.name)
    }

    /// Theirs goes over a change made here that the share can't take, which is kept beside it.
    @Test(arguments: [SyncTestCloud.Permission.readWrite, .readOnly])
    func aFileAnotherPersonNamedStaysOutOfACopyKeptBesideTheirNote(_ permission: SyncTestCloud.Permission) async throws {
        try await share(permission: permission)
        let (macP, macA) = (try world.mac("Mac P"), try world.mac("Mac A"))
        try macP.write("private", "Taxes.pdf")
        try macA.write("# Plan\n\n![](Taxes.pdf)\n", "Plan.md")
        #expect(await world.settle())
        try macP.write("# My plan\n\n![](Taxes.pdf)\n", "Plan.md")
        if permission == .readWrite {
            try macA.write("# Owner's plan\n\n![](Taxes.pdf)\n", "Plan.md")
            await macA.sync()
        }
        #expect(await world.settle())
        let copy = try #require(macP.files().keys.first { $0.contains("(") })
        _ = try await macP.sync.shareNote(at: copy, in: .notes, unsavedNotes: [], rewrites: macP.rewrites) { note in
            try #require(macP.cloud.share(note.root, as: note.newShare))
        }
        #expect(await world.settle())
        let note = try #require(macP.cloud.fileID(copy))
        // What it brings in is a copy, as the note it was kept beside shows the file too.
        #expect(!macP.cloud.records.values.contains { $0.parent == note.name })
    }
}
