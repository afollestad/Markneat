import Foundation
import Testing

@testable import MarkneatKit

/// Received files renamed or moved here before a compare sees it.
extension SharedNotesSyncTests {
    private func notes(on mac: SyncTestMac) -> [String: String] {
        mac.files().filter { $0.key != WelcomeTemplate.fileName }
    }

    private func makeFolder(_ path: String, on mac: SyncTestMac) throws {
        try FileManager.default.createDirectory(at: mac.folder().appendingPathComponent(path), withIntermediateDirectories: true)
    }

    /// Out of the workspace on the same disk, as the Trash is.
    private func aside(on mac: SyncTestMac) -> URL {
        mac.profile.applicationSupportDirectory.appendingPathComponent("Plan.md")
    }

    @Test(arguments: ["Mine.md", "Mine.txt", "Sub/Plan.md", "Sub/Mine.md"], [false, true])
    func theOwnersEditFollowsANoteRenamedHere(path: String, editedHere: Bool) async throws {
        let root = try await share(["Plan.md": "# Plan\n\nend\n"], permission: .readWrite)
        let (macP, macA) = try (world.mac("Mac P"), world.mac("Mac A"))
        try makeFolder("Sub", on: macP)
        #expect(await world.settle())

        try macA.write("theirs\n# Plan\n\nend\n", "Plan.md")
        await macA.sync()
        if editedHere {
            try macP.write("# Plan\n\nend\nmine\n", "Plan.md")
        }
        try macP.move("Plan.md", to: path)
        await macP.sync.syncNow()
        #expect(await world.settle())

        let text = "theirs\n# Plan\n\nend\n" + (editedHere ? "mine\n" : "")
        #expect(notes(on: macP) == [path: text])
        let name = (path as NSString).lastPathComponent
        #expect(owner.fileID(name) == root)
        #expect(notes(on: macA) == [name: text])
        expectNoViolations()
    }

    @Test
    func theOwnersEditFollowsANoteInAFolderRenamedHere() async throws {
        try await share(["Plan.md": "![](map.png)\n", "map.png": "map"], permission: .readWrite)
        let (macP, macA) = try (world.mac("Mac P"), world.mac("Mac A"))
        try makeFolder("Team", on: macP)
        #expect(await world.settle())
        _ = macP.sync.moveSharedNote(at: macP.folder().appendingPathComponent("Plan.md"), into: macP.folder().appendingPathComponent("Team"))
        #expect(await world.settle())

        try macA.write("![](map.png)\ntheirs\n", "Plan.md")
        await macA.sync()
        try macP.move("Team", to: "Old")
        await macP.sync.syncNow()
        #expect(await world.settle())

        #expect(notes(on: macP) == ["Old/Plan.md": "![](map.png)\ntheirs\n", "Old/map.png": "map"])
        #expect(macP.folders() == ["Old"])
        #expect(macP.sync.placements.values.map(\.folder) == ["Old"])
        expectNoViolations()
    }

    @Test
    func theOwnersEditOfAPictureFollowsOneRenamedHere() async throws {
        try await share(["Plan.md": "![](map.png)\n", "map.png": "map"], permission: .readWrite)
        let (macP, macA) = try (world.mac("Mac P"), world.mac("Mac A"))

        try macA.write("new", "map.png")
        await macA.sync()
        try macP.move("map.png", to: "chart.png")
        await macP.sync.syncNow()
        #expect(await world.settle())

        #expect(notes(on: macP) == ["Plan.md": "![](map.png)\n", "chart.png": "new"])
        expectNoViolations()
    }

    @Test
    func aPictureArrivingAloneLandsBesideItsNoteMovedHere() async throws {
        try await share(["Plan.md": "![](map.png)\n"])
        let (macP, macA) = try (world.mac("Mac P"), world.mac("Mac A"))
        try makeFolder("Sub", on: macP)
        #expect(await world.settle())

        try macA.write("map", "map.png")
        await macA.sync()
        await macA.sync()
        try macP.move("Plan.md", to: "Sub/Plan.md")
        await macP.sync.syncNow()
        #expect(await world.settle())

        #expect(notes(on: macP) == ["Sub/Plan.md": "![](map.png)\n", "Sub/map.png": "map"])
        expectNoViolations()
    }

