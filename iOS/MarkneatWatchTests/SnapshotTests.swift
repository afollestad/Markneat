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
}
