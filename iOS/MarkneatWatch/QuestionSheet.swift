import SwiftUI

/// A `WatchQuestion`, which only its buttons answer.
struct QuestionSheet: View {
    let question: WatchQuestion
    let answer: (Bool) -> Void

    var body: some View {
        ScrollView {
            QuestionContent(question: question, answer: answer)
        }
        .interactiveDismissDisabled()
        .toolbarVisibility(.hidden, for: .navigationBar)
    }
}

struct QuestionContent: View {
    let question: WatchQuestion
    let answer: (Bool) -> Void

    var body: some View {
        VStack(spacing: 8) {
            Text(question.message)
                .font(.headline)
            if let detail = question.detail {
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            ForEach(question.choices) { choice in
                Button(choice.title, role: choice.role) {
                    answer(choice.answer)
                }
            }
        }
        .multilineTextAlignment(.center)
    }
}
