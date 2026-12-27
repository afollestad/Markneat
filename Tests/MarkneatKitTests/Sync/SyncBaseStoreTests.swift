import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// What sync keeps on disk between launches, a file per zone.
@MainActor
struct SyncBaseStoreTests {
    let folder: TemporaryFolder
    let notes = SyncRecordID(zone: .workspace(.notes), name: "file-a")
    let work = SyncRecordID(zone: .workspace(WorkspaceID(rawValue: "work")), name: "file-b")

    init() throws {
        folder = try TemporaryFolder()
    }

    func open() -> SyncBaseStore {
        SyncBaseStore(directory: folder.url, account: "account")
    }

    func zoneFiles(of store: SyncBaseStore) -> [String] {
        let zones = store.directory.appendingPathComponent("Zones")
        return ((try? FileManager.default.contentsOfDirectory(atPath: zones.path)) ?? []).sorted()
    }

    /// Other people's notes have a folder of their own in `Sync/`.
    @Test(arguments: ["Sync", "Sync/\(SharedNotesSync.folderName)"])
    func aSaveSaysWhereTheStorageIs(path: String) {
        defer { folder.cleanUp() }
        let store = SyncBaseStore(directory: folder.url.appendingPathComponent(path), account: "account")
        store.update { $0.backedUp = true }
        store.save()
        #expect(StorageHome.saved(in: folder.url.appendingPathComponent("Sync")) == StorageHome.number(of: folder.url))
    }

    @Test
    func whatsSavedComesBackByZone() {
        defer { folder.cleanUp() }
        let store = open()
        store.setBase(notes, .init(path: "Note.md", digest: "1"))
        store.setEntry(notes, .init(path: "Note.md", isFolder: false, digest: "1"))
        store.notePending(work, fingerprint: nil, at: Date(timeIntervalSince1970: 5))
        store.setTooLarge(work, digest: "9")
        store.setFollowedMoves(true, in: work.zone)
        store.update { $0.backedUp = true }
        store.save()

        let reopened = open()
        #expect(reopened.base(notes)?.path == "Note.md")
        #expect(reopened.entry(notes)?.digest == "1")
        #expect(reopened.pending(work)?.isDeletion == true)
        #expect(reopened.tooLarge(work) == "9")
        #expect(reopened.hasFollowedMoves(in: work.zone), "Kept with the entries that followed")
        #expect(!reopened.hasFollowedMoves(in: notes.zone))
        #expect(reopened.state.backedUp)
        #expect(reopened.syncedZones == [notes.zone])
    }

    /// Saving rewrites only the zones that changed, so one workspace's edit doesn't rewrite every other's records.
    @Test
    func aSaveWritesOnlyTheZonesThatChanged() {
        defer { folder.cleanUp() }
        let store = open()
        store.setBase(notes, .init(path: "Note.md", digest: "1"))
        store.setBase(work, .init(path: "Plan.md", digest: "1"))
        store.save()
        #expect(zoneFiles(of: store) == ["workspace-notes.1.json", "workspace-work.1.json"])

        store.setBase(notes, .init(path: "Note.md", digest: "2"))
        store.update { $0.clockSkew = 3 }
        store.save()
        #expect(zoneFiles(of: store) == ["workspace-notes.2.json", "workspace-work.1.json"], "The one it replaced goes")

        store.forget(work.zone)
        store.save()
        #expect(zoneFiles(of: store) == ["workspace-notes.2.json"])
        #expect(open().base(notes)?.digest == "2")
    }

    /// Two people's Notes zones, shared with this account, keep apart from each other and from its own.
    @Test
    func sharedZonesKeepTheirRecordsByOwner() {
        defer { folder.cleanUp() }
        let store = open()
        let aidan = SyncRecordID(zone: .shared(owner: "_aidan", workspace: .notes), name: "file-a")
        let blair = SyncRecordID(zone: .shared(owner: "_blair", workspace: .notes), name: "file-a")
        store.setBase(notes, .init(path: "Mine.md", digest: "1"))
        store.setBase(aidan, .init(path: "Plan.md", digest: "2"))
        store.setBase(blair, .init(path: "Trip.md", digest: "3"))
        store.setBaseContent(Data("plan".utf8), for: aidan)
        store.setBaseContent(Data("trip".utf8), for: blair)
        store.save()

        let reopened = open()
        #expect(reopened.base(notes)?.path == "Mine.md")
        #expect(reopened.base(aidan)?.path == "Plan.md")
        #expect(reopened.base(blair)?.path == "Trip.md")
        #expect(reopened.baseContent(aidan) == Data("plan".utf8))
        #expect(reopened.baseContent(blair) == Data("trip".utf8))
        #expect(reopened.syncedZones == [notes.zone, aidan.zone, blair.zone])
    }

