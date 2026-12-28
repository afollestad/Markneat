import CloudKit
import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// Records as CloudKit holds them, and what each send failure tells sync to do. No container is touched, so these run
/// without iCloud.
struct CloudKitRecordsTests {
    let zone = SyncZone.workspace(.notes)

    @Test
    func aSmallFileTravelsInItsEncryptedFields() throws {
        let record = SyncRecord(
            id: SyncRecordID(zone: zone, name: "file-1"),
            type: .file,
            payload: Data(#"{"path":"Note.md"}"#.utf8),
            content: .inline(Data("# Note\n".utf8)),
            schemaVersion: 4,
            editedAt: Date(timeIntervalSince1970: 1_000)
        )

        let ckRecord = CloudKitRecords.ckRecord(record)
        let read = try #require(CloudKitRecords.syncRecord(ckRecord, scope: .private, staging: nil))

        #expect(ckRecord.recordType == "File")
        #expect(ckRecord.recordID.zoneID.zoneName == "workspace-notes")
        #expect(Set(ckRecord.encryptedValues.allKeys()) == ["payload", "content", "syncSchemaVersion", "editedAt"])
        #expect(ckRecord.allKeys().allSatisfy { ckRecord[$0] == nil }, "None readable as a plain field")
        #expect(read.id == record.id)
        #expect(read.type == .file)
        #expect(read.payload == record.payload)
        #expect(read.content == record.content)
        #expect(read.schemaVersion == 4)
        #expect(read.editedAt == record.editedAt)
        #expect(read.systemFields != nil)
    }

    @Test
    func aSaveWithNoPayloadLeavesTheServersFields() {
        let record = SyncRecord(id: SyncRecordID(zone: zone, name: "file-3"), type: .file, payload: Data(), parent: "file-1")

        let ckRecord = CloudKitRecords.ckRecord(record)

        #expect(!ckRecord.changedKeys().contains(CloudKitRecords.payloadField))
        #expect(!ckRecord.changedKeys().contains(CloudKitRecords.contentField))
    }

    @Test
    func aLargeFileTravelsAsAnAssetCopiedOnArrival() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let file = try folder.write("large", to: "outgoing")
        let record = SyncRecord(id: SyncRecordID(zone: zone, name: "file-2"), type: .file, payload: Data("{}".utf8), content: .file(file))

        let ckRecord = CloudKitRecords.ckRecord(record)
        let staging = folder.url.appendingPathComponent("Incoming")
        let read = try #require(CloudKitRecords.syncRecord(ckRecord, scope: .private, staging: staging))

        #expect(ckRecord.encryptedValues["content"] == nil)
        #expect((ckRecord["asset"] as? CKAsset)?.fileURL == file)
        guard case .file(let copy) = read.content else {
            Issue.record("Expected a staged file")
            return
        }
        #expect(copy.deletingLastPathComponent().standardizedFileURL == staging.standardizedFileURL)
        let copied = try contents(of: copy)
        #expect(copied == "large")
        #expect(CloudKitRecords.syncRecord(ckRecord, scope: .private, staging: nil)?.content == nil, "A record this device saved keeps its own asset")
    }

    @Test
    func aFileThatShrinksDropsItsAsset() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let id = SyncRecordID(zone: zone, name: "file-3")
        let file = try folder.write("x", to: "a")
        let large = CloudKitRecords.ckRecord(SyncRecord(id: id, type: .file, payload: Data("{}".utf8), content: .file(file)))
        var small = SyncRecord(id: id, type: .file, payload: Data("{}".utf8), content: .inline(Data("x".utf8)))
        small.systemFields = CloudKitRecords.archive(large)

        let saved = CloudKitRecords.ckRecord(small)

