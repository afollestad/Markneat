import AppKit
import MarkneatEditorCore
import MarkneatKit

/// Images in the list's blocks. Blocks render with `ImageCell`s that read each image's size from `ImageStore` as they're
/// laid out; a block shown with images starts them loading, and when one arrives, the mounted blocks showing it are laid
/// out again in place (their text, and any composition in it, untouched) with the place on screen kept.
extension BlockListView {
    /// Where images come from: the file's folder and whether it may load web images. A change renders every block again,
    /// as cells resolve sources and check permission as they're made; `renderingAgain` false leaves that to a document
    /// about to be shown in this one's place, so the old one isn't rendered for nothing (or a composition in it kept).
    public func setImageSource(directory: URL?, allowsRemote: Bool, renderingAgain: Bool = true) {
        guard directory != imageDirectory || allowsRemote != allowsRemoteImages else {
            return
        }
        engine.imageDirectory = directory
        engine.allowsRemoteImages = allowsRemote
        if renderingAgain {
            renderImagesAgain()
        }
    }

    private func renderImagesAgain() {
        guard engine.document != nil else {
            return
        }
        // Re-showing its block would drop a composition.
        commitMarkedText()
        let anchor = engine.captureAnchor(engine.columnGeometry())
        engine.renderCache.removeAll()
        // Columns are sized from their images too.
        engine.tableColumnWidths.removeAll()
        engine.tableSampling.removeAll()
        engine.tableRowWidths.removeAll()
        engine.prefetch?.cancel()
        engine.prefetch = nil
        engine.generation += 1
        engine.tileBlocks(keeping: anchor)
    }

    /// Starts loading the images in a block just shown, `width` points wide, at the size each shows at, and reports a
    /// web image this document may not load yet.
    package func noteImages(in text: NSAttributedString, width: CGFloat) {
        var blocksRemote = false
        let scale = window?.backingScaleFactor ?? 2
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { value, _, _ in
            guard let cell = (value as? NSTextAttachment)?.attachmentCell as? ImageCell else {
                return
            }
            cell.loadAfresh(fitting: width, scale: scale)
            blocksRemote = blocksRemote || cell.isBlocked
        }
        if blocksRemote {
            controller?.onBlockedRemoteImages?()
        }
    }

    /// Back from another app, where an image on screen may have been edited, added, or deleted: the mounted blocks'
    /// images check their files, as blocks shown afresh do (`ImageStore.load(_:key:afresh:side:fit:)`).
    @objc func applicationDidBecomeActive(_ notification: Notification) {
        let scale = window?.backingScaleFactor ?? 2
        for block in engine.mounted.values {
            guard let storage = block.view.textBlock.textStorage else {
                continue
            }
            let width = BlockListEngine.imageWidth(in: block.view.textBlock.tableLook, width: block.width)
            storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, _, _ in
                ((value as? NSTextAttachment)?.attachmentCell as? ImageCell)?.loadAfresh(fitting: width, scale: scale)
            }
        }
    }

    /// An image finished loading (or failed): the mounted blocks showing it lay out again at its size, along with every
    /// other image loaded by then (`layOutLoadedImages()`), on the main actor's next turn. A paragraph of hundreds of
    /// images whose loads finish together lays out once, not once per image.
    @objc func imageDidLoad(_ notification: Notification) {
        // A page laid out for print measured its images before it was paginated, and a height changing now would move
        // its page breaks.
        guard let key = notification.userInfo?[ImageStore.keyInfo] as? String, !engine.isPrintLayout else {
            return
        }
        let isFirst = engine.loadedImages.isEmpty
        engine.loadedImages.insert(key)
        if isFirst {
            Task { @MainActor [weak self] in
                self?.layOutLoadedImages()
            }
        }
    }

    /// Lays out again, once each, the mounted blocks showing an image loaded since they last did (`loadedImages`), then
    /// tiles once if any grew or shrank, keeping the place on screen.
    func layOutLoadedImages() {
        let keys = engine.loadedImages
        engine.loadedImages.removeAll()
        guard !keys.isEmpty, !engine.mounted.isEmpty, !engine.isPrintLayout else {
            return
        }
        let anchor = engine.captureAnchor(engine.columnGeometry())
        var changed = false
        for (item, block) in engine.mounted {
            guard let storage = block.view.textBlock.textStorage, let layoutManager = block.view.textBlock.layoutManager else {
                continue
            }
            var ranges: [NSRange] = []
            storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
                if let key = ((value as? NSTextAttachment)?.attachmentCell as? ImageCell)?.key, keys.contains(key) {
                    ranges.append(range)
                }
            }
            guard !ranges.isEmpty else {
                continue
            }
            for range in ranges {
                layoutManager.invalidateLayout(forCharacterRange: range, actualCharacterRange: nil)
                layoutManager.invalidateDisplay(forCharacterRange: range)
            }
            if engine.forgetTableColumns(ofRow: block) {
                // The table's columns, sized from the image's placeholder, size again; tiling refits its rows.
                changed = true
            }
            let measured = block.view.textBlock.layOut(width: block.width)
            block.view.textBlock.needsDisplay = true
            // Usually its header gave the size already, and only its pixels arrived.
            guard abs(measured.height - block.height) > 0.25 else {
                continue
            }
            engine.mounted[item]?.height = measured.height
            engine.index.setMeasured(item: item, blockHeight: Double(measured.height), firstLine: Double(measured.firstLine))
            changed = true
        }
        if changed {
            engine.tileBlocks(keeping: anchor)
        }
    }
}
