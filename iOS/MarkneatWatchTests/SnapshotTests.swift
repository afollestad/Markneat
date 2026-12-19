import MarkneatKit
@testable import MarkneatWatch
import SwiftUI
import Testing

struct SnapshotTests {
    @Test func question() throws {
        let question = WatchQuestion(
            message: "Stop sharing “Kyoto”?",
            detail: "The people it's shared with keep their copies.",
            choices: [
                WatchQuestion.Choice(title: "Stop Sharing", role: .destructive, answer: true),
                WatchQuestion.Choice(title: "Cancel", role: .cancel, answer: false)
            ]
        ) { _ in }
        try assertWatchSnapshot(QuestionContent(question: question) { _ in })
    }

    @Test func noteRow() throws {
        try assertWatchSnapshot(
            NoteRowContent(
                name: "Groceries.md",
                excerpt: "Bread, coffee, and lemons for the weekend away",
                tasks: TaskProgress(done: 1, total: 3),
                tags: ["home", "errands"]
            )
        )
    }

    @Test func noteRowWithALongNameAlone() throws {
        try assertWatchSnapshot(
            NoteRowContent(name: "Notes from the planning meeting about the spring trip.md", excerpt: nil, tasks: .none, tags: [])
        )
    }
}
