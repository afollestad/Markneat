import Foundation
import Testing

@testable import MarkneatKit

/// Deletions made here that would stop sharing wait for the person.
extension WorkspaceSyncTests {
    private func delete(_ path: String, on mac: SyncTestMac) throws {
        try FileManager.default.removeItem(at: mac.folder().appendingPathComponent(path))
    }

    @Test
    func aSharedNotesDeletionWaitsForThePersonThroughARelaunchThenStopsItsShare() async throws {
        try macA.write("# Plan\n", "Trips/Plan.md")
        await syncBoth()
        let (root, share) = try await share("Trips/Plan.md")
        cloud.invite("participant", to: share)
        cloud.setLink(.readOnly, of: share)
        await syncBoth()

        try delete("Trips/Plan.md", on: macA)
        await macA.sync()
        await macA.sync()
        await macA.restart()
        await macA.sync()

        #expect(cloud.record(root) != nil)
        let question = try #require(macA.sync.stopSharingQuestions.first)
        #expect(macA.sync.stopSharingQuestions.count == 1)
        #expect(question.subject == .note(path: "Trips/Plan.md", audience: ShareAudience(people: 1, byLink: true)))
        #expect(question.workspace == .notes)

        await macA.sync.answer(question, stopSharing: true)
        await macA.sync()
        await macB.sync()

        #expect(cloud.record(root) == nil)
        #expect(cloud.shareID(share) == nil)
        #expect(macA.sync.stopSharingQuestions.isEmpty)
        #expect(macB.files()["Trips/Plan.md"] == nil)
    }

    @Test
    func aDeclinedDeletionBringsTheSharedNoteAndItsImagesBack() async throws {
        try macA.write("![Map](map.png)\n", "Trip/Plan.md")
        try macA.write("map", "Trip/map.png")
        try macA.write("Elsewhere\n", "Trip/Notes.md")
        await syncBoth()
        let (root, _) = try await share("Trip/Plan.md")
        await syncBoth()
        let image = try #require(cloud.fileID("Trip/map.png"))
        #expect(cloud.record(image)?.parent == root.name)
        let folders = { self.cloud.records.values.filter { $0.type == .folder }.map(\.id) }
        let folder = folders()

        try delete("Trip", on: macA)
        await macA.sync()
        await macA.sync()
        await macB.sync()
        #expect(cloud.record(image) != nil, "The share's images wait with it")
        #expect(cloud.fileID("Trip/Notes.md") == nil, "What isn't in the share goes")
        #expect(cloud.folders(in: .notes) == ["Trip"])
        #expect(!macA.sync.needsLocalSync, "A deletion waiting for the person needs no sync")

        let question = try #require(macA.sync.stopSharingQuestions.first)
        await macA.sync.answer(question, stopSharing: false)
        await macA.sync()

        #expect(macA.files().filter { $0.key.hasPrefix("Trip/") } == ["Trip/Plan.md": "![Map](map.png)\n", "Trip/map.png": "map"])
        await macB.sync()
        await macA.sync()
        #expect(macB.files().filter { $0.key.hasPrefix("Trip/") } == ["Trip/Plan.md": "![Map](map.png)\n", "Trip/map.png": "map"])
        #expect(folders() == folder, "The folder comes back as it was")
        #expect(cloud.fileID("Trip/Plan.md") == root)
        #expect(cloud.record(image)?.parent == root.name)
        #expect(macA.sync.stopSharingQuestions.isEmpty)
    }

    @Test
    func answersTakenTogetherEachSettleTheirOwnNote() async throws {
        try macA.write("# Plan\n", "Plan.md")
        try macA.write("# Trip\n", "Trip.md")
        await syncBoth()
        let (plan, _) = try await share("Plan.md")
        let (trip, _) = try await share("Trip.md")
        await syncBoth()

        try delete("Plan.md", on: macA)
        try delete("Trip.md", on: macA)
        await macA.sync()
        await macA.sync()
        let questions = macA.sync.stopSharingQuestions
        let keep = try #require(questions.first { $0.subject == .note(path: "Plan.md", audience: ShareAudience(people: 0, byLink: false)) })
        let stop = try #require(questions.first { $0.id != keep.id })
        let kept = Task.immediate { await macA.sync.answer(keep, stopSharing: false) }
        #expect(macA.sync.stopSharingQuestions.map(\.id) == [stop.id])
        await macA.sync.answer(stop, stopSharing: true)
        await kept.value
        await macA.sync()

        #expect(macA.sync.stopSharingQuestions.isEmpty)
        #expect(macA.files()["Plan.md"] == "# Plan\n")
        #expect(macA.files()["Trip.md"] == nil)
        #expect(cloud.record(plan) != nil)
        #expect(cloud.record(trip) == nil)
    }

