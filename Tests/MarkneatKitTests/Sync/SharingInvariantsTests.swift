import Foundation
import Testing

@testable import MarkneatKit

/// Each invariant catches the state it forbids, so a scenario that passes means something.
@MainActor
final class SharingInvariantsTests {
    let world = SharingWorld()
    var owner: SyncTestCloud {
        world.owner
    }

    isolated deinit {
        world.cleanUp()
    }

    /// One owner Mac, settled, with the note at `path` shared with `participant`, who accepted.
    func sharePlan(_ text: String = "# Plan\n", at path: String = "Plan.md") async throws -> (root: SyncRecordID, share: String) {
        let mac = await world.addMac("Mac A", account: "owner")
        try mac.write(text, path)
        #expect(await world.settle())
        let root = try #require(owner.fileID(path))
        let share = try #require(owner.share(root))
        owner.invite("participant", to: share)
        owner.accept(share, by: "participant")
        #expect(await world.settle())
        #expect(SharingInvariants.check(world).isEmpty)
        return (root, share)
    }

    func plant(
        _ type: SyncRecordType,
        _ payload: some Encodable,
        parent: SyncRecordID? = nil,
        schemaVersion: Int = SyncPayloads.schemaVersion
    ) -> SyncRecordID {
        let id = SyncRecordID.make(type, in: .workspace(.notes))
        owner.plant(SyncRecord(id: id, type: type, payload: SyncPayloads.encode(payload), schemaVersion: schemaVersion, parent: parent?.name))
        return id
    }

    @Test
    func aParticipantReachingAFolderAnOlderVersionOrAMacsName() async throws {
        let (root, _) = try await sharePlan()
        _ = plant(.folder, SyncPayloads.Folder(path: "Inside"), parent: root, schemaVersion: SyncPayloads.sharedSchemaVersion)
        _ = plant(.file, SyncPayloads.File(path: "Old.md", digest: "", size: 0), parent: root)
        let file = SyncPayloads.File(path: "Copy.md", digest: "", size: 0, editedOn: "Mac A")
        _ = plant(.file, file, parent: root, schemaVersion: SyncPayloads.sharedSchemaVersion)

        let violations = SharingInvariants.participantsReachOnlyNotes(world)

        #expect(violations.count == 3)
        #expect(violations.contains { $0.contains("reaches folder") })
        #expect(violations.contains { $0.contains("version 2") })
        #expect(violations.contains { $0.contains("names Mac") })
    }

    @Test
    func aMacThatDiffersFromTheServer() async throws {
        _ = try await sharePlan()
        try world.mac("Mac A").write("# Changed\n", "Plan.md")

        #expect(SharingInvariants.macsMatchTheServer(world).count == 1)

        let mac = try world.mac("Mac A")
        mac.host.unsaved.insert(mac.folder().appendingPathComponent("Plan.md").standardizedFileURL.path)
        #expect(SharingInvariants.macsMatchTheServer(world).isEmpty, "Unless it has unsaved edits")
    }

    @Test
    func trashNoStepExpected() async throws {
        _ = try await sharePlan()
        let mac = try world.mac("Mac A")
        try mac.profile.trash.trash(mac.folder().appendingPathComponent("Plan.md"))

        #expect(SharingInvariants.trashTracesToAStep(world).count == 1)

        world.expectedTrash["Mac A"] = ["Plan.md"]
        #expect(SharingInvariants.trashTracesToAStep(world).isEmpty)
    }

