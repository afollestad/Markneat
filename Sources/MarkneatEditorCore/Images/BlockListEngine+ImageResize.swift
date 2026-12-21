import MarkneatKit

/// Resizing images: the pointer over a loaded image in a paragraph, a heading, or an HTML block shown rendered shows an
/// outline and a corner handle (`BlockListHost.showImageTarget(_:)`), and dragging the handle scales the image, keeping
/// its shape, to the size saving writes as an `<img width height>` tag (`MarkdownDocument.resizeImage`), as one undo step.
extension BlockListEngine {
    /// The narrowest an image can be made.
    static let minimumImageWidth: CGFloat = 16

    /// Shows the handle for the image under `point` (in the canvas), or hides it when there's none.
    package func updateImageTarget(at point: CGPoint?) {
        guard imageResizePreview == nil else {
            setImageTarget(nil)
            return
        }
        setImageTarget(point.flatMap(resizableImage(at:)))
    }

    /// The image under `point` (in the canvas) that a drag of its handle can resize, with room around it for the handle.
    package func resizableImage(at point: CGPoint) -> ImageResizeTarget? {
        guard isEditable, let document else {
            return nil
        }
        for block in mounted.values where block.view.frameInList.insetBy(dx: -8, dy: -8).contains(point) {
            let kind = document.leaves[block.leaf].kind
            let resizable = Self.isInline(kind)
            ? block.view.isEditable
            : kind == .htmlBlock && showsRendered(document.leaves[block.leaf])
            if resizable, let target = imageTarget(in: block, at: point, document), canResize(target, kind: kind) {
                return target
            }
        }
        return nil
    }

    /// Finds the image under the pointer again once blocks have moved or been shown afresh (an edit, an undo, a
    /// scroll), so the outline never stays where an image was, or under a block mounted over it.
    func refreshImageTarget() {
        #if DEBUG
        if controller?.showsImageHandle == true, imageResizePreview == nil {
            showFirstImageHandle()
            return
        }
        #endif
        guard imageTarget != nil, imageResizePreview == nil else {
            return
        }
        updateImageTarget(at: host.pointer)
    }

    #if DEBUG
    /// The handle on the first loaded image on screen, for a demo's screenshot.
    private func showFirstImageHandle() {
        guard let document else {
            return
        }
        for item in mounted.keys.sorted() {
            guard let block = mounted[item], let frame = Self.firstImageFrame(in: block.view) else {
                continue
            }
            let point = block.view.canvasRect(fromView: CGRect(x: frame.midX, y: frame.midY, width: 0, height: 0)).origin
            if let target = imageTarget(in: block, at: point, document) {
                setImageTarget(target)
                return
            }
        }
    }

