import Foundation
import Testing

@testable import MarkneatKit

/// A shared note moved to the Trash in the app, which asked whether to stop sharing it.
extension WorkspaceSyncTests {
    @Test
    func aSharedFolderTrashedOnceAskedGoesWithoutAskingAgain() async throws {
        try macA.write("![Map](map.png)\n", "Trip/Plan.md")
        try macA.write("map", "Trip/map.png")
        await syncBoth()
        let (root, share) = try await share("Trip/Plan.md")
        await syncBoth()

        _ = macA.sync.letTrashStopSharing(at: "trip", in: .notes)
        try delete("Trip", on: macA)
        await macA.sync()
        await macA.sync()

        #expect(macA.sync.stopSharingQuestions.isEmpty)
        #expect(cloud.record(root) == nil)
        #expect(cloud.shareID(share) == nil)
        #expect(cloud.fileID("Trip/map.png") == nil)
        #expect(cloud.folders(in: .notes).isEmpty)
    }

    @Test
    func anAnswerToTrashOutlastsACompareBeforeTheTrashAndCanBeTakenBack() async throws {
        try macA.write("# Plan\n", "Plan.md")
        try macA.write("# Trip\n", "Trip.md")
        await syncBoth()
        let (plan, _) = try await share("Plan.md")
        _ = try await share("Trip.md")
        await syncBoth()

        _ = macA.sync.letTrashStopSharing(at: "Plan.md", in: .notes)
        macA.sync.keepAskingToStopSharing(macA.sync.letTrashStopSharing(at: "Trip.md", in: .notes))
        try macA.write("Elsewhere\n", "Notes.md")
        await macA.sync()
        try delete("Plan.md", on: macA)
        try delete("Trip.md", on: macA)
        await macA.sync()

        #expect(cloud.record(plan) == nil)
        #expect(macA.sync.stopSharingQuestions.map(\.subject) == [.note(path: "Trip.md", audience: ShareAudience(people: 0, byLink: false))])
    }

    @Test
    func anAnswerToTrashFindsANoteByAMoveNotYetSent() async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let (plan, _) = try await share("Plan.md")
        await syncBoth()
        macA.transport.failsSends = true
        let folder = macA.folder()
        try FileManager.default.moveItem(at: folder.appendingPathComponent("Plan.md"), to: folder.appendingPathComponent("Trip Plan.md"))
        await macA.sync()

        _ = macA.sync.letTrashStopSharing(at: "Trip Plan.md", in: .notes)
        try delete("Trip Plan.md", on: macA)
        await macA.sync()
        #expect(macA.sync.stopSharingQuestions.isEmpty)
        macA.transport.failsSends = false
        await macA.sync()

