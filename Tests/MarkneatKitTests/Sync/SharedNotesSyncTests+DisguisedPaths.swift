import Foundation
import MarkneatTestSupport
import Testing

@testable import MarkneatKit

/// A shared file whose path is made to open one of the person's own, by a client of its owner's own. APFS opens
/// `Passwords.md` as `Paßwords.md` too.
extension SharedNotesSyncTests {
    private func ownerAdds(_ text: String, at path: String, to root: SyncRecordID) {
        let file = SyncPayloads.File(path: path, digest: SyncDigest.of(Data(text.utf8)), size: text.utf8.count)
        owner.plant(SyncRecord(
            id: .make(.file, in: root.zone), type: .file, payload: SyncPayloads.encode(file), content: .inline(Data(text.utf8)),
            schemaVersion: SyncPayloads.sharedSchemaVersion, parent: root.name
        ))
    }

    private func contentsShared() -> [String] {
        owner.records.values.compactMap { $0.content?.data().flatMap { String(bytes: $0, encoding: .utf8) } }
    }

    @Test(arguments: ["x\u{600}/../Diary.md", "x/\u{301}../../Diary.md", "Paßwords.md"])
    func aSharedFileTakesNoneOfThePersonsOwn(path: String) async throws {
        let mine = path.contains("Diary") ? "Diary.md" : "Passwords.md"
        let macP = await world.addMac("Mac P", account: "participant")
        try macP.write("mine\n", mine)
        #expect(await world.settle())
        let root = try await share(permission: .readWrite)

        ownerAdds("theirs\n", at: path, to: root)
        await macP.sync()
        await macP.sync()
        #expect(macP.read(mine) == "mine\n")
        try macP.write("secret\n", mine)
        await macP.sync()
        await macP.sync()

        #expect(macP.read(mine) == "secret\n")
        #expect(!contentsShared().contains("secret\n"))
    }

    /// The person's file hasn't been compared yet, so neither sync holds it.
    @Test(arguments: ["mine\n", "theirs\n"])
    func aSharedFileGoesBesideOneThatNeverSynced(contents: String) async throws {
        let root = try await share(permission: .readWrite)
        let macP = try world.mac("Mac P")

        try macP.write(contents, "Diary.md")
        ownerAdds("theirs\n", at: "Diary.md", to: root)
        await macP.sync.syncNow()
        #expect(macP.read("Diary.md") == contents)
        #expect(!macP.claimedPaths().contains("Diary.md"))
        try macP.write("secret\n", "Diary.md")
        #expect(await world.settle())

        #expect(!contentsShared().contains("secret\n"))
        #expect(macP.read("Plan/Diary.md") == "theirs\n")
        #expect(!macP.files().keys.contains { $0.contains("Conflict") })
    }

    @Test
    func aNoteAnotherMacPlacedGoesBesideAFileThatNeverSynced() async throws {
        let macA = await world.addMac("Mac A", account: "owner")
        let macP = await world.addMac("Mac P", account: "participant")
        let macQ = await world.addMac("Mac Q", account: "participant")
        try macA.write("# Plan\n", "Plan.md")
        #expect(await world.settle())
        let root = try #require(owner.fileID("Plan.md"))
        let share = try #require(await macA.share(root, editor: macA.sync.sharingName))
        owner.invite("participant", to: share, permission: .readWrite)
        owner.accept(share, by: "participant")
        for _ in 0..<3 {
            await macP.sync()
        }
        #expect(macP.read("Plan.md") == "# Plan\n")

        try macQ.write("mine\n", "Plan.md")
        await macQ.sync.syncNow()
        #expect(macQ.read("Plan.md") == "mine\n")
        #expect(macQ.read("Plan/Plan.md") == "# Plan\n")
        #expect(await world.settle())

        #expect(owner.record(root)?.content?.data() == Data("# Plan\n".utf8))
        for mac in [macP, macQ] {
            #expect(mac.files().values.sorted() == ["# Plan\n", "mine\n", try #require(mac.read("Welcome.md"))].sorted())
        }
    }

    @Test
    func twoSharedFilesOneNameOpensEachKeepTheirOwn() async throws {
        let root = try await share(permission: .readWrite)
        let macP = try world.mac("Mac P")

        ownerAdds("one\n", at: "Passwords.md", to: root)
        ownerAdds("two\n", at: "Paßwords.md", to: root)
        await macP.sync()

        #expect(macP.files().values.filter { ["one\n", "two\n"].contains($0) }.count == 2)
        #expect(!macP.files().keys.contains { $0.contains("Conflict") })
    }