    private static func firstImageFrame(in view: any BlockTextHosting) -> CGRect? {
        guard let storage = view.blockStorage else {
            return nil
        }
        var found: CGRect?
        storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, range, stop in
            if let cell = AttachmentCell.of(value as? NSTextAttachment) as? ImageCell, cell.naturalSize != nil {
                found = view.imageFrame(atCharacter: range.location)
                stop.pointee = ObjCBool(found != nil)
            }
        }
        return found
    }
    #endif

    /// Starts a drag of the handle pressed at `start` (in the canvas), or `nil` when there's no image to resize.
    package func beginImageResize(at start: CGPoint) -> ImageResizeDrag? {
        guard imageTarget != nil, isEditable else {
            return nil
        }
        host.commitMarkedText()
        // The image as committing a composition left it, found again (`refreshImageTarget`): one that can no longer take
        // a size has no handle.
        guard let target = imageTarget, isEditable else {
            return nil
        }
        // The document takes the keyboard, as a press on its text would, so Undo reaches the resize.
        if !documentHasKeyboard {
            host.giveKeyboardToCanvas()
        }
        return ImageResizeDrag(target: target, start: start, generation: generation)
    }

    /// Previews the size the handle dragged to `point` gives (`nil` while it rests), returning false once the blocks
    /// were shown afresh under the drag, which ends it: the host still calls `endImageResize(_:)`, which alone clears the
    /// preview.
    package func dragImageResize(_ drag: inout ImageResizeDrag, to point: CGPoint?) -> Bool {
        guard generation == drag.generation else {
            return false
        }
        guard let point else {
            return true
        }
        let rect = drag.target.rect
        // Whichever way the pointer went further sets the size, so a drag down grows it as a drag right does.
        let across = point.x - drag.start.x
        let down = (point.y - drag.start.y) / max(drag.aspect, 0.01)
        let grown = rect.width + (abs(across) >= abs(down) ? across : down)
        drag.width = min(max(grown, Self.minimumImageWidth), drag.target.maxWidth).rounded()
        setImageResizePreview(CGRect(origin: rect.origin, size: CGSize(width: drag.width, height: Self.height(drag.width, drag.aspect))))
        return true
    }

    /// Resizes the image to the size `drag` came to, as the button comes up, returning whether it tried: the host then
    /// finds the image under the pointer, read afresh, as the resize may have moved the canvas under it.
    package func endImageResize(_ drag: ImageResizeDrag) -> Bool {
        setImageResizePreview(nil)
        guard generation == drag.generation, abs(drag.width - drag.target.rect.width) >= 1 else {
            return false
        }
        resizeImage(drag.target, width: Int(drag.width), height: Int(Self.height(drag.width, drag.aspect)))
        return true
    }

    /// Whether `target`'s image can take a size where it's written: in text, not where its tag would start an HTML block
    /// (`InlineContent.canResizeImage`).
    private func canResize(_ target: ImageResizeTarget, kind: LeafKind) -> Bool {
        guard target.htmlImage == nil else {
            return true
        }
        guard case .inline(let content) = shownContent(of: target.leaf), let document else {
            return false
        }
        return content.canResizeImage(at: target.offset, in: kind, opensTaskItem: document.opensTaskItem(at: target.leaf))
    }

    /// The height `width` makes at `aspect`, within what an image can be.
    private static func height(_ width: CGFloat, _ aspect: CGFloat) -> CGFloat {
        min(max((width * aspect).rounded(), 1), ImageReads.maxSide)
    }

    /// Gives the image `target` points at its new size, in the model (`commitImageEdit`).
    func resizeImage(_ target: ImageResizeTarget, width: Int, height: Int) {
        guard let document, target.leaf < document.leaves.count, document.leaves[target.leaf].id == target.block else {
            host.beep()
            return
        }
        if let number = target.htmlImage {
            var trial = document
            guard trial.resizeImage(number: number, source: target.source, inHTMLBlockAt: target.leaf, width: width, height: height) else {
                host.beep()
                return
            }
            commitImageEdit(ofLeaf: target.leaf, named: "Resize Image") { document in
                document.resizeImage(number: number, source: target.source, inHTMLBlockAt: target.leaf, width: width, height: height)
            }
        } else {
            guard case .inline(let shown) = shownContent(of: target.leaf), shown.image(at: target.offset)?.source == target.source else {
                host.beep()
                return
            }
            commitImageEdit(ofLeaf: target.leaf, named: "Resize Image") { document in
                // The target's offset is in the view's offsets.
                reconcile([target.leaf], in: &document)
                document.resizeImage(at: target.offset, inLeaf: target.leaf, width: width, height: height)
            }
        }
    }

    /// Commits `edit` of an image in leaf `leaf` as one undo step named `name`. The keyboard, when the caret was in that
    /// block, stays on it (`keepKeyboard(at:)`), and blocks selected stay so: the edit moves no block. With no caret
    /// anywhere, an image in a block that can't hold one once it's edited (rendered HTML) selects its block, as redo
    /// does, and undo too where it couldn't before: the caret they otherwise leave at a block's start would show its
    /// source. Returns whether it committed; `refused` runs only when the app refused it (`commitStructural`).
    @discardableResult
    func commitImageEdit(
        ofLeaf leaf: Int, named name: String, refused: (() -> Void)? = nil, _ edit: (inout MarkdownDocument) -> Void
    ) -> Bool {
        let caret = caretPosition()
        let blocks = blockSelection
        let alone = BlockSelection(anchor: leaf, focus: leaf)
        // What undo selects: the blocks selected, or with no caret, the image's block if it can't hold one as it is now.
        let noted = blocks ?? (caret == nil && !holdsCaret(leaf) ? alone : nil)
        guard commitStructural(touching: leaf, named: name, blocks: noted, changing: [leaf], refused: refused, edit) else {
            return false
        }
        if let caret, caret.index == leaf {
            keepKeyboard(at: caret)
        } else if blockSelection == nil, let selected = blocks ?? (caret == nil && !holdsCaret(leaf) ? alone : nil) {
            // Read again: an image alone in its paragraph is an HTML block now.
            selectBlocks(selected, revealing: false)
        }
        return true
    }

    /// After an image edit in the caret's block, shown afresh: the caret goes back where it was, without scrolling to it
    /// (above a tall image, that would take the image from under the pointer), or, where the block no longer holds one
    /// (an image alone, now an HTML block's tag), the block is selected, as a click on a divider selects it. Either way,
    /// the next ↑ or ↓ starts from where the caret is now, as after any edit, not the column a run of them kept.
    private func keepKeyboard(at caret: DocumentPosition) {
        stickyX = nil
        if holdsCaret(caret.index) {
            restoreCaret(at: caret)
        } else {
            selectBlocks(BlockSelection(anchor: caret.index, focus: caret.index), revealing: false)
        }
    }

    private func setImageTarget(_ target: ImageResizeTarget?) {
        guard target != nil || imageTarget != nil else {
            return
        }
        imageTarget = target
        host.showImageTarget(target)
    }

    private func setImageResizePreview(_ preview: CGRect?) {
        imageResizePreview = preview
        host.showImageResizePreview(preview)
    }

    /// The loaded image in `block` under `point`, with room around it for the handle.
    private func imageTarget(in block: MountedBlock, at point: CGPoint, _ document: MarkdownDocument) -> ImageResizeTarget? {
        var found: ImageResizeTarget?
        forEachImage(in: block, document) { target in
            guard target.rect.insetBy(dx: -ImageResizeTarget.handleSide, dy: -ImageResizeTarget.handleSide).contains(point) else {
                return false
            }
            found = target
            return true
        }
        // Only the one hit: a `data:` source parses whole, on every pointer move.
        if let source = found?.source {
            found?.isSketch = opensSketch(source)
        }
        return found
    }

    /// Calls `body` with each loaded image laid out in `block`, in order, until it returns true.
    func forEachImage(in block: MountedBlock, _ document: MarkdownDocument, _ body: (ImageResizeTarget) -> Bool) {
        let view = block.view
        guard let storage = view.blockStorage, let container = view.blockTextContainer else {
            return
        }
        let isHTML = document.leaves[block.leaf].kind == .htmlBlock
        var number = -1
        storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, range, stop in
            guard let cell = AttachmentCell.of(value as? NSTextAttachment) as? ImageCell else {
                return
            }
            number += 1
            guard cell.naturalSize != nil, let frame = view.imageFrame(atCharacter: range.location) else {
                return
            }
            let target = ImageResizeTarget(
                rect: view.canvasRect(fromView: frame),
                leaf: block.leaf,
                block: document.leaves[block.leaf].id,
                offset: range.location,
                htmlImage: isHTML ? number : nil,
                source: cell.spec.source,
                maxWidth: max(container.size.width - 2 * container.lineFragmentPadding, Self.minimumImageWidth)
            )
            stop.pointee = ObjCBool(body(target))
        }
    }
}