    @Test
    func agreedContentNeverLeavesItsFolder() throws {
        defer { folder.cleanUp() }
        let store = open()
        let outside = try folder.write("mine", to: "outside.txt")
        // From `<account>/Bases/<zone>/`.
        let id = SyncRecordID(zone: notes.zone, name: "../../../outside.txt")
        store.setBaseContent(Data("kept".utf8), for: notes)

        store.setBaseContent(Data("theirs".utf8), for: id)
        #expect(try contents(of: outside) == "mine")
        #expect(store.baseContent(id) == nil)
        store.setBaseContent(nil, for: id)
        #expect(try contents(of: outside) == "mine")
    }

    @Test
    func aBaseKeepsItsShareWithItsServerVersion() {
        defer { folder.cleanUp() }
        let store = open()
        let record = SyncRecord(id: notes, type: .file, payload: Data(), systemFields: Data([1]), parent: "file-root", shareName: "Share-1")
        store.setBase(notes, SyncBaseStore.Base(path: "Note.md").agreeing(with: record))
        store.setBase(notes, SyncBaseStore.Base(path: "Renamed.md"))
        store.save()

        let reopened = open()
        #expect(reopened.base(notes)?.parent == "file-root")
        #expect(reopened.base(notes)?.shareName == "Share-1")
        reopened.forgetServerVersion(of: notes)
        #expect(reopened.base(notes)?.parent == "file-root", "Sent again in its share")
        #expect(reopened.base(notes)?.shareName == nil, "Gone with the server's record")
    }

    /// What a forgotten zone's files held stays with that zone, so a workspace kept apart doesn't make every save rewrite
    /// a digest per file.
    @Test
    func whatAForgottenZonesFilesHeldStaysInItsFile() throws {
        defer { folder.cleanUp() }
        let store = open()
        store.setBase(work, .init(path: "Plan.md", digest: "plan-digest"))
        store.save()
        store.forget(work.zone, keepingPriorDigests: true)
        store.save()

        let state = try String(contentsOf: store.directory.appendingPathComponent("state.json"), encoding: .utf8)
        #expect(!state.contains("plan-digest"))
        let reopened = open()
        #expect(reopened.priorDigest(of: "plan.md", in: work.zone) == "plan-digest")
        #expect(reopened.base(work) == nil)
        #expect(reopened.syncedZones.isEmpty)

        reopened.setBase(work, .init(path: "Plan.md", digest: "agreed"))
        #expect(reopened.priorDigest(of: "Plan.md", in: work.zone) == nil, "Agreed again")
    }

    /// A zone's file is named only once `state.json` is written, so a quit between the two keeps the save before.
    @Test
    func aZoneFileNotYetNamedIsDropped() throws {
        defer { folder.cleanUp() }
        let store = open()
        store.setBase(notes, .init(path: "Note.md", digest: "1"))
        store.save()
        let zones = store.directory.appendingPathComponent("Zones")
        let newer = try Data(contentsOf: zones.appendingPathComponent("workspace-notes.1.json"))
            .replacingOccurrences(of: "\"1\"", with: "\"2\"")
        try newer.write(to: zones.appendingPathComponent("workspace-notes.2.json"))

        let reopened = open()
        #expect(reopened.base(notes)?.digest == "1")
        #expect(zoneFiles(of: reopened) == ["workspace-notes.1.json"])
    }

