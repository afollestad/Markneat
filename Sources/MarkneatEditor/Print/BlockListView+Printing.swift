import AppKit
import MarkneatKit

/// A list laid out for print (`DocumentPrintView`): every item measured at the page's width before pages are cut, with
/// the images its blocks show loaded, since a page draws blocks nobody scrolled to.
extension BlockListView {
    /// Items measured per trip off the main actor: big enough to keep the trips few, small enough to stop soon when
    /// cancelled.
    static let printMeasureRun = 256

    /// Measures every item, a run at a time off the main actor (those the list mounted as it took the document too, for
    /// the images they show), then loads the images any of them show and measures those items again at their images'
    /// sizes (a web image's comes only with it). The blocks mounted so far are shown afresh by the pages that draw them,
    /// at those sizes. Reports the share done; throws `CancellationError` when its task is cancelled.
    func measureEverything(progress: (Double) -> Void) async throws {
        guard let document, index.count > 0 else {
            return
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
        for reference in references {
            try Task.checkCancellation()
            await imageStore.loadNow(reference)
        }
        try Task.checkCancellation()
        if !withImages.isEmpty {
            apply(await measureForPrint(withImages, document, geometry))
        }
        try Task.checkCancellation()
        generation += 1
        unmountAll()
        progress(1)
    }

    /// Every item as pages see it, in one pass over the index and the leaves off the main actor (looking each item up
    /// would cost a 100 MB document seconds): where its block starts below its gap and ends, and whether it's a heading,
    /// which keeps with what follows.
    @concurrent
    static func printItems(of index: BlockHeightIndex, in document: MarkdownDocument) async -> [PrintPagination.Item] {
        var items: [PrintPagination.Item] = []
        items.reserveCapacity(index.count)
        var leaves = document.leaves.makeIterator()
        var isHeading = false
        var top = 0.0
        for entry in index.entries {
            if items.count.isMultiple(of: 4_096), Task.isCancelled {
                return []
            }
            if entry.startsLeaf, let leaf = leaves.next() {
                isHeading = if case .heading = leaf.kind { true } else { false }
            }
            let height = index.height(of: entry.summary)
            items.append(PrintPagination.Item(
                top: CGFloat(top + entry.gap * index.pointsPerEm),
                bottom: CGFloat(top + height),
                keepsWithNext: isHeading
            ))
            top += height
        }
        return items
    }

    /// Where each line of each of `items` ends, down from its block's top: where a page may cut a block taller than a
    /// page. Rendered and laid out off the main actor a run at a time; throws `CancellationError` when cancelled.
    func lineBottoms(ofItems items: [Int]) async throws -> [Int: [CGFloat]] {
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

    @concurrent
    private static func lineBottoms(
        _ requests: [PrefetchRequest],
        in document: MarkdownDocument,
        theme: EditorTheme,
        images: ImageContext
    ) async -> [Int: [CGFloat]] {
        var bottoms: [Int: [CGFloat]] = [:]
        for request in requests where !Task.isCancelled {
            bottoms[request.item] = BlockMeasurer.lineBottoms(of: request.render(in: document, theme: theme, images: images), width: request.width)
        }
        return bottoms
    }

    private func measureForPrint(_ items: [Int], _ document: MarkdownDocument, _ geometry: ColumnGeometry) async -> PrintMeasurement {
        await Self.measureForPrint(items.map { prefetchRequest(for: $0, document, geometry) }, in: document, theme: theme, images: imageContext)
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
        var measurement = PrintMeasurement()
        for request in requests where !Task.isCancelled {
            let block = request.render(in: document, theme: theme, images: images)
            let measured = BlockMeasurer.measure(block, width: request.width)
            measurement.results.append(BlockMeasurer.Result(item: request.item, height: measured.height, firstLine: measured.firstLine))
            var showsImages = false
            block.text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: block.text.length)) { value, _, _ in
                guard let cell = (value as? NSTextAttachment)?.attachmentCell as? ImageCell, let reference = cell.reference, !cell.isBlocked else {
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