        #expect(cloud.record(plan) == nil)
    }

    @Test
    func aTrashUndoneBeforeItsDeletionGoesKeepsTheShare() async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let (plan, share) = try await share("Plan.md")
        await syncBoth()
        macA.transport.failsSends = true
        let answer = macA.sync.letTrashStopSharing(at: "Plan.md", in: .notes)
        try delete("Plan.md", on: macA)
        await macA.sync()

        macA.sync.keepAskingToStopSharing(answer)
        macA.sync.publishSharing()
        #expect(macA.sync.stopSharingQuestions.isEmpty, "Not asked before a compare finds it put back")
        try macA.write("# Plan\n", "Plan.md")
        await macA.sync()
        macA.transport.failsSends = false
        await macA.sync()

        #expect(cloud.fileID("Plan.md") == plan)
        #expect(cloud.shareID(share) != nil)
        #expect(macA.sync.stopSharingQuestions.isEmpty)
    }

    @Test
    func aNoteMovedOutOfATrashedFolderStillAsks() async throws {
        try macA.write("# Plan\n", "Trip/Plan.md")
        await syncBoth()
        _ = try await share("Trip/Plan.md")
        await syncBoth()
        _ = macA.sync.letTrashStopSharing(at: "Trip", in: .notes)
        let folder = macA.folder()
        try FileManager.default.moveItem(at: folder.appendingPathComponent("Trip/Plan.md"), to: folder.appendingPathComponent("Plan.md"))
        try delete("Trip", on: macA)
        await macA.sync()

        try delete("Plan.md", on: macA)
        await macA.sync()

        #expect(macA.sync.stopSharingQuestions.map(\.subject) == [.note(path: "Plan.md", audience: ShareAudience(people: 0, byLink: false))])
    }

    @Test
    func aTrashAnswerEndsWhenAnotherMacsEditBringsTheNoteBack() async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let (_, share) = try await share("Plan.md")
        await syncBoth()
        macA.transport.failsSends = true
        _ = macA.sync.letTrashStopSharing(at: "Plan.md", in: .notes)
        try delete("Plan.md", on: macA)
        await macA.sync()
        try macB.write("# Plan\nMore\n", "Plan.md")
        await macB.sync()
        macA.transport.failsSends = false
        await macA.sync()
        await macA.sync()
        #expect(macA.read("Plan.md") == "# Plan\nMore\n")

        try delete("Plan.md", on: macA)
        await macA.sync()

        #expect(macA.sync.stopSharingQuestions.count == 1)
        #expect(cloud.shareID(share) != nil)
    }

    @Test
    func aRedoBeforeAnyCompareTakesTheAnswerAgain() async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let (plan, _) = try await share("Plan.md")
        await syncBoth()
        macA.transport.failsSends = true
        let answer = macA.sync.letTrashStopSharing(at: "Plan.md", in: .notes)
        try delete("Plan.md", on: macA)
        await macA.sync()
        macA.sync.keepAskingToStopSharing(answer)
        try macA.write("# Plan\n", "Plan.md")

        _ = macA.sync.letTrashStopSharing(again: answer)
        try delete("Plan.md", on: macA)
        await macA.sync()
        #expect(macA.sync.stopSharingQuestions.isEmpty)
        macA.transport.failsSends = false
        await macA.sync()

        #expect(cloud.record(plan) == nil)
    }

    @Test
    func undoingOneOfTwoTrashesOfANoteKeepsTheOthersAnswer() async throws {
        try macA.write("# Plan\n", "Trip/Plan.md")
        await syncBoth()
        let (plan, _) = try await share("Trip/Plan.md")
        await syncBoth()
        macA.transport.failsSends = true
        _ = macA.sync.letTrashStopSharing(at: "Trip/Plan.md", in: .notes)
        let folder = macA.sync.letTrashStopSharing(at: "Trip", in: .notes)
        try delete("Trip", on: macA)
        await macA.sync()

        macA.sync.keepAskingToStopSharing(folder)
        await macA.sync()
        #expect(macA.sync.stopSharingQuestions.isEmpty)
        macA.transport.failsSends = false
        await macA.sync()

        #expect(cloud.record(plan) == nil)
    }

    @Test
    func aTrashAnswerTakenAsTheTrashHappensOutlastsAQuit() async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let (plan, _) = try await share("Plan.md")
        await syncBoth()
        let answer = macA.sync.letTrashStopSharing(at: "Plan.md", in: .notes)
        try delete("Plan.md", on: macA)

        await macA.sync.trashed(answering: answer)
        await macA.restart()
        await macA.sync()

        #expect(macA.sync.stopSharingQuestions.isEmpty)
        #expect(cloud.record(plan) == nil)
    }

    @Test(arguments: [true, false])
    func anImagesSaveLandingAfterItsNotesTrashLetsTheNoteGo(imageIsNew: Bool) async throws {
        try macA.write("![Map](map.png)\n", "Trip/Plan.md")
        if !imageIsNew {
            try macA.write("map", "Trip/map.png")
        }
        await syncBoth()
        let (root, share) = try await share("Trip/Plan.md")
        await syncBoth()
        try macA.write("a bigger map", "Trip/map.png")
        await macA.sync.reconcile(.notes)
        let image = try #require(macA.sync.store?.entries(in: .workspace(.notes)).first { $0.value.path == "Trip/map.png" }?.key)
        let uploading = cloud.save(try #require(macA.sync.record(for: image)))

        let answer = macA.sync.letTrashStopSharing(at: "Trip", in: .notes)
        try delete("Trip", on: macA)
        await macA.sync.trashed(answering: answer)
        macA.sync.transport(didSend: [uploading])
        await macA.sync.syncNow()
        await macA.sync.syncNow()

        #expect(cloud.record(root) == nil)
        #expect(cloud.shareID(share) == nil)
        #expect(cloud.record(image) == nil)
        #expect(macA.sync.failedSends.isEmpty)
    }

    @Test
    func aNotesSaveLandingAfterItsTrashKeepsTheAnswer() async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let (root, share) = try await share("Plan.md")
        await syncBoth()
        try macA.write("# Plan\n\nMore.\n", "Plan.md")
        await macA.sync.reconcile(.notes)
        let uploading = cloud.save(try #require(macA.sync.record(for: root)))

        let answer = macA.sync.letTrashStopSharing(at: "Plan.md", in: .notes)
        try delete("Plan.md", on: macA)
        await macA.sync.trashed(answering: answer)
        macA.sync.transport(didSend: [uploading])
        await macA.sync.syncNow()

        #expect(cloud.record(root) == nil)
        #expect(cloud.shareID(share) == nil)
        #expect(macA.sync.stopSharingQuestions.isEmpty)
    }

    private func delete(_ path: String, on mac: SyncTestMac) throws {
        try FileManager.default.removeItem(at: mac.folder().appendingPathComponent(path))
    }
}
