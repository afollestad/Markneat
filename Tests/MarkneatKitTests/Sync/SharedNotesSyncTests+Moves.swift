import Foundation
import Testing

@testable import MarkneatKit

/// Shared notes moving between folders and workspaces, by the person or by where another of the account's Macs put them.
extension SharedNotesSyncTests {
    @Test
    func aSharedNoteMovedOnOneMacMovesOnTheAccountsOthers() async throws {
        try await share(["Trip/Plan.md": "![Map](img/map.png)\n", "Trip/img/map.png": "map"], note: "Trip/Plan.md")
        let macP = try world.mac("Mac P")
        let work = try macP.registry.create(named: "Work")
        try FileManager.default.createDirectory(at: macP.folder(work.id).appendingPathComponent("Archive"), withIntermediateDirectories: true)
        let macQ = await world.addMac("Mac Q", account: "participant")
        #expect(await world.settle())
        #expect(macQ.claimedPaths() == ["Plan.md", "img/map.png"])

        let moved = macP.sync.moveSharedNote(
            at: macP.folder().appendingPathComponent("Plan.md"), into: macP.folder(work.id).appendingPathComponent("Archive")
        )
        #expect(moved?.standardizedFileURL == macP.folder(work.id).appendingPathComponent("Archive/Plan.md").standardizedFileURL)
        #expect(await world.settle())

        for mac in [macP, macQ] {
            #expect(mac.claimedPaths(in: work.id) == ["Archive/Plan.md", "Archive/img/map.png"], "\(mac.name)")
            #expect(mac.claimedPaths().isEmpty, "\(mac.name)")
            #expect(mac.read("Archive/Plan.md", in: work.id) == "![Map](img/map.png)\n", "Its links stay as they are")
            #expect(mac.read("Archive/img/map.png", in: work.id) == "map")
            #expect(mac.files().keys.sorted() == ["Welcome.md"], "\(mac.name)")
            #expect(mac.folders().isEmpty, "\(mac.name)")
        }
        #expect(owner.files(in: .notes).keys.sorted() == ["Trip/Plan.md", "Trip/img/map.png", "Welcome.md"])
        expectNoViolations()
    }

    @Test
    func aSharedNoteMovedToAnotherFolderOnOneMacMovesThereOnTheAccountsOthers() async throws {
        try await share(["Plan.md": "![Map](map.png)\n", "map.png": "map"])
        let macP = try world.mac("Mac P")
        try FileManager.default.createDirectory(at: macP.folder().appendingPathComponent("Archive"), withIntermediateDirectories: true)
        let macQ = await world.addMac("Mac Q", account: "participant")
        #expect(await world.settle())

        _ = macP.sync.moveSharedNote(at: macP.folder().appendingPathComponent("Plan.md"), into: macP.folder().appendingPathComponent("Archive"))
        #expect(await world.settle())

        #expect(macQ.claimedPaths() == ["Archive/Plan.md", "Archive/map.png"])
        #expect(macQ.read("Archive/Plan.md") == "![Map](map.png)\n")
        expectNoViolations()
    }

    @Test
    func aSharedNoteMovedIntoANewWorkspaceFollowsOnceItArrives() async throws {
        try await share(["Plan.md": "![Map](map.png)\n", "map.png": "map"])
        let macP = try world.mac("Mac P")
        let macQ = await world.addMac("Mac Q", account: "participant")
        #expect(await world.settle())

        let work = try macP.registry.create(named: "Work")
        _ = macP.sync.moveSharedNote(at: macP.folder().appendingPathComponent("Plan.md"), into: macP.folder(work.id))
        #expect(await world.settle())

        #expect(macQ.claimedPaths(in: work.id) == ["Plan.md", "map.png"])
        #expect(macQ.claimedPaths().isEmpty)
        expectNoViolations()
    }