    @Test
    func aParticipantsCopyThatDiffersIsSentAsItsOwnOrIsMissing() async throws {
        let macP = await world.addMac("Mac P", account: "participant")
        let (root, _) = try await sharePlan()
        let shared = try #require(macP.sync.shared?.store)
        let id = SyncRecordID(zone: .shared(owner: owner.ownerName, workspace: .notes), name: root.name)
        #expect(macP.claimedPaths() == ["Plan.md"])

        try macP.write("# Other\n", "Plan.md")
        #expect(SharingInvariants.sharedNotesMatchTheirOwners(world).count == 1)
        try macP.write("# Plan\n", "Plan.md")

        let own = SyncPayloads.File(path: "Plan.md", digest: "", size: 7)
        macP.cloud.plant(SyncRecord(
            id: SyncRecordID.make(.file, in: .workspace(.notes)), type: .file, payload: SyncPayloads.encode(own),
            content: .inline(Data("# Plan\n".utf8))
        ))
        #expect(SharingInvariants.sharedNotesMatchTheirOwners(world).count == 1)
        #expect(SharingInvariants.macsMatchTheServer(world).count == 1, "A claimed path the account's zone holds too")

        shared.setEntry(id, nil)
        #expect(SharingInvariants.sharedNotesMatchTheirOwners(world).contains { $0.contains("doesn't hold") })
    }

    @Test
    func aParticipantWritingAZone() async throws {
        _ = try await sharePlan()
        let home = world.server.cloud(for: "participant")
        let transport = SyncTestSharedTransport(server: world.server, home: home, staging: URL(fileURLWithPath: "/dev/null"))
        let delegate = RecordingSyncDelegate()
        transport.delegate = delegate
        world.add(transport)
        let zone = SyncZone.shared(owner: owner.ownerName, workspace: .notes)
        let loose = SyncRecord(id: SyncRecordID.make(.file, in: zone), type: .file, payload: Data())
        delegate.records[loose.id] = loose
        transport.enqueue([.saveZone(zone), .save(loose.id), .delete(SyncRecordID.make(.file, in: zone))])

        await transport.sendChanges()

        #expect(SharingInvariants.participantsWriteOnlyNotes(world).count == 3)
    }

    @Test
    func aSharedNotesImageOutsideTheShare() async throws {
        let text = "![Map](Media/map.png) ![Web](https://example.com/a.png) ![Up](../up.png)\n"
        let (root, _) = try await sharePlan(text, at: "Trip/Plan.md")
        let image = plant(.file, SyncPayloads.File(path: "Trip/Media/map.png", digest: "", size: 0))
        for decoy in ["Media/map.png", "up.png"] {
            _ = plant(.file, SyncPayloads.File(path: decoy, digest: "", size: 0))
        }

        #expect(SharingInvariants.sharesHoldTheirMedia(world).count == 1, "Only the image beside the note")

        owner.setParent(of: image, to: root)
        #expect(SharingInvariants.sharesHoldTheirMedia(world).isEmpty)

        let nested = plant(.file, SyncPayloads.File(path: "Trip/Media/nested.png", digest: "", size: 0), parent: image)
        #expect(SharingInvariants.sharesHoldTheirMedia(world).count == 1, "\(nested) hangs below a medium")
    }

    @Test
    func anImageAnotherShareHoldsOrANoteInsideAnotherShare() async throws {
        let (root, _) = try await sharePlan("![Map](map.png) ![Up](../up.png)\n")
        let image = plant(.file, SyncPayloads.File(path: "map.png", digest: "", size: 0))
        _ = plant(.file, SyncPayloads.File(path: "up.png", digest: "", size: 0))
        let other = plant(.file, SyncPayloads.File(path: "Other.md", digest: "", size: 0))
        _ = try #require(owner.share(other))
        owner.setParent(of: image, to: other)

        #expect(SharingInvariants.sharesHoldTheirMedia(world).isEmpty, "The other share keeps it, and `..` leaves the workspace")

        owner.setParent(of: other, to: root)
        let violations = SharingInvariants.sharesHoldTheirMedia(world)
        #expect(violations.contains { $0.contains("inside another share") })
    }

    @Test
    func aWorkspaceHeldBackUnexpectedly() async throws {
        _ = try await sharePlan()
        _ = plant(.file, SyncPayloads.File(path: "New.md", digest: "", size: 0), schemaVersion: 99)
        #expect(await world.settle())

        #expect(SharingInvariants.nothingIsHeldBackUnexpectedly(world).count == 1)

        world.expectedDeferrals["Mac A"] = [.notes]
        #expect(SharingInvariants.nothingIsHeldBackUnexpectedly(world).isEmpty)
    }
}
