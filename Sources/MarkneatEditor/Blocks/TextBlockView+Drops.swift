import AppKit
import MarkneatEditorCore

/// Drops into a block, where the pointer is: images, the note's own text, and text from elsewhere. AppKit answers the drag
/// as it passes over, which is what draws the caret where it would land; the edit is the list's, one undo step.
extension TextBlockView {
    override var acceptableDragTypes: [NSPasteboard.PasteboardType] {
        super.acceptableDragTypes + [.fileURL, .png, .tiff]
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        asking(about: sender) { super.draggingEntered(sender) } ?? []
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        asking(about: sender) { super.draggingUpdated(sender) } ?? []
    }

    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        asking(about: sender) { super.prepareForDragOperation(sender) } ?? false
    }

    /// Images are read by the list, not the text view (`readablePasteboardTypes`), so it's told they're text: it
    /// refuses a drag it can't read.
    override func preferredPasteboardType(
        from availableTypes: [NSPasteboard.PasteboardType], restrictedToTypesFrom allowedTypes: [NSPasteboard.PasteboardType]?
    ) -> NSPasteboard.PasteboardType? {
        isAskedAboutImages
            ? readablePasteboardTypes.first
            : super.preferredPasteboardType(from: availableTypes, restrictedToTypesFrom: allowedTypes)
    }

    /// The note's own text moves from block to block, as AppKit moves it within one: each block is a text view of its own,
    /// which takes another's text as from outside, to copy.
    override func dragOperation(for dragInfo: any NSDraggingInfo, type: NSPasteboard.PasteboardType) -> NSDragOperation {
        // Asked for images too: `super` is what puts the caret where they would land.
        let operation = super.dragOperation(for: dragInfo, type: type)
        if isAskedAboutImages {
            return .copy
        }
        return operation == .copy && movesOwnText(dragInfo) ? .generic : operation
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let pasteboard = sender.draggingPasteboard
        let location = characterIndexForInsertion(at: convert(sender.draggingLocation, from: nil))
        if takesImageDrops, let list, let images = BlockListView.images(on: pasteboard) {
            window?.makeFirstResponder(self)
            setSelectedRange(NSRange(location: location, length: 0))
            return list.engine.insertDropped(images) != nil
        }
        guard isEditable, let engine = list?.engine, let text = pasteboard.string(forType: .string),
              let pointed = engine.position(at: location, in: self) else {
            return false
        }
        let place = engine.commitMarkedText(carrying: pointed).position
        if isOwnText(sender) {
            return engine.dropSelection(as: text, at: place, moving: movesOwnText(sender))
        }
        return engine.dropText(text, html: pasteboard.string(forType: .html), at: place)
    }

    /// What `answer`, the text view's own, says of the drag `sender`; `nil` for one that brings neither images this block
    /// takes nor text. Other files are declined, rather than put in as the name or address beside them.
    private func asking<Answer>(about sender: any NSDraggingInfo, _ answer: () -> Answer) -> Answer? {
        let bringsImages = takesImageDrops && list?.dragHoldsImages(sender) == true
        let types = sender.draggingPasteboard.types ?? []
        guard bringsImages || types.contains(.string) && !types.contains(.fileURL) else {
            return nil
        }
        isAskedAboutImages = bringsImages
        defer { isAskedAboutImages = false }
        return answer()
    }

    /// Whether `sender` drags the text selected in one of this list's blocks.
    private func isOwnText(_ sender: any NSDraggingInfo) -> Bool {
        guard let source = sender.draggingSource as? TextBlockView, let list else {
            return false
        }
        return source.list === list && list.keyboardView === source
    }

    /// Whether dropping `sender` would take the note's own text from where it is: a text view offers its move as
    /// `.generic`, and only a copy with Option held.
    private func movesOwnText(_ sender: any NSDraggingInfo) -> Bool {
        isOwnText(sender) && sender.draggingSourceOperationMask.contains(.generic)
    }

    /// Whether this block takes dropped images: text that can change (a table cell's too, `isInline`), in a file with a
    /// folder to bring them to.
    private var takesImageDrops: Bool {
        isEditable && isInline && list?.imageDirectory != nil
    }
}
