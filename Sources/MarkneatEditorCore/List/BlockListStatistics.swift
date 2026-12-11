import Foundation

/// Running totals since the view was made.
@_spi(Benchmarks)
public struct BlockListStatistics {
    /// Views filled with a block, and blocks laid out on the main actor: fills, re-wraps, and the block an edit, a
    /// composition, or an image changed, measured where it is (`TextBlockView.layOut(width:)` counts them all).
    public package(set) var mounts = 0
    public package(set) var layouts = 0
    /// Front matter headers measured (`frontMatterHeaderHeight(width:)`).
    public package(set) var frontMatterMeasures = 0
    /// Whether a prefetch batch near the view is still measuring off the main actor.
    public package(set) var prefetching = false
}
