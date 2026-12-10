import Foundation
import Testing

@testable import MarkneatKit

/// Where notes other people share sit in this account's workspaces (`WorkspaceSync+Placements.swift`).
extension WorkspaceSyncTests {
    static let sharedRoot = SyncRecordID(zone: .shared(owner: "_owner", workspace: .notes), name: "file-plan")

    @Test
    func aPlacementReachesTheAccountsOtherMacsAsItChangesAndGoes() async {
        let root = Self.sharedRoot
        macA.sync.setPlacement(SharePlacement(workspace: .notes, folder: ""), of: root)
        await syncBoth()
        #expect(macB.sync.placement(of: root) == SharePlacement(workspace: .notes, folder: ""))

        macB.sync.setPlacement(SharePlacement(workspace: .notes, folder: "Plan"), of: root)
        await macB.sync()
        await macA.sync()
        #expect(macA.sync.placement(of: root) == SharePlacement(workspace: .notes, folder: "Plan"))
        #expect(macA.sync.placements == [root: SharePlacement(workspace: .notes, folder: "Plan")])

        macA.sync.setPlacement(nil, of: root)
        await syncBoth()
        #expect(macB.sync.placement(of: root) == nil)
        #expect(cloud.record(.placement(of: root)) == nil)
    }

    @Test
    func theFirstMacToSendAPlacementKeepsIt() async {
        let root = Self.sharedRoot
        macA.sync.setPlacement(SharePlacement(workspace: .notes, folder: ""), of: root)
        cloud.tick()
        macB.sync.setPlacement(SharePlacement(workspace: .notes, folder: "Elsewhere"), of: root)
        await macA.sync()
        await macB.sync()
        await macA.sync()

        #expect(macA.sync.placement(of: root) == SharePlacement(workspace: .notes, folder: ""))
        #expect(macB.sync.placement(of: root) == SharePlacement(workspace: .notes, folder: ""))
    }

    @Test
    func theLaterMoveOfAnAgreedPlacementWins() async {
        let root = Self.sharedRoot
        macA.sync.setPlacement(SharePlacement(workspace: .notes, folder: ""), of: root)
        await syncBoth()
        macB.sync.setPlacement(SharePlacement(workspace: .notes, folder: "Earlier"), of: root)
        cloud.tick()
        macA.sync.setPlacement(SharePlacement(workspace: .notes, folder: "Later"), of: root)
        await macB.sync()
        await syncBoth()

        #expect(macA.sync.placement(of: root) == SharePlacement(workspace: .notes, folder: "Later"))
        #expect(macB.sync.placement(of: root) == SharePlacement(workspace: .notes, folder: "Later"))
    }

    @Test
    func theEarlierMoverTakesALaterMoveItFetchesFirst() async {
        let root = Self.sharedRoot
        macA.sync.setPlacement(SharePlacement(workspace: .notes, folder: ""), of: root)
        await syncBoth()
        macB.sync.setPlacement(SharePlacement(workspace: .notes, folder: "Earlier"), of: root)
        cloud.tick()
        macA.sync.setPlacement(SharePlacement(workspace: .notes, folder: "Later"), of: root)
        await syncBoth()
        await macB.sync()

        #expect(macA.sync.placement(of: root) == SharePlacement(workspace: .notes, folder: "Later"))
        #expect(macB.sync.placement(of: root) == SharePlacement(workspace: .notes, folder: "Later"))
    }

    @Test
    func aLeaveQueuedHereGivesWayToALaterMove() async {
        let root = Self.sharedRoot
        macA.sync.setPlacement(SharePlacement(workspace: .notes, folder: ""), of: root)
        await syncBoth()
        macA.sync.setPlacement(nil, of: root)
        cloud.tick()
        macB.sync.setPlacement(SharePlacement(workspace: .notes, folder: "Later"), of: root)
        await macB.sync()
        await syncBoth()

        #expect(cloud.record(.placement(of: root)) != nil)
        #expect(macA.sync.placement(of: root) == SharePlacement(workspace: .notes, folder: "Later"))
        #expect(macB.sync.placement(of: root) == SharePlacement(workspace: .notes, folder: "Later"))
    }

    @Test
    func aLeaveRetriedBeforeAFetchWaitsForALaterMoveToArrive() async {
        let root = Self.sharedRoot
        macA.sync.setPlacement(SharePlacement(workspace: .notes, folder: ""), of: root)
        await syncBoth()
        macA.sync.setPlacement(nil, of: root)
        cloud.tick()
        macB.sync.setPlacement(SharePlacement(workspace: .notes, folder: "Later"), of: root)
        await macB.sync()
        // As the engine retries what it holds once the network is back, before fetching.
        await macA.transport.sendChanges()
        await syncBoth()

        #expect(cloud.record(.placement(of: root)) != nil)
        #expect(macA.sync.placement(of: root) == SharePlacement(workspace: .notes, folder: "Later"))
    }

    @Test
    func aPlacementOwedGoesAfterARelaunch() async {
        let root = Self.sharedRoot
        macA.sync.setPlacement(SharePlacement(workspace: .notes, folder: "Plan"), of: root)
        await macA.restart()
        await syncBoth()

        #expect(macB.sync.placement(of: root) == SharePlacement(workspace: .notes, folder: "Plan"))
    }

    @Test
    func aWholeFetchWithoutAnAgreedPlacementDropsIt() async {
        let root = Self.sharedRoot
        macA.sync.setPlacement(SharePlacement(workspace: .notes, folder: ""), of: root)
        await syncBoth()
        _ = cloud.delete(.placement(of: root))
        macB.sync.requestRefetch()
        await macB.sync()

        #expect(macB.sync.placement(of: root) == nil)
    }

    @Test
    func aPlacementNamingAnotherNoteOrAFolderOutsideIsLeftAlone() async {
        let root = Self.sharedRoot
        let other = SyncRecordID(zone: root.zone, name: "file-other")
        macB.sync.setPlacement(SharePlacement(workspace: .notes, folder: "Plan"), of: root)
        await macB.sync()
        let placement = { (folder: String) in
            SyncPayloads.Placement(owner: "_owner", zone: root.zone.name, root: root.name, workspace: "notes", folder: folder)
        }
        for (id, payload) in [(SyncRecordID.placement(of: other), placement("")), (.placement(of: root), placement("../Out"))] {
            cloud.plant(SyncRecord(id: id, type: .placement, payload: SyncPayloads.encode(payload), schemaVersion: 3))
        }
        await macB.sync()

        #expect(macB.sync.placements == [root: SharePlacement(workspace: .notes, folder: "Plan")])
    }
}
