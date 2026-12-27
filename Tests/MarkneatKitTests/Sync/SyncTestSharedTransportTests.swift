import Foundation
import Testing

@testable import MarkneatKit

/// The fake shared database the sharing scenarios run on, and the owner's database it writes through: what a participant
/// reaches, and what it may write.
@MainActor
final class SyncTestSharedTransportTests {
    let server = SyncTestServer()
    let owner: SyncTestCloud
    let recipient: SyncTestCloud
    let transport: SyncTestSharedTransport
    let delegate = RecordingSyncDelegate()
    let staging = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let root: SyncRecordID
    let image: SyncRecordID
    let share: String

    init() throws {
        owner = server.cloud(for: "owner")
        recipient = server.cloud(for: "recipient")
        transport = SyncTestSharedTransport(server: server, home: recipient, staging: staging)
        transport.delegate = delegate
        _ = owner.saveZone(.workspace(.notes))
        root = Self.plantFile("Plan.md", in: owner)
        image = Self.plantFile("map.png", in: owner)
        _ = Self.plantFile("Other.md", in: owner)
        share = try #require(owner.share(root))
        owner.setParent(of: image, to: root)
        owner.invite("recipient", to: share)
    }

    isolated deinit {
        try? FileManager.default.removeItem(at: staging)
    }

    var sharedZone: SyncZone {
        .shared(owner: owner.ownerName, workspace: .notes)
    }

    func shared(_ id: SyncRecordID) -> SyncRecordID {
        SyncRecordID(zone: sharedZone, name: id.name)
    }

    @discardableResult
    static func plantFile(_ path: String, in cloud: SyncTestCloud, parent: SyncRecordID? = nil) -> SyncRecordID {
        let id = SyncRecordID.make(.file, in: .workspace(.notes))
        let file = SyncPayloads.File(path: path, digest: SyncDigest.of(Data(path.utf8)), size: path.utf8.count)
        cloud.plant(SyncRecord(id: id, type: .file, payload: SyncPayloads.encode(file), content: .inline(Data(path.utf8)), parent: parent?.name))
        return id
    }

    @Test
    func anAcceptedNoteArrivesWithItsMediaAloneAndOnlyOnce() async {
        await transport.fetchChanges()
        #expect(delegate.fetched.isEmpty, "Nothing before accepting")

        owner.accept(share, by: "recipient")
        await transport.fetchChanges()
        await transport.fetchChanges()

        #expect(delegate.fetched.count == 1)
        #expect(delegate.fetched.first?.changed.map(\.id) == [shared(image), shared(root)], "Media first, by default")
        #expect(delegate.fetched.first?.changed.last?.shareName == share)
    }

    @Test
    func sameNamedZonesOfTwoOwnersStayApart() async throws {
        let other = server.cloud(for: "other")
        _ = other.saveZone(.workspace(.notes))
        let theirs = Self.plantFile("Theirs.md", in: other)
        let theirShare = try #require(other.share(theirs))
        other.invite("recipient", to: theirShare)
        other.accept(theirShare, by: "recipient")
        owner.accept(share, by: "recipient")

        await transport.fetchChanges()

        #expect(Set(delegate.fetched.map(\.zone)) == [sharedZone, .shared(owner: other.ownerName, workspace: .notes)])
    }

    @Test
    func anOwnersEditArrivesAlone() async {
        owner.accept(share, by: "recipient")
        await transport.fetchChanges()
        owner.restamp(image) { $0.content = .inline(Data("new".utf8)) }

        await transport.fetchChanges()

        #expect(delegate.fetched.last?.changed.map(\.id) == [shared(image)])
        #expect(delegate.fetched.last?.isWhole == false)
    }

