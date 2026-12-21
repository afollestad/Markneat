import MarkneatKit

/// A list laid out for print (`isPrintLayout`): every item measured at the page's width before pages are cut, with the
/// images its blocks show loaded, since a page draws blocks nobody scrolled to.
extension BlockListEngine {
    /// Items measured per trip off the main actor: big enough to keep the trips few, small enough to stop soon when
    /// cancelled.
    private static let printMeasureRun = 256
    /// Images loaded for print at once: a web image that doesn't answer takes 30 seconds to give up on, and one after
    /// another, a few would hold the print up for minutes.
    private static let printImageLoads = 6

    /// Measures every item and loads every image, then cuts the layout into pages `height` tall, keeping block `rule` (the
    /// one above the footnotes) with what follows. Reports the share done; throws `CancellationError` when its task is
    /// cancelled. Returns the images too, which the caller holds until the pages are drawn (`measureEverything(progress:)`).
    package func layOutPages(
        height: CGFloat,
        keepingWithNext rule: BlockID?,
        progress: (Double) -> Void
    ) async throws -> (pages: [Range<CGFloat>], images: [DecodedImage]) {
        let images = try await measureEverything { progress(0.9 * $0) }
        guard let document, index.count > 0 else {
            return ([], images)
        }
        let items = await Self.printItems(of: index, in: document, keepingWithNext: rule)
        try Task.checkCancellation()
        let breaking = items.indices.filter { PrintPagination.breaksBetweenLines(items[$0], pageHeight: height) }
        let lines = try await lineBottoms(ofItems: breaking)
        let pages = await Self.paginate(items, pageHeight: height, lineBottoms: lines)
        try Task.checkCancellation()
        return (pages, images)
    }

    /// `layOutPages(height:keepingWithNext:progress:)` again, on the main actor, with the images it loaded. Every block is
    /// measured again first when the width changed (`remeasuring`): about a second per megabyte (debug).
    package func layOutPagesNow(height: CGFloat, keepingWithNext rule: BlockID?, remeasuring: Bool) -> [Range<CGFloat>] {
        if remeasuring {
            measureEverythingNow()
        }
        guard let document, index.count > 0 else {
            return []
        }
        let items = Self.printItemsNow(of: index, in: document, keepingWithNext: rule)
        let breaking = items.indices.filter { PrintPagination.breaksBetweenLines(items[$0], pageHeight: height) }
        let lines = lineBottomsNow(ofItems: breaking)
        return PrintPagination.pages(count: items.count, item: { items[$0] }, pageHeight: height, lineBottoms: { lines[$0] ?? [] })
    }

    @concurrent
    private static func paginate(_ items: [PrintPagination.Item], pageHeight: CGFloat, lineBottoms: [Int: [CGFloat]]) async -> [Range<CGFloat>] {
        PrintPagination.pages(count: items.count, item: { items[$0] }, pageHeight: pageHeight, lineBottoms: { lineBottoms[$0] ?? [] })
    }

    /// Measures every item, a run at a time off the main actor (those the list mounted as it took the document too, for
    /// the images they show), then loads the images any of them show and measures those items again at their images'
    /// sizes (a web image's comes only with it), with every row of a table one is in (`withTheirTables(_:in:)`). The
    /// blocks mounted so far are shown afresh by the pages that draw them, at those sizes. Reports the share done; throws
    /// `CancellationError` when its task is cancelled.
    ///
    /// Returns the images, which the caller holds until the pages are drawn: the store's cache may let go of any of them
    /// as the rest load (`ImageStore.loadNow(_:)`), and a page would draw a placeholder for it.
    private func measureEverything(progress: (Double) -> Void) async throws -> [DecodedImage] {
        guard let document, index.count > 0 else {
            return []
        }
        let geometry = columnGeometry()
        if abs(index.width - Double(geometry.width)) > 0.25 {
            index.width = Double(geometry.width)
        }
        let count = index.count
        var withImages: [Int] = []
        var references: Set<ImageReference> = []
        var start = 0
        while start < count {
            try Task.checkCancellation()
            let measured = await measureForPrint(Array(start..<min(start + Self.printMeasureRun, count)), document, geometry)
            apply(measured)
            withImages += measured.itemsWithImages
            references.formUnion(measured.images)
            start += Self.printMeasureRun
            // Images and their blocks take the last tenth.
            progress(0.9 * Double(min(start, count)) / Double(count))
        }
        let images = try await loadForPrint(Array(references)) { progress(0.9 + 0.1 * $0) }
        // From here on the pages are cut around these sizes, which another window showing an image afresh mustn't change
        // (`ImageStore.load(_:key:afresh:side:fit:)`); blocks rendered so far drew from the shared store.
        imageStore = imageStore.snapshot(of: references)
        renderCache.removeAll()
        if !withImages.isEmpty {
            apply(await measureForPrint(withTheirTables(withImages, in: document), document, geometry))
        }
        try Task.checkCancellation()
        generation += 1
        unmountAll()
        progress(1)
        return images
    }

