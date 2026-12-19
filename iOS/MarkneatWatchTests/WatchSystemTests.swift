@testable import MarkneatWatch
import MarkneatTestSupport
import Observation
import Testing

struct WatchSystemTests {
    @Test func asksOneQuestionAtATimeInTheOrderAsked() async throws {
        let system = WatchSystem()
        let replies = Replies()
        replies.ask(system, "First")
        try await waitUntil { system.question?.message == "First" }
        replies.ask(system, "Second")
        await Task.yield()
        let asked = try #require(system.question)
        try #require(asked.message == "First")

        system.answer(asked, with: true)
        try await waitUntil { replies.values["First"] == true }
        #expect(system.question?.message == "Second")

        // Answered already, so it answers nothing else.
        system.answer(asked, with: true)
        let next = try #require(system.question)
        system.answer(next, with: false)
        try await waitUntil { replies.values["Second"] == false }
        #expect(system.question == nil)
    }

    @Test func showsANoticeAfterTheQuestionsBeforeIt() async throws {
        let system = WatchSystem()
        let replies = Replies()
        replies.ask(system, "Stop sharing?")
        try await waitUntil { system.question != nil }
        system.showNotice("Synced", detail: "Everything is up to date.")
        let asked = try #require(system.question)
        try #require(asked.message == "Stop sharing?")
        system.answer(asked, with: false)
        try await waitUntil { replies.values["Stop sharing?"] == false }
        #expect(system.question?.message == "Synced")
    }
}

/// Waited on with a deadline: awaiting the asking task outright would hang on a question never answered, which a time
/// limit can't end.
@Observable
private final class Replies {
    var values: [String: Bool] = [:]

    func ask(_ system: WatchSystem, _ message: String) {
        Task { values[message] = await system.askToStopSharing(message, detail: "") }
    }
}
