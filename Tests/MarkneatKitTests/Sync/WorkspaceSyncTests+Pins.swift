import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// Pinned notes on each of the account's Macs (`WorkspaceSync+Pins.swift`).
extension WorkspaceSyncTests {
    /// Pins or unpins `path` on `mac`, as the app does.
    func setPinned(_ isPinned: Bool, _ path: String, on mac: SyncTestMac, in workspace: WorkspaceID = .notes) {
        var pins = mac.host.pins[workspace] ?? []
        if isPinned {
            pins.insert(path)
        } else {
            pins.remove(path)
        }
        mac.host.pins[workspace] = pins
        mac.sync.setPinnedPaths(pins, in: workspace)
    }

    func pinRecords() -> [SyncRecordID] {
        cloud.records.keys.filter(\.isPin)
    }

    @Test
    func aPinReachesTheAccountsOtherMacsAndAnUnpinTakesItAway() async throws {
        try macA.write("# Trip\n", "Plans/Trip.md")
        await syncBoth()
        setPinned(true, "Plans/Trip.md", on: macA)
        await syncBoth()
        #expect(macB.host.pins[.notes] == ["Plans/Trip.md"])
        #expect(pinRecords().count == 1)

        setPinned(false, "Plans/Trip.md", on: macB)
        await macB.sync()
        await macA.sync()
        #expect(macA.host.pins[.notes] == [])
        #expect(pinRecords().isEmpty)
    }

    @Test
    func aNotePinnedBeforeItsFirstUploadArrivesPinned() async throws {
        try macA.write("# Trip\n", "Trip.md")
        setPinned(true, "Trip.md", on: macA)
        await syncBoth()

        #expect(macB.read("Trip.md") == "# Trip\n")
        #expect(macB.host.pins[.notes] == ["Trip.md"])
    }

    @Test
    func aPinnedNoteMovedOutsideMarkneatStaysPinnedOnEveryMac() async throws {
        try macA.write("# Trip\n", "Plans/Trip.md")
        await syncBoth()
        setPinned(true, "Plans/Trip.md", on: macA)
        await syncBoth()
        try macA.move("Plans", to: "Travel")
        try macA.move("Travel/Trip.md", to: "Travel/Kyoto.md")
        await syncBoth()

        #expect(macA.host.pins[.notes] == ["Travel/Kyoto.md"])
        #expect(macB.host.pins[.notes] == ["Travel/Kyoto.md"])
        #expect(pinRecords().count == 1)
    }

    /// The app moves its own pin first, then tells sync (`ICloudSyncModel.itemMoved`): the pin carries over, and no
    /// unpin goes out between; one whose note has no record yet too.
    @Test(arguments: [true, false])
    func aPinnedNoteMarkneatRenamesStaysPinnedOnEveryMac(uploadedFirst: Bool) async throws {
        try macA.write("# Trip\n", "Trip.md")
        if uploadedFirst {
            await syncBoth()
        }
        setPinned(true, "Trip.md", on: macA)
        if uploadedFirst {
            await syncBoth()
        }
        let pin = pinRecords().first
        let tag = pin.flatMap { cloud.record($0)?.changeTag }

        let folder = macA.folder()
        let renamed = try FileOperations(trash: macA.profile.trash).rename(folder.appendingPathComponent("Trip.md"), to: "Kyoto")
        macA.host.pins[.notes] = ["Kyoto.md"]
        macA.sync.sharedItemMoved(from: "Trip.md", to: "Kyoto.md", in: .notes)
        macA.sync.itemMoved(from: folder.appendingPathComponent("Trip.md"), to: renamed)
        await syncBoth()

        #expect(macA.host.pins[.notes] == ["Kyoto.md"])
        #expect(macB.host.pins[.notes] == ["Kyoto.md"])
        #expect(pinRecords().count == 1)
        if let pin {
            #expect(cloud.record(pin)?.changeTag == tag)
        }
    }

