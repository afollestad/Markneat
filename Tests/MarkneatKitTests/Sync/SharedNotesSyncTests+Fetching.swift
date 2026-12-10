import Foundation
import Testing

@testable import MarkneatKit

/// How a participant's shared fetch meets what it finds here and what changes while it runs.
extension SharedNotesSyncTests {
    @Test
    func workspacesTurnedOffAndOnDuringAWholeFetchKeepItsShares() async throws {
        try await share()
        let macA = try world.mac("Mac A")
        let trips = try macA.registry.create(named: "Trips")
        try macA.write("# Trip\n", "Trip.md", in: trips.id)
        #expect(await world.settle())
        let root = try #require(owner.fileID("Trip.md", in: trips.id))
        let share = try #require(owner.share(root))
        owner.invite("participant", to: share, permission: .readOnly)
        owner.accept(share, by: "participant")
        #expect(await world.settle())
        let macP = try world.mac("Mac P")
        #expect(macP.claimedPaths() == ["Plan.md", "Trip.md"])

        // Off after the first of the two zones arrives, and on again before the fetch ends.
        let transport = try #require(macP.sharedTransport)
        var delivered = 0
        transport.afterDelivering = {
            delivered += 1
            macP.settings.update { $0.syncsWorkspaces = delivered != 1 }
        }
        transport.resetState()
        await transport.fetchChanges()
        transport.afterDelivering = nil
        #expect(delivered == 2)

        #expect(macP.claimedPaths() == ["Plan.md", "Trip.md"])
        #expect(macP.sync.placements.count == 2)
        #expect(await world.settle())
        expectNoViolations()
    }

    @Test
    func aNoteHeldBeforeItsNextVersionArrivesGoesInAFolderWhenItsMediaLand() async throws {
        let macP = await world.addMac("Mac P", account: "participant")
        try macP.write("mine", "assets/image.png")
        #expect(await world.settle())
        // P's own fetch fails, so its shared fetch holds the note and its image unplaced.
        macP.transport.failsFetch = true
        try await share(["Plan.md": "![](assets/image.png)\n", "assets/image.png": "theirs"])
        #expect(macP.claimedPaths().isEmpty)

        try world.mac("Mac A").write("![](assets/image.png)\nMore\n", "Plan.md")
        try await world.mac("Mac A").sync()
        macP.transport.failsFetch = false
        #expect(await world.settle())

        #expect(macP.claimedPaths() == ["Plan/Plan.md", "Plan/assets/image.png"])
        #expect(macP.read("Plan/assets/image.png") == "theirs")
        #expect(macP.read("assets/image.png") == "mine")
        expectNoViolations()
    }

    @Test
    func aChangeThatCantBeWrittenKeepsOneCopyOfTheParticipantsOwn() async throws {
        try await share()
        let macP = try world.mac("Mac P")
        let url = try macP.write("# Mine\n", "Plan.md")
        #expect(await world.settle())
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: url.path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: url.path) }

        try world.mac("Mac A").write("# Plan 2\n", "Plan.md")
        _ = await world.settle(rounds: 4)
        #expect(macP.read("Plan.md") == "# Mine\n")

        try FileManager.default.setAttributes([.immutable: false], ofItemAtPath: url.path)
        #expect(await world.settle())

        #expect(macP.read("Plan.md") == "# Plan 2\n")
        #expect(Set(macP.files().keys) == ["Welcome.md", "Plan.md", "Plan (Conflict from Mac P).md"])
        expectNoViolations()
    }
}