    /// Without its zone's bases, every file there would read as never synced, and go up beside the zone's own: the zone
    /// merges again by content instead, after a whole fetch, as one forgotten does.
    @Test
    func aDamagedZoneFileMergesItsZoneAgain() throws {
        defer { folder.cleanUp() }
        let store = open()
        store.setBase(notes, .init(path: "Note.md", digest: "1"))
        store.setBase(work, .init(path: "Plan.md", digest: "1"))
        store.update { $0.wholeFetchApplied = true }
        store.save()
        let damaged = store.directory.appendingPathComponent("Zones/workspace-work.1.json")
        try Data("{".utf8).write(to: damaged)

        let reopened = open()
        #expect(reopened.base(work) == nil)
        #expect(reopened.base(notes)?.digest == "1", "Other zones stay")
        #expect(reopened.state.needsRefetch)
        #expect(reopened.state.rejoining == [WorkspaceID(rawValue: "work")])
        #expect(zoneFiles(of: reopened).contains { $0.hasPrefix("workspace-work.1.corrupt-") }, "Set aside")
        reopened.save()
        #expect(open().state.zoneFiles == ["workspace-notes": 1])
    }

    /// A zone file without a key, as another version of Markneat may write, reads that key as empty rather than as damage.
    @Test
    func aZoneFileLackingAKeyStillReads() throws {
        defer { folder.cleanUp() }
        let store = open()
        store.setBase(notes, .init(path: "Note.md", digest: "1"))
        store.save()
        let file = store.directory.appendingPathComponent("Zones/workspace-notes.1.json")
        try Data(#"{"bases": {"file-a": {"path": "Note.md", "digest": "1"}}}"#.utf8).write(to: file)

        let reopened = open()
        #expect(reopened.base(notes)?.digest == "1")
        #expect(!reopened.state.needsRefetch)
    }

    /// Records an earlier Markneat kept that can't all be read hold back everything never synced until a whole fetch,
    /// since any zone may lack the bases saying what it already holds.
    @Test
    func earlierRecordsPartlyDamagedKeepTheRestAndFetchEverything() throws {
        defer { folder.cleanUp() }
        let account = folder.url.appendingPathComponent(SyncBaseStore.folderName(for: "account"))
        try FileManager.default.createDirectory(at: account, withIntermediateDirectories: true)
        let earlier = #"{"bases": 5, "entries": {"\#(notes.description)": {"path": "Note.md", "isFolder": false}}, "wholeFetchApplied": true}"#
        try Data(earlier.utf8).write(to: account.appendingPathComponent("state.json"))

        let store = open()
        #expect(store.entry(notes)?.path == "Note.md")
        #expect(store.state.needsRefetch)
        #expect(!store.state.wholeFetchApplied)
    }

    /// An earlier Markneat kept every record in `state.json` itself.
    @Test
    func recordsKeptInTheStateFileMoveToTheirZones() throws {
        defer { folder.cleanUp() }
        let account = folder.url.appendingPathComponent(SyncBaseStore.folderName(for: "account"))
        try FileManager.default.createDirectory(at: account, withIntermediateDirectories: true)
        let earlier = """
            {"bases": {"\(notes.description)": {"path": "Note.md", "digest": "1"}, "elsewhere/x": {"path": "X.md"}},
             "entries": {"\(notes.description)": {"path": "Note.md", "isFolder": false}},
             "pending": {"\(work.description)": {"editedAt": 0}}, "tooLarge": {"\(work.description)": "9"},
             "priorDigests": {"workspace-work": {"old.md": "7"}}, "backedUp": true, "transportState": "AQI="}
            """
        try Data(earlier.utf8).write(to: account.appendingPathComponent("state.json"))

        let store = open()
        #expect(store.base(notes)?.digest == "1")
        #expect(store.entry(notes)?.path == "Note.md")
        #expect(store.pending(work)?.isDeletion == true)
        #expect(store.tooLarge(work) == "9")
        #expect(store.priorDigest(of: "Old.md", in: work.zone) == "7")
        #expect(store.state.transportState == Data([1, 2]))
        store.save()
        let saved = try String(contentsOf: account.appendingPathComponent("state.json"), encoding: .utf8)
        #expect(!saved.contains("bases"))
        #expect(open().base(notes)?.digest == "1")
        #expect(zoneFiles(of: store) == ["workspace-notes.1.json", "workspace-work.1.json"])
    }
}

private extension Data {
    func replacingOccurrences(of target: String, with replacement: String) -> Data {
        Data((String(bytes: self, encoding: .utf8) ?? "").replacingOccurrences(of: target, with: replacement).utf8)
    }
}
