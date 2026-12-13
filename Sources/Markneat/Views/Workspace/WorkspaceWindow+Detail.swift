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
            ThemedRenderedPane(session: session, document: document, model: model)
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
            imageDirectory: session.url.deletingLastPathComponent(),
            fontSize: settings.textSize,
            checksSpelling: settings.checksSpelling,
            checksGrammar: settings.checksGrammar,
            theme: SourceTheme(accent: accent)
        )
    }
}

/// Builds the theme (font matching for a named family) here, apart from `RenderedPane`'s body, which each commit runs.
private struct ThemedRenderedPane: View {
    let session: DocumentSession
    let document: OpenDocument
    let model: WorkspaceWindowModel
    @Environment(\.appAccent) private var accent

    var body: some View {
        let settings = model.editorSettings
        RenderedPane(
            session: session,
            theme: model.editorTheme(accent: accent),
            allowsRemoteImages: model.allowsRemoteImages,
            checksSpelling: settings.checksSpelling,
            checksGrammar: settings.checksGrammar,
            controller: document.renderedEditor
        )
    }
}

/// The rendered view of the session's document. It reads the document itself, so each commit, which changes it, runs only
/// this body, not its parent's. It reads whether the file is whole here too: this body can run before its parent's once
/// a large file's rest has parsed, and with the parent's stale answer it passed the gone preview (`nil`) as the document,
/// taking the generation the whole file then needed.
private struct RenderedPane: View {
    let session: DocumentSession
    let theme: EditorTheme
    let allowsRemoteImages: Bool
    let checksSpelling: Bool
    let checksGrammar: Bool
    let controller: EditorController

    var body: some View {
        let isReady = session.phase == .ready
        MarkdownEditorView(
            document: isReady ? session.document : session.preview?.document,
            generation: session.contentGeneration,
            wholeFileBytes: isReady ? nil : session.preview?.fileBytes,
            theme: theme,
            isEditable: session.isEditable,
            imageDirectory: session.url.deletingLastPathComponent(),
            allowsRemoteImages: allowsRemoteImages,
            checksSpelling: checksSpelling,
            checksGrammar: checksGrammar,
            rereadGeneration: session.rereadGeneration,
            controller: controller
        )
    }
}
