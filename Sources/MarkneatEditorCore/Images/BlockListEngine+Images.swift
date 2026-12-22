import MarkneatKit

/// Images in the list's blocks. Blocks render with `ImageCell`s that read each image's size from `ImageStore` as they're
/// laid out; a block shown with images starts them loading, and when one arrives, the mounted blocks showing it are laid
/// out again in place (their text, and any composition in it, untouched) with the place on screen kept.
extension BlockListEngine {
    /// Where images come from: the file's folder and whether it may load web images. A change renders every block again,
    /// as cells resolve sources and check permission as they're made; `renderingAgain` false leaves that to a document
    /// about to be shown in this one's place, so the old one isn't rendered for nothing (or a composition in it kept).
    package func setImageSource(directory: URL?, allowsRemote: Bool, renderingAgain: Bool = true) {
        guard directory != imageDirectory || allowsRemote != allowsRemoteImages else {
            return
        }
        imageDirectory = directory
        allowsRemoteImages = allowsRemote
        if renderingAgain {
            renderImagesAgain()
        }
    }

    /// Whether images whose files went still show (`GoneImageSwitch`).
    package var showsGoneImages: Bool {
        get {
            goneImages.isOn
        }
        set {
            guard newValue != goneImages.isOn else {
                return
            }
            goneImages.isOn = newValue
            for block in mounted.values {
                guard let storage = block.view.blockStorage else {
                    continue
                }
                storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, _, _ in
                    if let key = (AttachmentCell.of(value as? NSTextAttachment) as? ImageCell)?.key,
                       imageStore.image(for: key) == nil, imageStore.goneImage(for: key) != nil {
                        loadedImages.insert(key)
                    }
                }
            }
            layOutLoadedImages()
        }
    }

    private func renderImagesAgain() {
        guard document != nil else {
            return
        }
        // Re-showing its block would drop a composition.
        host.commitMarkedText()
        let anchor = captureAnchor(columnGeometry())
        renderCache.removeAll()
        // Columns are sized from their images too.
        tableColumnWidths.removeAll()
        tableSampling.removeAll()
        tableRowWidths.removeAll()
        prefetch?.cancel()
        prefetch = nil
        generation += 1
        tileBlocks(keeping: anchor)
    }

    /// Starts loading the images in a block just shown, `width` points wide, at the size each shows at, and reports a
    /// web image this document may not load yet.
    func noteImages(in text: NSAttributedString, width: CGFloat) {
        var blocksRemote = false
        let scale = host.displayScale
        let isLocked = controller?.noteKey?() != nil
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { value, _, _ in
            guard let cell = AttachmentCell.of(value as? NSTextAttachment) as? ImageCell else {
                return
            }
            if isLocked, case .remote(let url)? = cell.reference {
                ImageReads.keepPrivate([url])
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
    package func checkImagesAfresh() {
        let scale = host.displayScale
        for block in mounted.values {
            guard let storage = block.view.blockStorage else {
                continue
            }
            let width = Self.imageWidth(in: block.view.tableLook, width: block.width)
            storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, _, _ in
                (AttachmentCell.of(value as? NSTextAttachment) as? ImageCell)?.loadAfresh(fitting: width, scale: scale)
            }
        }
    }

    /// The image `key` finished loading (or failed): the mounted blocks showing it lay out again at its size, along with
    /// every other image loaded by then (`layOutLoadedImages()`), on the main actor's next turn. A paragraph of hundreds
    /// of images whose loads finish together lays out once, not once per image.
    package func imageDidLoad(key: String) {
        // A page laid out for print measured its images before it was paginated, and a height changing now would move
        // its page breaks.
        guard !isPrintLayout else {
            return
        }
        let isFirst = loadedImages.isEmpty
        loadedImages.insert(key)
        if isFirst {
            Task { @MainActor [weak self] in
                self?.layOutLoadedImages()
            }
        }
    }

    /// Lays out again, once each, the mounted blocks showing an image loaded since they last did (`loadedImages`), then
    /// tiles once if any grew or shrank, keeping the place on screen.
    package func layOutLoadedImages() {
        let keys = loadedImages
        loadedImages.removeAll()
        guard !keys.isEmpty, !mounted.isEmpty, !isPrintLayout else {
            return
        }
        let anchor = captureAnchor(columnGeometry())
        var changed = false
        for (item, block) in mounted {
            guard let storage = block.view.blockStorage, let layoutManager = block.view.blockLayoutManager else {
                continue
            }
            var ranges: [NSRange] = []
            storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
                if let key = (AttachmentCell.of(value as? NSTextAttachment) as? ImageCell)?.key, keys.contains(key) {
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
            if forgetTableColumns(ofRow: block) {
                // The table's columns, sized from the image's placeholder, size again; tiling refits its rows.
                changed = true
            }
            let measured = block.view.layOut(width: block.width)
            block.view.redrawWithoutLayout()
            // Usually its header gave the size already, and only its pixels arrived.
            guard abs(measured.height - block.height) > 0.25 else {
                continue
            }
            mounted[item]?.height = measured.height
            index.setMeasured(item: item, blockHeight: Double(measured.height), firstLine: Double(measured.firstLine))
            changed = true
        }
        if changed {
            tileBlocks(keeping: anchor)
        }
    }
}
