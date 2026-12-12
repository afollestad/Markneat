import AppKit
import MarkneatEditorCore
import MarkneatKit
import UniformTypeIdentifiers

/// Images pasted, dropped, or chosen into the document. Each is brought beside the file (`AssetImporter`: a file already
/// in its folder is pointed at, anything else copied into `assets`), then goes in as Markdown, `![name](source)`, where
/// a paste of that text would.
extension BlockListView {
    /// Whether `pasteboard` holds images rather than text, as `images(on:)` finds, without reading its image data,
    /// for a drag passing over: reading that would make the app it came from produce it again.
    static func holdsImages(_ pasteboard: NSPasteboard) -> Bool {
        if let files = imageFiles(on: pasteboard) {
            return !files.isEmpty
        }
        return holdsImageData(pasteboard.types ?? []) && pasteboard.string(forType: .string).map(isAddress) ?? true
    }

    /// Whether the drag `sender` brings images (`holdsImages(_:)`), worked out once a drag: reading its files' types
    /// at every move of a drag of many would cost as much each time.
    func dragHoldsImages(_ sender: any NSDraggingInfo) -> Bool {
        if let imageDrag, imageDrag.sequence == sender.draggingSequenceNumber {
            return imageDrag.holdsImages
        }
        let holds = Self.holdsImages(sender.draggingPasteboard)
        imageDrag = (sender.draggingSequenceNumber, holds)
        return holds
    }

    /// The images on `pasteboard`, when it holds images rather than text: image files, or image data with no rich text
    /// beside it, nor plain text but an address (an image copied in a browser may bring its own). `nil` otherwise, so
    /// text with pictures in it (a web page's) pastes as text, and so do files that aren't all images, as their names.
    static func images(on pasteboard: NSPasteboard) -> [ImageImport]? {
        if let files = imageFiles(on: pasteboard) {
            return files.isEmpty ? nil : files.map(ImageImport.file)
        }
        guard holdsImageData(pasteboard.types ?? []), pasteboard.string(forType: .string).map(isAddress) ?? true else {
            return nil
        }
        if let png = pasteboard.data(forType: .png) {
            return [.data(png, pathExtension: "png")]
        }
        if let jpeg = pasteboard.data(forType: NSPasteboard.PasteboardType(UTType.jpeg.identifier)) {
            return [.data(jpeg, pathExtension: "jpg")]
        }
        return pasteboard.data(forType: .tiff).map { [.tiff($0)] }
    }

    /// The files on `pasteboard` when there are any: all of them when every one is an image (through any symlink),
    /// and none otherwise, so one that isn't doesn't vanish: a paste puts in their names, and a drop is declined. `nil`
    /// with no files.
    private static func imageFiles(on pasteboard: NSPasteboard) -> [URL]? {
        guard let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
              !urls.isEmpty else {
            return nil
        }
        // A file reference URL (`/.file/id=…`) has no name to give the copy, nor a path to resolve.
        let files = urls.map { ($0 as NSURL).filePathURL ?? $0 }
        let images = files.allSatisfy { file in
            (try? file.resolvingSymlinksInPath().resourceValues(forKeys: [.contentTypeKey]))?.contentType?.conforms(to: .image) == true
        }
        return images ? files : []
    }

