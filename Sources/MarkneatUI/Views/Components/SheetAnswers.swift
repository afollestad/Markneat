import SwiftUI

/// A sheet's Cancel, and the button that does what it asks: one above the other where large text leaves no room.
struct SheetAnswers: View {
    let action: String
    let isReady: Bool
    var canCancel = true
    let act: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack { buttons }
            VStack(alignment: .trailing, spacing: 12) { buttons }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    @ViewBuilder private var buttons: some View {
        Button("Cancel", role: .cancel) { dismiss() }
            .keyboardShortcut(.cancelAction)
            .sheetAnswerStyle(isMain: false)
            .disabled(!canCancel)
        Button(action, action: act)
            .keyboardShortcut(.defaultAction)
            .sheetAnswerStyle(isMain: true)
            .disabled(!isReady)
    }
}