        #expect(saved["asset"] == nil)
        #expect(saved.encryptedValues["content"] as? Data == Data("x".utf8))
    }

    @Test
    func anUnknownTypeReadsAsNewer() throws {
        let unknown = CKRecord(recordType: "Tag", recordID: CKRecord.ID(recordName: "x", zoneID: CloudKitRecords.zoneID(zone)))
        unknown.encryptedValues["payload"] = "{}"
        unknown.encryptedValues["syncSchemaVersion"] = 1

        let read = try #require(CloudKitRecords.syncRecord(unknown, scope: .private, staging: nil))
        #expect(read.schemaVersion == .max && read.isUnknownType)
        let foreign = CKRecord(recordType: "File", recordID: CKRecord.ID(recordName: "x", zoneID: CKRecordZone.ID(zoneName: "other")))
        #expect(CloudKitRecords.syncRecord(foreign, scope: .private, staging: nil) == nil)
    }

    @Test
    func sameNamedZonesFromTwoOwnersStayApart() throws {
        let aidan = CKRecordZone.ID(zoneName: "workspace-notes", ownerName: "_aidan")
        let blair = CKRecordZone.ID(zoneName: "workspace-notes", ownerName: "_blair")

        let first = try #require(CloudKitRecords.zone(aidan, scope: .shared))
        let second = try #require(CloudKitRecords.zone(blair, scope: .shared))
        #expect(first == .shared(owner: "_aidan", workspace: .notes))
        #expect(first != second)
        #expect(first != zone)
        #expect(CloudKitRecords.zoneID(first) == aidan)
        #expect(CloudKitRecords.zoneID(zone).ownerName == CKCurrentUserDefaultName)
    }

    @Test
    func anotherPersonsLibraryIsNoneOfSyncs() {
        let library = CKRecordZone.ID(zoneName: "library", ownerName: "_aidan")

        #expect(CloudKitRecords.zone(library, scope: .shared) == nil)
        let unsafeOwner = CKRecordZone.ID(zoneName: "workspace-notes", ownerName: "_a/b")
        #expect(CloudKitRecords.zone(unsafeOwner, scope: .shared) == nil)
        #expect(CloudKitRecords.zone(library, scope: .private) == .library, "The private database's zones are all this account's")
    }

    @Test(arguments: ["../../x", "file-/../../x", "..", "file-\u{E9}", "file 1"])
    func aNameThatIsntPlainIsNoneOfSyncs(_ name: String) {
        let id = CKRecord.ID(recordName: name, zoneID: CloudKitRecords.zoneID(zone))

        #expect(CloudKitRecords.syncID(id, scope: .private) == nil)
        #expect(CloudKitRecords.syncRecord(CKRecord(recordType: "File", recordID: id), scope: .private, staging: nil) == nil)
    }

    @Test
    func theNamesMarkneatAndCloudKitGiveArePlain() {
        let note = SyncRecordID.make(.file, in: zone)
        let made = [
            note, .make(.folder, in: zone), .pin(of: note), .placement(of: note), .settings, .notesLock, .notesWelcome, .workspace(.notes),
            .tombstone(.notes)
        ]
        let share = CKShare(rootRecord: CKRecord(recordType: "File", recordID: CloudKitRecords.recordID(note)))

        #expect(made.allSatisfy { CloudKitRecords.syncID(CloudKitRecords.recordID($0), scope: .private) == $0 })
        #expect(CloudKitRecords.syncID(share.recordID, scope: .private)?.name == share.recordID.recordName)
    }

    @Test
    func onlyThisAccountsOwnDataIsPurged() {
        let shared = CKRecordZone.ID(zoneName: "workspace-notes", ownerName: "_aidan")
        let own = CKRecordZone.ID(zoneName: "workspace-notes")

        #expect(CloudKitRecords.zoneDeletion(shared, reason: .purged, scope: .shared)?.1 == .deleted)
        #expect(CloudKitRecords.zoneDeletion(shared, reason: .encryptedDataReset, scope: .shared)?.1 == .deleted)
        #expect(CloudKitRecords.zoneDeletion(own, reason: .purged, scope: .private)?.1 == .purged)
    }

    @Test
    func saveFailuresMapToWhatSyncDoesNext() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let id = SyncRecordID(zone: zone, name: SyncRecordID.workspaceName)
        let sent = CloudKitRecords.ckRecord(SyncRecord(id: id, type: .workspace, payload: Data("{}".utf8)))
        let changed = CKError(.serverRecordChanged, userInfo: [CKRecordChangedErrorServerRecordKey: sent])
        func result(_ code: CKError.Code) -> SyncSendResult {
            CloudKitSendResults.saveFailure(of: id, sent, CKError(code), scope: .private, staging: folder.url)
        }

        let failure = CloudKitSendResults.saveFailure(of: id, sent, changed, scope: .private, staging: folder.url)
        guard case .conflict(let conflicted, let server) = failure else {
            Issue.record("Expected a conflict")
            return
        }
        #expect(conflicted == id)
        #expect(server.id == id)
        guard case .zoneMissing = result(.zoneNotFound), case .missingOnServer = result(.unknownItem),
              case .failed = result(.userDeletedZone), case .failed(_, let message, offline: false) = result(.quotaExceeded),
              case .failed(_, _, offline: true) = result(.networkFailure) else {
            Issue.record("Expected a missing zone, a record missing on the server, and failures, the network's offline")
            return
        }
        #expect(message == "Your iCloud storage is full, so some changes stay on this device. Make room, then choose Sync Now.")
        let error = CKError(.internalError, userInfo: [NSLocalizedDescriptionKey: "payload: secret"])
        #expect(CloudKitRecords.describe(error) == "iCloud refused a change (error \(CKError.Code.internalError.rawValue)). Sync Now tries again.")
    }

    /// The engine throws a partial failure after reporting each refused change in its events, which sync handles, as a
    /// conflict merged: only a send that failed whole is a failure besides.
    @Test
    func aSendThatFailedInPartIsntReportedAgain() {
        #expect(CloudKitSendResults.sendFailure(CKError(.partialFailure), scope: .private) == nil)
        guard case .failed(nil, let message, offline: true) = CloudKitSendResults.sendFailure(CKError(.networkUnavailable), scope: .private) else {
            Issue.record("Expected a failure")
            return
        }
        #expect(message == CloudKitRecords.describe(CKError(.networkUnavailable)))
        guard case .failed(nil, _, offline: false) = CloudKitSendResults.sendFailure(CocoaError(.fileReadUnknown), scope: .private) else {
            Issue.record("Expected a failure for an error CloudKit didn't make")
            return
        }
    }
}

