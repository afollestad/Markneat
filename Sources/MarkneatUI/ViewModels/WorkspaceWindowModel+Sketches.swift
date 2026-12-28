import Foundation
import MarkneatAppCore
import MarkneatEditorCore
import MarkneatKit

struct OpenCanvas {
    /// What its sketch is kept as (`SketchDrafts`).
    let draft: UUID
    /// The note it was opened over, which its window may have let go of as iOS takes the canvas with it.
    weak var session: DocumentSession?
}

/// The sketch on an open canvas, kept while the app is in the background and offered again should it have ended there.
extension WorkspaceWindowModel {
    func drawSketch(editing: SketchFile?, width: CGFloat) async -> SketchFile? {
        canvas = OpenCanvas(draft: editing?.draft ?? UUID(), session: document?.session)
        let drawn = await editor.system.drawSketch(editing: editing, width: width, in: hostWindow)
        if let drawn, drawn.isUnfinished {
            // In the background it's kept already, and went with its note since, whose moves and lock the session hasn't heard of.
            if !services.lifecycle.isInBackground {
                keep(drawn)
            }
        } else {
            canvas.map { services.sketchDrafts.remove($0.draft) }
        }
        canvas = nil
        return drawn?.isUnfinished == true ? nil : drawn
    }

    /// Says why Edit Sketch opened no canvas.
    func sketchRefused() {
        Task { [system = editor.system, window = hostWindow] in
            await system.showNotice(
                "Couldn't Open the Sketch",
                detail: "Its image can't be read, or no longer holds a drawing to edit.",
                in: window
            )
        }
    }

    package func keepSketch() {
        if canvas != nil {
            editor.system.openSketch(in: hostWindow).map(keep)
        }
    }

    private func keep(_ sketch: SketchFile) {
        guard let canvas, let session = canvas.session, !session.isProtected, let note = openFileRealPath else {
            return
        }
        services.sketchDrafts.keep(.init(id: canvas.draft, png: sketch.png, size: sketch.size, source: sketch.source), of: note)
    }

    /// Asks about the sketch kept for the note `document` shows, once that's loaded.
    func offerSketch(in document: OpenDocument) {
        guard let session = document.session, let note = openFileRealPath, services.sketchDrafts.draft(of: note) != nil else {
            return
        }
        Task { [weak self] in
            for await phase in Observations({ session.phase }) where phase == .ready || session.isProtected {
                break
            }
            // One that can't change is asked about once it can, as it opens again.
            guard let self, await isUncovered(document), let openFile, let note = openFileRealPath, session.isEditable, !session.isProtected,
                  services.sketchDrafts.draft(of: note) != nil else {
                return
            }
            confirmation = .resumeSketch(openFile)
        }
    }

    /// Waits until `document` is in sight with nothing over it, as iOS never shows a question raised under another alert;
    /// `false` once another note is open.
    private func isUncovered(_ document: OpenDocument) async -> Bool {
        let isWaiting = {
            self.document === document && (self.hidesEditor || self.showsErrors || self.sheet != nil || self.confirmation != nil)
        }
        repeat {
            for await waits in Observations({ isWaiting() }) where !waits {
                break
            }
            if let window = hostWindow, await !editor.system.sheetsClose(in: window) {
                return false
            }
        } while isWaiting()
        return self.document === document
    }

    /// Opens the canvas on the sketch kept for the open note.
    package func resumeSketch() {
        guard let document, let note = openFileRealPath, let draft = services.sketchDrafts.draft(of: note) else {
            return
        }
        var sketch = SketchFile(png: draft.png, size: draft.size)
        (sketch.source, sketch.draft) = (draft.source, draft.id)
        if showsSource {
            document.editor.resumeSketch(sketch)
        } else {
            document.renderedEditor.resumeSketch(sketch)
        }
    }

    package func discardSketch() {
        openFileRealPath.flatMap { services.sketchDrafts.draft(of: $0) }.map { services.sketchDrafts.remove($0.id) }
    }
}