    @Test
    func aNoteRenamedHereThatCanOnlyBeViewedTakesItsOwnersNameBack() async throws {
        try await share()
        let (macP, macA) = try (world.mac("Mac P"), world.mac("Mac A"))

        try macA.write("# Plan\ntheirs\n", "Plan.md")
        await macA.sync()
        try macP.move("Plan.md", to: "Mine.md")
        await macP.sync.syncNow()
        #expect(await world.settle())

        #expect(notes(on: macP) == ["Plan.md": "# Plan\ntheirs\n"])
        expectNoViolations()
    }

    @Test
    func aNoteRenamedHereFollowsAnotherMacsMoveOfIt() async throws {
        try await share(["Plan.md": "# Plan\n"], permission: .readWrite)
        let macP = try world.mac("Mac P")
        let macQ = await world.addMac("Mac Q", account: "participant")
        let work = try macP.registry.create(named: "Work")
        #expect(await world.settle())

        _ = macQ.sync.moveSharedNote(at: macQ.folder().appendingPathComponent("Plan.md"), into: macQ.folder(work.id))
        await macQ.sync()
        try macP.move("Plan.md", to: "Mine.md")
        await macP.sync.syncNow()
        #expect(await world.settle())

        #expect(notes(on: macP).isEmpty)
        #expect(macP.files(in: work.id) == ["Mine.md": "# Plan\n"])
        #expect(macQ.files(in: work.id) == ["Mine.md": "# Plan\n"])
        expectNoViolations()
    }

    @Test
    func aNoteInAFolderRenamedHereFollowsAnotherMacsMoveOfItInsideThat() async throws {
        try await share(["Plan.md": "# Plan\n"], permission: .readWrite)
        let macP = try world.mac("Mac P")
        let macQ = await world.addMac("Mac Q", account: "participant")
        try macP.write("mine\n", "Team/Sub/Mine.md")
        #expect(await world.settle())
        let plan = macP.folder().appendingPathComponent("Plan.md")
        _ = macP.sync.moveSharedNote(at: plan, into: macP.folder().appendingPathComponent("Team"))
        #expect(await world.settle())

        let folder = macQ.folder().appendingPathComponent("Team")
        _ = macQ.sync.moveSharedNote(at: folder.appendingPathComponent("Plan.md"), into: folder.appendingPathComponent("Sub"))
        await macQ.sync()
        try macP.move("Team", to: "Old")
        await macP.sync.syncNow()
        #expect(await world.settle())

        for mac in [macP, macQ] {
            #expect(notes(on: mac) == ["Old/Sub/Mine.md": "mine\n", "Old/Sub/Plan.md": "# Plan\n"])
            #expect(mac.folders() == ["Old", "Old/Sub"])
        }
        expectNoViolations()
    }

    @Test
    func leavingANoteTrashesItsPictureRenamedHere() async throws {
        try await share(["Plan.md": "![](map.png)\n", "map.png": "map"])
        let macP = try world.mac("Mac P")
        try macP.move("map.png", to: "chart.png")
        world.expectedTrash["Mac P"] = ["Plan.md", "chart.png"]

        _ = macP.sync.leaveSharedNote(at: macP.folder().appendingPathComponent("Plan.md"))
        #expect(await world.settle())

        #expect(notes(on: macP).isEmpty)
        #expect(macP.trashed == ["Plan.md", "chart.png"])
        expectNoViolations()
    }

    /// `isTaken`: a note of the person's own has its name since.
    @Test(arguments: [false, true])
    func aNoteRenamedWhileSignedOutGoesToTheTrashOnceAnotherAccountSignsIn(isTaken: Bool) async throws {
        try await share(["Plan.md": "# Plan\n"], permission: .readWrite)
        let macP = try world.mac("Mac P")
        try macP.write("mine\n", "Mine.md")
        try makeFolder("Sub", on: macP)
        #expect(await world.settle())
        let other = world.server.cloud(for: "other")

        await macP.switchAccount(to: other)
        try macP.move("Plan.md", to: "Sub/Theirs.md")
        if isTaken {
            try macP.move("Mine.md", to: "Plan.md")
        }
        world.expectedTrash["Mac P"] = ["Theirs.md"]
        await macP.sync.resolveAccountChange(.merge)
        #expect(await world.settle())

        #expect(notes(on: macP) == [isTaken ? "Plan.md" : "Mine.md": "mine\n"])
        #expect(macP.trashed == ["Theirs.md"])
        #expect(macP.folders() == ["Sub"])
        #expect(!other.files(in: .notes).values.contains("# Plan\n"))
        expectNoViolations()
    }

