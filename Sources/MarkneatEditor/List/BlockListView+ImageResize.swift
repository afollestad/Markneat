import AppKit
import MarkneatEditorCore
import MarkneatKit

/// Resizing images: the pointer over a loaded image in a paragraph, a heading, or an HTML block shown rendered shows an
/// outline and a corner handle (`ImageResizeOverlay`), and dragging the handle scales the image, keeping its shape, to
/// the size saving writes as an `<img width height>` tag (`MarkdownDocument.resizeImage`), as one undo step.
extension BlockListView {
    /// The narrowest an image can be made.
    static let minimumImageWidth: CGFloat = 16

    /// Shows the handle for the image under `point` (in the canvas), or hides it when there's none.
    func updateImageTarget(at point: NSPoint?) {
        guard let point, isEditable, imageOverlay?.preview == nil, let document = engine.document else {
            setImageTarget(nil)
            return
        }
        for block in engine.mounted.values where block.view.textBlock.frameInList.insetBy(dx: -8, dy: -8).contains(point) {
            let kind = document.leaves[block.leaf].kind
            let resizable = BlockListEngine.isInline(kind)
            ? block.view.isEditable
            : kind == .htmlBlock && engine.showsRendered(document.leaves[block.leaf])
            guard resizable, let target = imageTarget(in: block, at: point, document), canResize(target, kind: kind) else {
                continue
            }
            setImageTarget(target)
            return
        }
        setImageTarget(nil)
    }

    /// Finds the image under the pointer again once blocks have moved or been shown afresh (an edit, an undo, a
    /// scroll), so the outline never stays where an image was, or under a block mounted over it.
    package func refreshImageTarget() {
        #if DEBUG
        if controller?.showsImageHandle == true, imageOverlay?.preview == nil {
            showFirstImageHandle()
            return
        }
        #endif
        guard let overlay = imageOverlay, overlay.target != nil, overlay.preview == nil else {
            return
        }
        updateImageTarget(at: canvas.pointerInWindow.map { canvas.convert($0, from: nil) })
    }

    #if DEBUG
    /// The handle on the first loaded image on screen, for a demo's screenshot.
    private func showFirstImageHandle() {
        guard let document = engine.document else {
            return
        }
        for item in engine.mounted.keys.sorted() {
            guard let block = engine.mounted[item], let frame = Self.firstImageFrame(in: block.view.textBlock) else {
                continue
            }
            let point = block.view.textBlock.convert(NSPoint(x: frame.midX, y: frame.midY), to: canvas)
            if let target = imageTarget(in: block, at: point, document) {
                setImageTarget(target)
                return
            }
        }
    }

