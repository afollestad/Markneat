import MarkneatKit

/// Insert ▸ Image… in source mode: the files chosen are brought beside the file as the rendered view brings them
/// (`ImageIntake`), then their Markdown goes in at the caret.
extension SourceTextHosting {
    /// Whether Insert ▸ Image… can ask for images: the file has a folder to bring them to, and the app a panel to ask.
    package var canChooseImages: Bool {
        isEditable && imageDirectory != nil && controller?.chooseImages != nil
    }

    /// Asks for image files and puts them in, if the view still shows the file asked about.
    package func chooseImagesToInsert() {
        commitComposition()
        guard canChooseImages, let controller, let choose = controller.chooseImages, let (text, states) = lineStates(),
              SourceCommands.canInsert(.image, in: text, selection: sourceSelection, states: states) else {
            beep()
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

    /// Whether Insert ▸ Sketch… can open the canvas: the file has a folder to bring the sketch to, and the app a canvas.
    package var canDrawSketch: Bool {
        isEditable && imageDirectory != nil && controller?.drawSketch != nil
    }

    /// Opens the canvas on a new sketch as wide as the text, at most the readable column, and puts it in, in the view
    /// showing the file once the canvas closes.
    package func drawSketchToInsert() {
        commitComposition()
        guard canDrawSketch, let controller, let draw = controller.drawSketch, let (text, states) = lineStates(),
              SourceCommands.canInsert(.sketch, in: text, selection: sourceSelection, states: states) else {
            beep()
            return
        }
        let readable = EditorMetrics.readableColumnWidth
        let width = sourceTextWidth > 0 ? min(sourceTextWidth, readable) : readable
        let selection = sourceSelection
        Task { [weak self, weak controller] in
            guard let sketch = await draw(nil, width), let host = controller?.host else {
                return
            }
            // A view built afresh while the canvas was out has a selection of its own.
            if host !== self, NSMaxRange(selection) <= (host.string as NSString).length {
                host.selectSource(selection)
            }
            host.insertImages([.sketch(sketch.png, size: sketch.size)], named: "Insert Sketch")
        }
    }

    /// Brings `images` in and puts their Markdown over the selection, each its own paragraph: off the main actor, with
    /// the app given their `ImageImportProgress` at once (`SourceEditorController.onImportingImages`). They replace the
    /// selection only if the text and selection are as they were; otherwise they go in at the caret. Their copies are
    /// taken back if they can't go in. The task tells whether they did; `nil` when they can't go in from the start.
    /// `name` is the undo step's.
    @discardableResult
    package func insertImages(_ images: [ImageImport], named name: String = "Insert Image") -> Task<Bool, Never>? {
        guard isEditable, let directory = imageDirectory, !images.isEmpty, let controller, let highlighter else {
            beep()
            return nil
        }
        let progress = ImageImportProgress(count: images.count)
        controller.onImportingImages?(progress)
        let asked = (selection: sourceSelection, edits: highlighter.edits)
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
                    beep()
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
                beep()
                return false
            }
            commitComposition()
            var selection = sourceSelection
            if selection != asked.selection || highlighter.edits != asked.edits {
                selection = NSRange(location: NSMaxRange(selection), length: 0)
            }
            let markdown = brought.map { Self.markdown(of: $0) }
            guard let (text, states) = lineStates(),
                  let edit = SourceCommands.images(markdown, in: text, selection: selection, states: states) else {
                discard()
                beep()
                return false
            }
            apply(edit, named: name)
            return true
        }
        imageImport = task
        return task
    }

    /// `image`'s Markdown, written at its size where it has one.
    private static func markdown(of image: BroughtImage) -> String {
        var spec = image.spec
        spec.width = image.size.map { Int($0.width.rounded()) }
        spec.height = image.size.map { Int($0.height.rounded()) }
        return MarkdownSerializer.markdown(of: spec)
    }

    /// Whether the view shows the file of `controller`.
    private func shows(_ controller: SourceEditorController) -> Bool {
        self.controller === controller && controller.host === self
    }
}
