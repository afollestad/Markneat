import AppKit
import MarkneatEditorCore
import MarkneatKit
import SwiftUI

/// The rendered document in SwiftUI: `BlockListView` over `document`, re-shown whenever `generation` changes, except
/// when the change is the view's own edit coming back.
public struct MarkdownEditorView: NSViewRepresentable {
    let document: MarkdownDocument?
    /// Changes whenever `document` does; the document itself isn't compared, which would cost as much as it's large.
    let generation: Int
    /// `nil` when `document` is the whole file; for a large file's start while the rest parses (`DocumentSession.preview`),
    /// the whole file's size.
    let wholeFileBytes: Int?
    let theme: EditorTheme
    let isEditable: Bool
    /// The file's folder, which images' relative sources resolve in.
    let imageDirectory: URL?
    /// Whether the person let this document load images from the web.
    let allowsRemoteImages: Bool
    /// Whether blocks of prose check spelling, and grammar, as the person types.
    let checksSpelling: Bool
    let checksGrammar: Bool
    /// The last generation that only re-read the one before it (`DocumentSession.rereadGeneration`), which keeps undo.
    let rereadGeneration: Int?
    let controller: EditorController

    public init(
        document: MarkdownDocument?,
        generation: Int,
        wholeFileBytes: Int? = nil,
        theme: EditorTheme,
        isEditable: Bool = false,
        imageDirectory: URL? = nil,
        allowsRemoteImages: Bool = false,
        checksSpelling: Bool = false,
        checksGrammar: Bool = false,
        rereadGeneration: Int? = nil,
        controller: EditorController
    ) {
        self.document = document
        self.generation = generation
        self.rereadGeneration = rereadGeneration
        self.wholeFileBytes = wholeFileBytes
        self.theme = theme
        self.isEditable = isEditable
        self.imageDirectory = imageDirectory
        self.allowsRemoteImages = allowsRemoteImages
        self.checksSpelling = checksSpelling
        self.checksGrammar = checksGrammar
        self.controller = controller
    }

    public func makeNSView(context: Context) -> BlockListView {
        let view = BlockListView(theme: theme)
        view.isEditable = isEditable
        view.engine.setImageSource(directory: imageDirectory, allowsRemote: allowsRemoteImages)
        view.setDocument(document, wholeFileBytes: wholeFileBytes)
        context.coordinator.generation = generation
        controller.adopt(generation: generation)
        controller.attach(view.engine)
        controller.restorePlace(in: view.engine)
        // Once its file's controller is attached, whose ignored words the blocks shown take: before, each would be
        // checked again as it's attached.
        view.checkText(spelling: checksSpelling, grammar: checksGrammar)
        return view
    }

    public func updateNSView(_ view: BlockListView, context: Context) {
        view.setTheme(theme)
        view.checkText(spelling: checksSpelling, grammar: checksGrammar)
        let coordinator = context.coordinator
        // Another controller is another file, whose generations count from the start again: a match means nothing.
        if coordinator.controller !== controller {
            coordinator.controller.detach(view.engine)
            coordinator.controller = controller
            coordinator.generation = generation
            // The new file shows with its own folder's images, rendered once.
            view.engine.setImageSource(directory: imageDirectory, allowsRemote: allowsRemoteImages, renderingAgain: false)
            view.setDocument(document, keepingPlace: false, wholeFileBytes: wholeFileBytes)
            controller.adopt(generation: generation)
            controller.attach(view.engine)
            controller.restorePlace(in: view.engine)
        } else if coordinator.generation != generation {
            // What the view shows: the coordinator's lags behind the view's own commits and undos until this update.
            let shownGeneration = controller.documentGeneration
            coordinator.generation = generation
            // The view's own edit, committed through `EditorController.commit`, arrives here as a new generation of
            // the document it already shows, as does a document the app replaced, shown as it was (`showReplacement`).
            if let document, let shown = view.engine.document, document.leaves.isIdentical(to: shown.leaves) {
                view.engine.document = document
            } else {
                // A document the view wasn't shown as the app took it: the whole of a file whose start showed, or a
                // reload, which the history's steps don't fit; or a save the file read back differently from, which they
                // still do. Shown first, as `EditorController.show` does.
                view.setDocument(document, wholeFileBytes: wholeFileBytes)
                controller.takeUndo(from: shownGeneration, to: generation, reread: rereadGeneration)
            }
            // Only now: anything committed while the view swapped was made against the old blocks, and is refused.
            controller.documentGeneration = generation
        }
        view.isEditable = isEditable
        view.engine.setImageSource(directory: imageDirectory, allowsRemote: allowsRemoteImages)
        controller.attach(view.engine)
    }

    public static func dismantleNSView(_ view: BlockListView, coordinator: Coordinator) {
        coordinator.controller.detach(view.engine)
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(controller: controller)
    }

    public final class Coordinator {
        var controller: EditorController
        var generation = 0

        init(controller: EditorController) {
            self.controller = controller
        }
    }
}