    /// Whether `text` is nothing but where the image beside it came from, as an image copied or dragged from a web page
    /// or a file brings: one address of any scheme (a web app's `blob:` and inline `data:` ones too), or on one line, a
    /// path or a name with an image's extension, spaces and all (a screenshot's).
    private static func isAddress(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return true
        }
        guard !trimmed.contains(where: \.isNewline) else {
            return false
        }
        let pathExtension = (trimmed as NSString).pathExtension
        if trimmed.hasPrefix("/") || trimmed.hasPrefix("~/")
            || !pathExtension.isEmpty && UTType(filenameExtension: pathExtension)?.conforms(to: .image) == true {
            return true
        }
        return !trimmed.contains(where: \.isWhitespace) && URL(string: trimmed)?.scheme != nil
    }

    private static func holdsImageData(_ types: [NSPasteboard.PasteboardType]) -> Bool {
        let rich: [NSPasteboard.PasteboardType] = [.html, .rtf, .rtfd, .fileURL]
        let images: [NSPasteboard.PasteboardType] = [.png, .tiff, NSPasteboard.PasteboardType(UTType.jpeg.identifier)]
        return !types.contains(where: rich.contains) && types.contains(where: images.contains)
    }

    /// Paste's images, as `paste(asPlainText:)` asks first: whether the pasteboard held images, pasted or not. Where
    /// images can't go (no folder to bring them to, or the paste starts at a divider), it pastes as it did before.
    func pasteImages() -> Bool {
        guard takesImages, let images = Self.images(on: pasteboard) else {
            return false
        }
        insert(images)
        return true
    }

    /// Image files chosen to go in at the caret (Insert ▸ Image…, the slash menu's Image).
    public func insertImages(_ files: [URL]) {
        insert(files.map(ImageImport.file))
    }

    /// Whether Insert ▸ Image… can put images where the caret is.
    var canInsertImages: Bool {
        takesImages && controller?.chooseImages != nil
    }

    /// Whether images can go where the caret is: in text (code would take their Markdown as code), a table cell's too, in
    /// a file with a folder to bring them to.
    var takesImages: Bool {
        guard isEditable, imageDirectory != nil, let document = engine.document,
              let target = pasteTarget(in: document) else {
            return false
        }
        return Self.takesImages(over: target, in: document)
    }

    /// Whether images pasted over `target` can go there: in text, a table cell's too.
    private static func takesImages(over target: (start: DocumentPosition, end: DocumentPosition), in document: MarkdownDocument) -> Bool {
        let kind = document.leaves[target.start.index].kind
        return BlockListEngine.isInline(kind) || (BlockListEngine.holdsCells(kind) && target.start.index == target.end.index)
    }

    /// Asks for image files and puts them in at the caret, if the view still shows the file asked about: shown afresh
    /// meanwhile (a save reading it back, a reload) it still is, and the caret is back where it was.
    func chooseImagesToInsert() {
        guard canInsertImages, let controller, let choose = controller.chooseImages else {
            NSSound.beep()
            return
        }
        Task { [weak self, weak controller] in
            let files = await choose()
            // Another file has another controller; a view put away keeps its last.
            guard let self, !files.isEmpty, let controller, self.controller === controller, controller.engine === engine else {
                return
            }
            insertImages(files)
        }
    }

    /// Brings `images` in and pastes their Markdown at the caret or over the selection, each its own paragraph, or in a
    /// table cell, its own line of the cell (the first joining the text at the caret, as a paragraph's does).
    ///
    /// They're copied off the main actor, which a large file, or one a cloud provider has to download first, would
    /// hold, after any brought in before: the app is given their `ImageImportProgress` at once
    /// (`EditorController.onImportingImages`), to show once they take a while and to stop. They go in at the caret
    /// once they're copied, over the selection only if it's still the one they were brought in over, unless the view
    /// shows another file by then. `nil` when they can't go in from the start; the task tells whether they did.
    ///
    /// `held`, a folder of clones `ImageIntake.held(_:outside:claim:)` made for them, goes once they've gone in, or not.
    @discardableResult
    func insert(_ images: [ImageImport], held: URL? = nil) -> Task<Bool, Never>? {
        let letGo = { held.map { try? FileManager.default.removeItem(at: $0) } }
        guard takesImages, let directory = imageDirectory, !images.isEmpty, let controller, let document = engine.document,
              let asked = pasteTarget(in: document) else {
            letGo()
            NSSound.beep()
            return nil
        }
        let progress = ImageImportProgress(count: images.count)
        controller.onImportingImages?(progress)
        let previous = imageImport
        let task = Task { [weak self] in
            defer {
                letGo()
                progress.finish()
            }
            _ = await previous?.value
            // Stopped while it waited its turn, or another file shown by then, or none, or the file moved to another
            // folder: nothing to bring them in for.
            guard !progress.copy.isCancelled, let self, shows(controller), imageDirectory == directory else {
                return false
            }
            let brought = await ImageIntake.bringIn(images, into: directory, claim: controller.assetClaim?(), progress: progress.copy)
            guard let brought else {
                if !progress.copy.isCancelled {
                    NSSound.beep()
                }
                return false
            }
            guard !progress.copy.isCancelled else {
                AssetImporter.discard(brought.map(\.imported))
                return false
            }
            return place(brought, from: directory, for: controller, over: asked)
        }
        imageImport = task
        return task
    }

    /// Pastes the images `brought` beside the document at the caret, as `insert(_:)` does once they're copied, if the
    /// view still shows the file of `controller` in `directory` and the caret is where images go; otherwise takes their
    /// copies back. They replace the selection only if it's still `asked`, the one they were brought in over: one
    /// made while they copied is the person's, and they go after it.
    private func place(
        _ brought: [BroughtImage], from directory: URL, for controller: EditorController,
        over asked: (start: DocumentPosition, end: DocumentPosition)
    ) -> Bool {
        let imported = brought.map(\.imported)
        // Taken back only when nothing points at them: an edit the app took that a reload then replaced may be in the file.
        let discard = { AssetImporter.discard(imported) }
        // Source mode shown meanwhile, or the file moved to another folder, where their sources would point elsewhere.
        guard shows(controller), imageDirectory == directory else {
            discard()
            NSSound.beep()
            return false
        }
        commitMarkedText()
        // The selection or caret while the document's text has the keyboard; with it moved on meanwhile (the find bar,
        // the sidebar, Esc selecting blocks whole), the caret the block that last had it keeps, not a find's match or the
        // blocks Esc selected, and the keyboard stays where it went.
        let hasKeyboard = engine.documentHasKeyboard
        let shown = hasKeyboard && engine.blockSelection == nil ? engine.document.flatMap(pasteTarget(in:)) : nil
        guard isEditable, let document = engine.document, var target = shown ?? engine.keyboardBlock.flatMap(engine.selectedRange(in:)) else {
            discard()
            NSSound.beep()
            return false
        }
        if target.start != target.end, target != asked {
            target = (target.end, target.end)
        }
        guard Self.takesImages(over: target, in: document) else {
            discard()
            NSSound.beep()
            return false
        }
        // Nor is a find match, shown while the keyboard was elsewhere, left selected at offsets the images shift.
        if target != asked || shown == nil {
            engine.selection = nil
        }
        for image in brought {
            // A file now where an earlier load found nothing: it loads afresh.
            if let reference = ImageReference(source: image.spec.source, relativeTo: directory) {
                engine.imageStore.forget(reference.key)
            }
        }
        let paragraphs = brought.map { MarkdownSerializer.markdown(of: $0.spec) }
        let fragment = DocumentFragment(markdown: paragraphs.joined(separator: "\n\n") + "\n")
        if BlockListEngine.holdsCells(document.leaves[target.start.index].kind) {
            return pasteIntoCell(target, fragment: fragment, named: "Insert Image", takingKeyboard: hasKeyboard, refused: discard)
        }
        return pasteFragment(fragment, named: "Insert Image", over: target, takingKeyboard: hasKeyboard, refused: discard)
    }

    /// Images dropped, put in at the caret the drop placed (`insert(_:)`). A file a drag hands over can be gone as the
    /// drag ends, before its copy gets to it (the screenshot thumbnail's is), so local ones are cloned first.
    @discardableResult
    func insertDropped(_ images: [ImageImport]) -> Task<Bool, Never>? {
        guard let directory = imageDirectory else {
            NSSound.beep()
            return nil
        }
        let (held, folder) = ImageIntake.held(images, outside: directory, claim: controller?.assetClaim?())
        return insert(held, held: folder)
    }

    /// Whether the view shows the file of `controller`.
    private func shows(_ controller: EditorController) -> Bool {
        self.controller === controller && controller.engine === engine
    }
}

