import CloudKit
import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// The server check's bookkeeping, which runs beside `CKSyncEngine`'s fetches: what it keeps between launches, how it
/// reads the database's and each zone's changes, and what it delivers of them. No container is touched, so these run
/// without iCloud.
struct CloudKitServerCheckTests {
    private let notes = SyncZone.workspace(.notes)

    /// The engine's state alone, as sync stored it before the check, reads as that with no check tokens, so the transport
    /// starts the engine over after the check's first look; the check's own state reads back whole.
    @Test
    func storedStateReadsBothForms() {
        let engineOnly = Data(#"{"data":"AAAA"}"#.utf8)
        let legacy = CloudKitTransportState(stored: engineOnly)
        #expect(legacy.engine == engineOnly)
        #expect(!legacy.hasChecked)

        var state = CloudKitTransportState(engine: engineOnly)
        state.database = Data([1, 2])
        state.zones["library"] = Data([3])
        state.remade = [notes.name, "not-a-zone"]
        let read = CloudKitTransportState(stored: state.stored)
        #expect(read == state)
        #expect(read.hasChecked)
        #expect(read.heldZones == [notes], "What a fetch held back for a whole one outlasts a relaunch")
        state.forgetCheck()
        #expect(!state.hasChecked && state.zones.isEmpty && state.engine == engineOnly)
        #expect(CloudKitTransportState(stored: nil) == CloudKitTransportState())
    }

    /// The database's changes arrive in pages. Every deletion is reported, as a purge stops sync even when the zone was
    /// made again since, with its latest reason; a zone there once the pages end is read, the library first, and one made
    /// again after or alongside its deletion is read from the start.
    @Test
    func everyDeletionIsReportedAndEveryZoneThereIsRead() {
        let other = SyncZone.workspace(.make())
        let gone = SyncZone.workspace(.make())
        let both = SyncZone.workspace(.make())
        var listing = CloudKitServerCheck.Listing()
        listing.add(changed: [notes, gone, other], deleted: [])
        listing.add(changed: [notes, both], deleted: [(gone, .deleted), (other, .purged), (both, .deleted)])
        listing.add(changed: [other, .library], deleted: [(notes, .deleted), (gone, .purged)])

        #expect(listing.zonesToRead == [.library, both, other])
        #expect(listing.remade == [both, other])
        #expect(listing.deleted.map(\.0) == [other, both, notes, gone])
        #expect(listing.deleted.map(\.1) == [.purged, .deleted, .deleted, .purged])

        listing.add(changed: [], deleted: [(other, .deleted)])
        #expect(listing.zonesToRead == [.library, both])
        #expect(listing.remade == [both], "Deleted again, it's no longer there to read")

        // A zone held back from before, until a whole fetch delivers it, isn't read either; one not listed stays held.
        let toRead = listing.zones(holding: [.library, gone])
        #expect(toRead.read.isEmpty)
        #expect(toRead.held == [both, .library])
    }

    /// A zone's versions count only once its fetch reported completing, with the token it ended at; one that never did,
    /// or that failed, or lost a record it couldn't read, fails, and its token stays where it was. The latest word on
    /// each record wins.
    @Test
    func aZoneCountsOnlyOnceItsFetchCompletes() {
        let other = SyncZone.workspace(.make())
        let unfinished = SyncZone.workspace(.make())
        let collector = CloudKitZoneCollector(zones: [notes, other, unfinished], scope: .private)
        collector.changed(ckID("a"), .success(("File", "1")))
        collector.changed(ckID("a"), .success(("File", "2")))
        collector.changed(ckID("b"), .success(("File", "1")))
        collector.deleted(ckID("b"), type: "File")
        collector.deleted(ckID("b"), type: "File")
        collector.deleted(ckID("c"), type: "File")
        collector.changed(ckID("c"), .success(("File", "3")))
        collector.changed(ckID("x", in: other), .failure(CKError(.serverRejectedRequest)))
        collector.changed(CKRecord.ID(recordName: "y", zoneID: CKRecordZone.ID(zoneName: "elsewhere")), .success(("File", "1")))
        collector.finished(CloudKitRecords.zoneID(notes), .success(Data([7])))
        collector.finished(CloudKitRecords.zoneID(other), .success(Data([8])))

        let results = collector.results()
        #expect(results.map(\.versions.zone) == [notes, other, unfinished])
        #expect(results[0].error == nil)
        #expect(results[0].versions.changed == [version("a", "2"), version("c", "3")])
        #expect(results[0].versions.deleted == [id("b")])
        #expect(results[0].versions.token == Data([7]))
        #expect((results[1].error as? CKError)?.code == .serverRejectedRequest)
        #expect((results[2].error as? CKError)?.code == .partialFailure)
    }

    @Test
    func aShareRecordIsLeftOutOfAZonesVersions() {
        let collector = CloudKitZoneCollector(zones: [notes], scope: .private)
        collector.changed(ckID("a"), .success(("File", "1")))
        collector.changed(ckID("share-1"), .success((CKRecord.SystemType.share, "1")))
        collector.deleted(ckID("share-2"), type: CKRecord.SystemType.share)
        collector.finished(CloudKitRecords.zoneID(notes), .success(Data([7])))

        let results = collector.results()
        #expect(results[0].error == nil)
        #expect(results[0].versions.changed == [version("a", "1")])
        #expect(results[0].versions.deleted.isEmpty)
    }

    /// CloudKit can end on a zone gone without reporting the zone itself, so the operation's own error goes to the one
    /// zone that never reported, but only when no other could be the one it names: with several unreported, or another
    /// that failed, each unreported zone fails, so none is taken for gone.
    @Test
    func anOperationsErrorGoesToAZoneOnlyWhenNoOtherCouldBeTheOne() {
        let other = SyncZone.workspace(.make())
        let alone = CloudKitZoneCollector(zones: [notes, other], scope: .private)
        alone.finished(CloudKitRecords.zoneID(notes), .success(Data([7])))
        let gone = alone.results(ending: .failure(CKError(.zoneNotFound)))
        #expect(gone[0].error == nil)
        #expect((gone[1].error as? CKError)?.code == .zoneNotFound)

        let several = CloudKitZoneCollector(zones: [notes, .library], scope: .private)
        let unread = several.results(ending: .failure(CKError(.zoneNotFound)))
        #expect(unread.allSatisfy { ($0.error as? CKError)?.code == .partialFailure })

        let failing = CloudKitZoneCollector(zones: [notes, other], scope: .private)
        failing.finished(CloudKitRecords.zoneID(notes), .failure(CKError(.zoneNotFound)))
        let ended = failing.results(ending: .failure(CKError(.zoneNotFound)))
        #expect((ended[0].error as? CKError)?.code == .zoneNotFound)
        #expect((ended[1].error as? CKError)?.code == .partialFailure, "The operation's error may be the other zone's")
    }

    /// Each record's latest word stands, in the order last said, whatever said it first.
    @Test
    func theLatestWordOnEachRecordStands() {
        var words = CloudKitLatestWords<String>()
        #expect(words.isEmpty)
        #expect(words.change(id("a"), to: "a1") == nil)
        words.change(id("b"), to: "b1")
        #expect(words.change(id("a"), to: "a2") == "a1")
        #expect(words.delete(id("b")) == "b1")
        words.delete(id("c"))
        #expect(words.change(id("c"), to: "c1") == nil, "A deletion replaced is no change")
        words.delete(id("d"))
        words.delete(id("d"))

        #expect(words.changed == ["a2", "c1"])
        #expect(words.deleted == [id("b"), id("d")])
        #expect(!words.isEmpty)
    }

    /// Only versions this Mac doesn't hold are fetched in full, its own saves left out; none when sync stops.
    @Test
    func onlyVersionsThisMacDoesntHoldAreFetched() {
        let changed = [version("own", "1"), version("theirs", "2"), version("new", "3"), untagged("odd")]
        var read = CloudKitServerCheck.Read(zones: [CloudKitServerCheck.ZoneVersions(zone: notes, changed: changed)])
        let agreed = [id("own"): "1", id("theirs"): "1"]

        #expect(CloudKitServerCheck.wanted(read) { agreed[$0] } == [id("theirs"), id("new"), id("odd")])
        read.deletedZones = [(.library, .encryptedDataReset)]
        #expect(CloudKitServerCheck.wanted(read) { agreed[$0] }.isEmpty)
    }

    /// CloudKit's tags are small counters, so a zone made again can hold a workspace record tagged as the old one was:
    /// read from the start, the zone brings it anyway, whose creation time tells the two apart.
    @Test
    func aZoneReadFromTheStartBringsItsWorkspaceRecordWhateverItsTag() {
        let workspace = version(SyncRecordID.workspaceName, "3")
        var zone = CloudKitServerCheck.ZoneVersions(zone: notes, changed: [workspace, version("own", "1")])
        let agreed = [workspace.id: "3", id("own"): "1"]

        #expect(CloudKitServerCheck.wanted(CloudKitServerCheck.Read(zones: [zone])) { agreed[$0] }.isEmpty)
        zone.isFromStart = true
        #expect(CloudKitServerCheck.wanted(CloudKitServerCheck.Read(zones: [zone])) { agreed[$0] } == [workspace.id])
    }

    /// A zone made again since its deletion isn't reported deleted, which would set the workspace aside: once every other
    /// zone was read, the check falls short, so everything is fetched again. Other zones deleted are reported; a purge or
    /// reset stops sync.
    @Test
    func aZoneMadeAgainFallsShortRatherThanBeingReportedDeleted() {
        let remade = SyncZone.workspace(.make())
        let gone = SyncZone.workspace(.make())
        var changes = CloudKitServerCheck.Changes(
            zones: [CloudKitServerCheck.Zone(zone: notes)],
            deletedZones: [(remade, .deleted), (gone, .deleted)],
            database: Data([1]),
            remade: [remade]
        )

        #expect(changes.deletionsToReport.map(\.0) == [gone])
        #expect(changes.fallsShort)
        #expect(!changes.resetsSync)
        changes.database = nil
        #expect(!changes.fallsShort, "Until every zone was read, it waits with the deletions")
        changes.remade = []
        changes.database = Data([1])
        #expect(!changes.fallsShort)
        changes.deletedZones.append((notes, .purged))
        #expect(changes.resetsSync)
    }

    /// A workspace zone read from the start lists all it holds and no deletion, so what this Mac synced of it that the
    /// listing lacks went since; a zone read from its token lists its own deletions, and the library is left alone.
    @Test
    func aZoneReadFromTheStartReportsWhatWentSince() {
        let other = SyncZone.workspace(.make())
        let read = CloudKitServerCheck.Read(zones: [
            CloudKitServerCheck.ZoneVersions(zone: notes, changed: [version("a", "1")], deleted: [id("b")], isFromStart: true),
            CloudKitServerCheck.ZoneVersions(zone: other, changed: [version("x", "1", in: other)]),
            CloudKitServerCheck.ZoneVersions(zone: .library, isFromStart: true)
        ])
        let synced: [SyncZone: Set<SyncRecordID>] = [
            notes: [id("a"), id("b"), id("d"), id("c"), id(SyncRecordID.workspaceName)],
            other: [id("x", in: other), id("y", in: other)],
            .library: [SyncRecordID.tombstone(.make())]
        ]

        let completed = CloudKitServerCheck.completing(read) { synced[$0] ?? [] }
        #expect(completed.zones[0].deleted == [id("b"), id("c"), id("d"), id(SyncRecordID.workspaceName)],
                "The workspace's own record among them, which says the zone was made again (`WorkspaceSync.isMadeAgain`)")
        #expect(completed.zones[1].deleted.isEmpty, "Read from its token, it listed its own deletions")
        #expect(completed.zones[2].deleted.isEmpty, "The library's withdrawals settle only through a whole fetch")
    }

