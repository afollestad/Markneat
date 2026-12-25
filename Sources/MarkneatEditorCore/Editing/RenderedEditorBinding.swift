import MarkneatKit

/// What the rendered view shows, as each app's SwiftUI wrapper of it (`MarkdownEditorView`) is given it.
/// `BlockListEngine.takeOver(from:showingItsDocument:)` has to hand on whatever of it an update sets in the engine.
package struct RenderedEditorInputs {
    package let document: MarkdownDocument?
    /// Changes whenever `document` does; the document itself isn't compared, which would cost as much as it's large.
    package let generation: Int
    /// `nil` when `document` is the whole file; for a large file's start while the rest parses (`DocumentSession.preview`),
    /// the whole file's size.
    package let wholeFileBytes: Int?
    package let theme: EditorTheme
    package var isEditable: Bool
    /// `BlockListEngine.allowsWritingTools`.
    package let allowsWritingTools: Bool
    /// The file's folder, which images' relative sources resolve in.
    package let imageDirectory: URL?
    /// Whether the person let this document load images from the web.
    package let allowsRemoteImages: Bool
    /// `BlockListEngine.showsGoneImages`.
    package let showsGoneImages: Bool
    /// Whether blocks of prose check spelling, and grammar, as the person types.
    package let checksSpelling: Bool
    package let checksGrammar: Bool
    /// The last generation that only re-read the one before it (`DocumentSession.rereadGeneration`), which keeps undo.
    package let rereadGeneration: Int?
    package let controller: EditorController

    package init(
        document: MarkdownDocument?,
        generation: Int,
        wholeFileBytes: Int? = nil,
        theme: EditorTheme,
        isEditable: Bool = false,
        allowsWritingTools: Bool,
        imageDirectory: URL? = nil,
        allowsRemoteImages: Bool = false,
        showsGoneImages: Bool = false,
        checksSpelling: Bool = false,
        checksGrammar: Bool = false,
        rereadGeneration: Int? = nil,
        controller: EditorController
    ) {
        self.document = document
        self.generation = generation
        self.wholeFileBytes = wholeFileBytes
        self.theme = theme
        self.isEditable = isEditable
        self.allowsWritingTools = allowsWritingTools
        self.imageDirectory = imageDirectory
        self.allowsRemoteImages = allowsRemoteImages
        self.showsGoneImages = showsGoneImages
        self.checksSpelling = checksSpelling
        self.checksGrammar = checksGrammar
        self.rereadGeneration = rereadGeneration
        self.controller = controller
    }
}

/// The coordinator of each app's SwiftUI wrapper of the rendered view: shows its inputs in the engine as SwiftUI makes and
/// updates it, re-showing the document whenever `generation` changes, except when the change is the view's own edit
/// coming back.
package final class RenderedEditorBinding {
    private var controller: EditorController
    private var generation = 0

    package init(controller: EditorController) {
        self.controller = controller
    }

    package func make(_ engine: BlockListEngine, showing inputs: RenderedEditorInputs) {
        engine.allowsWritingTools = inputs.allowsWritingTools
        engine.isEditable = inputs.isEditable
        engine.showsGoneImages = inputs.showsGoneImages
        engine.setImageSource(directory: inputs.imageDirectory, allowsRemote: inputs.allowsRemoteImages)
        engine.setDocument(inputs.document, wholeFileBytes: inputs.wholeFileBytes)
        generation = inputs.generation
        controller.attach(engine, adopting: inputs.generation)
        controller.restorePlace(in: engine)
    }

    package func update(_ engine: BlockListEngine, showing inputs: RenderedEditorInputs) {
        // SwiftUI also updates a view another has replaced, which may be going.
        guard inputs.controller.engine == nil || inputs.controller.engine === engine else {
            return
        }
        engine.setTheme(inputs.theme)
        // Before a locked file shows, and while a Writing Tools session this ends still has its own file's history.
        engine.allowsWritingTools = inputs.allowsWritingTools
        engine.showsGoneImages = inputs.showsGoneImages
        let controller = inputs.controller
        // Another controller is another file, whose generations count from the start again: a match means nothing.
        if self.controller !== controller {
            self.controller.detach(engine)
            self.controller = controller
            generation = inputs.generation
            // The new file shows with its own folder's images, rendered once.
            engine.setImageSource(directory: inputs.imageDirectory, allowsRemote: inputs.allowsRemoteImages, renderingAgain: false)
            engine.setDocument(inputs.document, keepingPlace: false, wholeFileBytes: inputs.wholeFileBytes)
            controller.attach(engine, adopting: inputs.generation)
            controller.restorePlace(in: engine)
        } else if generation != inputs.generation {
            // What the view shows: this binding's lags behind the view's own commits and undos until this update.
            let shownGeneration = controller.documentGeneration
            generation = inputs.generation
            // The view's own edit, committed through `EditorController.commit`, arrives here as a new generation of
            // the document it already shows, as does a document the app replaced, shown as it was (`showReplacement`).
            // Other leaves under the generation already shown are what a save read back, no different to look at: shown
            // afresh, they'd cost undo.
            if let document = inputs.document, let shown = engine.document, document.leaves.isIdentical(to: shown.leaves) {
                engine.document = document
            } else if shownGeneration != inputs.generation {
                // A document the view wasn't shown as the app took it: the whole of a file whose start showed, or a
                // reload, which the history's steps don't fit; or a save the file read back differently from, which they
                // still do. Shown first, as `EditorController.show` does.
                if inputs.document == nil {
                    controller.keepPlace(in: engine)
                }
                engine.setDocument(inputs.document, wholeFileBytes: inputs.wholeFileBytes)
                controller.takeUndo(from: shownGeneration, to: inputs.generation, reread: inputs.rereadGeneration)
            }
            // Only now: anything committed while the view swapped was made against the old blocks, and is refused.
            controller.documentGeneration = inputs.generation
        }
        engine.isEditable = inputs.isEditable
        engine.setImageSource(directory: inputs.imageDirectory, allowsRemote: inputs.allowsRemoteImages)
        controller.attach(engine)
    }

    package func dismantle(_ engine: BlockListEngine) {
        controller.detach(engine)
    }
}
