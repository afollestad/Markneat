import MarkneatEditor
import MarkneatEditorCore
import MarkneatKit
import MarkneatUI
import SwiftUI

/// The open file in the Mac's editors (`FilePane`).
struct DocumentPane: View {
    let model: WorkspaceWindowModel

    var body: some View {
        FilePane(model: model) { session, document in
            SourcePane(session: session, document: document, model: model)
        } rendered: { session, document in
            RenderedPane(session: session, document: document, model: model) { inputs in
                MarkdownEditorView(inputs)
            }
        }
    }
}

private struct SourcePane: View {
    let session: DocumentSession
    let document: OpenDocument
    let model: WorkspaceWindowModel
    @Environment(\.appAccent) private var accent

    var body: some View {
        let settings = model.editorSettings
        SourceEditorView(
            controller: document.editor,
            isEditable: session.isEditable,
            allowsWritingTools: !session.isProtected,
            imageDirectory: session.url.deletingLastPathComponent(),
            fontSize: settings.textSize,
            checksSpelling: settings.checksSpelling,
            checksGrammar: settings.checksGrammar,
            theme: SourceTheme(accent: accent)
        )
    }
}