/// A fetch assembled from the engine's events: zones delivered only once complete, and whole only when nothing fell
/// short, since a whole fetch reads every zone it leaves out as deleted.
struct CloudKitFetchAssemblyTests {
    private let first = SyncZone.workspace(.notes)
    private let second = SyncZone.workspace(.make())

    @Test
    func aWholeFetchThatDeliversEveryZoneIsWhole() throws {
        var fetch = CloudKitFetchAssembly(isWhole: true)
        fetch.name(first)
        fetch.name(second)
        fetch.state = Data("state".utf8)

        fetch.changed(record(in: first, "a"))
        let firstDelivered = fetch.finish(first, failed: false)
        fetch.begin(second)
        let secondDelivered = fetch.finish(second, failed: false)
        let outcome = fetch.finish()

        #expect(firstDelivered == nil, "Held for the end")
        #expect(secondDelivered == nil)

        #expect(outcome.zones.map(\.zone) == [first, second])
        #expect(outcome.zones.allSatisfy { $0.isWhole })
        #expect(outcome.zones.last?.changed == [], "A zone with nothing in it still arrives, so it isn't read as deleted")
        #expect(outcome.wasWhole)
        #expect(!outcome.lostChanges)
    }

    @Test
    func aWholeFetchDeliversTheLibraryFirst() {
        var fetch = CloudKitFetchAssembly(isWhole: true)
        fetch.name(second)
        fetch.name(.library)
        fetch.begin(second)
        _ = fetch.finish(second, failed: false)
        fetch.begin(.library)
        _ = fetch.finish(.library, failed: false)
        let outcome = fetch.finish()

        #expect(outcome.zones.map(\.zone) == [.library, second])
    }

