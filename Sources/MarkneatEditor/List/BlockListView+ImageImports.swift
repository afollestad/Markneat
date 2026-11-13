import AppKit
import MarkneatKit
import UniformTypeIdentifiers

/// Images pasted, dropped, or chosen into the document. Each is brought beside the file (`AssetImporter`: a file already
/// in its folder is pointed at, anything else copied into `assets`), then goes in as Markdown, `![name](source)`, where
/// a paste of that text would.
extension BlockListView {
    /// An image to bring in: a file, or image data with no file (a screenshot, an image copied in Preview).
    enum ImageImport: Equatable {
        case file(URL)
        case data(Data, pathExtension: String)
    }

    private static let imageFiles: [NSPasteboard.ReadingOptionKey: Any] = [
        .urlReadingFileURLsOnly: true,
        .urlReadingContentsConformToTypes: [UTType.image.identifier]
    ]

    /// Whether `pasteboard` holds images rather than text, by its types alone, for a drag passing over: reading the
    /// data would make the app it came from produce it again with every move.
    static func holdsImages(_ pasteboard: NSPasteboard) -> Bool {
        if pasteboard.canReadObject(forClasses: [NSURL.self], options: imageFiles) {
            return true
        }
        let types = pasteboard.types ?? []
        return holdsImageData(types)
    }

    /// The images on `pasteboard`, when it holds images rather than text: image files, or image data with no rich text
    /// beside it (an image copied in a browser may bring its address as plain text). `nil` otherwise, so text with
    /// pictures in it (a web page's) pastes as text.
    static func images(on pasteboard: NSPasteboard) -> [ImageImport]? {
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: imageFiles) as? [URL], !urls.isEmpty {
            return urls.map(ImageImport.file)
        }
        guard holdsImageData(pasteboard.types ?? []) else {
            return nil
        }
        if let png = pasteboard.data(forType: .png) {
            return [.data(png, pathExtension: "png")]
        }
        if let jpeg = pasteboard.data(forType: NSPasteboard.PasteboardType(UTType.jpeg.identifier)) {
            return [.data(jpeg, pathExtension: "jpg")]
        }
        // TIFF is what AppKit puts on the pasteboard; saved, it would be large and few renderers show it.
        if let tiff = pasteboard.data(forType: .tiff), let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            return [.data(png, pathExtension: "png")]
        }
        return nil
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

    /// Whether images can go where the caret is: in text (code would take their Markdown as code), in a file with a
    /// folder to bring them to.
    var takesImages: Bool {
        guard isEditable, imageDirectory != nil, let document,
              let target = selection.map({ $0.deletable(in: document) ?? ($0.start, $0.start) }) ?? selectedRange() else {
            return false
        }
        return Self.isInline(document.leaves[target.start.index].kind)
    }

    /// Asks for image files and puts them in at the caret, if the document is still the one asked about.
    func chooseImagesToInsert() {
        guard canInsertImages, let choose = controller?.chooseImages else {
            NSSound.beep()
            return
        }
        let asked = generation
        Task { [weak self] in
            let files = await choose()
            guard let self, !files.isEmpty, generation == asked else {
                return
            }
            insertImages(files)
        }
    }

    /// Brings `images` in and pastes their Markdown at the caret or over the selection, each its own paragraph.
    @discardableResult
    func insert(_ images: [ImageImport]) -> Bool {
        guard takesImages, let directory = imageDirectory, !images.isEmpty else {
            NSSound.beep()
            return false
        }
        var paragraphs: [String] = []
        for image in images {
            do {
                let spec = try Self.imported(image, into: directory)
                // A file now where an earlier load found nothing: it loads afresh.
                if let reference = ImageReference(source: spec.source, relativeTo: directory) {
                    imageStore.forget(reference.key)
                }
                paragraphs.append(MarkdownSerializer.markdown(of: spec))
            } catch {
                NSSound.beep()
                return false
            }
        }
        return pasteFragment(DocumentFragment(markdown: paragraphs.joined(separator: "\n\n") + "\n"), named: "Insert Image")
    }

    /// The image `image` becomes once it's beside the document: its source there, and its name as the description.
    private static func imported(_ image: ImageImport, into directory: URL) throws -> ImageSpec {
        switch image {
        case .file(let url):
            let source = try AssetImporter.importFile(url, into: directory)
            return ImageSpec(source: source, alt: url.deletingPathExtension().lastPathComponent)
        case let .data(data, pathExtension):
            let source = try AssetImporter.importData(data, named: "image", pathExtension: pathExtension, into: directory)
            return ImageSpec(source: source, alt: "")
        }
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
        return list.insert(images)
    }

    /// Images copy in; anything else that reached here only through the types images added is declined. `nil` leaves
    /// the drag to the text view, as text.
    private func dropOperation(for sender: any NSDraggingInfo) -> NSDragOperation? {
        let pasteboard = sender.draggingPasteboard
        if takesImageDrops, BlockListView.holdsImages(pasteboard) {
            return .copy
        }
        return pasteboard.types?.contains(.string) == true ? nil : []
    }

    /// Whether this block takes dropped images: text that can change, in a file with a folder to bring them to, and not a
    /// table row's (whose cells take none, `BlockListView.takesImages`).
    private var takesImageDrops: Bool {
        isEditable && isInline && tableLook == nil && list?.imageDirectory != nil
    }
}
