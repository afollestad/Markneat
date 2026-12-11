import Foundation
import Testing

@testable import MarkneatKit

/// Shared notes making way, here alone, for the person's own files, and the person's files making way for them.
extension SharedNotesSyncTests {
    @Test
    func aFileTheOwnerAddsOntoOneOfThePersonsMovesTheNoteIntoAFolderNamedAfterIt() async throws {
        try await share(["Plan.md": "![Map](map.png)\n", "map.png": "map"], permission: .readWrite)
        let macP = try world.mac("Mac P")
        try macP.write("mine", "chart.png")
        #expect(await world.settle())

        let macA = try world.mac("Mac A")
        try macA.write("chart", "chart.png")
        try macA.write("![Map](map.png)\n![Chart](chart.png)\n", "Plan.md")
        #expect(await world.settle())

        #expect(macP.claimedPaths() == ["Plan/Plan.md", "Plan/chart.png", "Plan/map.png"])
        #expect(macP.read("chart.png") == "mine")
        #expect(macP.read("Plan/chart.png") == "chart")
        #expect(macP.read("Plan/Plan.md") == "![Map](map.png)\n![Chart](chart.png)\n")
        #expect(macP.sync.placements.values.map(\.folder) == [""], "Here alone")
        #expect(owner.files(in: .notes).keys.sorted() == ["Plan.md", "Welcome.md", "chart.png", "map.png"])
        #expect(owner.files(in: .notes)["chart.png"] == "chart")
        expectNoViolations()
    }

    @Test
    func aRenameHereNotYetSentOutlivesTheNoteMovingIntoAFolderNamedAfterIt() async throws {
        let root = try await share(["Plan.md": "# Plan\n"], permission: .readWrite)
        let macP = try world.mac("Mac P")
        try macP.write("mine", "assets/image.png")
        #expect(await world.settle())
        try macP.move("Plan.md", to: "Roadmap.md")
        await macP.sync.reconcile(.notes)

        let macA = try world.mac("Mac A")
        try macA.write("image", "assets/image.png")
        try macA.write("# Plan\n![Image](assets/image.png)\n", "Plan.md")
        await macA.sync()
        await macA.sync()
        #expect(await world.settle())

        #expect(macP.claimedPaths() == ["Plan/Roadmap.md", "Plan/assets/image.png"])
        #expect(macP.read("assets/image.png") == "mine")
        #expect(owner.fileID("Roadmap.md") == root)
        expectNoViolations()
    }

    @Test
    func aRenameHereNotYetSentLandingOnThePersonsFileAsItsNoteMovesGoesInAFolderNamedAfterIt() async throws {
        let macP = await world.addMac("Mac P", account: "participant")
        let work = try macP.registry.create(named: "Work")
        try await share(permission: .readWrite) { macP, root in
            macP.accept(root, of: self.owner, into: work.id)
        }
        try macP.write("Mine\n", "Roadmap.md")
        #expect(await world.settle())
        try macP.move("Plan.md", to: "Roadmap.md", in: work.id)
        await macP.sync.reconcile(work.id)

        // Gone from iCloud, Work stops syncing, and its shared note goes to Notes.
        _ = macP.cloud.deleteZone(.workspace(work.id))
        #expect(await world.settle())

        #expect(macP.read("Roadmap.md") == "Mine\n")
        #expect(macP.claimedPaths() == ["Plan/Roadmap.md"])
        #expect(owner.files(in: .notes)["Roadmap.md"] == "# Plan\n")
        expectNoViolations()
    }

    @Test
    func aNoteOpenWithUnsavedEditsMovesIntoAFolderNamedAfterItOnlyOnceSaved() async throws {
        try await share(["Plan.md": "# Plan\n"], permission: .readWrite)
        let macP = try world.mac("Mac P")
        try macP.write("mine", "chart.png")
        #expect(await world.settle())
        macP.host.unsaved.insert(macP.folder().appendingPathComponent("Plan.md").standardizedFileURL.path)

        let macA = try world.mac("Mac A")
        try macA.write("chart", "chart.png")
        try macA.write("# Plan\n![Chart](chart.png)\n", "Plan.md")
        await macA.sync()
        await macA.sync()
        await macP.sync()
        #expect(macP.claimedPaths() == ["Plan.md"])
        #expect(macP.read("Plan.md") == "# Plan\n")

        macP.host.unsaved = []
        #expect(await world.settle())
        #expect(macP.claimedPaths() == ["Plan/Plan.md", "Plan/chart.png"])
        #expect(macP.read("Plan/Plan.md") == "# Plan\n![Chart](chart.png)\n")
        expectNoViolations()
    }

    @Test
    func aNoteItsOwnerRenamesOntoOneOfThePersonsMovesIntoAFolderNamedAfterIt() async throws {
        try await share(["Plan.md": "![Map](map.png)\n", "map.png": "map"])
        let macP = try world.mac("Mac P")
        try macP.write("Mine\n", "Ideas.md")
        #expect(await world.settle())

        try world.mac("Mac A").move("Plan.md", to: "Ideas.md")
        #expect(await world.settle())

        #expect(macP.claimedPaths() == ["Ideas/Ideas.md", "Ideas/map.png"])
        #expect(macP.read("Ideas.md") == "Mine\n")
        #expect(macP.read("Ideas/Ideas.md") == "![Map](map.png)\n")
        expectNoViolations()
    }