    /// Both syncs' records damaged: nothing says any more whose the person's file is.
    @Test
    func aSharedFileTakesNoneOfThePersonsOwnOnceRecordsAreLost() async throws {
        let macP = await world.addMac("Mac P", account: "participant")
        try macP.write("mine\n", "Diary.md")
        #expect(await world.settle())
        let root = try await share(permission: .readWrite)
        ownerAdds("theirs\n", at: "Diary.md", to: root)
        #expect(await world.settle())
        #expect(macP.read("Diary.md") == "mine\n")

        let stores = [macP.sync.store?.directory, macP.sync.shared?.store?.directory].compactMap(\.self)
        #expect(stores.count == 2)
        macP.sync.stop()
        for store in stores {
            try Data("{".utf8).write(to: store.appendingPathComponent("state.json"))
        }
        await macP.restart()
        #expect(await world.settle())
        #expect(macP.read("Diary.md") == "mine\n")
        try macP.write("secret\n", "Diary.md")
        #expect(await world.settle())

        #expect(!contentsShared().contains("secret\n"))
    }

    @Test
    func aSharedNoteMovedIntoALinkOnAnotherMacStaysInTheWorkspace() async throws {
        let root = try await share(permission: .readWrite)
        let macP = try world.mac("Mac P")
        let macQ = await world.addMac("Mac Q", account: "participant")
        #expect(await world.settle())
        #expect(macQ.read("Plan.md") == "# Plan\n")
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent("Outside-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: outside) }
        try FileManager.default.createSymbolicLink(at: macQ.folder().appendingPathComponent("out"), withDestinationURL: outside)

        let out = macP.folder().appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        _ = macP.sync.moveSharedNote(at: macP.folder().appendingPathComponent("Plan.md"), into: out)
        #expect(await world.settle())

        #expect(macP.read("out/Plan.md") == "# Plan\n")
        #expect(try FileManager.default.contentsOfDirectory(atPath: outside.path).isEmpty)
        #expect(macQ.files().values.contains("# Plan\n"))
        #expect(owner.record(root)?.content?.data() == Data("# Plan\n".utf8))
    }

    /// As to a drive that isn't there.
    @Test(arguments: [false, true])
    func aSharedNoteMovedIntoALinkLeadingNowhereArrives(arrivedBefore: Bool) async throws {
        try await share(permission: .readWrite)
        let macP = try world.mac("Mac P")
        let macQ = await world.addMac("Mac Q", account: "participant") { $0.transport.failsFetch = !arrivedBefore }
        if arrivedBefore {
            #expect(await world.settle())
        }
        try FileManager.default.createSymbolicLink(atPath: macQ.folder().appendingPathComponent("out").path, withDestinationPath: "/Volumes/Gone")
        let out = macP.folder().appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        _ = macP.sync.moveSharedNote(at: macP.folder().appendingPathComponent("Plan.md"), into: out)
        await macP.sync()
        macQ.transport.failsFetch = false
        #expect(await world.settle())
        #expect(await world.settle())

        #expect(macQ.files().values.contains("# Plan\n"))
        #expect(macP.read("out/Plan.md") == "# Plan\n")
        #expect(macQ.sync.issues.isEmpty)
    }

    /// Its folder named after it too, the path would be longer than a disk takes.
    @Test
    func aSharedNoteWithALongNameArrivesBesideOneOfThatName() async throws {
        let name = String(repeating: "각", count: 80) + ".md"
        let macP = await world.addMac("Mac P", account: "participant")
        try macP.write("mine\n", name)
        #expect(await world.settle())
        try await share([name: "# Plan\n"], note: name)
        try macP.write("later\n", "Later.md")
        #expect(await world.settle())

        #expect(macP.read(name) == "mine\n")
        #expect(macP.read(String(repeating: "각", count: 13) + "/" + name) == "# Plan\n")
        #expect(world.server.cloud(for: "participant").files(in: .notes)["Later.md"] != nil)
    }

    @Test
    func aSharedFileGoesNowhereALinkLeads() async throws {
        let root = try await share(permission: .readWrite)
        let macP = try world.mac("Mac P")
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent("Outside-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: outside) }
        try FileManager.default.createSymbolicLink(at: macP.folder().appendingPathComponent("out"), withDestinationURL: outside)

        ownerAdds("theirs\n", at: "out/theirs.md", to: root)
        #expect(await world.settle())

        #expect(try FileManager.default.contentsOfDirectory(atPath: outside.path).isEmpty)
        #expect(macP.read("Plan/out/theirs.md") == "theirs\n")
        #expect(macP.read("Plan/Plan.md") == "# Plan\n")
    }

    /// The person swaps their note with the shared one, which came in a folder of its own, leaving its picture there.
    @Test
    func aSharedNoteSentBackToItsFolderTakesNoneOfThePersonsOwnThere() async throws {
        let macP = await world.addMac("Mac P", account: "participant")
        try macP.write("mine\n", "Plan.md")
        #expect(await world.settle())
        let root = try await share(permission: .readWrite)
        ownerAdds("map", at: "map.png", to: root)
        #expect(await world.settle())
        try macP.move("Plan.md", to: "tmp.md")
        try macP.move("Plan/Plan.md", to: "Plan.md")
        try macP.move("tmp.md", to: "Plan/Plan.md")
        #expect(await world.settle())

        try macP.write("my picture", "new.png")
        ownerAdds("their picture", at: "new.png", to: root)
        #expect(await world.settle())
        #expect(macP.read("Plan/Plan.md") == "mine\n")
        #expect(macP.read("new.png") == "my picture")
        try macP.write("secret\n", "Plan/Plan.md")
        #expect(await world.settle())

        #expect(!contentsShared().contains("secret\n"))
        #expect(macP.files().values.contains("their picture"))
    }

    @Test
    func aSharedNoteWhoseFolderBecameALinkTakesNoneOfThePersonsOwn() async throws {
        let macP = await world.addMac("Mac P", account: "participant")
        try await share(permission: .readWrite)
        let folder = macP.folder().appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        _ = macP.sync.moveSharedNote(at: macP.folder().appendingPathComponent("Plan.md"), into: folder)
        #expect(await world.settle())
        try macP.write("mine\n", "Plan.md")
        #expect(await world.settle())

        let elsewhere = try TemporaryFolder()
        defer { elsewhere.cleanUp() }
        let moved = elsewhere.url.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.moveItem(at: folder, to: moved)
        try FileManager.default.createSymbolicLink(at: folder, withDestinationURL: moved)
        #expect(await world.settle())
        try macP.write("mine still\n", "Plan.md")
        #expect(await world.settle())

        #expect(macP.read("Plan.md") == "mine still\n")
        #expect(!contentsShared().contains { $0.contains("mine") })
    }

    @Test(arguments: [false, true])
    func aSharedNoteWhoseFolderBecameALinkLeavesTheNoteThatLeadsTo(isInWorkspace: Bool) async throws {
        let macP = await world.addMac("Mac P", account: "participant")
        try await share(permission: .readWrite)
        let folder = macP.folder().appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        _ = macP.sync.moveSharedNote(at: macP.folder().appendingPathComponent("Plan.md"), into: folder)
        #expect(await world.settle())
        let elsewhere = try TemporaryFolder()
        defer { elsewhere.cleanUp() }
        let own = (isInWorkspace ? macP.folder() : elsewhere.url).appendingPathComponent("Own", isDirectory: true)
        try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
        try Data("mine\n".utf8).write(to: own.appendingPathComponent("Plan.md"))
        #expect(await world.settle())

        try FileManager.default.removeItem(at: folder)
        try FileManager.default.createSymbolicLink(at: folder, withDestinationURL: own)
        #expect(await world.settle())

        #expect(try String(contentsOf: own.appendingPathComponent("Plan.md"), encoding: .utf8) == "mine\n")
        #expect(!contentsShared().contains { $0.contains("mine") })
        #expect(macP.read("Plan.md")?.isEmpty == false)
    }

    @Test
    func aSharedNotesPictureFolderThatBecameALinkSharesNoneOfThePersonsOwn() async throws {
        try await share(["Plan.md": "![Map](assets/map.png)\n", "assets/map.png": "map"], permission: .readWrite)
        let macP = try world.mac("Mac P")
        let elsewhere = try TemporaryFolder()
        defer { elsewhere.cleanUp() }
        try Data("my map".utf8).write(to: elsewhere.url.appendingPathComponent("map.png"))
        let folder = macP.folder().appendingPathComponent("assets", isDirectory: true)
        try FileManager.default.removeItem(at: folder)
        try FileManager.default.createSymbolicLink(at: folder, withDestinationURL: elsewhere.url)
        _ = await world.settle()

        #expect(!contentsShared().contains("my map"))
        #expect(try String(contentsOf: elsewhere.url.appendingPathComponent("map.png"), encoding: .utf8) == "my map")
    }

    @Test(.timeLimit(.minutes(1)))
    func filesInVeryDeepFoldersHoldNothingUp() async throws {
        let root = try await share(permission: .readWrite)
        let folder = String(repeating: "a/", count: 400)
        for name in 1...5 {
            ownerAdds("deep", at: folder + "\(name).png", to: root)
        }
        #expect(await world.settle())

        #expect(try world.mac("Mac P").read(folder + "5.png") == "deep")
    }
}
