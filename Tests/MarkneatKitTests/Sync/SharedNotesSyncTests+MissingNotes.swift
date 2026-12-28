import Foundation
import Testing

@testable import MarkneatKit

/// A received note trashed while offline, which stays claimed at its path until a fetch brings it back.
extension SharedNotesSyncTests {
    private func setOffline(_ offline: Bool, _ mac: SyncTestMac) throws {
        let shared = try #require(mac.sharedTransport)
        (shared.failsFetch, shared.failsSaves) = (offline, offline ? "Offline" : nil)
        (mac.transport.failsFetch, mac.transport.failsSends) = (offline, offline)
    }

    private func notes(on mac: SyncTestMac) -> [String: String] {
        mac.files().filter { $0.key != WelcomeTemplate.fileName }
    }

    /// Shares both, and has Mac P trash `Plan.md` and rename `Party.md` to it, as a compare has seen.
    private func renameOverATrashedOne() async throws -> (plan: SyncRecordID, party: SyncRecordID) {
        let plan = try await share(["Plan.md": "# Plan\n"], permission: .readWrite)
        let party = try await share(["Party.md": "party\n"], note: "Party.md", permission: .readWrite)
        let macP = try world.mac("Mac P")
        try setOffline(true, macP)
        try FileManager.default.removeItem(at: macP.folder().appendingPathComponent("Plan.md"))
        try macP.move("Party.md", to: "Plan.md")
        await macP.sync()
        return (plan, party)
    }

    /// Which of the two records comes first is chance.
    @Test(arguments: [false, true], 0..<4)
    func aReceivedNoteGivenATrashedReceivedOnesNameKeepsItsEdits(compared: Bool, _: Int) async throws {
        let (plan, party) = try await renameOverATrashedOne()
        let macP = try world.mac("Mac P")
        try CoordinatedFiles.write(Data("party\nmore\n".utf8), to: macP.folder().appendingPathComponent("Plan.md"))
        if compared {
            await macP.sync()
        } else {
            macP.sharedTransport?.failsSaves = nil
            macP.sharedTransport?.enqueue([.save(SyncRecordID(zone: .shared(owner: owner.ownerName, workspace: .notes), name: party.name))])
            await macP.sharedTransport?.sendChanges()
        }
        try setOffline(false, macP)
        await macP.sync.syncNow(retryingFailures: true)
        #expect(await world.settle())
        #expect(owner.record(plan)?.content?.data() == Data("# Plan\n".utf8))
        #expect(owner.record(party)?.content?.data() == Data("party\nmore\n".utf8))
        expectNoViolations()
    }

    @Test(arguments: [false, true], 0..<4)
    func leavingAReceivedNoteGivenATrashedOnesNameLeavesThatOne(isEdited: Bool, _: Int) async throws {
        let (plan, _) = try await renameOverATrashedOne()
        let macP = try world.mac("Mac P")
        let place = macP.folder().appendingPathComponent("Plan.md")
        if isEdited {
            try CoordinatedFiles.write(Data("party\nmore\n".utf8), to: place)
        }
        _ = macP.sync.leaveSharedNote(at: place)
        #expect(macP.read("Plan.md") == nil)
        try setOffline(false, macP)
        #expect(await world.settle())
        #expect(notes(on: macP) == ["Plan.md": "# Plan\n"])
        #expect(owner.record(plan)?.content?.data() == Data("# Plan\n".utf8))
    }

    @Test
    func aPictureMadeInATrashedSharedOnesPlaceIsNotInTheShare() async throws {
        try await share(["Plan.md": "![](map.png)\n", "map.png": "old"], permission: .readWrite)
        let macP = try world.mac("Mac P")
        let (note, picture) = (macP.folder().appendingPathComponent("Plan.md"), macP.folder().appendingPathComponent("map.png"))
        #expect(try #require(macP.sync.assetClaim(for: note)).holds(picture))
        try setOffline(true, macP)
        try FileManager.default.removeItem(at: picture)
        await macP.sync()
        try macP.write("new", "map.png")
        await macP.sync()
        #expect(try !#require(macP.sync.assetClaim(for: note)).holds(picture))
    }

