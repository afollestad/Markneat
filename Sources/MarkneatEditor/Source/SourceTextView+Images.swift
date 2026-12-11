import AppKit
import MarkneatEditorCore
import MarkneatKit

/// Insert ▸ Image… in source mode: the files chosen are brought beside the file as the rendered view brings them
/// (`ImageIntake`), then their Markdown goes in at the caret.
extension SourceTextView {
    /// Whether Insert ▸ Image… can ask for images: the file has a folder to bring them to, and the app a panel to ask.
    var canChooseImages: Bool {
        isEditable && imageDirectory != nil && controller?.chooseImages != nil
    }

    /// Asks for image files and puts them in, if the view still shows the file asked about.
    func chooseImagesToInsert() {
        commitComposition()
        guard canChooseImages, let controller, let choose = controller.chooseImages, let (text, states) = lineStates(),
              SourceCommands.canInsert(.image, in: text, selection: selectedRange(), states: states) else {
            NSSound.beep()
            return
        }
        Task { [weak self, weak controller] in
            let files = await choose()
            // Another file has another controller; a view put away keeps its last.
            guard let self, !files.isEmpty, let controller, shows(controller) else {
                return
            }
            insertImages(files.map(ImageImport.file))
        }
    }

    /// Brings `images` in and puts their Markdown over the selection, each its own paragraph: off the main actor, with
    /// the app given their `ImageImportProgress` at once (`SourceEditorController.onImportingImages`). They replace the
    /// selection only if the text and selection are as they were; otherwise they go in at the caret. Their copies are
    /// taken back if they can't go in. The task tells whether they did; `nil` when they can't go in from the start.
    @discardableResult
    func insertImages(_ images: [ImageImport]) -> Task<Bool, Never>? {
        guard isEditable, let directory = imageDirectory, !images.isEmpty, let controller, let highlighter else {
            NSSound.beep()
            return nil
        }
        let progress = ImageImportProgress(count: images.count)
        controller.onImportingImages?(progress)
        let asked = (selection: selectedRange(), edits: highlighter.edits)
        let previous = imageImport
        let task = Task { [weak self] in
            defer { progress.finish() }
            // In the order they were chosen, and never two copies racing for one name in the folder.
            _ = await previous?.value
            // Stopped while it waited its turn, or another file shown by then, or none: nothing to bring them in for.
            guard !progress.copy.isCancelled, let self, shows(controller), imageDirectory == directory else {
                return false
            }
            let claim = controller.assetClaim?()
            guard let brought = await ImageIntake.bringIn(images, into: directory, claim: claim, progress: progress.copy) else {
                if !progress.copy.isCancelled {
                    NSSound.beep()
                }
                return false
            }
            let discard = { AssetImporter.discard(brought.map(\.imported)) }
            guard !progress.copy.isCancelled else {
                discard()
                return false
            }
            guard shows(controller), imageDirectory == directory, isEditable, let highlighter = self.highlighter else {
                discard()
                NSSound.beep()
                return false
            }
            commitComposition()
            var selection = selectedRange()
            if selection != asked.selection || highlighter.edits != asked.edits {
                selection = NSRange(location: NSMaxRange(selection), length: 0)
            }
            let markdown = brought.map { MarkdownSerializer.markdown(of: $0.spec) }
            guard let (text, states) = lineStates(),
                  let edit = SourceCommands.images(markdown, in: text, selection: selection, states: states) else {
                discard()
                NSSound.beep()
                return false
            }
            apply(edit, named: "Insert Image")
            return true
        }
        imageImport = task
        return task
    }

    /// Whether the view shows the file of `controller`.
    private func shows(_ controller: SourceEditorController) -> Bool {
        self.controller === controller && controller.textView === self
    }
}
