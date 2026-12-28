import MarkneatKit

/// Insert ▸ Image… in source mode: the files chosen are brought beside the file as the rendered view brings them
/// (`ImageIntake`), then their Markdown goes in at the caret.
extension SourceTextHosting {
    /// Whether Insert ▸ Image… can ask for images: the file has a folder to bring them to, and the app a panel to ask.
    package var canChooseImages: Bool {
        isEditable && imageDirectory != nil && controller?.chooseImages != nil
    }

    /// Asks for image files and puts them in, in the view showing the file by then.
    package func chooseImagesToInsert() {
        commitComposition()
        guard canChooseImages, let controller, let choose = controller.chooseImages, let (text, states) = lineStates(),
              SourceCommands.canInsert(.image, in: text, selection: sourceSelection, states: states) else {
            beep()
            return
        }
        controller.insertsUnderWay += 1
        Task { [weak controller] in
            defer { controller?.insertsUnderWay -= 1 }
            let chosen = await choose()
            guard !chosen.files.isEmpty, let host = controller?.shownHost else {
                ImageIntake.letGo(chosen.copies)
                if chosen.count > 0 {
                    controller?.onImagesRefused?(chosen.count)
                }
                return
            }
            host.insertImages(chosen.files.map(ImageImport.file), held: chosen.copies)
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
        controller.insertsUnderWay += 1
        controller.sketching = Task { [weak controller] in
            defer { controller?.insertsUnderWay -= 1 }
            guard let sketch = await draw(nil, width) else {
                return
            }
            guard let host = controller?.shownHost else {
                controller?.onImagesRefused?(1)
                return
            }
            _ = await host.insertImages([.sketch(sketch.png, size: sketch.size)], named: "Insert Sketch")?.value
        }
    }

    /// Opens the canvas on `draft`, drawn before the app ended, and puts its sketch in at the caret, or at the end of text
    /// not typed in yet.
    func resume(_ draft: SketchFile) {
        guard isEditable, imageDirectory != nil, let controller, let draw = controller.drawSketch else {
            beep()
            return
        }
        if !hasKeyboard {
            selectSource(NSRange(location: (string as NSString).length, length: 0))
        }
        controller.insertsUnderWay += 1
        controller.sketching = Task { [weak controller] in
            defer { controller?.insertsUnderWay -= 1 }
            guard let sketch = await draw(draft, draft.size.width) else {
                return
            }
            guard let host = controller?.shownHost else {
                controller?.onImagesRefused?(1)
                return
            }
            _ = await host.insertImages([.sketch(sketch.png, size: sketch.size)], named: "Insert Sketch")?.value
        }
    }

    /// Brings `images` in and puts their Markdown over the selection, each its own paragraph: off the main actor, with
    /// the app given their `ImageImportProgress` at once (`SourceEditorController.onImportingImages`). They replace the
    /// selection only if the text and selection are as they were; otherwise they go in at the caret, in the view showing
    /// the file by then. Their copies are taken back if they can't go in. The task tells whether they did; `nil` when they
    /// can't go in from the start. `held`, a folder of copies made for them, goes once they've gone in, or not. `name` is
    /// the undo step's.
    @discardableResult
    package func insertImages(_ images: [ImageImport], held: URL? = nil, named name: String = "Insert Image") -> Task<Bool, Never>? {
        guard isEditable, let directory = imageDirectory, !images.isEmpty, let controller, let highlighter else {
            ImageIntake.letGo(held)
            beep()
            controller?.onImagesRefused?(images.count)
            return nil
        }
        let progress = ImageImportProgress(count: images.count)
        controller.onImportingImages?(progress)
        let asked = (selection: sourceSelection, edits: highlighter.edits)
        let previous = controller.imageImport
        controller.insertsUnderWay += 1
        let task = Task { [weak self] in
            var wentIn = false
            defer {
                controller.insertsUnderWay -= 1
                ImageIntake.letGo(held)
                progress.finish()
                if !wentIn, !progress.copy.isCancelled {
                    controller.onImagesRefused?(images.count)
                }
            }
            // In the order they were chosen, and never two copies racing for one name in the folder.
            _ = await previous?.value
            // Stopped while it waited its turn, or another file shown by then, or none: nothing to bring them in for.
            guard !progress.copy.isCancelled, let host = controller.shownHost, host.imageDirectory == directory else {
                return false
            }
            let (claim, key) = (controller.assetClaim?(), controller.noteKey?())
            guard let brought = await ImageIntake.bringIn(images, into: directory, claim: claim, key: key, progress: progress.copy) else {
                if !progress.copy.isCancelled {
                    host.beep()
                }
                return false
            }
            guard !progress.copy.isCancelled else {
                AssetImporter.discard(brought.map(\.imported))
                return false
            }
            guard let shown = controller.shownHost, shown.imageDirectory == directory else {
                AssetImporter.discard(brought.map(\.imported))
                host.beep()
                return false
            }
            // Another view counts edits of its own.
            wentIn = shown.place(brought, over: shown === self ? asked : nil, named: name)
            return wentIn
        }
        controller.imageImport = task
        return task
    }

    /// Puts the Markdown of the images `brought` beside the file in at the caret, or over the selection while it and the
    /// text's `edits` are as `asked`; otherwise takes their copies back.
    private func place(_ brought: [BroughtImage], over asked: (selection: NSRange, edits: Int)?, named name: String) -> Bool {
        commitComposition()
        let selection = sourceSelection
        let isAsAsked = selection == asked?.selection && highlighter?.edits == asked?.edits
        let target = isAsAsked ? selection : NSRange(location: NSMaxRange(selection), length: 0)
        let markdown = brought.map { Self.markdown(of: $0) }
        guard isEditable, let (text, states) = lineStates(),
              let edit = SourceCommands.images(markdown, in: text, selection: target, states: states) else {
            AssetImporter.discard(brought.map(\.imported))
            beep()
            return false
        }
        apply(edit, named: name)
        return true
    }

    /// `image`'s Markdown, written at its size where it has one.
    private static func markdown(of image: BroughtImage) -> String {
        var spec = image.spec
        spec.width = image.size.map { Int($0.width.rounded()) }
        spec.height = image.size.map { Int($0.height.rounded()) }
        return MarkdownSerializer.markdown(of: spec)
    }
}

extension SourceEditorController {
    package func resumeSketch(_ draft: SketchFile) {
        shownHost?.resume(draft)
    }
}