    @Test
    func aNoteRenamedWhileSignedOutStaysWhileItsEditsAreUnsaved() async throws {
        try await share(["Plan.md": "# Plan\n"], permission: .readWrite)
        let macP = try world.mac("Mac P")
        await macP.switchAccount(to: world.server.cloud(for: "other"))
        try macP.move("Plan.md", to: "Mine.md")
        macP.host.unsaved.insert(macP.folder().appendingPathComponent("Mine.md").standardizedFileURL.path)

        await macP.sync.resolveAccountChange(.merge)

        #expect(notes(on: macP) == ["Mine.md": "# Plan\n"])
        #expect(macP.trashed.isEmpty)
    }

    @Test
    func aNoteRenamedHereGoesToTheTrashOnceItsOwnerStopsSharingIt() async throws {
        let root = try await share(["Plan.md": "# Plan\n"], permission: .readWrite)
        let macP = try world.mac("Mac P")

        try owner.stopSharing(#require(owner.record(root)?.shareName))
        try macP.move("Plan.md", to: "Mine.md")
        world.expectedTrash["Mac P"] = ["Mine.md"]
        await macP.sync.syncNow()
        #expect(await world.settle())

        #expect(notes(on: macP).isEmpty)
        #expect(macP.trashed == ["Mine.md"])
        #expect(macP.sync.issues == ["“Mine.md” is no longer shared with you, so it was moved to the Trash."])
        expectNoViolations()
    }

    @Test
    func aPictureRenamedHereGoesToTheTrashOnceItLeavesItsShare() async throws {
        try await share(["Plan.md": "![](map.png)\n", "map.png": "map"], permission: .readWrite)
        let (macP, macA) = try (world.mac("Mac P"), world.mac("Mac A"))

        owner.setParent(of: try #require(owner.fileID("map.png")), to: nil)
        try macA.write("# Plan\n", "Plan.md")
        await macA.sync()
        try macP.move("map.png", to: "chart.png")
        world.expectedTrash["Mac P"] = ["chart.png"]
        await macP.sync.syncNow()
        #expect(await world.settle())

        #expect(notes(on: macP) == ["Plan.md": "# Plan\n"])
        #expect(macP.trashed == ["chart.png"])
        expectNoViolations()
    }

    @Test
    func aNoteTrashedHereComesBackWithItsOwnersEditAndNoWarning() async throws {
        try await share(["Plan.md": "# Plan\n"], permission: .readWrite)
        let (macP, macA) = try (world.mac("Mac P"), world.mac("Mac A"))

        try macA.write("# Plan\ntheirs\n", "Plan.md")
        await macA.sync()
        try FileManager.default.moveItem(at: macP.folder().appendingPathComponent("Plan.md"), to: aside(on: macP))
        await macP.sync.syncNow()

        #expect(notes(on: macP) == ["Plan.md": "# Plan\ntheirs\n"])
        #expect(macP.sync.issues.isEmpty)
        #expect(await world.settle())
        expectNoViolations()
    }

    @Test
    func aTrashedNotePutBackUnderAnotherNameIsItselfAgain() async throws {
        let root = try await share(["Plan.md": "# Plan\n"], permission: .readWrite)
        let (macP, macA) = try (world.mac("Mac P"), world.mac("Mac A"))
        try FileManager.default.moveItem(at: macP.folder().appendingPathComponent("Plan.md"), to: aside(on: macP))
        await macP.sync.reconcile(.notes)

        try macA.write("# Plan\ntheirs\n", "Plan.md")
        await macA.sync()
        try FileManager.default.moveItem(at: aside(on: macP), to: macP.folder().appendingPathComponent("Mine.md"))
        await macP.sync.syncNow()
        #expect(await world.settle())

        #expect(notes(on: macP) == ["Mine.md": "# Plan\ntheirs\n"])
        #expect(owner.fileID("Mine.md") == root)
        expectNoViolations()
    }
}
