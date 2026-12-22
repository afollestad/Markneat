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

    @Test func noteRowsWithMoreTagsThanFit() throws {
        try assertWatchSnapshot(
            VStack(alignment: .leading, spacing: 12) {
                NoteRowContent(
                    name: "Lisbon.md",
                    excerpt: nil,
                    tasks: .none,
                    tags: ["travel", "food", "portugal", "spring", "family", "trains", "beaches", "coffee"]
                )
                NoteRowContent(name: "Reading.md", excerpt: nil, tasks: .none, tags: ["books-to-read-before-the-summer-holidays", "lists"])
            }
        )
    }

    @Test func tagFilter() throws {
        try assertWatchSnapshot(
            VStack(alignment: .leading, spacing: 12) {
                TagPillsFlow(tags: ["travel", "food", "portugal", "books-to-read-before-the-summer-holidays", "family"])
                TagFilterLabel(name: "travel", count: 4)
                TagFilterLabel(name: "food", count: 1)
                TagFilterLabel(name: "books-to-read-before-the-summer-holidays", count: 1)
            }
        )
    }

    @Test func noteRowWithALongNameAlone() throws {
        try assertWatchSnapshot(
            NoteRowContent(name: "Notes from the planning meeting about the spring trip.md", excerpt: nil, tasks: .none, tags: [])
        )
    }

    @Test func lockedNoteRow() throws {
        try assertWatchSnapshot(NoteRowContent(name: "Journal.md", excerpt: nil, tasks: .none, tags: [], isLocked: true))
    }

    @Test func lockedNoteAfterAWrongPassword() throws {
        try assertWatchSnapshot(
            VStack(spacing: 8) {
                LockedNotice(title: "This Note Is Locked", detail: "Enter your notes password to open it.")
                UnlockFailure(failure: "That password isn't right.", hint: "The usual one, with the year")
            }
        )
    }
}
