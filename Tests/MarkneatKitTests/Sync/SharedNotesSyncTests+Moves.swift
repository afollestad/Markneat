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
        #expect(moved?.landed.standardizedFileURL == macP.folder(work.id).appendingPathComponent("Archive/Plan.md").standardizedFileURL)
        let files = Dictionary(
            uniqueKeysWithValues: (moved?.files ?? [:]).map { ($0.key.standardizedFileURL.path, $0.value.standardizedFileURL.path) }
        )
        #expect(files[macP.folder().appendingPathComponent("img/map.png").standardizedFileURL.path]
            == macP.folder(work.id).appendingPathComponent("Archive/img/map.png").standardizedFileURL.path)
        let heard = ["Plan.md > \(work.id.rawValue):Archive/Plan.md", "img/map.png > \(work.id.rawValue):Archive/img/map.png"]
        #expect(macP.host.moved.sorted() == heard)
        // The folder it left stays till links elsewhere followed it, left out of a sync meanwhile.
        await macP.sync()
        #expect(macP.folders() == ["img"])
        #expect(!macP.cloud.folders(in: .notes).contains("img"))
        moved.map(macP.sync.removeFoldersEmptied)
        #expect(await world.settle())

        for mac in [macP, macQ] {
            #expect(mac.host.moved.sorted() == heard, "\(mac.name)")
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

    /// `Trip` holds only the shared note, so no private sync carries the rename to Mac Q.
    @Test
    func aFolderHoldingASharedNoteRenamedInFinderTakesItsPlacementAlong() async throws {
        try await share(["Plan.md": "![Map](map.png)\n", "map.png": "map"])
        let macP = try world.mac("Mac P")
        let macQ = await world.addMac("Mac Q", account: "participant")
        #expect(await world.settle())
        let moved = macP.sync.moveSharedNote(at: macP.folder().appendingPathComponent("Plan.md"), into: macP.folder().appendingPathComponent("Trip"))
        moved.map(macP.sync.removeFoldersEmptied)
        #expect(await world.settle())
        #expect(macQ.claimedPaths() == ["Trip/Plan.md", "Trip/map.png"])

        try FileManager.default.moveItem(at: macP.folder().appendingPathComponent("Trip"), to: macP.folder().appendingPathComponent("Journey"))
        #expect(await world.settle())

        #expect(macQ.claimedPaths() == ["Journey/Plan.md", "Journey/map.png"])
        for mac in [macP, macQ] {
            #expect(mac.folders() == ["Journey"], "\(mac.name)")
        }
        #expect(macP.cloud.folders(in: .notes).isEmpty)
        expectNoViolations()
    }

    @Test
    func aSharedNotesPlacementFollowsFinderOnceAllItsFilesMovedButNotACaseOnlyRename() async throws {
        let root = try await share(["Plan.md": "![Map](map.png)\n", "map.png": "map"])
        let sharedRoot = SyncRecordID(zone: .shared(owner: owner.ownerName, workspace: .notes), name: root.name)
        let macP = try world.mac("Mac P")
        let macQ = await world.addMac("Mac Q", account: "participant")
        #expect(await world.settle())
        let moved = macP.sync.moveSharedNote(at: macP.folder().appendingPathComponent("Plan.md"), into: macP.folder().appendingPathComponent("Trip"))
        moved.map(macP.sync.removeFoldersEmptied)
        #expect(await world.settle())

        try macP.move("Trip", to: "trip")
        #expect(await world.settle())
        try macP.move("trip/Plan.md", to: "Plan.md")
        #expect(await world.settle())
        #expect(macP.sync.placement(of: sharedRoot)?.folder == "Trip")
        #expect(macQ.claimedPaths() == ["Trip/Plan.md", "Trip/map.png"])

        try macP.move("trip/map.png", to: "map.png")
        #expect(await world.settle())
        #expect(macP.sync.placement(of: sharedRoot)?.folder == "")
        #expect(macQ.claimedPaths() == ["Plan.md", "map.png"])
        expectNoViolations()
    }

    /// `Archive` holds the person's own note too, so its move reaches Mac Q apart from the placement.
    @Test
    func aFolderHoldingASharedNoteAndThePersonsOwnMovedHereLeavesNothingInTheTrashOnTheirOtherMacs() async throws {
        try await share(["Plan.md": "![Map](map.png)\n", "map.png": "map"])
        let macP = try world.mac("Mac P")
        _ = try macP.write("mine", "Archive/Mine.md")
        try FileManager.default.createDirectory(at: macP.folder().appendingPathComponent("Box"), withIntermediateDirectories: true)
        let macQ = await world.addMac("Mac Q", account: "participant")
        #expect(await world.settle())
        let archive = macP.folder().appendingPathComponent("Archive")
        let moved = macP.sync.moveSharedNote(at: macP.folder().appendingPathComponent("Plan.md"), into: archive)
        moved.map(macP.sync.removeFoldersEmptied)
        #expect(await world.settle())

        try macP.move("Archive", to: "Box/Archive")
        macP.sync.itemMoved(from: archive, to: macP.folder().appendingPathComponent("Box/Archive"))
        #expect(await world.settle())

        #expect(macQ.claimedPaths() == ["Box/Archive/Plan.md", "Box/Archive/map.png"])
        #expect(macQ.read("Box/Archive/Mine.md") == "mine")
        expectNoViolations()
    }

    @Test
    func aSharedNoteMovedOutOfTheFolderMadeForItLeavesNoFolderBehind() async throws {
        try await share(["Plan.md": "![Map](map.png)\n", "map.png": "map"])
        let macP = try world.mac("Mac P")
        _ = try macP.write("mine", "Archive/map.png")
        #expect(await world.settle())

        let archive = macP.folder().appendingPathComponent("Archive")
        let into = macP.sync.moveSharedNote(at: macP.folder().appendingPathComponent("Plan.md"), into: archive)
        #expect(into?.landed.lastPathComponent == "Plan.md" && macP.folders().contains("Archive/Plan"))
        into.map(macP.sync.removeFoldersEmptied)
        let out = macP.sync.moveSharedNote(at: macP.folder().appendingPathComponent("Archive/Plan/Plan.md"), into: macP.folder())
        out.map(macP.sync.removeFoldersEmptied)
        #expect(await world.settle())

        #expect(macP.folders() == ["Archive"])
        #expect(macP.cloud.folders(in: .notes) == ["Archive"])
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

        #expect(moved?.landed.standardizedFileURL == macP.folder().appendingPathComponent("Archive/Plan/Plan.md").standardizedFileURL)
        #expect(macP.claimedPaths() == ["Archive/Plan/Plan.md", "Archive/Plan/map.png"])
        #expect(macP.read("Archive/map.png") == "mine\n")
        let sharedRoot = SyncRecordID(zone: .shared(owner: owner.ownerName, workspace: .notes), name: try #require(owner.fileID("Plan.md")).name)
        #expect(macP.sync.placement(of: sharedRoot) == SharePlacement(workspace: .notes, folder: "Archive/Plan"))

        // Into the folder it shows under again: it stays in the one made for it.
        let again = macP.sync.moveSharedNote(
            at: macP.folder().appendingPathComponent("Archive/Plan/Plan.md"), into: macP.folder().appendingPathComponent("Archive")
        )
        #expect(await world.settle())
        #expect(again?.landed.standardizedFileURL == moved?.landed.standardizedFileURL)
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

        #expect(moved?.landed.standardizedFileURL == macP.folder().appendingPathComponent("Plan/Plan.md").standardizedFileURL)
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
        let share = try #require(await macA.share(root))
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

    /// Mac Q applies the folder's move before the placement of the note's later move to `Inbox`.
    @Test
    func aFolderMoveAMacFollowsLateKeepsTheMoveMadeAfterIt() async throws {
        let root = try await share(["Plan.md": "![Map](map.png)\n", "map.png": "map"])
        let sharedRoot = SyncRecordID(zone: .shared(owner: owner.ownerName, workspace: .notes), name: root.name)
        let macP = try world.mac("Mac P")
        _ = try macP.write("mine", "Archive/Mine.md")
        _ = try macP.write("other", "Inbox/Other.md")
        try FileManager.default.createDirectory(at: macP.folder().appendingPathComponent("Box"), withIntermediateDirectories: true)
        let macQ = await world.addMac("Mac Q", account: "participant")
        #expect(await world.settle())
        let archive = macP.folder().appendingPathComponent("Archive")
        let moved = macP.sync.moveSharedNote(at: macP.folder().appendingPathComponent("Plan.md"), into: archive)
        moved.map(macP.sync.removeFoldersEmptied)
        #expect(await world.settle())
        #expect(macQ.claimedPaths() == ["Archive/Plan.md", "Archive/map.png"])

        let mark = macQ.cloud.sequence
        try macP.move("Archive", to: "Box/Archive")
        macP.sync.itemMoved(from: archive, to: macP.folder().appendingPathComponent("Box/Archive"))
        await macP.sync()
        let out = macP.sync.moveSharedNote(
            at: macP.folder().appendingPathComponent("Box/Archive/Plan.md"), into: macP.folder().appendingPathComponent("Inbox")
        )
        out.map(macP.sync.removeFoldersEmptied)
        await macP.sync()
        macQ.cloud.tick(120)

        let ids = Set(macQ.cloud.recordLog.filter { $0.sequence > mark }.map(\.id))
        let grouped = Dictionary(grouping: ids, by: \.zone)
        for zone in grouped.keys.sorted(by: { ($0 == .library ? 1 : 0) < ($1 == .library ? 1 : 0) }) {
            let sorted = (grouped[zone] ?? []).sorted()
            macQ.sync.transport(didFetch: SyncFetchedZone(
                zone: zone,
                changed: sorted.compactMap { macQ.cloud.record($0)?.seen(by: macQ.cloud.ownerName).staged(in: macQ.transport.staging) },
                deleted: sorted.filter { macQ.cloud.record($0) == nil },
                shares: [:],
                isWhole: false
            ))
            for _ in 0..<10 {
                await Task.yield()
            }
        }
        macQ.sync.transportDidFinishFetching(wasWhole: false)
        #expect(await world.settle())
        #expect(macP.sync.placement(of: sharedRoot)?.folder == "Inbox")
        #expect(macP.claimedPaths() == ["Inbox/Plan.md", "Inbox/map.png"])
        #expect(macQ.claimedPaths() == ["Inbox/Plan.md", "Inbox/map.png"])
        expectNoViolations()
    }

    /// Mac R's shared fetch fails, so it doesn't hold the note as the person moves its folder there.
    @Test(arguments: [true, false])
    func aFolderMovedOnAMacNotHoldingTheSharedNoteYetTakesItsPlacementAlong(inSidebar: Bool) async throws {
        let root = try await share(["Plan.md": "![Map](map.png)\n", "map.png": "map"])
        let sharedRoot = SyncRecordID(zone: .shared(owner: owner.ownerName, workspace: .notes), name: root.name)
        let macP = try world.mac("Mac P")
        _ = try macP.write("mine", "Archive/Mine.md")
        try FileManager.default.createDirectory(at: macP.folder().appendingPathComponent("Box"), withIntermediateDirectories: true)
        #expect(await world.settle())
        let archive = macP.folder().appendingPathComponent("Archive")
        let moved = macP.sync.moveSharedNote(at: macP.folder().appendingPathComponent("Plan.md"), into: archive)
        moved.map(macP.sync.removeFoldersEmptied)
        #expect(await world.settle())
        let macR = await world.addMac("Mac R", account: "participant") { $0.sharedTransport?.failsFetch = true }
        await macR.sync()
        #expect(macR.read("Archive/Mine.md") == "mine" && macR.claimedPaths().isEmpty)

        try macR.move("Archive", to: "Box/Archive")
        if inSidebar {
            let folder = macR.folder()
            macR.sync.itemMoved(from: folder.appendingPathComponent("Archive"), to: folder.appendingPathComponent("Box/Archive"))
        }
        await macR.sync()
        macR.sharedTransport?.failsFetch = false
        #expect(await world.settle())

        #expect(macP.sync.placement(of: sharedRoot)?.folder == "Box/Archive")
        for mac in [macP, macR] {
            #expect(mac.claimedPaths() == ["Box/Archive/Plan.md", "Box/Archive/map.png"], "\(mac.name)")
            #expect(mac.folders() == ["Box", "Box/Archive"], "\(mac.name)")
        }
        expectNoViolations()
    }

    /// Both moves meet in one compare on Mac R, which doesn't hold the note.
    @Test
    func aFolderAndOneInsideItRenamedTogetherTakeThePlacementToTheInnerOnesNewPlace() async throws {
        let root = try await share(["Plan.md": "# Plan\n"])
        let sharedRoot = SyncRecordID(zone: .shared(owner: owner.ownerName, workspace: .notes), name: root.name)
        let macP = try world.mac("Mac P")
        _ = try macP.write("mine", "Archive/Mine.md")
        _ = try macP.write("other", "Archive/Trip/Other.md")
        #expect(await world.settle())
        let trip = macP.folder().appendingPathComponent("Archive/Trip")
        macP.sync.moveSharedNote(at: macP.folder().appendingPathComponent("Plan.md"), into: trip).map(macP.sync.removeFoldersEmptied)
        #expect(await world.settle())
        let macR = await world.addMac("Mac R", account: "participant") { $0.sharedTransport?.failsFetch = true }
        await macR.sync()

        try macR.move("Archive", to: "Old")
        try macR.move("Old/Trip", to: "Old/Japan")
        await macR.sync()
        macR.sharedTransport?.failsFetch = false
        #expect(await world.settle())

        #expect(macP.sync.placement(of: sharedRoot)?.folder == "Old/Japan")
        for mac in [macP, macR] {
            #expect(mac.claimedPaths() == ["Old/Japan/Plan.md"], "\(mac.name)")
            #expect(mac.folders() == ["Old", "Old/Japan"], "\(mac.name)")
        }
        expectNoViolations()
    }
}
