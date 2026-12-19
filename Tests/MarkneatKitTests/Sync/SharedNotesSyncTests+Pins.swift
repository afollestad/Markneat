import Foundation
import Testing

@testable import MarkneatKit

/// Pins of notes other people share (`WorkspaceSync+Pins.swift`).
extension SharedNotesSyncTests {
    @Test
    func aReceivedNotePinnedOnOneMacIsPinnedOnTheAccountsOthersAlone() async throws {
        let macP = await world.addMac("Mac P", account: "participant")
        let macQ = await world.addMac("Mac Q", account: "participant")
        try await share()
        #expect(macQ.read("Plan.md") == "# Plan\n")

        macP.host.pins[.notes] = ["Plan.md"]
        macP.sync.setPinnedPaths(["Plan.md"], in: .notes)
        #expect(await world.settle())

        #expect(macQ.host.pins[.notes] == ["Plan.md"])
        let macA = try world.mac("Mac A")
        #expect(macA.host.pins[.notes] == nil)
        let ownersPins = owner.records.keys.filter(\.isPin)
        #expect(ownersPins.isEmpty, "A pin stays in the account that made it")
        expectNoViolations()
    }

    @Test
    func deletingAWorkspaceUnpinsTheNotesSharedInIt() async throws {
        let macP = await world.addMac("Mac P", account: "participant")
        let work = try macP.registry.create(named: "Work")
        try await share { macP, root in
            macP.accept(root, of: self.owner, into: work.id)
        }
        macP.host.pins[work.id] = ["Plan.md"]
        macP.sync.setPinnedPaths(["Plan.md"], in: work.id)
        #expect(await world.settle())
        #expect(macP.cloud.records.keys.filter(\.isPin).count == 1)

        try macP.registry.delete(work.id)
        world.expectedTrash = ["Mac P": ["Work"]]
        #expect(await world.settle())

        let pins = macP.cloud.records.keys.filter(\.isPin)
        #expect(pins.isEmpty)
    }

    /// Keeps no path in the workspace it left.
    @Test
    func aPinnedNoteHandedToNotesLeavesNoPinBehind() async throws {
        let macP = await world.addMac("Mac P", account: "participant")
        let work = try macP.registry.create(named: "Work")
        try await share { macP, root in
            macP.accept(root, of: self.owner, into: work.id)
        }
        macP.host.pins[work.id] = ["Plan.md"]
        macP.sync.setPinnedPaths(["Plan.md"], in: work.id)
        #expect(await world.settle())

        _ = macP.cloud.deleteZone(.workspace(work.id))
        #expect(await world.settle())

        #expect(macP.host.pins[.notes] == ["Plan.md"])
        #expect(macP.sync.store?.state.pinnedPaths[work.id.rawValue] == nil)
    }
}