    @Test
    func aFolderDeletedWithASharedNoteGoesOnlyWithIt() async throws {
        try macA.write("# Plan\n", "Trip/Days/Plan.md")
        try macA.write("Elsewhere\n", "Trip/Notes.md")
        await syncBoth()
        _ = try await share("Trip/Days/Plan.md")
        await syncBoth()

        try delete("Trip", on: macA)
        await macA.sync()
        await macA.sync()
        await macB.sync()
        await macA.sync()
        #expect(macA.folders().isEmpty, "Nothing comes back while the person is asked")
        let question = try #require(macA.sync.stopSharingQuestions.first)
        await macA.sync.answer(question, stopSharing: true)
        #expect(cloud.folders(in: .notes).isEmpty, "Its folders go with it")
        await macB.sync()
        await macA.sync()

        #expect(cloud.folders(in: .notes).isEmpty)
        #expect(macA.folders().isEmpty)
        #expect(macB.folders().isEmpty)
        #expect(macB.files().keys.filter { $0.hasPrefix("Trip") }.isEmpty)
    }

    @Test
    func aSharedNotesQuestionWaitsWhileItsWorkspaceIsAskedAbout() async throws {
        let work = try macA.registry.create(named: "Work")
        try macA.write("# Plan\n", "Plan.md", in: work.id)
        await syncBoth()
        let root = try #require(cloud.fileID("Plan.md", in: work.id))
        _ = try #require(await macA.share(root))
        await syncBoth()
        try FileManager.default.removeItem(at: macA.folder(work.id).appendingPathComponent("Plan.md"))
        await macA.sync()
        #expect(macA.sync.stopSharingQuestions.count == 1)

        try macB.registry.delete(work.id)
        await macB.sync()
        await macB.sync.answer(try #require(macB.sync.stopSharingQuestions.first), stopSharing: true)
        await macB.sync()
        await macB.sync()
        await macA.sync()

        #expect(macA.sync.awaitingConfirmation == [work.id])
        #expect(macA.sync.stopSharingQuestions.isEmpty)
    }

    @Test
    func aSharedNotePutBackBeforeTheAnswerSyncsAsItWas() async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let (root, _) = try await share("Plan.md")
        try delete("Plan.md", on: macA)
        await macA.sync()
        #expect(macA.sync.stopSharingQuestions.count == 1)

        try macA.write("# Plan\n", "Plan.md")
        await macA.sync()
        await macA.sync()

        #expect(macA.sync.stopSharingQuestions.isEmpty)
        #expect(cloud.fileID("Plan.md") == root)
        #expect(cloud.files(in: .notes).keys.filter { $0.hasPrefix("Plan") } == ["Plan.md"])
    }

    @Test
    func anEditArrivingForAHeldSharedNoteBringsItBackWithoutAQuestion() async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let (root, _) = try await share("Plan.md")
        await syncBoth()
        try delete("Plan.md", on: macA)
        await macA.sync()
        #expect(macA.sync.stopSharingQuestions.count == 1)

        try macB.write("# Plan, edited\n", "Plan.md")
        await macB.sync()
        await macA.sync()
        await macA.sync()