    @Test(arguments: [SyncTestSharedTransport.Loss.zoneDeletion, .recordDeletions, .both])
    func losingTheZonesOnlyNoteArrivesAsItsKnobSays(_ loss: SyncTestSharedTransport.Loss) async {
        transport.lossArrives = loss
        owner.accept(share, by: "recipient")
        await transport.fetchChanges()

        owner.stopSharing(share)
        await transport.fetchChanges()

        let deletions = delegate.fetched.dropFirst().flatMap(\.deleted)
        #expect(deletions.sorted() == (loss == .zoneDeletion ? [] : [shared(image), shared(root)].sorted()))
        #expect(delegate.deletedZones == (loss == .recordDeletions ? [] : [sharedZone]))
    }

    @Test
    func losingOneOfAZonesSharesDeletesOnlyItsRecords() async throws {
        transport.lossArrives = .zoneDeletion
        let other = Self.plantFile("Other share.md", in: owner)
        let otherShare = try #require(owner.share(other))
        owner.invite("recipient", to: otherShare)
        owner.accept(otherShare, by: "recipient")
        owner.accept(share, by: "recipient")
        await transport.fetchChanges()

        owner.remove("recipient", from: share)
        await transport.fetchChanges()

        #expect(delegate.fetched.last?.deleted.sorted() == [shared(image), shared(root)].sorted())
        #expect(delegate.deletedZones.isEmpty)
    }

    @Test
    func aMediumTakenOutOfTheShareGoesAlone() async {
        owner.accept(share, by: "recipient")
        await transport.fetchChanges()

        owner.setParent(of: image, to: nil)
        await transport.fetchChanges()

        #expect(delegate.fetched.last?.deleted == [shared(image)])
        #expect(delegate.fetched.last?.changed.isEmpty == true)
    }

    @Test
    func turningTheLinkOffLosesEveryoneWhoJoinedThroughIt() async {
        owner.remove("recipient", from: share)
        owner.setLink(.readOnly, of: share)
        #expect(owner.acceptByLink(share, by: "recipient"))
        await transport.fetchChanges()
        #expect(delegate.fetched.count == 1)

        owner.setLink(nil, of: share)
        await transport.fetchChanges()

        #expect(owner.shares[share]?.participants["recipient"] == nil, "Not just shut out until the link is on again")

        #expect(delegate.deletedZones == [sharedZone])
    }

    @Test
    func aWriterSavesThroughAndTheShareStays() async throws {
        owner.accept(share, by: "recipient")
        await transport.fetchChanges()
        var edited = try #require(delegate.fetched.first?.changed.first { $0.id == shared(root) })
        edited.content = .inline(Data("edited".utf8))
        edited.shareName = nil
        delegate.records[edited.id] = edited

        transport.enqueue([.save(edited.id)])
        await transport.sendChanges()

        guard case .saved(let saved) = delegate.sent.first else {
            Issue.record("Not saved: \(delegate.sent)")
            return
        }
        #expect(saved.id == shared(root))
        #expect(owner.record(root)?.content?.data() == Data("edited".utf8))
        #expect(owner.record(root)?.shareName == share, "Only saving a share sets it")
    }

    @Test
    func aSaveWithoutContentKeepsTheServersBytes() throws {
        var parentOnly = try #require(owner.record(image))
        parentOnly.content = nil

        guard case .saved(let saved) = owner.save(parentOnly) else {
            Issue.record("Not saved")
            return
        }

        #expect(saved.content?.data() == Data("map.png".utf8))
    }

    @Test
    func aReaderIsRefusedAndItsEditKept() async throws {
        owner.setPermission(.readOnly, of: "recipient", in: share)
        owner.accept(share, by: "recipient")
        await transport.fetchChanges()
        let fetched = try #require(delegate.fetched.first?.changed.first { $0.id == shared(root) })
        delegate.records[fetched.id] = fetched

        transport.enqueue([.save(fetched.id)])
        await transport.sendChanges()

        guard case .permissionDenied(let id) = delegate.sent.first else {
            Issue.record("Not refused: \(delegate.sent)")
            return
        }
        #expect(id == shared(root))
        #expect(transport.refused.map(\.id) == [shared(root)])
    }

