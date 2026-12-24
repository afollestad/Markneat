import MarkneatKit
import SwiftUI

/// The line under the open file: how many words it has, and how many of them are selected while the rendered view has
/// a selection (code doesn't count), and beside them, a shared note's share.
package struct DocumentStatusBar: View {
    let model: WorkspaceWindowModel
    let document: OpenDocument
    let session: DocumentSession
    let showsSource: Bool

    package init(model: WorkspaceWindowModel, document: OpenDocument, session: DocumentSession, showsSource: Bool) {
        self.model = model
        self.document = document
        self.session = session
        self.showsSource = showsSource
    }

    package var body: some View {
        let total = session.document.map(DocumentOutline.wordCount(of:)) ?? 0
        let selected = showsSource ? nil : document.selectedWords
        BottomBar {
            NoteShareStatusButton(model: model)
            Spacer(minLength: 0)
            // A large file's start shows while the rest parses: there's no count of the whole yet.
            Text(session.phase == .ready ? Self.words(total, selected: selected) : "Opening…")
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                // At iOS's largest text sizes, a long count is wider than an iPhone.
                .minimumScaleFactor(0.5)
                .layoutPriority(1)
        }
    }

    static func words(_ total: Int, selected: Int?) -> String {
        let noun = total == 1 ? "word" : "words"
        guard let selected else {
            return "\(total.formatted()) \(noun)"
        }
        return "\(selected.formatted()) of \(total.formatted()) \(noun)"
    }
}
