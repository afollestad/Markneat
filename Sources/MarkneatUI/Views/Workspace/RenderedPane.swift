import MarkneatEditorCore
import MarkneatKit
import SwiftUI

/// The open file's rendered view, in the editor each app builds from what it shows. Builds the theme (font matching for
/// a named family) here, apart from `SessionRenderedPane`'s body, which each commit runs.
package struct RenderedPane<Editor: View>: View {
    let session: DocumentSession
    let document: OpenDocument
    let model: WorkspaceWindowModel
    let editor: (RenderedEditorInputs) -> Editor
    @Environment(\.appAccent) private var accent

    package init(
        session: DocumentSession,
        document: OpenDocument,
        model: WorkspaceWindowModel,
        @ViewBuilder editor: @escaping (RenderedEditorInputs) -> Editor
    ) {
        self.session = session
        self.document = document
        self.model = model
        self.editor = editor
    }

    package var body: some View {
        let settings = model.editorSettings
        SessionRenderedPane(
            session: session,
            reachesFolder: !model.isFileAlone,
            theme: model.editorTheme(accent: accent),
            allowsRemoteImages: model.allowsRemoteImages,
            checksSpelling: settings.checksSpelling,
            checksGrammar: settings.checksGrammar,
            controller: document.renderedEditor,
            editor: editor
        )
    }
}

/// The rendered view of the session's document. It reads the document itself, so each commit, which changes it, runs only
/// this body, not its parent's. It reads whether the file is whole here too: this body can run before its parent's once
/// a large file's rest has parsed, and with the parent's stale answer it passed the gone preview (`nil`) as the document,
/// taking the generation the whole file then needed.
private struct SessionRenderedPane<Editor: View>: View {
    let session: DocumentSession
    /// Whether the images beside the file can be read, and new ones put there.
    let reachesFolder: Bool
    let theme: EditorTheme
    let allowsRemoteImages: Bool
    let checksSpelling: Bool
    let checksGrammar: Bool
    let controller: EditorController
    let editor: (RenderedEditorInputs) -> Editor

    var body: some View {
        let isReady = session.phase == .ready
        editor(RenderedEditorInputs(
            document: isReady ? session.document : session.preview?.document,
            generation: session.contentGeneration,
            wholeFileBytes: isReady ? nil : session.preview?.fileBytes,
            theme: theme,
            isEditable: session.isEditable,
            allowsWritingTools: !session.isProtected,
            imageDirectory: reachesFolder ? session.url.deletingLastPathComponent() : nil,
            allowsRemoteImages: allowsRemoteImages,
            showsGoneImages: session.isDeleted,
            checksSpelling: checksSpelling,
            checksGrammar: checksGrammar,
            rereadGeneration: session.rereadGeneration,
            controller: controller
        ))
    }
}
