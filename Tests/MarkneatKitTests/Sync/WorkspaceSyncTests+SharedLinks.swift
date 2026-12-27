import Foundation
import Testing

@testable import MarkneatKit

/// Whose links bring a workspace's files into a shared note's share (`SharedLinks`).
extension WorkspaceSyncTests {
    /// Shares the note at `path` from Mac A, as the share sheet does.
    @discardableResult
    func shareFromMacA(_ path: String) async throws -> SyncRecordID {
        try await share(path, from: macA)
    }

    func share(_ path: String, from mac: SyncTestMac) async throws -> SyncRecordID {
        _ = try await mac.sync.shareNote(at: path, in: .notes, unsavedNotes: [], rewrites: mac.rewrites) { note in
            try shareLikeTheService(note)
        }
        await mac.sync()
        await mac.sync()
        return try #require(cloud.fileID(path))
    }

    /// Trashes the file at `path`, letting its share stop, and returns where it went.
    func trash(_ path: String, on mac: SyncTestMac) async throws -> URL {
        let trashed = mac.profile.applicationSupportDirectory.appendingPathComponent(UUID().uuidString)
        let answer = mac.sync.letTrashStopSharing(at: path, in: .notes)
        try FileManager.default.moveItem(at: mac.folder().appendingPathComponent(path), to: trashed)
        await mac.sync.trashed(answering: answer)
        await mac.sync()
        await mac.sync()
        return trashed
    }

    func putBack(_ trashed: URL, _ path: String, on mac: SyncTestMac) throws {
        try FileManager.default.moveItem(at: trashed, to: mac.folder().appendingPathComponent(path))
    }

