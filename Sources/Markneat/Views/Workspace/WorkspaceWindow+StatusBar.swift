import MarkneatKit
import SwiftUI

/// The line under the open file: how many words it has, and how many of them are selected while the rendered view has
/// a selection. Code doesn't count.
struct DocumentStatusBar: View {
    let document: OpenDocument
    let session: DocumentSession
    let showsSource: Bool

    var body: some View {
        let total = session.document.map(DocumentOutline.wordCount(of:)) ?? 0
        let selected = showsSource ? nil : document.selectedWords
        VStack(spacing: 0) {
            Divider()
            HStack {
                Spacer(minLength: 0)
                Text(Self.words(total, selected: selected))
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
        }
        .background(.bar)
        .accessibilityElement(children: .combine)
    }

    static func words(_ total: Int, selected: Int?) -> String {
        let noun = total == 1 ? "word" : "words"
        guard let selected else {
            return "\(total.formatted()) \(noun)"
        }
        return "\(selected.formatted()) of \(total.formatted()) \(noun)"
    }
}