    private static func firstImageFrame(in view: TextBlockView) -> NSRect? {
        guard let storage = view.textStorage else {
            return nil
        }
        var found: NSRect?
        storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, range, stop in
            if let cell = (value as? NSTextAttachment)?.attachmentCell as? ImageCell, cell.naturalSize != nil {
                found = view.imageFrame(atCharacter: range.location)
                stop.pointee = ObjCBool(found != nil)
            }
        }
        return found
    }
    #endif

    /// Follows a drag of the handle, previewing the size, and resizes the image to it when the button comes up.
    func trackImageResize(from event: NSEvent) {
        guard imageOverlay?.target != nil, isEditable else {
            return
        }
        commitMarkedText()
        // The image as committing a composition left it, found again (`refreshImageTarget`): one that can no longer take
        // a size has no handle.
        guard let overlay = imageOverlay, let target = overlay.target, isEditable else {
            return
        }
        // The document takes the keyboard, as a press on its text would, so Undo reaches the resize.
        if !engine.documentHasKeyboard {
            window?.makeFirstResponder(canvas)
        }
        let start = canvas.convert(event.locationInWindow, from: nil)
        let aspect = target.rect.height / max(target.rect.width, 1)
        let pressedGeneration = engine.generation
        var width = target.rect.width
        followPress({ [self] event in
            guard event.type != .leftMouseUp, engine.generation == pressedGeneration else {
                return false
            }
            guard event.type != .periodic else {
                return true
            }
            let point = canvas.convert(event.locationInWindow, from: nil)
            // Whichever way the pointer went further sets the size, so a drag down grows it as a drag right does.
            let across = point.x - start.x
            let down = (point.y - start.y) / max(aspect, 0.01)
            let grown = target.rect.width + (abs(across) >= abs(down) ? across : down)
            width = min(max(grown, Self.minimumImageWidth), target.maxWidth).rounded()
            overlay.preview = NSRect(origin: target.rect.origin, size: CGSize(width: width, height: Self.height(width, aspect)))
            return true
        }, then: { [self] in
            overlay.preview = nil
            guard engine.generation == pressedGeneration, abs(width - target.rect.width) >= 1 else {
                return
            }
            resizeImage(target, width: Int(width), height: Int(Self.height(width, aspect)))
            updateImageTarget(at: canvas.convert(window?.mouseLocationOutsideOfEventStream ?? .zero, from: nil))
        })
    }

    /// Whether `target`'s image can take a size where it's written: in text, not where its tag would start an HTML block
    /// (`InlineContent.canResizeImage`).
    private func canResize(_ target: ImageResizeTarget, kind: LeafKind) -> Bool {
        guard target.htmlImage == nil else {
            return true
        }
        guard case .inline(let content) = engine.shownContent(of: target.leaf), let document = engine.document else {
            return false
        }
        return content.canResizeImage(at: target.offset, in: kind, opensTaskItem: document.opensTaskItem(at: target.leaf))
    }

    /// The height `width` makes at `aspect`, within what an image can be.
    private static func height(_ width: CGFloat, _ aspect: CGFloat) -> CGFloat {
        min(max((width * aspect).rounded(), 1), ImageDecoder.maxSide)
    }

    /// Gives the image `target` points at its new size, in the model. The keyboard, when the caret was in that block,
    /// stays on it (`keepKeyboard(at:)`), and blocks selected stay so: a resize moves no block. With no caret anywhere, an
    /// image in a block that can't hold one once it's resized (rendered HTML) selects its block, as redo does, and undo
    /// too where it couldn't before: the caret they otherwise leave at a block's start would show its source.
    func resizeImage(_ target: ImageResizeTarget, width: Int, height: Int) {
        guard let document = engine.document, target.leaf < document.leaves.count, document.leaves[target.leaf].id == target.block else {
            NSSound.beep()
            return
        }
        let caret = engine.caretPosition()
        let blocks = engine.blockSelection
        let alone = BlockSelection(anchor: target.leaf, focus: target.leaf)
        // What undo selects: the blocks selected, or with no caret, the image's block if it can't hold one as it is now.
        let noted = blocks ?? (caret == nil && !engine.holdsCaret(target.leaf) ? alone : nil)
        let resized: Bool
        if let number = target.htmlImage {
            var trial = document
            guard trial.resizeImage(number: number, source: target.source, inHTMLBlockAt: target.leaf, width: width, height: height) else {
                NSSound.beep()
                return
            }
            resized = engine.commitStructural(touching: target.leaf, named: "Resize Image", blocks: noted, changing: [target.leaf]) { document in
                document.resizeImage(number: number, source: target.source, inHTMLBlockAt: target.leaf, width: width, height: height)
            }
        } else {
            guard case .inline(let shown) = engine.shownContent(of: target.leaf), shown.image(at: target.offset)?.source == target.source else {
                NSSound.beep()
                return
            }
            resized = engine.commitStructural(touching: target.leaf, named: "Resize Image", blocks: noted, changing: [target.leaf]) { document in
                // The target's offset is in the view's offsets.
                engine.reconcile([target.leaf], in: &document)
                document.resizeImage(at: target.offset, inLeaf: target.leaf, width: width, height: height)
            }
        }
        guard resized else {
            return
        }
        if let caret, caret.index == target.leaf {
            keepKeyboard(at: caret)
        } else if engine.blockSelection == nil, let selected = blocks ?? (caret == nil && !engine.holdsCaret(target.leaf) ? alone : nil) {
            // Read again: an image alone in its paragraph is an HTML block now.
            selectBlocks(selected, revealing: false)
        }
    }

    /// After a resize in the caret's block, shown afresh: the caret goes back where it was, without scrolling to it
    /// (above a tall image, that would take the image from under the pointer), or, where the block no longer holds one
    /// (an image alone, now an HTML block's tag), the block is selected, as a click on a divider selects it. Either way,
    /// the next ↑ or ↓ starts from where the caret is now, as after any edit, not the column a run of them kept.
    private func keepKeyboard(at caret: DocumentPosition) {
        engine.stickyX = nil
        if engine.holdsCaret(caret.index) {
            engine.restoreCaret(at: caret)
        } else {
            selectBlocks(BlockSelection(anchor: caret.index, focus: caret.index), revealing: false)
        }
    }

    private func setImageTarget(_ target: ImageResizeTarget?) {
        guard let target else {
            if let overlay = imageOverlay, overlay.target != nil {
                overlay.target = nil
                overlay.removeFromSuperview()
            }
            return
        }
        let overlay = imageOverlay ?? {
            let made = ImageResizeOverlay()
            made.list = self
            made.autoresizingMask = [.width, .height]
            imageOverlay = made
            return made
        }()
        if overlay.superview !== canvas || canvas.subviews.last !== overlay {
            overlay.frame = canvas.bounds
            // Above every block, including any mounted since it last showed.
            canvas.addSubview(overlay, positioned: .above, relativeTo: nil)
        }
        overlay.target = target
    }

    /// The loaded image in `block` under `point`, with room around it for the handle.
    private func imageTarget(in block: MountedBlock, at point: NSPoint, _ document: MarkdownDocument) -> ImageResizeTarget? {
        let view = block.view.textBlock
        guard let storage = view.textStorage, let container = view.textContainer else {
            return nil
        }
        let isHTML = document.leaves[block.leaf].kind == .htmlBlock
        var found: ImageResizeTarget?
        var number = -1
        storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, range, stop in
            guard let cell = (value as? NSTextAttachment)?.attachmentCell as? ImageCell else {
                return
            }
            number += 1
            guard cell.naturalSize != nil, let frame = view.imageFrame(atCharacter: range.location) else {
                return
            }
            let rect = view.convert(frame, to: canvas)
            guard rect.insetBy(dx: -ImageResizeTarget.handleSide, dy: -ImageResizeTarget.handleSide).contains(point) else {
                return
            }
            found = ImageResizeTarget(
                rect: rect,
                leaf: block.leaf,
                block: document.leaves[block.leaf].id,
                offset: range.location,
                htmlImage: isHTML ? number : nil,
                source: cell.spec.source,
                maxWidth: max(container.size.width - 2 * container.lineFragmentPadding, Self.minimumImageWidth)
            )
            stop.pointee = true
        }
        return found
    }
}

extension TextBlockView {
    /// Where the attachment on character `index` is drawn, in the view; `nil` when it isn't laid out.
    func imageFrame(atCharacter index: Int) -> NSRect? {
        guard let layoutManager, let textStorage, index < textStorage.length else {
            return nil
        }
        let glyph = layoutManager.glyphIndexForCharacter(at: index)
        guard glyph < layoutManager.numberOfGlyphs else {
            return nil
        }
        let size = layoutManager.attachmentSize(forGlyphAt: glyph)
        guard size.width > 0, size.height > 0 else {
            return nil
        }
        let fragment = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        let location = layoutManager.location(forGlyphAt: glyph)
        let origin = textContainerOrigin
        // An image sits on the baseline, which `location` gives within its line.
        let bottom = origin.y + fragment.minY + location.y
        return NSRect(x: origin.x + fragment.minX + location.x, y: bottom - size.height, width: size.width, height: size.height)
    }
}
