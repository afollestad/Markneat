import Foundation
import MarkneatTestSupport
import Testing

@testable import MarkneatKit

/// A note someone else shares here, copied or moved to another workspace, where this person shares it.
extension SharedNotesSyncTests {
    /// Copies the note at `path` on `mac` to a workspace of its own, as the app does.
    private func send(_ path: String, on mac: SyncTestMac, to work: WorkspaceID, mode: AssetAwareMover.Mode = .copy) throws {
        let item = mac.folder().appendingPathComponent(path)
        let links = mac.sync.linksLeaving(item)
        let outcome = try AssetAwareMover.transfer(.init(
            item: item, folder: mac.folder(work), mode: mode, crossesWorkspaces: true, rewrites: mac.rewrites, root: mac.folder()
        ))
        links.map { mac.sync.linksTravelled($0, to: outcome.destination) }
    }

    /// The names of what sharing the note at `path` in `work` leaves out, once none of it went with the note.
    private func leftOut(sharing path: String, in work: WorkspaceID, from mac: SyncTestMac) async throws -> [String] {
        var told: [String] = []
        _ = try await mac.sync.shareNote(
            at: path, in: work, unsavedNotes: [], rewrites: mac.rewrites, leftOut: { told += $0 }, through: { note in
                try #require(mac.cloud.share(note.root, as: note.newShare))
            }
        )
        #expect(await world.settle())
        let entries = mac.sync.store?.entries(in: .workspace(work)) ?? [:]
        let note = try #require(entries.first { $0.value.path == path }?.key)
        #expect(mac.cloud.record(note)?.shareName != nil)
        #expect(entries.keys.allSatisfy { mac.cloud.record($0)?.parent != note.name })
        return told
    }

    @Test(arguments: [false, true], [AssetAwareMover.Mode.copy, .move])
    func aNoteSharedWithMeSentWhileSyncIsAwayBringsInNoFileItsOwnerNamed(isOff: Bool, mode: AssetAwareMover.Mode) async throws {
        _ = try await share(["Plan.md": "![](passport.png)\n"], permission: .readWrite)
        let macP = try world.mac("Mac P")
        try macP.write("private", "passport.png")
        let work = try macP.registry.create(named: "Work")
        #expect(await world.settle())

        if isOff {
            macP.sync.stop()
        } else {
            macP.cloud.accountFailure = URLError(.notConnectedToInternet)
            await macP.restart()
        }
        try send("Plan.md", on: macP, to: work.id, mode: mode)
        macP.cloud.accountFailure = nil
        await macP.restart()
        #expect(await world.settle())

        #expect(try await leftOut(sharing: "Plan.md", in: work.id, from: macP) == ["passport.png"])
    }

    /// As only a client of the owner's own puts in a share.
    @Test
    func anotherNoteInAShareCopiedBringsInNoFileItsOwnerNamed() async throws {
        let text = Data("![](passport.png)\n".utf8)
        let root = try await share(permission: .readWrite)
        let macP = try world.mac("Mac P")
        try macP.write("private", "passport.png")
        owner.plant(SyncRecord(
            id: .make(.file, in: root.zone), type: .file,
            payload: SyncPayloads.encode(SyncPayloads.File(path: "List.md", digest: SyncDigest.of(text), size: text.count)),
            content: .inline(text), parent: root.name, modifiedBy: .account("owner")
        ))
        let work = try macP.registry.create(named: "Work")
        #expect(await world.settle())

        try send("List.md", on: macP, to: work.id)
        #expect(await world.settle())

        #expect(try await leftOut(sharing: "List.md", in: work.id, from: macP) == ["passport.png"])
    }
}
