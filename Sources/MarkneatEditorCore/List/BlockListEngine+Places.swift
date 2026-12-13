import MarkneatKit

/// Places in the list to come back to: the leaf at the top, and how far into it, through a reload or a switch of files.
extension BlockListEngine {
    /// The leaf at the top of the view, which of its segments (a long block shows in several), and how far into that
    /// segment the view is scrolled, to come back to (`scroll(to:leaf:)`): by segment, since the heights of the ones
    /// before it are estimates again once the document is shown afresh.
    public func topPlace() -> BlockListPlace? {
        guard index.count > 0 else {
            return nil
        }
        return captureAnchor(columnGeometry()).map { anchor in
            let leaf = index.leaf(ofItem: anchor.item)
            return BlockListPlace(
                leaf: leaf,
                segment: anchor.item - index.firstItem(ofLeaf: leaf),
                offset: anchor.offset,
                wasWhole: segmentCount(ofLeaf: leaf) == 1
            )
        }
    }

    /// Where item `item`'s segment of leaf `leafIndex` starts in its text (`visibleFindRanges()`): its start for a leaf
    /// shown whole, and past the break after its text for an item past its last segment.
    package func segmentStart(ofItem item: Int, inLeaf leafIndex: Int) -> Int {
        let length = length(ofLeaf: leafIndex)
        guard let document = document, let segments = segmented[document.leaves[leafIndex].id] else {
            return item > index.firstItem(ofLeaf: leafIndex) ? length + 1 : 0
        }
        let segment = item - index.firstItem(ofLeaf: leafIndex)
        return segment >= segments.segmentCount ? length + 1 : min(segments.utf16Offset(ofSegment: segment), length)
    }

    /// Scrolls back to `place` (to the top without one), in leaf `leaf` when that's where its leaf is now: by segment,
    /// unless the leaf showed whole and now shows in segments, when as far below its top. An edit leaves a block it grew
    /// past a segment's worth whole until it's shown afresh, split; a place far into it, by segment, would come back
    /// clamped to the first.
    public func scroll(to place: BlockListPlace?, leaf: Int? = nil) {
        guard let place else {
            // The top is above the first block, by the padding before it: at the block's own top, a file longer than the
            // view would open with the padding scrolled away.
            scroll(toLeaf: 0, offset: -Double(columnGeometry().top))
            return
        }
        guard index.count > 0 else {
            return
        }
        defer {
            // Made but not yet shown (⌘/ back from source mode), the view lays its blocks out in the narrowest column.
            pendingPlace = host.viewport.width < 1 ? (place, leaf) : nil
        }
        let leaf = min(max(leaf ?? place.leaf, 0), index.leafCount - 1)
        let segments = segmentCount(ofLeaf: leaf)
        guard place.wasWhole, segments > 1 else {
            scroll(toLeaf: leaf, segment: place.segment, offset: place.offset)
            return
        }
        let geometry = columnGeometry()
        // Heights measured below are for this width, which the first tile with one hasn't recorded yet.
        matchIndexWidth(geometry)
        let first = index.firstItem(ofLeaf: leaf)
        var item = first
        var offset = place.offset
        while item < first + segments - 1 {
            // Measured as the walk goes, not estimated: a segment of lines that wrap can stand several times taller than
            // estimated, which would put the place many lines off. No costlier than the block laid out whole was.
            if host.viewport.width >= 1, let document {
                measureNow(item, document, geometry)
            }
            guard offset >= index.height(ofItem: item) else {
                break
            }
            offset -= index.height(ofItem: item)
            item += 1
        }
        tileBlocks(keeping: Anchor(item: item, offset: offset))
    }

    /// Measures `item` on the spot, measured or not: a view shown before it had a width measured what it mounted in the
    /// narrowest column, which its heights only rescale from.
    private func measureNow(_ item: Int, _ document: MarkdownDocument, _ geometry: ColumnGeometry) {
        let request = prefetchRequest(for: item, document, geometry)
        let measured = BlockMeasurer.measure(request.render(in: document, theme: theme, images: imageContext), width: request.width)
        index.setMeasured(item: item, blockHeight: Double(measured.height), firstLine: Double(measured.firstLine))
    }

    /// Scrolls `item`, leaf `leafIndex`'s first, into view for a caret in that leaf (`placeCaret(at:)`), unless the leaf
    /// shows in segments, which take no caret, and some of it is in view already: where ⌘/ back from source mode put the
    /// view, it stays, rather than going up to the block's top.
    package func revealForCaret(_ item: Int, ofLeaf leafIndex: Int) {
        guard document.map({ segmented[$0.leaves[leafIndex].id] != nil }) == true, showsPart(ofLeaf: leafIndex) else {
            reveal(item)
            return
        }
    }

    /// Whether any of leaf `leafIndex`'s items is in view.
    private func showsPart(ofLeaf leafIndex: Int) -> Bool {
        let geometry = columnGeometry()
        let first = index.firstItem(ofLeaf: leafIndex)
        let end = leafIndex + 1 < index.leafCount ? index.firstItem(ofLeaf: leafIndex + 1) : index.count
        let shownFirst = index.item(at: Double(visibleTop - geometry.top))
        let shownLast = index.item(at: Double(host.viewport.maxY - geometry.top))
        return first <= shownLast && end > shownFirst
    }

    /// How many items leaf `leaf` shows as.
    private func segmentCount(ofLeaf leaf: Int) -> Int {
        (leaf + 1 < index.leafCount ? index.firstItem(ofLeaf: leaf + 1) : index.count) - index.firstItem(ofLeaf: leaf)
    }

    /// Scrolls so segment `segment` of leaf `leaf` (its last, when it has fewer) is `offset` points above the top of the
    /// view.
    public func scroll(toLeaf leaf: Int, segment: Int = 0, offset: Double = 0) {
        pendingPlace = nil
        guard index.count > 0 else {
            return
        }
        let leaf = min(max(leaf, 0), index.leafCount - 1)
        let first = index.firstItem(ofLeaf: leaf)
        let end = leaf + 1 < index.leafCount ? index.firstItem(ofLeaf: leaf + 1) : index.count
        tileBlocks(keeping: Anchor(item: min(first + max(segment, 0), max(end - 1, first)), offset: offset))
    }
}

/// A place in a document's view to come back to (`BlockListEngine.topPlace()`): the leaf at the view's top, which of its
/// segments (a long block shows in several), and how far into that segment the view is scrolled.
public struct BlockListPlace: Sendable, Equatable {
    public let leaf: Int
    public let segment: Int
    public let offset: Double
    /// Whether the leaf showed whole, `offset` then being how far below its top the view was, to come back by once it
    /// shows in segments (`BlockListEngine.scroll(to:leaf:)`).
    package let wasWhole: Bool
}

/// A place in the list to hold still: an item and how far the top of the view is into its slot.
package struct Anchor {
    package let item: Int
    package let offset: Double
}
