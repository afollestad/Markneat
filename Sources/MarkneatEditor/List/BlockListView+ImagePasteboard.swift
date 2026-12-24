import AppKit
import MarkneatEditorCore
import MarkneatKit
import UniformTypeIdentifiers

/// Reading images off a pasteboard, for a paste or a drop; `BlockListEngine+ImageImports.swift` brings them in.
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

    /// The text view refuses images, which it can't read itself (`readablePasteboardTypes`).
    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        dropOperation(for: sender) == .copy || super.prepareForDragOperation(sender)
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
        return list.engine.insertDropped(images) != nil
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
