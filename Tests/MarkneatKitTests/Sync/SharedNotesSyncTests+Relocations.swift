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

    /// The owner moved the note alone. `held`: the person has a picture of that name there already.
    @Test(arguments: [false, true])
    func aPictureOutsideItsNotesFolderFollowsItToAnotherWorkspace(held: Bool) async throws {
        let (macP, work) = try await receiveANoteMovedAlone()
        let macA = try world.mac("Mac A")
        if held {
            try macP.write("my map", "map.png", in: work)
            #expect(await world.settle())
        }
        try moveNote(on: macP, from: macP.folder(), into: macP.folder(work))
        if !held {
            try macP.write("my map", "Mine/map.png", in: work)
        }
        #expect(await world.settle())

        let folder = held ? "Plan/" : ""
        #expect(macP.read(folder + "map.png", in: work) == "their map")
        #expect(macP.read("map.png") == nil && macP.cloud.fileID("map.png")?.zone != .workspace(.notes))
        try macP.write("their map, marked up", folder + "map.png", in: work)
        try macA.move("map.png", to: "Trip/map.png")
        #expect(await world.settle())
        #expect(macA.read("Trip/map.png") == "their map, marked up")
        #expect(macP.sync.leaveSharedNote(at: macP.folder(work).appendingPathComponent(folder + "Plan.md")))
        #expect(await world.settle())
        #expect(macP.files(in: work) == [held ? "map.png" : "Mine/map.png": "my map"])
        #expect(!owner.records.values.contains { $0.content?.data() == Data("my map".utf8) })
    }

    /// At once, or after another sync.
    @Test(arguments: [false, true])
    func aPictureOutsideItsNotesFolderComesBackAsTheMoveIsUndone(synced: Bool) async throws {
        let (macP, work) = try await receiveANoteMovedAlone()
        try moveNote(on: macP, from: macP.folder(), into: macP.folder(work))
        if synced {
            #expect(await world.settle())
        }
        try moveNote(on: macP, from: macP.folder(work), into: macP.folder())
        #expect(await world.settle())
        #expect(macP.claimedPaths() == ["Plan.md", "map.png"])
        #expect(macP.read("map.png") == "their map" && macP.files(in: work).isEmpty)
    }

    /// Within a workspace it stays where it is, on every Mac of theirs, as a file of the person's own may be beside the note.
    @Test
    func aPictureOutsideItsNotesFolderStaysAsTheNoteMovesInFinder() async throws {
        let macQ = await world.addMac("Mac Q", account: "participant")
        let (macP, _) = try await receiveANoteMovedAlone()
        try FileManager.default.createDirectory(at: macP.folder().appendingPathComponent("Sub"), withIntermediateDirectories: true)
        try macP.move("Plan.md", to: "Sub/Plan.md")
        #expect(await world.settle())
        try macP.write("my map", "Sub/map.png")
        #expect(await world.settle())
        for mac in [macP, macQ] {
            #expect(mac.read("Sub/map.png") == "my map")
            #expect(mac.read("map.png") == "their map")
        }
    }

    @Test
    func aNoteMovedToItsPictureFindsItThere() async throws {
        let (macP, _) = try await receiveANoteMovedAlone()
        try FileManager.default.createDirectory(at: macP.folder().appendingPathComponent("Pics"), withIntermediateDirectories: true)
        try macP.move("map.png", to: "Pics/map.png")
        #expect(await world.settle())
        try moveNote(on: macP, from: macP.folder(), into: macP.folder().appendingPathComponent("Pics"))
        #expect(await world.settle())
        #expect(macP.claimedPaths() == ["Pics/Plan.md", "Pics/map.png"])
    }

    @Test
    func aPictureGoneAsItsNoteChangesWorkspaceLeavesNoPlaceToTake() async throws {
        let (macP, work) = try await receiveANoteMovedAlone()
        try FileManager.default.removeItem(at: macP.folder().appendingPathComponent("map.png"))
        #expect(await world.settle())
        try moveNote(on: macP, from: macP.folder(), into: macP.folder(work))
        #expect(await world.settle())
        try macP.write("my map", "map.png", in: work)
        #expect(await world.settle())
        #expect(owner.files(in: .notes)["map.png"] == "their map")
        #expect(macP.read("map.png", in: work) == "my map")
    }

    /// `dragged`: into the other workspace, in Finder. Otherwise it's deleted, and the person has one of that name there.
    @Test(arguments: [false, true])
    func aPictureGoneAsItsNoteChangesWorkspaceNeedsNoFolder(dragged: Bool) async throws {
        let (macP, work) = try await receiveANoteMovedAlone()
        let map = macP.folder().appendingPathComponent("map.png")
        if dragged {
            try FileManager.default.moveItem(at: map, to: macP.folder(work).appendingPathComponent("map.png"))
        } else {
            try FileManager.default.removeItem(at: map)
            try macP.write("my map", "map.png", in: work)
        }
        #expect(await world.settle())
        try moveNote(on: macP, from: macP.folder(), into: macP.folder(work))
        #expect(await world.settle())
        #expect(macP.claimedPaths(in: work) == ["Plan.md"])
    }

    /// `isBeside`: the picture is in the note's folder, and the person offline, or it would come back beside theirs.
    @Test(arguments: [false, true])
    func aPictureOfThePersonsOwnInTheSharedOnesPlaceStays(isBeside: Bool) async throws {
        let (macP, work) = try await receiveANoteMovedAlone()
        try macP.write("my map", "Mine/map.png")
        if isBeside {
            try world.mac("Mac A").move("Trip/Plan.md", to: "Plan.md")
        }
        #expect(await world.settle())
        macP.transport.failsFetch = isBeside
        macP.sharedTransport?.failsFetch = isBeside
        try FileManager.default.removeItem(at: macP.folder().appendingPathComponent("map.png"))
        try macP.move("Mine/map.png", to: "map.png")
        await macP.sync()
        try moveNote(on: macP, from: macP.folder(), into: macP.folder(work))
        await macP.sync()
        macP.transport.failsFetch = false
        macP.sharedTransport?.failsFetch = false
        #expect(await world.settle())
        #expect(!owner.records.values.contains { $0.content?.data() == Data("my map".utf8) })
        #expect(macP.read("map.png") == "my map")
    }

    /// By an app that writes a new file, right before the move.
    @Test
    func aPictureJustSavedAnewOutsideItsNotesFolderGoesAlong() async throws {
        let (macP, work) = try await receiveANoteMovedAlone()
        try macP.write("my map", "map.png", in: work)
        #expect(await world.settle())
        let map = macP.folder().appendingPathComponent("map.png")
        try FileManager.default.removeItem(at: map)
        try macP.write("their map, marked up", "map.png")
        try FileManager.default.setAttributes([.creationDate: Date(timeIntervalSinceNow: 60)], ofItemAtPath: map.path)
        try moveNote(on: macP, from: macP.folder(), into: macP.folder(work))
        #expect(await world.settle())
        #expect(macP.files(in: work) == ["map.png": "my map", "Plan/Plan.md": "![Map](map.png)\n", "Plan/map.png": "their map, marked up"])
        #expect(owner.files(in: .notes)["map.png"] == "their map, marked up")
    }

    /// Offline, as it would come back beside theirs otherwise.
    @Test
    func aNoteOfThePersonsOwnInTheSharedOnesPlaceMovesAsTheirs() async throws {
        let (macP, work) = try await receiveANoteMovedAlone()
        try macP.write("My own plan\n", "Mine/Plan.md")
        #expect(await world.settle())
        macP.transport.failsFetch = true
        macP.sharedTransport?.failsFetch = true
        try FileManager.default.removeItem(at: macP.folder().appendingPathComponent("Plan.md"))
        try macP.move("Mine/Plan.md", to: "Plan.md")
        await macP.sync()
        #expect(macP.sync.moveSharedNote(at: macP.folder().appendingPathComponent("Plan.md"), into: macP.folder(work)) == nil)
        try FileManager.default.moveItem(
            at: macP.folder().appendingPathComponent("Plan.md"), to: macP.folder(work).appendingPathComponent("Plan.md")
        )
        await macP.sync()
        macP.transport.failsFetch = false
        macP.sharedTransport?.failsFetch = false
        #expect(await world.settle())
        #expect(macP.read("Plan.md", in: work) == "My own plan\n")
        #expect(!owner.records.values.contains { $0.content?.data() == Data("My own plan\n".utf8) })
    }

    /// A participant's Mac, with a workspace of its own beside Notes, that holds a note whose owner moved it to `Trip` without
    /// its picture.
    private func receiveANoteMovedAlone() async throws -> (SyncTestMac, WorkspaceID) {
        let macP = await world.addMac("Mac P", account: "participant")
        let work = try macP.registry.create(named: "Work")
        #expect(await world.settle())
        try await share(["Plan.md": "![Map](map.png)\n", "map.png": "their map"], permission: .readWrite)
        let macA = try world.mac("Mac A")
        try FileManager.default.createDirectory(at: macA.folder().appendingPathComponent("Trip"), withIntermediateDirectories: true)
        try macA.move("Plan.md", to: "Trip/Plan.md")
        #expect(await world.settle())
        return (macP, work.id)
    }

    private func moveNote(on mac: SyncTestMac, from source: URL, into folder: URL) throws {
        let moved = try #require(mac.sync.moveSharedNote(at: source.appendingPathComponent("Plan.md"), into: folder))
        mac.sync.removeFoldersEmptied(by: moved)
    }
}