    @Test
    func aSharedNoteMovedOntoTheNamesOfFilesThereGoesInAFolderNamedAfterIt() async throws {
        try await share(["Plan.md": "![Map](map.png)\n", "map.png": "map"])
        let macP = try world.mac("Mac P")
        try macP.write("mine\n", "Archive/map.png")
        #expect(await world.settle())

        let moved = macP.sync.moveSharedNote(
            at: macP.folder().appendingPathComponent("Plan.md"), into: macP.folder().appendingPathComponent("Archive")
        )
        #expect(await world.settle())

        #expect(moved?.standardizedFileURL == macP.folder().appendingPathComponent("Archive/Plan/Plan.md").standardizedFileURL)
        #expect(macP.claimedPaths() == ["Archive/Plan/Plan.md", "Archive/Plan/map.png"])
        #expect(macP.read("Archive/map.png") == "mine\n")
        let sharedRoot = SyncRecordID(zone: .shared(owner: owner.ownerName, workspace: .notes), name: try #require(owner.fileID("Plan.md")).name)
        #expect(macP.sync.placement(of: sharedRoot) == SharePlacement(workspace: .notes, folder: "Archive/Plan"))

        // Into the folder it shows under again: it stays in the one made for it.
        let again = macP.sync.moveSharedNote(
            at: macP.folder().appendingPathComponent("Archive/Plan/Plan.md"), into: macP.folder().appendingPathComponent("Archive")
        )
        #expect(await world.settle())
        #expect(again?.standardizedFileURL == moved?.standardizedFileURL)
        #expect(macP.claimedPaths() == ["Archive/Plan/Plan.md", "Archive/Plan/map.png"])
        expectNoViolations()
    }

    @Test
    func aSharedNoteMovedOutOfAFolderOntoTheNamesOfFilesThereGoesInAFolderNamedAfterIt() async throws {
        try await share(["Plan.md": "![Map](map.png)\n", "map.png": "map"])
        let macP = try world.mac("Mac P")
        try FileManager.default.createDirectory(at: macP.folder().appendingPathComponent("Archive"), withIntermediateDirectories: true)
        _ = macP.sync.moveSharedNote(at: macP.folder().appendingPathComponent("Plan.md"), into: macP.folder().appendingPathComponent("Archive"))
        try macP.write("mine\n", "map.png")
        #expect(await world.settle())

        let moved = macP.sync.moveSharedNote(at: macP.folder().appendingPathComponent("Archive/Plan.md"), into: macP.folder())
        #expect(await world.settle())

        #expect(moved?.standardizedFileURL == macP.folder().appendingPathComponent("Plan/Plan.md").standardizedFileURL)
        #expect(macP.claimedPaths() == ["Plan/Plan.md", "Plan/map.png"])
        #expect(macP.read("map.png") == "mine\n")
        expectNoViolations()
    }

    @Test
    func aSharedNoteStaysWhereItIsMovedIntoAWorkspaceThatDoesntSync() async throws {
        try await share(["Plan.md": "![Map](map.png)\n", "map.png": "map"])
        let macP = try world.mac("Mac P")
        let work = try macP.registry.create(named: "Work")
        #expect(await world.settle())
        macP.sync.store?.update { $0.detached.insert(work.id) }

        let moved = macP.sync.moveSharedNote(at: macP.folder().appendingPathComponent("Plan.md"), into: macP.folder(work.id))

        #expect(moved == nil)
        #expect(macP.claimedPaths() == ["Plan.md", "map.png"])
        #expect(macP.files(in: work.id).isEmpty)
    }

    @Test
    func ofTwoMacsPlacingANoteAtOnceTheFirstToSendKeepsIt() async throws {
        let macP = await world.addMac("Mac P", account: "participant")
        let work = try macP.registry.create(named: "Work")
        let macQ = await world.addMac("Mac Q", account: "participant")
        let macA = await world.addMac("Mac A", account: "owner")
        try macA.write("![Map](map.png)\n", "Plan.md")
        try macA.write("map", "map.png")
        #expect(await world.settle())
        let root = try #require(owner.fileID("Plan.md"))
        let share = try #require(owner.share(root))
        owner.invite("participant", to: share, permission: .readOnly)
        macP.accept(root, of: owner, into: work.id)
        owner.accept(share, by: "participant")
        // Its media join the share.
        await macA.sync()
        await macA.sync()

        // Mac P puts it in Work, but its placement doesn't reach iCloud before Mac Q puts it in Notes.
        macP.transport.failsSends = true
        await macP.sync()
        #expect(macP.claimedPaths(in: work.id) == ["Plan.md", "map.png"])
        await macQ.sync()
        // Its next save goes before a fetch brings Mac Q's.
        macP.transport.failsSends = false
        macP.transport.failsFetch = true
        await macP.sync()
        #expect(macP.claimedPaths() == ["Plan.md", "map.png"], "Mac Q's placement came back as the save's conflict")
        macP.transport.failsFetch = false
        #expect(await world.settle())

        for mac in [macP, macQ] {
            #expect(mac.claimedPaths() == ["Plan.md", "map.png"], "\(mac.name)")
            #expect(mac.read("Plan.md") == "![Map](map.png)\n", "\(mac.name)")
        }
        #expect(macP.claimedPaths(in: work.id).isEmpty)
        #expect(macP.files(in: work.id).isEmpty)
        expectNoViolations()
    }

    @Test
    func aMacFollowingAnotherBesideItsOwnFilesKeepsTheNoteInAFolderNamedAfterIt() async throws {
        try await share(["Plan.md": "![Map](map.png)\n", "map.png": "map"])
        let macP = try world.mac("Mac P")
        let work = try macP.registry.create(named: "Work")
        let macQ = await world.addMac("Mac Q", account: "participant")
        #expect(await world.settle())
        // Mac Q's own file, there before Work syncs it.
        macQ.transport.failsFetch = true
        _ = macP.sync.moveSharedNote(at: macP.folder().appendingPathComponent("Plan.md"), into: macP.folder(work.id))
        #expect(await world.settle())
        try macQ.write("theirs", "map.png", in: work.id)
        macQ.transport.failsFetch = false
        #expect(await world.settle())

        #expect(macP.claimedPaths(in: work.id) == ["Plan.md", "map.png"])
        #expect(macQ.claimedPaths(in: work.id) == ["Plan/Plan.md", "Plan/map.png"])
        #expect(macQ.read("Plan/map.png", in: work.id) == "map")
        expectNoViolations()
    }

    @Test
    func aMacPlacingANoteBesideItsOwnFilesKeepsItInAFolderNamedAfterIt() async throws {
        try await share(["Plan.md": "![Map](map.png)\n", "map.png": "map"])
        let macQ = await world.addMac("Mac Q", account: "participant") { mac in
            mac.transport.failsFetch = true
        }
        try macQ.write("theirs", "map.png")
        await macQ.sync()
        macQ.transport.failsFetch = false
        #expect(await world.settle())

        #expect(macQ.claimedPaths() == ["Plan/Plan.md", "Plan/map.png"])
        #expect(macQ.read("Plan/map.png") == "map")
        #expect(try world.mac("Mac P").claimedPaths() == ["Plan.md", "map.png"])
        expectNoViolations()
    }
}