    /// Saves `text` as the note at `path`, as another person who may edit it does.
    func participantWrites(_ text: String, _ path: String) throws {
        try participantSaves(Data(text.utf8), as: #require(cloud.fileID(path)))
    }

    func participantSaves(_ content: Data, as id: SyncRecordID) throws {
        let current = try #require(cloud.record(id).flatMap { SyncPayloads.decode(SyncPayloads.File.self, from: $0.payload) })
        let file = SyncPayloads.File(
            path: current.path, digest: SyncDigest.of(content), size: content.count, editedOn: "Someone", basedOn: current.digest
        )
        cloud.restamp(id) { record in
            record.payload = SyncPayloads.encode(file)
            record.content = .inline(content)
            record.modifiedBy = .account("someone")
        }
    }

    /// Puts a file at `path` in the share of `root`, as another person who adds it to the note does.
    func participantAdds(_ text: String, at path: String, to root: SyncRecordID, name: String? = nil) {
        let content = Data(text.utf8)
        cloud.plant(SyncRecord(
            id: name.map { SyncRecordID(zone: root.zone, name: $0) } ?? .make(.file, in: root.zone), type: .file,
            payload: SyncPayloads.encode(SyncPayloads.File(path: path, digest: SyncDigest.of(content), size: content.count)),
            content: .inline(content), parent: root.name, modifiedBy: .account("someone")
        ))
    }

    func parent(of path: String) -> String? {
        cloud.fileID(path).flatMap { cloud.record($0)?.parent }
    }

    func settle() async {
        for _ in 0..<3 {
            await syncBoth()
        }
    }

    @Test
    func aLinkAnotherPersonAddsBringsNoFileIn() async throws {
        try macA.write("# Plan\n", "Plan.md")
        try macA.write("private", "Taxes.pdf")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")

        try participantWrites("# Plan\n\n![](Taxes.pdf)\n", "Plan.md")
        await settle()
        #expect(parent(of: "Taxes.pdf") == nil)

        try macA.write("# Plan, edited\n\n![](Taxes.pdf)\n", "Plan.md")
        await settle()
        #expect(parent(of: "Taxes.pdf") == nil, "An edit that keeps the link isn't one that adds it")
        #expect(cloud.record(root)?.shareName != nil)
    }

    @Test
    func aLinkAddedHereAsAnotherPersonEditsBringsItsFileIn() async throws {
        try macA.write("One\n\nTwo\n\nThree\n", "Plan.md")
        try macA.write("private", "Taxes.pdf")
        try macA.write("map", "map.png")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")

        try macA.write("One\n\n![](map.png)\n\nTwo\n\nThree\n", "Plan.md")
        try participantWrites("One\n\nTwo\n\nThree\n\n![](Taxes.pdf)\n", "Plan.md")
        await settle()

        #expect(cloud.files(in: .notes)["Plan.md"] == "One\n\n![](map.png)\n\nTwo\n\nThree\n\n![](Taxes.pdf)\n")
        #expect(parent(of: "map.png") == root.name)
        #expect(parent(of: "Taxes.pdf") == nil)
    }

    @Test
    func onlyMediaJoinAShare() async throws {
        try macA.write("![](Diary.md) ![](keys.txt) ![](plan.pdf) ![](clip.mov)\n", "Plan.md")
        for name in ["Diary.md", "keys.txt", "plan.pdf", "clip.mov"] {
            try macA.write(name, name)
        }
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")

        #expect(parent(of: "Diary.md") == nil)
        #expect(parent(of: "keys.txt") == nil)
        #expect(parent(of: "plan.pdf") == root.name)
        #expect(parent(of: "clip.mov") == root.name)
    }

    @Test(arguments: [true, false])
    func aFileAnotherPersonNamedStaysOutOnceItsRenamed(isThereFirst: Bool) async throws {
        try macA.write("# Plan\n", "Plan.md")
        if isThereFirst {
            try macA.write("private", "Taxes.pdf")
        }
        await syncBoth()
        _ = try await shareFromMacA("Plan.md")
        try participantWrites("![](Taxes.pdf)\n", "Plan.md")
        await settle()
        try macA.write("private", "Taxes.pdf")
        await settle()

        // As Markneat's rename does: the file, then the link that led to it.
        try macA.move("Taxes.pdf", to: "Taxes 2026.pdf")
        try macA.write("![](Taxes%202026.pdf)\n", "Plan.md")
        await settle()

        #expect(cloud.fileID("Taxes 2026.pdf") != nil)
        #expect(parent(of: "Taxes 2026.pdf") == nil)
    }

    @Test(arguments: ["Taxes.pdf", "../Taxes.pdf", "../../Outside.pdf"])
    func aLinkLeftFromAnEarlierShareStaysOutOfTheNext(_ link: String) async throws {
        try macA.write("# Plan\n", "Trips/Plan.md")
        try macA.write("private", "Trips/Taxes.pdf")
        try macA.write("private too", "Taxes.pdf")
        try macA.write("not in the workspace", "../Outside.pdf")
        await syncBoth()
        let root = try await shareFromMacA("Trips/Plan.md")
        try participantWrites("![](\(link))\n", "Trips/Plan.md")
        await settle()
        try cloud.stopSharing(#require(cloud.record(root)?.shareName))
        await settle()

        try await shareFromMacA("Trips/Plan.md")

        #expect(cloud.record(root)?.shareName != nil)
        #expect(cloud.files(in: .notes)["Trips/Plan.md"] == "![](\(link))\n", "No copy made for it")
        #expect(cloud.records.values.filter { $0.parent != nil }.isEmpty)
    }

    /// Mac B can't tell who added a link in a version that arrives, so it leaves the file to the Mac it was added on.
    @Test
    func aLinkThatArrivesFromThisAccountsOtherMacBringsNoFileInHere() async throws {
        try macA.write("# Plan\n", "Plan.md")
        try macA.write("map", "map.png")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        await macB.sync()

        try macA.write("![](map.png)\n", "Plan.md")
        await macA.sync.reconcile(.notes)
        #expect(macA.sync.record(for: try #require(cloud.fileID("map.png")))?.parent == root.name)
        let arrived = try #require(macA.sync.record(for: root))
        macB.sync.apply(SyncFetchedZone(zone: root.zone, changed: [arrived], deleted: []))
        await macB.sync.reconcile(.notes)
        #expect(macB.sync.shareParents[root.zone] == nil)

        await settle()
        #expect(parent(of: "map.png") == root.name)
    }

    @Test
    func aLinkAddedHereBeforeTheShareArrivesBringsItsFileIn() async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")

        try macB.write("map", "map.png")
        try macB.write("![](map.png)\n", "Plan.md")
        await macB.sync()
        await macB.sync()

        #expect(parent(of: "map.png") == root.name)
    }

    @Test
    func aLinkAddedBeforeItsFileIsHereBringsItInAfterARelaunch() async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        try macA.write("![](map.png)\n", "Plan.md")
        await settle()

        await macA.restart()
        try macA.write("map", "map.png")
        await settle()

        #expect(parent(of: "map.png") == root.name)
    }

    /// Too high to join as it is, it would go out as a copy at the next share. `byParticipant`: they put theirs in the
    /// place of mine; otherwise I took mine out.
    @Test(arguments: [false, true])
    func aFileOnlySomeoneElseStillLinksStaysOut(byParticipant: Bool) async throws {
        try macA.write("private", "Taxes.pdf")
        try macA.write("# Plan\n", "Trips/Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Trips/Plan.md")
        let (mine, theirs) = ("![](../Taxes.pdf)\n", "![](.././Taxes.pdf)\n")
        try macA.write(mine, "Trips/Plan.md")
        await settle()
        if !byParticipant {
            try participantWrites(mine + theirs, "Trips/Plan.md")
            await settle()
            try macA.write(theirs, "Trips/Plan.md")
        } else {
            try participantWrites(theirs, "Trips/Plan.md")
        }
        await settle()
        try cloud.stopSharing(#require(cloud.record(root)?.shareName))
        await settle()

        try await shareFromMacA("Trips/Plan.md")

        #expect(cloud.record(root)?.shareName != nil)
        #expect(cloud.records.values.filter { $0.parent != nil }.isEmpty)
    }
}