    @Test
    func aPinnedNoteDeletedOutsideMarkneatIsUnpinnedEverywhere() async throws {
        try macA.write("# Trip\n", "Trip.md")
        try macA.write("# Kept\n", "Kept.md")
        await syncBoth()
        setPinned(true, "Trip.md", on: macA)
        setPinned(true, "Kept.md", on: macA)
        await syncBoth()
        try FileManager.default.removeItem(at: macA.folder().appendingPathComponent("Trip.md"))
        await syncBoth()

        #expect(macA.host.pins[.notes] == ["Kept.md"])
        #expect(macB.host.pins[.notes] == ["Kept.md"])
        #expect(pinRecords().count == 1)
    }

    @Test(arguments: [false, true])
    func theLaterOfAPinAndAnUnpinWins(unpinnedLater: Bool) async throws {
        try macA.write("# Trip\n", "Trip.md")
        await syncBoth()
        setPinned(true, "Trip.md", on: macA)
        await syncBoth()
        if !unpinnedLater {
            setPinned(false, "Trip.md", on: macB)
            cloud.tick()
        }
        // Unpinned and pinned again, so the pin is saved anew.
        setPinned(false, "Trip.md", on: macA)
        await macA.sync()
        cloud.tick()
        setPinned(true, "Trip.md", on: macA)
        await macA.sync()
        if unpinnedLater {
            cloud.tick()
            setPinned(false, "Trip.md", on: macB)
        }
        await macB.sync()
        await macA.sync()

        let expected: Set<String> = unpinnedLater ? [] : ["Trip.md"]
        #expect(macA.host.pins[.notes] == expected)
        #expect(macB.host.pins[.notes] == expected)
    }

    @Test
    func aPinMadeWhileSyncWasOffGoesOnceItsBack() async throws {
        try macA.write("# Trip\n", "Trip.md")
        await syncBoth()
        macA.sync.stop()
        macA.host.pins[.notes] = ["Trip.md"]
        await macA.restart()
        await syncBoth()

        #expect(macB.host.pins[.notes] == ["Trip.md"])
    }