    @Test
    func aWholeFetchMissingAZoneIsntWhole() {
        var fetch = CloudKitFetchAssembly(isWhole: true)
        fetch.name(first)
        fetch.name(second)
        fetch.begin(first)
        _ = fetch.finish(first, failed: false)
        let outcome = fetch.finish()

        #expect(outcome == .init(zones: [], state: nil, wasWhole: false, lostChanges: true))
    }

    @Test
    func aFailedOrUnfinishedZoneIsLost() {
        var failed = CloudKitFetchAssembly(isWhole: false)
        failed.changed(record(in: first, "a"))
        var unfinished = CloudKitFetchAssembly(isWhole: false)
        unfinished.changed(record(in: first, "a"))

        let delivered = failed.finish(first, failed: true)
        let failedOutcome = failed.finish()
        let unfinishedOutcome = unfinished.finish()

        #expect(delivered == nil)
        #expect(failedOutcome.lostChanges)
        #expect(unfinishedOutcome.lostChanges)
    }

    @Test
    func aZonesSharesArriveWithIt() {
        let plan = SyncRecordID(zone: first, name: "share-plan")
        let trip = SyncRecordID(zone: first, name: "share-trip")
        let info = SyncShareInfo(id: plan, access: .init(isOwner: true, permission: .readWrite, canInvite: true), participantCount: 1)
        var fetch = CloudKitFetchAssembly(isWhole: false)
        fetch.shareChanged(plan, to: nil)
        fetch.shareChanged(plan, to: info)
        fetch.shareChanged(trip, to: nil)
        var whole = CloudKitFetchAssembly(isWhole: true)
        whole.name(first)
        whole.shareChanged(plan, to: info)

        let delivered = fetch.finish(first, failed: false)
        _ = whole.finish(first, failed: false)

        #expect(delivered?.shares == [plan: info, trip: nil], "The latest word on each, an end included")
        #expect(whole.finish().zones.first?.shares == [plan: info])
    }

    /// A fetch whose zones failed only for the network is lost but offline, so a refetch it cut short waits for the
    /// network; another failure among them (a zone failed otherwise, made again, delivered twice, or never begun unless it
    /// failed for the network), or a zone left unfinished, makes it not.
    @Test
    func zonesThatFailedOnlyForTheNetworkAreOffline() {
        /// A fetch whose first zone failed for the network, then `also`.
        func fetch(isWhole: Bool = true, also: (inout CloudKitFetchAssembly) -> Void) -> CloudKitFetchAssembly.Outcome {
            var fetch = CloudKitFetchAssembly(isWhole: isWhole)
            fetch.changed(record(in: first, "a"))
            _ = fetch.finish(first, failed: true, offline: true)
            also(&fetch)
            return fetch.finish()
        }
        let outcomes = [
            fetch { _ in },
            fetch { $0.changed(record(in: second, "b")); _ = $0.finish(second, failed: true, offline: true) },
            fetch { $0.changed(record(in: second, "b")); _ = $0.finish(second, failed: true) },
            fetch(isWhole: false) { _ = $0.databaseChanged(changed: [second], deleted: [(second, .deleted)]) },
            fetch { $0.changed(record(in: second, "b")); _ = $0.finish(second, failed: false); $0.begin(second) },
            fetch { _ = $0.finish(second, failed: false) },
            fetch { $0.changed(record(in: second, "b")) },
            fetch { _ = $0.finish(second, failed: true, offline: true) }
        ]

        #expect(outcomes.map(\.lostChanges) == Array(repeating: true, count: outcomes.count))
        #expect(outcomes.map(\.offline) == [true, true, false, false, false, false, false, true])
        #expect(outcomes.map(\.failedOtherwise) == [false, false, true, true, true, true, false, false])
    }

