import MarkneatEditorCore
import MarkneatKit

extension OpenDocument {
    /// Routes the rendered view's edits to `session`, refused while they'd land on blocks it no longer has, and shows the
    /// view each document the session takes that the view didn't make.
    func connectEdits(to session: DocumentSession) {
        renderedEditor.acceptsEdits = { [weak session, weak renderedEditor] in
            guard let session, let renderedEditor else {
                return false
            }
            return session.isEditable && renderedEditor.documentGeneration == session.contentGeneration
        }
        renderedEditor.commit = { [weak session, weak renderedEditor] change, changesFile in
            guard let session, let renderedEditor, session.isEditable else {
                return nil
            }
            // The view's blocks are the document of the generation it last showed. A reload, or a save the file
            // read back differently from, has replaced them since; the edit's leaf indices would land on other
            // blocks, so it's refused and the view shows the document as it is (`acceptsEdits` says the same).
            guard renderedEditor.documentGeneration == session.contentGeneration else {
                // On the next turn, not inside the keystroke (or undo) that asked: that would recycle the view
                // AppKit is still editing.
                Task { @MainActor [weak session, weak renderedEditor] in
                    guard let session, let renderedEditor, renderedEditor.documentGeneration != session.contentGeneration else {
                        return
                    }
                    renderedEditor.show(session.document, generation: session.contentGeneration, reread: session.rereadGeneration)
                }
                return nil
            }
            session.edit(change, changesFile: changesFile())
            renderedEditor.documentGeneration = session.contentGeneration
            return session.document
        }
        session.onDocumentReplaced = { [weak session, weak renderedEditor] in
            guard let session, let renderedEditor else {
                return
            }
            renderedEditor.showReplacement(session.document, generation: session.contentGeneration, reread: session.rereadGeneration)
        }
    }
}