extension BlockTextHosting {
    /// Where the attachment on character `index` is drawn, in the view; `nil` when it isn't laid out.
    func imageFrame(atCharacter index: Int) -> CGRect? {
        guard let layoutManager = blockLayoutManager, let storage = blockStorage, index < storage.length else {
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
        // An image sits on the baseline, which `location` gives within its line.
        let bottom = textOrigin.y + fragment.minY + location.y
        return CGRect(x: textOrigin.x + fragment.minX + location.x, y: bottom - size.height, width: size.width, height: size.height)
    }
}

/// An image the pointer is over, in a block whose Markdown can change: its frame in the canvas, and what's needed to
/// find it in the model again.
package struct ImageResizeTarget: Equatable {
    package let rect: CGRect
    package let leaf: Int
    let block: BlockID
    /// The image's character, in the block's view.
    package let offset: Int
    /// In an HTML block shown rendered, which of its images this is, counting from 0; `nil` in a paragraph or heading.
    let htmlImage: Int?
    let source: String
    /// The widest the image can show in its block.
    let maxWidth: CGFloat
    /// Whether it's a sketch the app's canvas can reopen (`editSketch(_:)`), which its badge does.
    package var isSketch = false

    package static let handleSide: CGFloat = 10
    static let badgeSide: CGFloat = 24

    /// The handle at the image's bottom-right corner, which a drag resizes it from.
    package var handleRect: CGRect {
        CGRect(x: rect.maxX - Self.handleSide / 2, y: rect.maxY - Self.handleSide / 2, width: Self.handleSide, height: Self.handleSide)
    }

    /// A sketch's edit badge, inside the image beside the handle; none on one too small to hold it, where it would take
    /// clicks from the text around.
    package var badgeRect: CGRect? {
        guard isSketch, rect.width >= 3 * Self.badgeSide, rect.height >= 2 * Self.badgeSide else {
            return nil
        }
        return CGRect(x: rect.maxX - Self.badgeSide - 12, y: rect.maxY - Self.badgeSide - 6, width: Self.badgeSide, height: Self.badgeSide)
    }
}

/// A drag of an image's handle under way: the width it has come to.
package struct ImageResizeDrag {
    let target: ImageResizeTarget
    let start: CGPoint
    let generation: Int
    var width: CGFloat

    init(target: ImageResizeTarget, start: CGPoint, generation: Int) {
        self.target = target
        self.start = start
        self.generation = generation
        width = target.rect.width
    }

    var aspect: CGFloat {
        target.rect.height / max(target.rect.width, 1)
    }
}