    /// Measures every item again, on the main actor, at the width the list has now. The images are loaded and held since
    /// `measureEverything(progress:)`, so their sizes are known.
    func measureEverythingNow() {
        guard let document, index.count > 0 else {
            return
        }
        let geometry = columnGeometry()
        if abs(index.width - Double(geometry.width)) > 0.25 {
            index.width = Double(geometry.width)
        }
        let requests = (0..<index.count).map { prefetchRequest(for: $0, document, geometry) }
        apply(Self.measuredForPrint(requests, in: document, theme: theme, images: imageContext))
        generation += 1
        unmountAll()
        // The new width marked every table resized (`matchIndexWidth`), but every row was just measured in it.
        columnChanges = TableColumnChanges()
    }

    /// Loads `references`, `printImageLoads` at a time, reporting the share loaded. Returns those that loaded.
    private func loadForPrint(_ references: [ImageReference], progress: (Double) -> Void) async throws -> [DecodedImage] {
        let store = imageStore
        var loaded: [DecodedImage] = []
        await withTaskGroup(of: DecodedImage?.self) { group in
            var next = 0
            while next < min(Self.printImageLoads, references.count) {
                let reference = references[next]
                group.addTask { await store.loadNow(reference) }
                next += 1
            }
            var done = 0
            for await decoded in group {
                if let decoded {
                    loaded.append(decoded)
                }
                done += 1
                progress(Double(done) / Double(references.count))
                if next < references.count, !Task.isCancelled {
                    let reference = references[next]
                    group.addTask { await store.loadNow(reference) }
                    next += 1
                }
            }
        }
        try Task.checkCancellation()
        return loaded
    }

    /// How far the widest number of `document`'s top-level ordered lists reaches past the column's leading edge, with
    /// `theme`'s fonts: nothing while an item's indent holds it, as it does one digit in most fonts, and a digit's width
    /// or so from 10 on, as a long list's last items and a document's tenth footnote are numbered
    /// (`MarkdownDocument.gatheringFootnotes()`), by the room `chrome(for:slotTop:frame:geometry:)` places a marker in.
    /// A list inside a quote or an item has that one's indent for it.
    package static func markerOverhang(in document: MarkdownDocument, theme: EditorTheme) -> CGFloat {
        var largest = 0
        var delimiter = UInt8(ascii: ".")
        var counts: [UInt64: Int] = [:]
        var last: UInt64?
        for leaf in document.leaves {
            guard case .listItem(let item) = leaf.containers.frames.first, case let .ordered(start, _, mark) = item.marker else {
                last = nil
                continue
            }
            if item.itemID != last {
                let count = counts[item.listID, default: 0] + 1
                counts[item.listID] = count
                if start + count - 1 >= largest {
                    (largest, delimiter) = (start + count - 1, mark)
                }
            }
            last = item.itemID
        }
        guard !counts.isEmpty else {
            return 0
        }
        // Zeros stand in for the widest number with that many digits: 0 is a font's widest digit, or near it.
        let widest = String(repeating: "0", count: String(largest).count) + String(UnicodeScalar(delimiter))
        let width = (widest as NSString).size(withAttributes: [.font: theme.markerFont]).width
        let room = (theme.pointsPerEm * EditorMetrics.listIndent).rounded() - (theme.pointsPerEm * EditorMetrics.markerGap).rounded()
        return max((width - room).rounded(.up), 0)
    }

    /// Every item as pages see it, in one pass over the index and the leaves off the main actor (looking each item up
    /// would cost a 100 MB document seconds): where its block starts below its gap and ends, and whether it keeps with
    /// what follows, as a heading does and block `rule`, the one above the footnotes.
    @concurrent
    private static func printItems(
        of index: BlockHeightIndex,
        in document: MarkdownDocument,
        keepingWithNext rule: BlockID?
    ) async -> [PrintPagination.Item] {
        printItemsNow(of: index, in: document, keepingWithNext: rule)
    }

