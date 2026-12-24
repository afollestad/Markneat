import MarkneatKit

/// Images pasted, dropped, or chosen into the document. Each is brought beside the file (`AssetImporter`: a file already
/// in its folder is pointed at, anything else copied into `assets`), then goes in as Markdown, `![name](source)`, where
/// a paste of that text would.
extension BlockListEngine {
    /// Puts the clipboard's images in at the caret, returning whether it held images rather than text; where they can't
    /// go (no folder to bring them to, or the paste starts at a divider), the paste goes on without them.
    func pasteImages() -> Bool {
        guard takesImages, let images = host.clipboard.images() else {
            return false
        }
        insert(images)
        return true
    }

    /// Whether Insert ▸ Image… can put images where the caret is.
    var canInsertImages: Bool {
        takesImages && controller?.chooseImages != nil
    }

    /// Whether images can go where the caret is: in text (code would take their Markdown as code), a table cell's too, in
    /// a file with a folder to bring them to.
    var takesImages: Bool {
        guard isEditable, imageDirectory != nil, let document, let target = pasteTarget(in: document) else {
            return false
        }
        return Self.takesImages(over: target, in: document)
    }

    /// Whether images dropped at `position` can go there, as `takesImages` decides for the caret.
    package func takesImages(at position: DocumentPosition) -> Bool {
        guard isEditable, imageDirectory != nil, let document, holdsCaret(position.index) else {
            return false
        }
        return Self.takesImages(over: (position, position), in: document)
    }

    /// Whether images pasted over `target` can go there: in text, a table cell's too.
    private static func takesImages(over target: (start: DocumentPosition, end: DocumentPosition), in document: MarkdownDocument) -> Bool {
        let kind = document.leaves[target.start.index].kind
        return isInline(kind) || (holdsCells(kind) && target.start.index == target.end.index)
    }

    /// Asks for image files and puts them in at the caret, in the list showing the file by then.
    func chooseImagesToInsert() {
        host.commitMarkedText()
        guard canInsertImages, let controller, let choose = controller.chooseImages else {
            host.beep()
            return
        }
        keepImagePlace()
        Task { [weak controller] in
            let chosen = await choose()
            guard let controller else {
                ImageIntake.letGo(chosen.copies)
                return
            }
            controller.insertAtImagePlace(chosen)
        }
    }

    /// Brings `images` in and pastes their Markdown at the caret or over the selection, each its own paragraph, or in a
    /// table cell, its own line of the cell (the first joining the text at the caret, as a paragraph's does).
    ///
    /// They're copied off the main actor, which a large file, or one a cloud provider has to download first, would
    /// hold, after any brought in before: the app is given their `ImageImportProgress` at once
    /// (`EditorController.onImportingImages`), to show once they take a while and to stop. They go in at the caret
    /// once they're copied, over the selection only if it's still the one they were brought in over, in the list showing
    /// the file by then, if one does. `nil` when they can't go in from the start; the task tells whether they did.
    ///
    /// `held`, a folder of copies made for them, goes once they've gone in, or not.
    /// `name` is the undo step's. `kept` is where they were asked for, for a list built afresh since, with no caret.
    @discardableResult
    package func insert(
        _ images: [ImageImport], held: URL? = nil, named name: String = "Insert Image", orAt kept: InsertPlace? = nil
    ) -> Task<Bool, Never>? {
        guard let directory = imageDirectory, !images.isEmpty, let controller, let place = openPlace(or: kept) else {
            ImageIntake.letGo(held)
            host.beep()
            controller?.onImagesRefused?(images.count)
            return nil
        }
        let progress = ImageImportProgress(count: images.count)
        controller.onImportingImages?(progress)
        let previous = controller.imageImport
        let task = Task {
            var wentIn = false
            defer {
                ImageIntake.letGo(held)
                progress.finish()
                if !wentIn, !progress.copy.isCancelled {
                    controller.onImagesRefused?(images.count)
                }
            }
            _ = await previous?.value
            // Stopped while it waited its turn, or another file shown by then, or none, or the file moved to another
            // folder: nothing to bring them in for. The host is held to beep, though it's put away meanwhile.
            guard !progress.copy.isCancelled, let engine = controller.shownEngine, let host = engine.host,
                  engine.imageDirectory == directory else {
                return false
            }
            let brought = await ImageIntake.bringIn(
                images, into: directory, claim: controller.assetClaim?(), key: controller.noteKey?(), progress: progress.copy
            )
            guard let brought else {
                if !progress.copy.isCancelled {
                    host.beep()
                }
                return false
            }
            guard !progress.copy.isCancelled else {
                AssetImporter.discard(brought.map(\.imported))
                return false
            }
            // Source mode shown meanwhile, or the file moved to another folder, where their sources would point elsewhere.
            // The host held, which the engine holds unowned: a view put away as they go in would be freed under it.
            guard let shown = controller.shownEngine, let shownHost = shown.host, shown.imageDirectory == directory else {
                AssetImporter.discard(brought.map(\.imported))
                host.beep()
                return false
            }
            wentIn = withExtendedLifetime(shownHost) {
                shown.place(brought, from: directory, at: place, named: name)
            }
            return wentIn
        }
        controller.imageImport = task
        return task
    }