    /// A read that failed in several zones reports the first error, unless a later one is an expired token, which alone
    /// starts the check over.
    @Test
    func anExpiredTokenOutranksOtherErrors() {
        let busy = CKError(.zoneBusy)
        #expect((CloudKitServerCheck.keep(busy, over: nil) as? CKError)?.code == .zoneBusy)
        #expect((CloudKitServerCheck.keep(CKError(.networkFailure), over: busy) as? CKError)?.code == .zoneBusy)
        #expect((CloudKitServerCheck.keep(CKError(.changeTokenExpired), over: busy) as? CKError)?.code == .changeTokenExpired)
    }

    /// Every record asked for has a result, a failure when the operation never reported it, and a record read twice keeps
    /// its latest version, the earlier's staged copy removed.
    @Test
    func everyRecordAskedForHasAResult() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let replaced = try folder.write("old", to: "a-old")
        let collector = CloudKitRecordCollector(ids: [id("a"), id("b"), id("c"), id("d")], scope: .private)
        collector.fetched(ckID("a"), .success(SyncRecord(id: id("a"), type: .file, payload: Data(), content: .file(replaced))))
        collector.fetched(ckID("a"), .success(record("a", tag: "2")))
        collector.fetched(ckID("b"), .failure(CKError(.unknownItem)))
        collector.fetched(ckID("d"), .success(nil))
        collector.fetched(CKRecord.ID(recordName: "y", zoneID: CKRecordZone.ID(zoneName: "elsewhere")), .success(record("y", tag: "1")))

