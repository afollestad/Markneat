import Foundation
@testable import MarkneatAppCore
import MarkneatTestSupport
@testable import MarkneatUI
import Testing

@testable import Markneat
@testable import MarkneatKit

/// The questions sync raises about deletions that would stop sharing, put to the person.
extension ICloudSyncModelTests {
    private func note(_ path: String, people: Int, byLink: Bool) -> StopSharingQuestion {
        let subject = StopSharingQuestion.Subject.note(path: path, audience: ShareAudience(people: people, byLink: byLink))
        return StopSharingQuestion(id: path, workspace: .notes, subject: subject, note: nil)
    }

    @Test
    func stopSharingQuestionsAreAskedAsTheyCome() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let sync = WorkspaceSync.stubbed(for: app)
        let model = model(app, sync: sync)
        let asked = app.system.stopSharing
        let plan = note("Trips/Plan.md", people: 2, byLink: false)
        let work = StopSharingQuestion(id: "workspace/w", workspace: .notes, subject: .workspace("Work", sharedNotes: 3), note: nil)
        // Sync left off, so its own questions, none, don't replace these.
        app.services.settings.update { settings in
            settings.syncsWorkspaces = false
            settings.syncsSettings = false
        }
        model.start()

        sync.stopSharingQuestions = [plan, work]
        try await waitUntil { asked.questions.count == 2 }
        // A stubbed sync can't settle answers, so the test takes the questions away itself.
        sync.stopSharingQuestions = []
        sync.stopSharingQuestions = [note("Ideas.md", people: 1, byLink: true)]
        try await waitUntil { asked.questions.count == 3 }

        #expect(asked.questions.map(\.message) == [
            "Stop sharing “Plan” with 2 people?",
            "Stop sharing 3 notes in “Work”?",
            "Stop sharing “Ideas” with 1 person and anyone with the link?"
        ])
        #expect(asked.questions[0].detail.contains("moved out of “Notes”"))
    }

    @Test
    func aQuestionSettledWhileAnotherIsAskedIsntAsked() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let sync = WorkspaceSync.stubbed(for: app)
        let model = model(app, sync: sync)
        let asked = app.system.stopSharing
        app.services.settings.update { settings in
            settings.syncsWorkspaces = false
            settings.syncsSettings = false
        }
        model.start()
        // Ideas put back meanwhile, and Plan settled as a stubbed sync's answer can't.
        asked.whileAsking = {
            sync.stopSharingQuestions = []
            asked.whileAsking = nil
        }

        sync.stopSharingQuestions = [note("Plan.md", people: 2, byLink: false), note("Ideas.md", people: 1, byLink: false)]
        try await waitUntil { asked.questions.count == 1 }
        sync.stopSharingQuestions = [note("Trip.md", people: 2, byLink: false)]
        try await waitUntil { asked.questions.count == 2 }

        #expect(asked.questions.map(\.message) == ["Stop sharing “Plan” with 2 people?", "Stop sharing “Trip” with 2 people?"])
    }

    /// The next may stay up until the app quits.
    @Test
    func anAnswerIsKeptBeforeTheNextQuestionIsAsked() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let sync = WorkspaceSync.stubbed(for: app)
        let model = model(app, sync: sync)
        let asked = app.system.stopSharing
        model.start()
        try await waitUntil { sync.isStarted && sync.status != .syncing && sync.store != nil }
        let store = try #require(sync.store)
        let deleted = [WorkspaceID(rawValue: "a"), WorkspaceID(rawValue: "b")]
        store.update { state in
            for workspace in deleted {
                state.sharingDeletions[workspace] = SyncBaseStore.SharingDeletion(name: "Work", sharedNotes: 1)
            }
        }
        var unanswered: [Int] = []
        asked.whileAsking = { unanswered.append(store.state.sharingDeletions.count) }
        asked.answer = true

        sync.stopSharingQuestions = deleted.map { workspace in
            StopSharingQuestion(
                id: "workspace/" + workspace.rawValue, workspace: workspace, subject: .workspace("Work", sharedNotes: 1), note: nil
            )
        }
        try await waitUntil { asked.questions.count == 2 }

        #expect(unanswered == [2, 1])
    }

    @Test(arguments: [
        (0, false, "Stop sharing “Plan”?"),
        (0, true, "Stop sharing “Plan” with anyone with the link?"),
        (3, false, "Stop sharing “Plan” with 3 people?")
    ])
    func aStopSharingQuestionSaysWhomItReaches(people: Int, byLink: Bool, message: String) throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let model = model(app, sync: WorkspaceSync.stubbed(for: app))

        #expect(model.words(for: note("Plan.md", people: people, byLink: byLink)).message == message)
        let one = StopSharingQuestion(id: "workspace/w", workspace: .notes, subject: .workspace("Work", sharedNotes: 1), note: nil)
        #expect(model.words(for: one).message == "Stop sharing a note in “Work”?")
    }
}