    @Test
    func onlyNetworkErrorsAreOffline() {
        #expect(CloudKitRecords.isNetworkFailure(CKError(.networkUnavailable)))
        #expect(CloudKitRecords.isNetworkFailure(CKError(.networkFailure)))
        #expect(!CloudKitRecords.isNetworkFailure(CKError(.serverRejectedRequest)))
        #expect(!CloudKitRecords.isNetworkFailure(CKError(.zoneNotFound)))
        #expect(!CloudKitRecords.isNetworkFailure(CocoaError(.fileNoSuchFile)))
        let partial = { (parts: [CKError]) in
            let byItem = Dictionary(uniqueKeysWithValues: parts.enumerated().map { ($0.offset, $0.element) })
            return CKError(.partialFailure, userInfo: [CKPartialErrorsByItemIDKey: byItem])
        }
        #expect(CloudKitRecords.isNetworkFailure(partial([CKError(.networkFailure), CKError(.networkUnavailable)])))
        #expect(!CloudKitRecords.isNetworkFailure(partial([CKError(.networkFailure), CKError(.serverRejectedRequest)])))
    }

    @Test
    func theLatestWordOnARecordWins() throws {
        var fetch = CloudKitFetchAssembly(isWhole: false)
        fetch.changed(record(in: first, "a"))
        fetch.deleted(SyncRecordID(zone: first, name: "a"))
        fetch.deleted(SyncRecordID(zone: first, name: "b"))
        fetch.changed(record(in: first, "b"))

        let finished = fetch.finish(first, failed: false)
        let zone = try #require(finished)

        #expect(zone.changed.map(\.id.name) == ["b"])
        #expect(zone.deleted.map(\.name) == ["a"])
    }

    /// A zone the engine lists as both deleted and changed was made again: an incremental fetch reports no deletion for it
    /// (a purge still is), leaves its records undelivered, their staged copies removed, and falls short, so a whole fetch
    /// settles it; a whole fetch reports every deletion and delivers the zone, as it does any.
    @Test
    func aZoneMadeAgainLeavesAnIncrementalFetchShort() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let staged = try folder.write("new zone", to: "a")
        var fetch = CloudKitFetchAssembly(isWhole: false)
        let reported = fetch.databaseChanged(changed: [first], deleted: [(first, .deleted), (second, .deleted)])
        fetch.changed(SyncRecord(id: SyncRecordID(zone: first, name: "a"), type: .file, payload: Data("{}".utf8), content: .file(staged)))
        let delivered = fetch.finish(first, failed: false)

        #expect(reported.map(\.0) == [second])
        #expect(fetch.remade == [first])
        #expect(delivered == nil)
        #expect(!FileManager.default.fileExists(atPath: staged.path))
        #expect(fetch.finish().lostChanges)

        var whole = CloudKitFetchAssembly(isWhole: true)
        #expect(whole.databaseChanged(changed: [first], deleted: [(first, .deleted)]).map(\.0) == [first])
        whole.begin(first)
        _ = whole.finish(first, failed: false)
        #expect(whole.finish().zones.map(\.zone) == [first])

        var purge = CloudKitFetchAssembly(isWhole: false)
        #expect(purge.databaseChanged(changed: [first], deleted: [(first, .purged)]).map(\.1) == [.purged])
        #expect(!purge.finish().lostChanges)