        let results = collector.results()
        #expect(Set(results.keys) == [id("a"), id("b"), id("c"), id("d")])
        #expect(try results[id("a")]?.get().changeTag == "2")
        #expect(!FileManager.default.fileExists(atPath: replaced.path))
        #expect(code(results[id("b")]) == .unknownItem)
        #expect(code(results[id("c")]) == .partialFailure)
        #expect(code(results[id("d")]) == .unknownItem, "One that reads as no record of Markneat's is as good as gone")
        let gone = collector.results(ending: .failure(CKError(.userDeletedZone)))
        #expect(code(gone[id("c")]) == .userDeletedZone, "The operation ended on its zone gone, so it's gone with it")
        #expect(code(gone[id("b")]) == .unknownItem)
    }

    /// A records operation that ends on a zone gone takes the records it never reported for gone only when one zone could
    /// be the one it names: every record unreported, and every one that failed other than as unknown, is in it.
    /// Otherwise each fails, so no zone's token moves past a record of another zone's taken for gone.
    @Test
    func recordsAreTakenForGoneOnlyWhenOneZoneCouldBeTheOne() {
        let other = SyncZone.workspace(.make())
        let ids = [id("a"), id("b", in: other)]
        let ending = Result<Void, any Error>.failure(CKError(.zoneNotFound))

        let spanning = CloudKitRecordCollector(ids: ids, scope: .private)
        #expect(spanning.results(ending: ending).values.allSatisfy { code($0) == .partialFailure })

        let alone = CloudKitRecordCollector(ids: ids, scope: .private)
        alone.fetched(ckID("b", in: other), .success(SyncRecord(id: id("b", in: other), type: .file, payload: Data(), changeTag: "1")))
        #expect(code(alone.results(ending: ending)[id("a")]) == .zoneNotFound)

        for failure in [CKError(.zoneNotFound), CKError(.networkFailure)] {
            let failing = CloudKitRecordCollector(ids: ids, scope: .private)
            failing.fetched(ckID("b", in: other), .failure(failure))
            let results = failing.results(ending: ending)
            #expect(code(results[id("a")]) == .partialFailure, "The operation's error may be the other zone's")
            #expect(code(results[id("b", in: other)]) == failure.code)
        }

        let unknown = CloudKitRecordCollector(ids: ids, scope: .private)
        unknown.fetched(ckID("b", in: other), .failure(CKError(.unknownItem)))
        #expect(code(unknown.results(ending: ending)[id("a")]) == .zoneNotFound, "A record unknown to its zone shows the zone is there")

        let together = CloudKitRecordCollector(ids: [id("a"), id("c")], scope: .private)
        together.fetched(ckID("c"), .failure(CKError(.zoneNotFound)))
        #expect(code(together.results(ending: ending)[id("a")]) == .zoneNotFound, "The one zone that failed is the one gone")
    }

    /// What the check delivers: each zone's changed records as fetched, in the order read, less versions this Mac already
    /// holds (never fetched) and records deleted since they were read, alone or with their zone, which the next look
    /// reports. A zone with a record
    /// that couldn't be fetched is held back, its staged copies removed, and the database's token with it, so the next
    /// look names it again.
    @Test
    func aZoneWithARecordThatCouldntBeFetchedIsHeldBack() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let other = SyncZone.workspace(.make())
        let staged = try folder.write("other", to: "x")
        let changed = [version("b", "1"), version("held", "4"), version("a", "2"), version("gone", "3"), version("known", "5")]
        let read = CloudKitServerCheck.Read(
            zones: [CloudKitServerCheck.ZoneVersions(zone: notes, changed: changed, deleted: [id("d")], token: Data([1]))],
            deletedZones: [(SyncZone.workspace(.make()), .deleted)],
            database: Data([9])
        )
        let fetched: [SyncRecordID: Result<SyncRecord, any Error>] = [
            id("a"): .success(record("a", tag: "2")),
            id("b"): .success(record("b", tag: "1")),
            id("gone"): .failure(CKError(.unknownItem)),
            id("held"): .failure(CKError(.zoneNotFound))
        ]

        let changes = CloudKitServerCheck.changes(read, fetched: fetched)
        #expect(changes.zones.map(\.zone) == [notes])
        #expect(changes.zones.first?.changed.map(\.id) == [id("b"), id("a")])
        #expect(changes.zones.first?.deleted == [id("d")])
        #expect(changes.zones.first?.token == Data([1]))
        #expect(changes.database == Data([9]))
        #expect(changes.deletedZones.count == 1)
        #expect(changes.error == nil)

        var failing = read
        failing.zones.append(CloudKitServerCheck.ZoneVersions(zone: other, changed: [version("x", "1", in: other), version("y", "1", in: other)]))
        var partly = fetched
        partly[id("x", in: other)] = .success(SyncRecord(id: id("x", in: other), type: .file, payload: Data(), content: .file(staged)))
        partly[id("y", in: other)] = .failure(CKError(.networkFailure))
        let held = CloudKitServerCheck.changes(failing, fetched: partly)
        #expect(held.zones.map(\.zone) == [notes])
        #expect((held.error as? CKError)?.code == .networkFailure)
        #expect(held.database == nil)
        #expect(!FileManager.default.fileExists(atPath: staged.path))

        var remade = read
        remade.remade = [SyncZone.workspace(.make())]
        #expect(CloudKitServerCheck.changes(remade, fetched: fetched).fallsShort)
        #expect(!changes.fallsShort)

        var reset = read
        reset.deletedZones.append((.library, .purged))
        let stopping = CloudKitServerCheck.changes(reset, fetched: fetched)
        #expect(stopping.zones.isEmpty, "Nothing applies before sync stops")
        #expect(stopping.database == nil)
        #expect(stopping.resetsSync)

        var unread = read
        unread.database = nil
        unread.error = CKError(.zoneBusy)
        let failed = CloudKitServerCheck.changes(unread, fetched: fetched)
        #expect((failed.error as? CKError)?.code == .zoneBusy)
        #expect(failed.database == nil)
    }

    private func id(_ name: String, in zone: SyncZone? = nil) -> SyncRecordID {
        SyncRecordID(zone: zone ?? notes, name: name)
    }

    private func ckID(_ name: String, in zone: SyncZone? = nil) -> CKRecord.ID {
        CloudKitRecords.recordID(id(name, in: zone))
    }

    private func version(_ name: String, _ tag: String, in zone: SyncZone? = nil) -> CloudKitServerCheck.Version {
        CloudKitServerCheck.Version(id: id(name, in: zone), changeTag: tag)
    }

    private func untagged(_ name: String) -> CloudKitServerCheck.Version {
        CloudKitServerCheck.Version(id: id(name), changeTag: nil)
    }

    private func record(_ name: String, tag: String) -> SyncRecord {
        SyncRecord(id: id(name), type: .file, payload: Data(), changeTag: tag)
    }

    private func code(_ result: Result<SyncRecord, any Error>?) -> CKError.Code? {
        guard case .failure(let error)? = result else {
            return nil
        }
        return (error as? CKError)?.code
    }
}