    @Test(arguments: [false, true])
    func aNoteMadeInATrashedReceivedOnesPlaceStaysPrivate(relaunched: Bool) async throws {
        let plan = try await share(["Plan.md": "# Plan\n"], permission: .readWrite)
        let macP = try world.mac("Mac P")
        try setOffline(true, macP)
        let place = macP.folder().appendingPathComponent("Plan.md")
        try FileManager.default.removeItem(at: place)
        await macP.sync()
        if relaunched {
            await macP.restart(configuring: { ($0.failsFetch, $0.failsSends) = (true, true) }, configuringShared: { $0.failsFetch = true })
        }
        try macP.write("private\n", "Plan.md")
        await macP.sync()
        #expect(macP.sync.assetClaim(for: place) == nil)
        #expect(macP.sync.receivedNote(at: "Plan.md", in: .notes) == nil)
        #expect(macP.sync.sharedNoteFiles().isEmpty)
        try setOffline(false, macP)
        #expect(await world.settle())
        #expect(owner.record(plan)?.content?.data() == Data("# Plan\n".utf8))
        #expect(macP.read("Plan.md") == "private\n")
        #expect(macP.files().values.contains("# Plan\n"))
        expectNoViolations()
    }

    @Test
    func movingANoteMadeInATrashedReceivedOnesPlaceLeavesThatOne() async throws {
        let plan = try await share(["Plan.md": "# Plan\n"], permission: .readWrite)
        let macP = try world.mac("Mac P")
        try setOffline(true, macP)
        try FileManager.default.removeItem(at: macP.folder().appendingPathComponent("Plan.md"))
        await macP.sync()
        try macP.write("private\n", "Plan.md")
        await macP.sync()
        let folder = macP.folder()
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Sub"), withIntermediateDirectories: true)
        try macP.move("Plan.md", to: "Sub/Plan.md")
        macP.sync.itemMoved(from: folder.appendingPathComponent("Plan.md"), to: folder.appendingPathComponent("Sub/Plan.md"))
        await macP.sync()
        try setOffline(false, macP)
        #expect(await world.settle())
        #expect(notes(on: macP) == ["Plan.md": "# Plan\n", "Sub/Plan.md": "private\n"])
        #expect(owner.record(plan)?.content?.data() == Data("# Plan\n".utf8))
        expectNoViolations()
    }

    /// As vim saves: a new file over the old one, with a picture pasted before sync has compared.
    @Test
    func aPicturePastedAsAnotherAppSavedItsReceivedNoteJoinsTheShare() async throws {
        _ = try await share(["Plan.md": "# Plan\n"], permission: .readWrite)
        let macP = try world.mac("Mac P")
        let place = macP.folder().appendingPathComponent("Plan.md")
        try Data("# Plan\nvim\n".utf8).write(to: place, options: .atomic)
        let image = try AssetImporter.importData(
            Data("png".utf8), named: "image", pathExtension: "png", into: macP.folder(), claim: macP.sync.assetClaim(for: place)
        ).source
        try CoordinatedFiles.write(Data("# Plan\nvim\n![](\(image))\n".utf8), to: place)
        #expect(await world.settle())
        #expect(try world.mac("Mac A").read(image) == "png")
        #expect(macP.cloud.fileID(image) == nil)
    }

    @Test
    func aReceivedNotePutBackFromTheTrashIsItselfAgain() async throws {
        let plan = try await share(["Plan.md": "# Plan\n"], permission: .readWrite)
        let macP = try world.mac("Mac P")
        try setOffline(true, macP)
        let place = macP.folder().appendingPathComponent("Plan.md")
        let away = macP.folder().deletingLastPathComponent().appendingPathComponent("away.md")
        try FileManager.default.moveItem(at: place, to: away)
        await macP.sync()
        try FileManager.default.moveItem(at: away, to: place)
        try CoordinatedFiles.write(Data("# Plan\nmine\n".utf8), to: place)
        try setOffline(false, macP)
        #expect(await world.settle())
        #expect(owner.record(plan)?.content?.data() == Data("# Plan\nmine\n".utf8))
        #expect(notes(on: macP) == ["Plan.md": "# Plan\nmine\n"])
    }
}