    enum SleepingMacWakes: CaseIterable {
        case syncing
        /// Its engine sends on its own between its fetches.
        case sendingFirst
        /// Its first sync's shared fetch fails.
        case failingSharedFetch
        /// Its engine fetches on its own, then the person turns workspace sync off and on.
        case turningSyncOffFirst
    }

    @Test(arguments: SleepingMacWakes.allCases)
    func aLostNoteAnotherMacKeptKeepsItsNamesOnAMacThatSleptThroughIt(_ wakes: SleepingMacWakes) async throws {
        let root = try await share(["Plan.md": "![Map](map.png)\n", "map.png": "map"], permission: .readWrite)
        let macP = try world.mac("Mac P")
        let macQ = await world.addMac("Mac Q", account: "participant")
        #expect(await world.settle())
        #expect(macQ.claimedPaths() == ["Plan.md", "map.png"])

        // Mac P's change hasn't gone when the owner stops sharing, and Mac Q sleeps while Mac P keeps it.
        try macP.write("# Mine\n![Map](map.png)\n", "Plan.md")
        try owner.stopSharing(#require(owner.record(root)?.shareName))
        for _ in 0..<3 {
            await macP.sync()
        }
        #expect(macP.cloud.files(in: .notes).keys.sorted() == ["Plan.md", "Welcome.md", "map.png"])
        world.expectedTrash["Mac Q"] = ["Plan.md", "map.png"]
        switch wakes {
        case .syncing:
            break
        case .sendingFirst:
            await macQ.transport.fetchChanges()
            #expect(macQ.read("Plan 2.md") == "# Mine\n![Map](map.png)\n", "Beside its shared copy meanwhile")
            await macQ.transport.sendChanges()
            #expect(macP.cloud.files(in: .notes).keys.sorted() == ["Plan.md", "Welcome.md", "map.png"], "Its new names wait")
            await macQ.sync.shared?.fetch(placing: true)
            let listed = macQ.sync.appliedGeneration[.workspace(.notes)]
            macQ.sync.settleBesideClaims(sharedFetched: true)
            #expect(macQ.read("Plan.md") == "# Mine\n![Map](map.png)\n")
            #expect(macQ.sync.appliedGeneration[.workspace(.notes)] != listed, "A listing made before the move is stale")
        case .failingSharedFetch:
            let shared = try #require(macQ.sharedTransport)
            shared.failsFetch = true
            await macQ.sync()
            shared.failsFetch = false
        case .turningSyncOffFirst:
            await macQ.transport.fetchChanges()
            for syncs in [false, true] {
                macQ.settings.update { $0.syncsWorkspaces = syncs }
                await macQ.sync.optionsChanged()
            }
        }
        #expect(await world.settle())

        for mac in [macP, macQ] {
            #expect(mac.files().keys.sorted() == ["Plan.md", "Welcome.md", "map.png"], "\(mac.name)")
            #expect(mac.read("Plan.md") == "# Mine\n![Map](map.png)\n", "\(mac.name)")
            #expect(mac.claimedPaths().isEmpty, "\(mac.name)")
        }
        expectNoViolations()
    }

    @Test
    func aSharedNoteDraggedInFinderToAnotherWorkspaceComesBackAndTheCopyIsThePersons() async throws {
        try await share(["Plan.md": "![Map](map.png)\n", "map.png": "map"])
        let macP = try world.mac("Mac P")
        let work = try macP.registry.create(named: "Work")
        #expect(await world.settle())

        try FileManager.default.moveItem(
            at: macP.folder().appendingPathComponent("Plan.md"), to: macP.folder(work.id).appendingPathComponent("Plan.md")
        )
        #expect(await world.settle())

        #expect(macP.claimedPaths() == ["Plan.md", "map.png"])
        #expect(macP.read("Plan.md") == "![Map](map.png)\n")
        #expect(macP.claimedPaths(in: work.id).isEmpty)
        #expect(macP.cloud.files(in: work.id).keys.sorted() == ["Plan.md"])
        expectNoViolations()
    }

    @Test
    func aNotePlacedInAWorkspaceKeptApartHereWaitsInNotesUntilItSyncsAgain() async throws {
        let macP = await world.addMac("Mac P", account: "participant")
        let work = try macP.registry.create(named: "Work")
        let macQ = await world.addMac("Mac Q", account: "participant")
        #expect(await world.settle())
        macQ.sync.store?.update { $0.detached.insert(work.id) }
        let root = try await share(["Plan.md": "![Map](map.png)\n", "map.png": "map"]) { macP, root in
            macP.accept(root, of: self.owner, into: work.id)
        }
        #expect(await world.settle())

        #expect(macP.claimedPaths(in: work.id) == ["Plan.md", "map.png"])
        #expect(macQ.claimedPaths() == ["Plan.md", "map.png"])
        #expect(macQ.read("Plan.md") == "![Map](map.png)\n")
        let sharedRoot = SyncRecordID(zone: .shared(owner: owner.ownerName, workspace: .notes), name: root.name)
        #expect(macQ.sync.placement(of: sharedRoot)?.workspace == work.id, "Here alone")
        expectNoViolations()

        await macQ.sync.syncAgain(work.id)
        #expect(await world.settle())

        #expect(macQ.claimedPaths(in: work.id) == ["Plan.md", "map.png"])
        #expect(macQ.claimedPaths().isEmpty)
        #expect(macQ.read("Plan.md") == nil)
        expectNoViolations()
    }
}
