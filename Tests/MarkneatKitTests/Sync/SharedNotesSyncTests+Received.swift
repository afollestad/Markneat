import Foundation
import Testing

@testable import MarkneatKit

extension SharedNotesSyncTests {
    @Test
    func aNoteSharedWithThisAccountShowsWhatItMayDoAsItsShareChanges() async throws {
        let root = try await share()
        let macP = try world.mac("Mac P")
        let shareName = try #require(owner.record(root)?.shareName)
        #expect(macP.sync.receivedNotes[.notes]?["Plan.md"]?.isReadOnly == true)
        #expect(macP.sync.sharingAvailability(ofNoteAt: "plan.md", in: .notes) == .unavailable("Only Owner Appleseed can invite people to “plan”."))

        owner.setPermission(.readWrite, of: "participant", in: shareName)
        owner.letInvite(true, by: "participant", in: shareName)
        #expect(await world.settle())

        #expect(macP.sync.receivedNotes[.notes]?["Plan.md"]?.isReadOnly == false)
        #expect(macP.sync.sharingAvailability(ofNoteAt: "Plan.md", in: .notes) == .available)

        #expect(macP.sync.leaveSharedNote(at: macP.folder().appendingPathComponent("Plan.md")))
        #expect(macP.sync.receivedNotes.isEmpty)
    }

    @Test
    func bothSidesSeeWhoANoteIsSharedWithButOnlyTheOwnerWhereInvitationsWent() async throws {
        let root = try await share()
        let macA = try world.mac("Mac A")
        let macP = try world.mac("Mac P")
        let shareName = try #require(owner.record(root)?.shareName)
        owner.invite("guest", to: shareName)
        owner.setLink(.readOnly, of: shareName)
        #expect(await world.settle())
        let viewOnly = try #require(macP.sync.receivedNotes[.notes]?["Plan.md"])
        #expect(viewOnly.byLink && !viewOnly.linkCanEdit)
        owner.setLink(.readWrite, of: shareName)
        #expect(await world.settle())

        let ownerPerson = SharePerson(name: "Owner Appleseed", role: .owner, canEdit: true, hasAccepted: true)
        let participant = SharePerson(name: "Participant Appleseed", role: .participant, canEdit: false, hasAccepted: true)
        let guest = SharePerson(name: nil, role: .participant, canEdit: true, hasAccepted: false)
        var owned = [ownerPerson, participant, guest]
        owned[0].isCurrentUser = true
        owned[1].contact = "participant@example.com"
        owned[2].contact = "guest@example.com"
        owned[1].userID = "_participant"
        var received = [ownerPerson, participant, guest]
        received[0].userID = "_owner"
        received[1].isCurrentUser = true
        #expect(macA.sync.sharedNotes[.notes]?["Plan.md"]?.members == owned)
        let note = try #require(macP.sync.receivedNotes[.notes]?["Plan.md"])
        #expect(note.members == received)
        #expect(note.byLink && note.linkCanEdit)
        #expect(macA.sync.sharedNotes[.notes]?["Plan.md"]?.linkCanEdit == true)
    }

    @Test
    func aNoteSharedWithThisAccountIsListedWhereItMovesInFinderAsSoonAsItsSeen() async throws {
        try await share(["Plan.md": "![Map](map.png)\n", "map.png": "map"])
        let macP = try world.mac("Mac P")
        let trips = macP.folder().appendingPathComponent("Trips")
        try FileManager.default.createDirectory(at: trips, withIntermediateDirectories: true)
        for name in ["Plan.md", "map.png"] {
            try FileManager.default.moveItem(at: macP.folder().appendingPathComponent(name), to: trips.appendingPathComponent(name))
        }

        await macP.sync.reconcile(.notes)

        #expect(macP.sync.receivedNotes[.notes]?.keys.sorted() == ["Trips/Plan.md"], "Before any fetch")
        #expect(await world.settle())
        expectNoViolations()
    }

    @Test
    func noNoteIsListedAsSharedWithThisAccountWhileWorkspacesDontSync() async throws {
        try await share()
        let macP = try world.mac("Mac P")

        macP.settings.update { $0.syncsWorkspaces = false }
        await macP.sync.optionsChanged()
        #expect(macP.sync.receivedNotes.isEmpty)

        macP.settings.update { $0.syncsWorkspaces = true }
        await macP.sync.optionsChanged()
        #expect(macP.sync.receivedNotes[.notes]?.keys.sorted() == ["Plan.md"])
    }

    @Test
    func aNoteSharedWithThisAccountIsListedAfterARelaunchOffline() async throws {
        try await share()
        let macP = try world.mac("Mac P")

        await macP.restart(configuringShared: { $0.failsFetch = true })

        #expect(macP.sync.receivedNotes[.notes]?.keys.sorted() == ["Plan.md"])
    }
}