    nonisolated package static func printItemsNow(
        of index: BlockHeightIndex,
        in document: MarkdownDocument,
        keepingWithNext rule: BlockID?
    ) -> [PrintPagination.Item] {
        var items: [PrintPagination.Item] = []
        items.reserveCapacity(index.count)
        var leaves = document.leaves.makeIterator()
        var keepsWithNext = false
        var top = 0.0
        for entry in index.entries {
            if items.count.isMultiple(of: 4_096), Task.isCancelled {
                return []
            }
            if entry.startsLeaf, let leaf = leaves.next() {
                keepsWithNext = if case .heading = leaf.kind { true } else { leaf.id == rule }
            }
            let height = index.height(of: entry.treeSummary)
            // An item that doesn't start its leaf is a segment after the leaf's first.
            if !entry.startsLeaf, !items.isEmpty {
                items[items.count - 1].isSegment = true
            }
            items.append(PrintPagination.Item(
                top: CGFloat(top + entry.gap * index.pointsPerEm),
                bottom: CGFloat(top + height),
                keepsWithNext: keepsWithNext,
                isSegment: !entry.startsLeaf
            ))
            top += height
        }
        return items
    }

    /// Where each line of each of `items` ends, down from its block's top: where a page may cut a block
    /// (`PrintPagination.breaksBetweenLines`). Rendered and laid out off the main actor a run at a time; throws
    /// `CancellationError` when cancelled.
    private func lineBottoms(ofItems items: [Int]) async throws -> [Int: [CGFloat]] {
        guard let document else {
            return [:]
        }
        let geometry = columnGeometry()
        var bottoms: [Int: [CGFloat]] = [:]
        for start in stride(from: 0, to: items.count, by: Self.printMeasureRun) {
            try Task.checkCancellation()
            let requests = items[start..<min(start + Self.printMeasureRun, items.count)].map { prefetchRequest(for: $0, document, geometry) }
            bottoms.merge(await Self.lineBottoms(requests, in: document, theme: theme, images: imageContext)) { first, _ in first }
        }
        return bottoms
    }

    /// `lineBottoms(ofItems:)`, on the main actor.
    private func lineBottomsNow(ofItems items: [Int]) -> [Int: [CGFloat]] {
        guard let document else {
            return [:]
        }
        let geometry = columnGeometry()
        return Self.lineBottomsNow(
            items.map { prefetchRequest(for: $0, document, geometry) },
            in: document,
            theme: theme,
            images: imageContext
        )
    }

    @concurrent
    private static func lineBottoms(
        _ requests: [PrefetchRequest],
        in document: MarkdownDocument,
        theme: EditorTheme,
        images: ImageContext
    ) async -> [Int: [CGFloat]] {
        lineBottomsNow(requests, in: document, theme: theme, images: images)
    }

    private nonisolated static func lineBottomsNow(
        _ requests: [PrefetchRequest],
        in document: MarkdownDocument,
        theme: EditorTheme,
        images: ImageContext
    ) -> [Int: [CGFloat]] {
        var bottoms: [Int: [CGFloat]] = [:]
        for request in requests where !Task.isCancelled {
            bottoms[request.item] = BlockMeasurer.lineBottoms(of: request.render(in: document, theme: theme, images: images), width: request.width)
        }
        return bottoms
    }

    private func measureForPrint(_ items: [Int], _ document: MarkdownDocument, _ geometry: ColumnGeometry) async -> PrintMeasurement {
        await Self.measureForPrint(
            items.map { prefetchRequest(for: $0, document, geometry) },
            in: document,
            theme: theme,
            images: imageContext
        )
    }

    private func apply(_ measured: PrintMeasurement) {
        for result in measured.results where result.item < index.count {
            index.setMeasured(item: result.item, blockHeight: Double(result.height), firstLine: Double(result.firstLine))
        }
    }

    @concurrent
    private static func measureForPrint(
        _ requests: [PrefetchRequest],
        in document: MarkdownDocument,
        theme: EditorTheme,
        images: ImageContext
    ) async -> PrintMeasurement {
        measuredForPrint(requests, in: document, theme: theme, images: images)
    }

    private nonisolated static func measuredForPrint(
        _ requests: [PrefetchRequest],
        in document: MarkdownDocument,
        theme: EditorTheme,
        images: ImageContext
    ) -> PrintMeasurement {
        var measurement = PrintMeasurement()
        for request in requests where !Task.isCancelled {
            let block = request.render(in: document, theme: theme, images: images)
            let measured = BlockMeasurer.measure(block, width: request.width)
            measurement.results.append(BlockMeasurer.Result(item: request.item, height: measured.height, firstLine: measured.firstLine))
            var showsImages = false
            block.text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: block.text.length)) { value, _, _ in
                guard let cell = AttachmentCell.of(value as? NSTextAttachment) as? ImageCell, let reference = cell.reference, !cell.isBlocked else {
                    return
                }
                measurement.images.insert(reference)
                showsImages = true
            }
            if showsImages {
                measurement.itemsWithImages.append(request.item)
            }
        }
        return measurement
    }
}

/// Measured items, and the images they show.
private struct PrintMeasurement: Sendable {
    var results: [BlockMeasurer.Result] = []
    var images: Set<ImageReference> = []
    var itemsWithImages: [Int] = []
}
