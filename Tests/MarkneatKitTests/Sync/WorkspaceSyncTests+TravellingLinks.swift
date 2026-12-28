import Foundation
import MarkneatTestSupport
import Testing

@testable import MarkneatKit

/// A note once shared, in another workspace since, where it's shared anew.
extension WorkspaceSyncTests {
    /// `Plan.md` on Mac A, showing this person's `map.png` and, by someone else's link, their private `passport.png`.
    private func shareWithTheirLink(stops: Bool = true) async throws {
        try macA.write("![](map.png)\n", "Plan.md")
        try macA.write("map", "map.png")
        try macA.write("private", "passport.png")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        try participantSaves(Data("![](map.png)\n\n![](passport.png)\n".utf8), as: root)
        await settle()
        #expect(contentsInShare(of: root) == ["map"])
        if stops {
            cloud.stopSharing(try #require(cloud.record(root)?.shareName))
            await settle()
        }
    }

    /// As the app does it.
    @discardableResult
    private func send(_ item: URL, to folder: URL, mode: AssetAwareMover.Mode = .move) throws -> AssetAwareMover.Outcome {
        let links = macA.sync.linksLeaving(item)
        let outcome = try AssetAwareMover.transfer(.init(
            item: item, folder: folder, mode: mode, crossesWorkspaces: true, rewrites: macA.rewrites, root: macA.folder()
        ))
        links.map { macA.sync.linksTravelled($0, to: outcome.destination) }
        return outcome
    }

    /// What a new share of the note at `path` in `workspace` brings in, and names as left out.
    private func share(_ path: String, in workspace: WorkspaceID) async throws -> (files: Set<String>, told: [String]) {
        var told: [String] = []
        _ = try await macA.sync.shareNote(
            at: path, in: workspace, unsavedNotes: [], rewrites: macA.rewrites, leftOut: { told += $0 }, through: { try self.shareLikeTheService($0) }
        )
        await settle()
        let entries = macA.sync.store?.entries(in: .workspace(workspace)) ?? [:]
        let note = try #require(entries.first { $0.value.path == path }?.key)
        #expect(cloud.record(note)?.shareName != nil)
        return (Set(contentsInShare(of: note)), told)
    }

    @Test(arguments: [AssetAwareMover.Mode.move, .copy], [false, true])
    func aNoteInAnotherWorkspaceBringsInNoFileSomeoneElseNamed(mode: AssetAwareMover.Mode, comparesFirst: Bool) async throws {
        try await shareWithTheirLink()
        let work = try macA.registry.create(named: "Work")
        await settle()
        try send(macA.folder().appendingPathComponent("Plan.md"), to: macA.folder(work.id), mode: mode)
        if comparesFirst {
            await settle()
        }

        let shared = try await share("Plan.md", in: work.id)
        #expect(shared.files == ["map"])
        #expect(shared.told == ["passport.png"])
    }

    @Test
    func aFolderOfNotesInAnotherWorkspaceBringsInNoFileSomeoneElseNamed() async throws {
        try await shareWithTheirLink()
        try FileManager.default.createDirectory(at: macA.folder().appendingPathComponent("Trip"), withIntermediateDirectories: true)
        for name in ["Plan.md", "map.png", "passport.png"] {
            try macA.move(name, to: "Trip/" + name)
        }
        await settle()
        let work = try macA.registry.create(named: "Work")
        await settle()
        try send(macA.folder().appendingPathComponent("Trip"), to: macA.folder(work.id))
        // Before a compare gave it a record there.
        let landed = macA.folder(work.id).appendingPathComponent("Trip")
        try CoordinatedFiles.move(landed, to: macA.folder(work.id).appendingPathComponent("Rome"))
        macA.sync.itemMoved(from: landed, to: macA.folder(work.id).appendingPathComponent("Rome"))

        let shared = try await share("Rome/Plan.md", in: work.id)
        #expect(!shared.files.contains("private"))
        #expect(shared.told == ["passport.png"])
        #expect(macA.sync.store?.travelled(in: .workspace(work.id)).isEmpty == true)
    }

    /// Its links are text taken from it.
    @Test
    func aNoteLockedBeforeACompareKeepsNoLinksInTheClear() async throws {
        try await shareWithTheirLink()
        let work = try macA.registry.create(named: "Work")
        await settle()
        let outcome = try send(macA.folder().appendingPathComponent("Plan.md"), to: macA.folder(work.id))
        let zone = SyncZone.workspace(work.id)
        #expect(macA.sync.store?.travelled(in: zone).values.contains { !$0.data.isEmpty } == true)

        let key = NoteKey.unstretched(salt: 1)
        try MarkdownFileStore.lock(outcome.destination, with: key)
        await macA.sync.notesLocked([outcome.destination], keys: NoteKeyring([key]))
        #expect(macA.sync.store?.travelled(in: zone).values.allSatisfy { $0.data.isEmpty || $0.isSealed } == true)
    }
}