extension TextBlockView {
    /// Images take drops too, from Finder or another app: they go in where the pointer is.
    override var acceptableDragTypes: [NSPasteboard.PasteboardType] {
        super.acceptableDragTypes + [.fileURL, .png, .tiff]
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        dropOperation(for: sender) ?? super.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        dropOperation(for: sender) ?? super.draggingUpdated(sender)
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let pasteboard = sender.draggingPasteboard
        guard takesImageDrops, let list, let images = BlockListView.images(on: pasteboard) else {
            // A file that isn't an image reaches here only through the types images added: it takes text, as before.
            return pasteboard.types?.contains(.string) == true && super.performDragOperation(sender)
        }
        let index = characterIndexForInsertion(at: convert(sender.draggingLocation, from: nil))
        window?.makeFirstResponder(self)
        setSelectedRange(NSRange(location: index, length: 0))
        return list.insertDropped(images) != nil
    }

    /// Images copy in; anything else that reached here only through the types images added is declined. `nil` leaves
    /// the drag to the text view, as text.
    private func dropOperation(for sender: any NSDraggingInfo) -> NSDragOperation? {
        let pasteboard = sender.draggingPasteboard
        if takesImageDrops, let list, list.dragHoldsImages(sender) {
            return .copy
        }
        return pasteboard.types?.contains(.string) == true ? nil : []
    }

    /// Whether this block takes dropped images: text that can change (a table cell's too, `isInline`), in a file with a
    /// folder to bring them to.
    private var takesImageDrops: Bool {
        isEditable && isInline && list?.imageDirectory != nil
    }
}
