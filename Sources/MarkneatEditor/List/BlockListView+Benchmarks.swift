import AppKit

/// What the scroll benchmark (`Sources/MarkneatBenchmarks`) reads to time frames and catch layout artifacts. Behind an
/// SPI, so nothing else builds on it.
@_spi(Benchmarks)
public struct BlockListLayout {
    public struct Item {
        public let item: Int
        /// The block's view, and its slot: the view plus the gap above it.
        public let frame: CGRect
        public let slotTop: CGFloat
        public let isMeasured: Bool
        /// Identifies the view object, so a block remounted into another view between two frames shows up.
        public let view: ObjectIdentifier
    }

    public let visible: CGRect
    /// The canvas's height: the scroll limit, past which the view can't move to keep its place.
    public let documentHeight: CGFloat
    /// Where the first block's slot starts, and the last one's ends, in the canvas.
    public let contentTop: CGFloat
    public let contentBottom: CGFloat
    public let items: [Item]
    public let itemCount: Int
    public let measuredCount: Int
}

/// Running totals since the view was made.
@_spi(Benchmarks)
public struct BlockListStatistics {
    /// Views filled with a block, and blocks laid out on the main actor (fills and re-wraps).
    public internal(set) var mounts = 0
    public internal(set) var layouts = 0
    /// Whether a prefetch batch is still measuring off the main actor.
    public internal(set) var prefetching = false
}

@_spi(Benchmarks)
extension BlockListView {
    public var statistics: BlockListStatistics {
        var statistics = counters
        statistics.prefetching = prefetch != nil
        return statistics
    }

    public func layoutSnapshot() -> BlockListLayout {
        let geometry = columnGeometry()
        let items = mounted.keys.sorted().compactMap { item -> BlockListLayout.Item? in
            guard let block = mounted[item] else {
                return nil
            }
            return BlockListLayout.Item(
                item: item,
                frame: block.view.frame,
                slotTop: geometry.top + CGFloat(index.y(ofItem: item)),
                isMeasured: index.isMeasured(item),
                view: ObjectIdentifier(block.view)
            )
        }
        var measured = 0
        for entry in index.entries where entry.isMeasured {
            measured += 1
        }
        return BlockListLayout(
            visible: contentView.bounds,
            documentHeight: canvas.frame.height,
            contentTop: geometry.top,
            contentBottom: geometry.top + CGFloat(index.totalHeight),
            items: items,
            itemCount: index.count,
            measuredCount: measured
        )
    }
}