    @Test
    func aNewMediumJoinsThroughItsParentAndOneWithoutIsCounted() async {
        owner.accept(share, by: "recipient")
        await transport.fetchChanges()
        let added = SyncRecord(id: SyncRecordID.make(.file, in: sharedZone), type: .file, payload: Data(), parent: root.name)
        let loose = SyncRecord(id: SyncRecordID.make(.file, in: sharedZone), type: .file, payload: Data())
        delegate.records = [added.id: added, loose.id: loose]

        transport.enqueue([.save(added.id), .save(loose.id), .saveZone(sharedZone), .delete(shared(image))])
        await transport.sendChanges()

        #expect(owner.record(SyncRecordID(zone: .workspace(.notes), name: added.id.name))?.parent == root.name)
        #expect(owner.record(SyncRecordID(zone: .workspace(.notes), name: loose.id.name)) == nil)
        #expect(transport.unparentedSaves == 1)
        #expect(transport.zoneWrites == 1)
        #expect(transport.deletions == 1)
    }

    @Test
    func deletingTheShareLeavesIt() async throws {
        owner.accept(share, by: "recipient")
        await transport.fetchChanges()

        try transport.enqueue([.delete(shared(#require(owner.shareID(share))))])
        await transport.sendChanges()
        await transport.fetchChanges()

        #expect(owner.shares[share]?.participants["recipient"]?.state == .left)
        #expect(delegate.deletedZones == [sharedZone])
        #expect(transport.deletions == 0)
    }

    @Test
    func writesIntoAZoneThisAccountNoLongerReachesFindItGone() async throws {
        owner.accept(share, by: "recipient")
        await transport.fetchChanges()
        let fetched = try #require(delegate.fetched.first?.changed.first { $0.id == shared(root) })
        delegate.records[fetched.id] = fetched
        let loose = SyncRecord(id: SyncRecordID.make(.file, in: sharedZone), type: .file, payload: Data())
        delegate.records[loose.id] = loose
        owner.remove("recipient", from: share)

        transport.enqueue([.save(fetched.id), .save(loose.id), .delete(shared(image))])
        await transport.sendChanges()

        guard case .zoneMissing(let saved) = delegate.sent.first, case .deleted(let deleted) = delegate.sent.last else {
            Issue.record("Not gone: \(delegate.sent)")
            return
        }
        #expect(saved == shared(root))
        #expect(deleted == shared(image))
        #expect(transport.unparentedSaves == 1, "Still attempts no participant should make")
        #expect(transport.deletions == 1)
    }

    @Test
    func leavingAShareTheOwnerJustStoppedIsStillALeave() async throws {
        let other = Self.plantFile("Other share.md", in: owner)
        let otherShare = try #require(owner.share(other))
        owner.invite("recipient", to: otherShare)
        owner.accept(otherShare, by: "recipient")
        owner.accept(share, by: "recipient")
        await transport.fetchChanges()
        let shareRecord = try shared(#require(owner.shareID(share)))
        owner.stopSharing(share)

        transport.enqueue([.delete(shareRecord)])
        await transport.sendChanges()

        #expect(transport.deletions == 0)
    }

    @Test
    func leavingThroughTheWrongZoneIsNoLeave() async throws {
        owner.accept(share, by: "recipient")
        await transport.fetchChanges()
        let wrongZone = SyncZone.shared(owner: owner.ownerName, workspace: WorkspaceID(rawValue: "elsewhere"))

        try transport.enqueue([.delete(SyncRecordID(zone: wrongZone, name: #require(owner.shareID(share)).name))])
        await transport.sendChanges()

        #expect(owner.shares[share]?.participants["recipient"]?.state == .accepted)
        #expect(transport.deletions == 1)
    }

    @Test
    func anEditOfANoteTheOwnerDeletedBesideAnotherShareIsMissing() async throws {
        let other = Self.plantFile("Other share.md", in: owner)
        let otherShare = try #require(owner.share(other))
        owner.invite("recipient", to: otherShare)
        owner.accept(otherShare, by: "recipient")
        owner.accept(share, by: "recipient")
        await transport.fetchChanges()
        let fetched = try #require(delegate.fetched.first?.changed.first { $0.id == shared(root) })
        delegate.records[fetched.id] = fetched
        owner.setParent(of: image, to: nil)
        _ = owner.delete(root)

        transport.enqueue([.save(fetched.id)])
        await transport.sendChanges()

        guard case .missingOnServer(let id) = delegate.sent.first else {
            Issue.record("Not missing: \(delegate.sent)")
            return
        }
        #expect(id == shared(root))
        #expect(transport.unparentedSaves == 0)
    }

    @Test
    func aConflictComesBackAsThisAccountNamesIt() async throws {
        owner.accept(share, by: "recipient")
        await transport.fetchChanges()
        let fetched = try #require(delegate.fetched.first?.changed.first { $0.id == shared(root) })
        delegate.records[fetched.id] = fetched
        owner.restamp(root) { $0.content = .inline(Data("owner's".utf8)) }

        transport.enqueue([.save(fetched.id)])
        await transport.sendChanges()

        guard case .conflict(let id, let server) = delegate.sent.first else {
            Issue.record("No conflict: \(delegate.sent)")
            return
        }
        #expect(id == shared(root))
        #expect(server.id == shared(root))
        #expect(server.content?.data() == Data("owner's".utf8))
    }

    @Test
    func anInviteeOpeningTheLinkKeepsItsOwnPermission() async {
        owner.setLink(.readOnly, of: share)

        #expect(owner.acceptByLink(share, by: "recipient"))

        #expect(owner.shares[share].flatMap { owner.permission(of: "recipient", in: $0) } == .readWrite)
    }

    @Test
    func aRestartFetchesOnFromItsState() async throws {
        owner.accept(share, by: "recipient")
        await transport.fetchChanges()
        let state = try #require(delegate.state)

        let restarted = SyncTestSharedTransport(server: server, home: recipient, staging: staging)
        restarted.delegate = delegate
        await restarted.start(with: state, account: "recipient")
        owner.restamp(root) { $0.content = .inline(Data("new".utf8)) }
        await restarted.fetchChanges()

        #expect(delegate.fetched.last?.changed.map(\.id) == [shared(root)])
        #expect(delegate.wholeFetches == [true, false])
    }
}

/// A transport's delegate that records what it's told and sends what a test puts in `records`.
@MainActor
final class RecordingSyncDelegate: SyncTransportDelegate {
    var records: [SyncRecordID: SyncRecord] = [:]
    private(set) var fetched: [SyncFetchedZone] = []
    private(set) var deletedZones: [SyncZone] = []
    private(set) var sent: [SyncSendResult] = []
    private(set) var state: Data?
    private(set) var wholeFetches: [Bool] = []

    func record(for id: SyncRecordID) -> SyncRecord? { records[id] }
    func agreedChangeTag(for id: SyncRecordID) -> String? { nil }
    func syncedRecordIDs(in zone: SyncZone) -> Set<SyncRecordID> { [] }
    func shouldSend(_ change: SyncPendingChange) -> Bool { true }
    func transport(didFetch zone: SyncFetchedZone) { fetched.append(zone) }
    func transport(didDeleteZone zone: SyncZone, reason: SyncZoneDeletionReason) { deletedZones.append(zone) }
    func transportDidFinishFetching(wasWhole: Bool) { wholeFetches.append(wasWhole) }
    func transport(didSend results: [SyncSendResult]) { sent += results }
    func transportFetchFailed(_ message: String, lostChanges: Bool, offline: Bool) {}
    func transport(didUpdateState state: Data) { self.state = state }
    func transportAccountDidChange() {}
    func transportWantsSync() {}
    func transportWillFetchOnItsOwn() {}

    func transport(isActive: Bool) {}
}