        // Its deletion in one page and its change in a later one: the deletion went out already, and falling short holds
        // it for the whole fetch.
        var paged = CloudKitFetchAssembly(isWhole: false)
        #expect(paged.databaseChanged(changed: [], deleted: [(first, .deleted)]).map(\.0) == [first])
        #expect(paged.databaseChanged(changed: [first, second], deleted: []).isEmpty)
        #expect(paged.remade == [first])
        #expect(paged.finish().lostChanges)
        var deletedLater = CloudKitFetchAssembly(isWhole: false)
        _ = deletedLater.databaseChanged(changed: [first], deleted: [])
        #expect(deletedLater.databaseChanged(changed: [], deleted: [(first, .deleted)]).map(\.0) == [first])
        #expect(deletedLater.remade.isEmpty, "Changed, then deleted, it's just gone")
    }

    /// A zone an earlier fetch found made again stays held back from incremental fetches, after a relaunch too, until a
    /// whole fetch delivers it.
    @Test
    func aZoneHeldBackArrivesOnlyInAWholeFetch() {
        var incremental = CloudKitFetchAssembly(isWhole: false, holding: [first])
        incremental.changed(record(in: first, "a"))
        incremental.changed(record(in: second, "b"))
        #expect(incremental.finish(first, failed: false) == nil)
        #expect(incremental.finish(second, failed: false)?.changed.map(\.id.name) == ["b"])
        #expect(!incremental.finish().lostChanges, "The transport fails sync's fetches while one waits (`fetchChanges`)")

        var whole = CloudKitFetchAssembly(isWhole: true, holding: [first])
        whole.name(first)
        whole.changed(record(in: first, "a"))
        _ = whole.finish(first, failed: false)
        #expect(whole.finish().zones.map(\.zone) == [first])
    }

    /// A version the engine reports again replaces the first, whose staged copy goes rather than stays behind.
    @Test
    func aVersionReplacedLeavesNoStagedCopy() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let first = try folder.write("first", to: "first")
        let replacedByDeletion = try folder.write("second", to: "second")
        var fetch = CloudKitFetchAssembly(isWhole: false)
        let id = SyncRecordID(zone: self.first, name: "a")
        let other = SyncRecordID(zone: self.first, name: "b")
        fetch.changed(SyncRecord(id: id, type: .file, payload: Data("{}".utf8), content: .file(first)))
        fetch.changed(record(in: self.first, "a"))
        fetch.changed(SyncRecord(id: other, type: .file, payload: Data("{}".utf8), content: .file(replacedByDeletion)))
        fetch.deleted(other)

        let finished = fetch.finish(self.first, failed: false)
        let zone = try #require(finished)
        #expect(zone.changed.map(\.id) == [id])
        #expect(zone.deleted == [other])
        #expect(!FileManager.default.fileExists(atPath: first.path))
        #expect(!FileManager.default.fileExists(atPath: replacedByDeletion.path))
    }

    /// What a fetch drops undelivered has its staged copies removed, rather than leaving them until the next connection
    /// clears the staging folder: a large whole fetch abandoned partway could hold most of the account.
    @Test
    func whatAFetchDropsLeavesNoStagedCopy() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        var copies: [String: URL] = [:]
        func staged(_ name: String, in zone: SyncZone) throws -> SyncRecord {
            copies[name] = try folder.write(name, to: name)
            let content = copies[name].map(SyncContent.file)
            return SyncRecord(id: SyncRecordID(zone: zone, name: name), type: .file, payload: Data("{}".utf8), content: content)
        }
        func kept(_ name: String) -> Bool {
            copies[name].map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        }

        var incremental = CloudKitFetchAssembly(isWhole: false)
        incremental.changed(try staged("failed", in: first))
        incremental.changed(try staged("unfinished", in: second))
        _ = incremental.finish(first, failed: true)
        _ = incremental.finish()
        #expect(!kept("failed"))
        #expect(!kept("unfinished"))

        var short = CloudKitFetchAssembly(isWhole: true)
        short.name(first)
        short.name(second)
        short.changed(try staged("completed", in: first))
        _ = short.finish(first, failed: false)
        short.changed(try staged("again", in: first))
        #expect(!kept("again"), "A whole zone delivered twice keeps neither")
        _ = short.finish()
        #expect(!kept("completed"), "Not delivered: the fetch fell short")

        var dropped = CloudKitFetchAssembly(isWhole: true)
        dropped.name(first)
        dropped.name(second)
        dropped.changed(try staged("done", in: first))
        _ = dropped.finish(first, failed: false)
        dropped.changed(try staged("open", in: second))
        dropped.discard()
        #expect(!kept("done"))
        #expect(!kept("open"))

        var whole = CloudKitFetchAssembly(isWhole: true)
        whole.name(first)
        whole.changed(try staged("delivered", in: first))
        _ = whole.finish(first, failed: false)
        let outcome = whole.finish()
        #expect(kept("delivered"), "What's delivered is sync's to apply")
        outcome.discard()
        #expect(!kept("delivered"))
    }

    private func record(in zone: SyncZone, _ name: String) -> SyncRecord {
        SyncRecord(id: SyncRecordID(zone: zone, name: name), type: .file, payload: Data("{}".utf8))
    }
}