        #expect(macA.read("Plan.md") == "# Plan, edited\n")
        #expect(macA.sync.stopSharingQuestions.isEmpty)
        #expect(cloud.fileID("Plan.md") == root)
    }

    @Test
    func aNoteBroughtBackOfflineKeepsItsImageInItsShare() async throws {
        try macA.write("map", "map.png")
        try macA.write("![Map](map.png)\n", "Plan.md")
        try macA.write("![Map](map.png)\n", "Trip.md")
        await syncBoth()
        let (plan, _) = try await share("Plan.md")
        await macA.sync()
        _ = try await share("Trip.md")
        await macA.sync()
        let image = try #require(cloud.fileID("map.png"))
        #expect(cloud.record(image)?.parent == plan.name)
        try delete("Plan.md", on: macA)
        await macA.sync()

        macA.transport.failsFetch = true
        await macA.sync.answer(try #require(macA.sync.stopSharingQuestions.first), stopSharing: false)
        await macA.sync()
        macA.transport.failsFetch = false
        await macA.transport.fetchOnItsOwn()
        await macA.sync()
        await macA.sync()

        #expect(macA.read("Plan.md") == "![Map](map.png)\n")
        #expect(cloud.record(image)?.parent == plan.name)
    }

    @Test
    func anImageAddedWhileARefetchIsOwedStillJoinsItsShare() async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let (plan, _) = try await share("Plan.md")
        macA.sync.requestRefetch()
        macA.transport.failsNextFetchOtherwise = true
        await macA.sync.syncNow()
        #expect(macA.sync.store?.state.needsRefetch == true)

        try macA.write("map", "map.png")
        try macA.write("![Map](map.png)\n", "Plan.md")
        await macA.sync()

        #expect(cloud.fileID("map.png").flatMap { cloud.record($0)?.parent } == plan.name)
    }

    @Test
    func anImageDeletedFromASharedNotesFolderGoesWithoutAQuestion() async throws {
        try macA.write("![Map](map.png)\n", "Plan.md")
        try macA.write("map", "map.png")
        await syncBoth()
        _ = try await share("Plan.md")
        await syncBoth()

        try delete("map.png", on: macA)
        await macA.sync()
        await macA.sync()

        #expect(macA.sync.stopSharingQuestions.isEmpty)
        #expect(cloud.fileID("map.png") == nil)
    }

    @Test
    func aWorkspaceHoldingASharedNoteWaitsForThePersonToBeDeleted() async throws {
        let work = try macA.registry.create(named: "Work")
        try macA.write("# Plan\n", "Plan.md", in: work.id)
        try macA.write("# Other\n", "Other.md", in: work.id)
        await syncBoth()
        let root = try #require(cloud.fileID("Plan.md", in: work.id))
        _ = try #require(await macA.share(root))
        await macA.sync()

        try macA.registry.delete(work.id)
        await macA.sync()
        await macA.restart()
        await macA.sync()
        await macB.sync()

        #expect(cloud.zones.contains(.workspace(work.id)))
        #expect(macB.sync.awaitingConfirmation.isEmpty)
        let question = try #require(macA.sync.stopSharingQuestions.first)
        #expect(question.subject == .workspace("Work", sharedNotes: 1))

        await macA.sync.answer(question, stopSharing: true)
        await macA.sync()
        await macA.sync()
        await macB.sync()

        #expect(!cloud.zones.contains(.workspace(work.id)))
        #expect(macB.sync.awaitingConfirmation == [work.id])
        #expect(macA.sync.stopSharingQuestions.isEmpty)
    }

    @Test
    func aDeclinedWorkspaceDeletionBringsTheWorkspaceBack() async throws {
        let work = try macA.registry.create(named: "Work")
        try macA.write("# Plan\n", "Plan.md", in: work.id)
        await syncBoth()
        let root = try #require(cloud.fileID("Plan.md", in: work.id))
        _ = try #require(await macA.share(root))
        await macA.sync()
        try macA.registry.delete(work.id)
        await macA.sync()

        let question = try #require(macA.sync.stopSharingQuestions.first)
        await macA.sync.answer(question, stopSharing: false)
        await macA.sync()

        let restored = try #require(macA.registry.workspace(work.id))
        #expect(restored.name == "Work")
        #expect(macA.files(in: work.id) == ["Plan.md": "# Plan\n"])
        #expect(cloud.record(root)?.shareName != nil)
        #expect(macA.sync.stopSharingQuestions.isEmpty)
        try macA.write("# Plan, later\n", "Plan.md", in: work.id)
        await macA.sync()
        #expect(cloud.files(in: work.id)["Plan.md"] == "# Plan, later\n", "It syncs again")
    }

    @Test
    func aWorkspaceDeletedOnAnotherMacMeanwhileAsksNoMore() async throws {
        let work = try macA.registry.create(named: "Work")
        try macA.write("# Plan\n", "Plan.md", in: work.id)
        await syncBoth()
        let root = try #require(cloud.fileID("Plan.md", in: work.id))
        _ = try #require(await macA.share(root))
        await syncBoth()
        try macA.registry.delete(work.id)
        await macA.sync()
        #expect(macA.sync.stopSharingQuestions.count == 1)

        try macB.registry.delete(work.id)
        await macB.sync()
        let question = try #require(macB.sync.stopSharingQuestions.first)
        await macB.sync.answer(question, stopSharing: true)
        await macB.sync()
        await macB.sync()
        await macA.sync()

        #expect(!cloud.zones.contains(.workspace(work.id)))
        #expect(macA.sync.stopSharingQuestions.isEmpty)
    }

    @Test(arguments: [true, false])
    func aNoteItsImagesNameGoesOnceTheyLetGoOfIt(stillShared: Bool) async throws {
        try macA.write("![Map](map.png)\n", "Trip/Plan.md")
        try macA.write("map", "Trip/map.png")
        await syncBoth()
        let (root, share) = try await share("Trip/Plan.md")
        await syncBoth()
        let image = try #require(cloud.fileID("Trip/map.png"))
        #expect(cloud.record(image)?.parent == root.name)
        if !stillShared {
            cloud.stopSharing(share)
            await syncBoth()
        }

        try delete("Trip/Plan.md", on: macA)
        await macA.sync()
        await macA.sync()
        #expect(macA.sync.stopSharingQuestions.count == (stillShared ? 1 : 0))
        if let question = macA.sync.stopSharingQuestions.first {
            await macA.sync.answer(question, stopSharing: true)
        }
        await macA.sync()
        await macB.sync()

        #expect(cloud.record(root) == nil)
        #expect(cloud.record(image)?.parent == nil)
        #expect(macA.sync.failedSends.isEmpty)
        #expect(macB.files().filter { $0.key.hasPrefix("Trip/") } == ["Trip/map.png": "map"])
    }

    @Test
    func aNoteWaitsForAnImageWhoseLettingGoConflicts() async throws {
        try macA.write("![Map](map.png)\n", "Plan.md")
        try macA.write("map", "map.png")
        await syncBoth()
        let (root, _) = try await share("Plan.md")
        await syncBoth()
        let image = try #require(cloud.fileID("map.png"))
        try delete("Plan.md", on: macA)
        await macA.sync()
        await macA.sync()
        let question = try #require(macA.sync.stopSharingQuestions.first)

        // Changed on the server after the answer's fetch, the image's save conflicts while the note's deletion is ready.
        macA.transport.afterDelivering = { [cloud, transport = macA.transport] in
            transport.afterDelivering = nil
            cloud.restamp(image) { _ in }
        }
        await macA.sync.answer(question, stopSharing: true)

        #expect(macA.sync.failedSends.isEmpty)
        #expect(cloud.record(root) == nil)
        #expect(cloud.record(image)?.parent == nil)
    }

    @Test(arguments: [true, false])
    func aFolderGoesOnlyAfterTheNoteItHeldWhoseImagesLetGo(stillShared: Bool) async throws {
        try macA.write("![Map](map.png)\n", "Trip/Plan.md")
        try macA.write("map", "Trip/map.png")
        await syncBoth()
        let (root, share) = try await share("Trip/Plan.md")
        await syncBoth()
        if !stillShared {
            cloud.stopSharing(share)
            await syncBoth()
        }
        try delete("Trip", on: macA)
        // Cut off should the folder go ahead of the note: another Mac fetching then keeps the folder for the note.
        macA.transport.whileSending = { [cloud, transport = macA.transport] in
            if cloud.record(root) != nil, !cloud.folders(in: .notes).contains("Trip") {
                transport.failsSends = true
                transport.whileSending = nil
            }
        }
        await macA.sync()
        await macA.sync()
        if let question = macA.sync.stopSharingQuestions.first {
            await macA.sync.answer(question, stopSharing: true)
        }
        await macB.sync()
        macA.transport.failsSends = false
        await macA.sync()
        await macB.sync()
        await macA.sync()

        #expect(cloud.record(root) == nil)
        #expect(cloud.folders(in: .notes).isEmpty)
        #expect(macB.folders().isEmpty)
    }

    @Test(arguments: [true, false])
    func aNoteGoesPastAnImageWhoseContentCantGo(refused: Bool) async throws {
        try macA.write("![Map](map.png)\n", "Plan.md")
        try macA.write("map", "map.png")
        await syncBoth()
        let (root, share) = try await share("Plan.md")
        await syncBoth()
        let image = try #require(cloud.fileID("map.png"))
        let map = macA.folder().appendingPathComponent("map.png")
        if refused {
            cloud.contentLimit = 20
            try macA.write("a map larger than the cloud takes", "map.png")
        } else {
            let handle = try FileHandle(forWritingTo: map)
            try handle.truncate(atOffset: UInt64(WorkspaceScanner.maximumBytes + 1))
            try handle.close()
        }
        await macA.sync()

        try delete("Plan.md", on: macA)
        await macA.sync()
        let question = try #require(macA.sync.stopSharingQuestions.first)
        // Taking any content now, so the refused one going again would show.
        cloud.contentLimit = nil
        await macA.sync.answer(question, stopSharing: true)
        await macA.sync()

        #expect(cloud.record(root) == nil)
        #expect(cloud.shareID(share) == nil)
        #expect(cloud.record(image)?.parent == nil)
        #expect(cloud.record(image)?.content?.data() == Data("map".utf8))
        #expect(SyncPayloads.decode(SyncPayloads.File.self, from: cloud.record(image)?.payload ?? Data())?.path == "map.png")
        #expect(macA.sync.store?.base(image)?.path == "map.png")
        #expect(macA.sync.failedSends.isEmpty)
    }
}