    @Test
    func aWholeFetchWithoutAnAgreedPinDropsIt() async throws {
        try macA.write("# Trip\n", "Trip.md")
        await syncBoth()
        setPinned(true, "Trip.md", on: macA)
        await syncBoth()
        _ = cloud.delete(try #require(pinRecords().first))
        macB.sync.requestRefetch()
        await macB.sync()

        #expect(macB.host.pins[.notes] == [])
    }

    @Test
    func deletingAWorkspaceUnpinsItsNotes() async throws {
        let workspace = try macA.registry.create(named: "Travel")
        try macA.write("# Trip\n", "Trip.md", in: workspace.id)
        await syncBoth()
        setPinned(true, "Trip.md", on: macA, in: workspace.id)
        await syncBoth()
        #expect(pinRecords().count == 1)

        try macA.registry.delete(workspace.id)
        await macA.sync()

        #expect(pinRecords().isEmpty)
    }

    @Test(arguments: [false, true])
    func aWorkspaceMergingWithItsZoneKeepsItsPins(folderMadeAgain: Bool) async throws {
        try macA.write("# Trip\n", "Trip.md")
        await syncBoth()
        setPinned(true, "Trip.md", on: macA)
        await syncBoth()
        let pin = try #require(pinRecords().first)
        if folderMadeAgain {
            macB.sync.stop()
            try FileManager.default.removeItem(at: macB.folder())
            await macB.restart()
        } else {
            macB.sync.forgetToMerge(.notes, refetching: true)
        }
        await macB.sync()
        await macA.sync()
        #expect(macA.host.pins[.notes] == ["Trip.md"])
        await syncBoth()

        #expect(macB.read("Trip.md") == "# Trip\n")
        #expect(macB.host.pins[.notes] == ["Trip.md"])
        #expect(pinRecords() == [pin])
    }

    @Test
    func aFirstSyncMergesItsPinWithTheAccounts() async throws {
        try macA.write("# Trip\n", "Trip.md")
        await syncBoth()
        setPinned(true, "Trip.md", on: macA)
        await syncBoth()
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        try macC.write("# Trip\n", "Trip.md")
        macC.host.pins[.notes] = ["Trip.md"]
        await macC.start()
        await macC.sync()
        await macC.sync()

        #expect(macC.host.pins[.notes] == ["Trip.md"])
        #expect(pinRecords().count == 1)
    }

    @Test
    func aWorkspaceKeptAfterAnotherMacDeletedItKeepsItsPins() async throws {
        let work = try macA.registry.create(named: "Work")
        try macA.write("x\n", "X.md", in: work.id)
        await syncBoth()
        setPinned(true, "X.md", on: macB, in: work.id)
        await syncBoth()
        try macA.registry.delete(work.id)
        await macA.sync()
        await macA.sync()
        await macB.sync()
        #expect(macB.sync.awaitingConfirmation == [work.id])
        macB.sync.requestRefetch()
        await macB.sync()
        #expect(pinRecords().isEmpty, "Nothing of a workspace waiting on the person goes out")

        await macB.sync.confirmDeletion(of: work.id, false)
        await macB.sync.syncAgain(work.id)
        await macB.sync()
        await macB.sync()

        #expect(macB.host.pins[work.id] == ["X.md"])
        #expect(pinRecords().count == 1)
    }

    @Test
    func anUnpinMadeElsewhereWhileWorkspacesDontSyncHoldsOnceTheyDo() async throws {
        try macA.write("# Trip\n", "Trip.md")
        await syncBoth()
        setPinned(true, "Trip.md", on: macA)
        await syncBoth()
        macB.settings.update { $0.syncsWorkspaces = false }
        await macB.sync.optionsChanged()
        setPinned(false, "Trip.md", on: macA)
        await macA.sync()
        await macB.sync()
        #expect(macB.host.pins[.notes] == ["Trip.md"], "Pins wait with their notes")

        macB.settings.update { $0.syncsWorkspaces = true }
        await macB.sync.optionsChanged()
        await syncBoth()

        #expect(macA.host.pins[.notes] == [])
        #expect(macB.host.pins[.notes] == [])
        #expect(pinRecords().isEmpty)
    }

    /// Pinned before the first whole fetch, which holds the mapping back, the pin goes once it applies, without waiting
    /// for another compare.
    @Test
    func aPinMadeBeforeTheFirstWholeFetchGoesOnceItApplies() async throws {
        await syncBoth()
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        try macC.write("# New\n", "New.md")
        macC.host.pins[.notes] = ["New.md"]
        await macC.start()
        await macC.sync.syncNow()

        #expect(pinRecords().count == 1)
        await macA.sync()
        #expect(macA.host.pins[.notes] == ["New.md"])
    }

    /// A build from before pins read their records as files the library doesn't hold, and fetched past them.
    @Test
    func aMacUpdatedFromABuildBeforePinsFetchesThemOnce() async throws {
        try macA.write("# Trip\n", "Trip.md")
        await syncBoth()
        setPinned(true, "Trip.md", on: macA)
        await syncBoth()
        let store = try #require(macB.sync.store)
        for id in store.baseIDs(in: .library) where id.isPin {
            store.removeBase(id)
        }
        store.update { state in
            state.pins = [:]
            state.pinnedPaths = [:]
            state.pinsFetched = false
        }
        store.save()
        macB.host.pins = [:]

        await macB.restart()
        await macB.sync()

        #expect(macB.host.pins[.notes] == ["Trip.md"])
        #expect(macA.host.pins[.notes] == ["Trip.md"])
        #expect(macB.sync.store?.state.pinsFetched == true, "Not fetched again at the next launch")
    }
}