    /// Where images asked for now go in (`insertPlace(or:)`); `nil` where they can't.
    private func openPlace(or kept: InsertPlace?) -> InsertPlace? {
        guard isEditable, let document, let place = insertPlace(or: kept), Self.takesImages(over: place.range, in: document) else {
            return nil
        }
        return place
    }

    /// Pastes the images `brought` beside the document into `directory`, at the caret, as `insert(_:held:named:orAt:)` does once
    /// they're copied, if it's where images go; otherwise takes their copies back. They replace the selection only if it's
    /// still the one at `place`, which they were brought in over: one made while they copied is the person's, and they go
    /// after it.
    private func place(_ brought: [BroughtImage], from directory: URL, at place: InsertPlace, named name: String) -> Bool {
        let imported = brought.map(\.imported)
        // Taken back only when nothing points at them: an edit the app took that a reload then replaced may be in the file.
        let discard = { AssetImporter.discard(imported) }
        host.commitMarkedText()
        // Where the keyboard went, it stays.
        let hasKeyboard = documentHasKeyboard
        guard isEditable, let document, let target = target(for: place, in: document) else {
            discard()
            host.beep()
            return false
        }
        guard Self.takesImages(over: target, in: document) else {
            discard()
            host.beep()
            return false
        }
        // Undo selects again what's selected now, which is for what they replace, not for a selection made since.
        if let shown = pasteTarget(in: document), shown != target {
            selection = nil
        }
        for image in brought {
            // A file now where an earlier load found nothing: it loads afresh.
            if let reference = ImageReference(source: image.spec.source, relativeTo: directory) {
                imageStore.forget(reference.key)
            }
        }
        let paragraphs = brought.map { MarkdownSerializer.markdown(of: $0.spec) }
        let fragment = DocumentFragment(markdown: paragraphs.joined(separator: "\n\n") + "\n")
        if Self.holdsCells(document.leaves[target.start.index].kind) {
            return pasteIntoCell(target, fragment: fragment, named: name, takingKeyboard: hasKeyboard, refused: discard)
        }
        guard let final = brought.last, let size = final.size else {
            return pasteFragment(fragment, named: name, over: target, takingKeyboard: hasKeyboard, refused: discard)
        }
        // Sized once it's in, in the form its block needs (`MarkdownDocument.resizeImage`); unsized where none can go.
        return pasteFragment(fragment, named: name, over: target, takingKeyboard: hasKeyboard, refused: discard) { document, end in
            let image = DocumentPosition(index: end.index, offset: end.offset - 1)
            guard case .inline(let content) = document.content(at: image.index), content.image(at: image.offset)?.source == final.spec.source else {
                return
            }
            document.resizeImage(at: image.offset, inLeaf: image.index, width: Int(size.width.rounded()), height: Int(size.height.rounded()))
        }
    }

    /// Images dropped, put in at the caret the drop placed (`insert(_:held:named:orAt:)`). A file a drag hands over can be gone as the
    /// drag ends, before its copy gets to it (the screenshot thumbnail's is), so local ones are cloned first.
    @discardableResult
    package func insertDropped(_ images: [ImageImport]) -> Task<Bool, Never>? {
        guard let directory = imageDirectory else {
            host.beep()
            return nil
        }
        let (held, folder) = ImageIntake.held(images, outside: directory, claim: controller?.assetClaim?())
        return insert(held, held: folder)
    }
}
