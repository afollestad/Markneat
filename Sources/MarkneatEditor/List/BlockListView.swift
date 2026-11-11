import AppKit
import MarkneatKit

/// The rendered document: a scrolling list that mounts a pooled `TextBlockView` for each display item near the visible
/// rect, and none for the rest, so a 100 MB document costs what a screenful does.
///
/// `BlockHeightIndex` places every item. Items start out estimated (`BlockEstimator`) and are measured as they mount;
/// when a measurement changes an item's height, the item at the top of the view keeps its place on screen (anchor
/// correction) while everything around it moves, except while the person drags the scroller's knob, which would
/// otherwise fight them. Container chrome (quote bars, list markers) is drawn by `BlockListCanvas` from each item's
/// container path, so a quote's bar runs unbroken through the gaps between its blocks.
public final class BlockListView: NSScrollView {
    /// How far past the visible rect, above and below, items stay mounted, in points: a scroll's next frames mostly show
    /// views already laid out.
    static let overscan: CGFloat = 400

    public private(set) var theme: EditorTheme
    private(set) var document: MarkdownDocument?
    var index = BlockHeightIndex(entries: PersistentBTree(), pointsPerEm: 15, width: 600)
    var segmented: [BlockID: SegmentedText] = [:]
    let canvas = BlockListCanvas()
    let pool = BlockViewPool()
    var mounted: [Int: MountedBlock] = [:]
    var renderCache: [RenderKey: RenderedBlock] = [:]
    var isTiling = false
    /// Counts document and theme changes; a mounted view or a measurement from an earlier one is stale.
    var generation = 0
    var prefetch: Task<Void, Never>?
    /// The controller showing its file here, which may be waiting to give it the keyboard (`EditorController.focus()`).
    weak var controller: EditorController?
    /// Where the view was scrolled when the last tile finished, to tell growth below the view from a scroll.
    var lastTiledTop: CGFloat?
    /// Mounts and layouts so far, for the scroll benchmark (`BlockListView+Benchmarks.swift`).
    var counters = BlockListStatistics()

    public init(theme: EditorTheme) {
        self.theme = theme
        super.init(frame: .zero)
        hasVerticalScroller = true
        hasHorizontalScroller = false
        autohidesScrollers = true
        borderType = .noBorder
        drawsBackground = true
        backgroundColor = .textBackgroundColor
        verticalScroller = BlockListScroller()
        documentView = canvas
        canvas.list = self
        index.pointsPerEm = theme.pointsPerEm
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Shows `document`, keeping the place of whatever leaf was at the top, as across a reload.
    public func setDocument(_ document: MarkdownDocument?) {
        let place = topPlace()
        unmountAll()
        renderCache.removeAll()
        prefetch?.cancel()
        prefetch = nil
        generation += 1
        self.document = document
        let geometry = columnGeometry()
        if let document {
            let built = BlockEstimator.build(document, pointsPerEm: theme.pointsPerEm, width: geometry.width)
            index = built.index
            segmented = built.segmented
        } else {
            index = BlockHeightIndex(entries: PersistentBTree(), pointsPerEm: theme.pointsPerEm, width: geometry.width)
            segmented = [:]
        }
        sizeCanvas(geometry)
        if let place {
            scroll(toLeaf: place.leaf, offset: place.offset)
        }
        tileBlocks()
    }

    public func setTheme(_ theme: EditorTheme) {
        guard theme != self.theme else {
            return
        }
        let geometry = columnGeometry()
        let anchor = captureAnchor(geometry)
        self.theme = theme
        index.pointsPerEm = theme.pointsPerEm
        renderCache.removeAll()
        prefetch?.cancel()
        prefetch = nil
        generation += 1
        tileBlocks(keeping: anchor)
    }

    /// The leaf at the top of the view and how far into its first item the view is scrolled, to come back to.
    public func topPlace() -> (leaf: Int, offset: Double)? {
        guard index.count > 0 else {
            return nil
        }
        let anchor = captureAnchor(columnGeometry())
        return anchor.map { (index.leaf(ofItem: $0.item), $0.offset) }
    }

    /// Scrolls so leaf `leaf`'s first item is `offset` points above the top of the view.
    public func scroll(toLeaf leaf: Int, offset: Double = 0) {
        guard index.count > 0 else {
            return
        }
        let item = index.firstItem(ofLeaf: min(max(leaf, 0), index.leafCount - 1))
        tileBlocks(keeping: Anchor(item: item, offset: offset))
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        controller?.applyPendingFocus()
    }

    public override func tile() {
        super.tile()
        tileBlocks()
    }

    public override func reflectScrolledClipView(_ clipView: NSClipView) {
        super.reflectScrolledClipView(clipView)
        tileBlocks()
    }

    /// Where the column sits: centered, at most the readable width, inside the side margins.
    func columnGeometry() -> ColumnGeometry {
        let available = contentView.bounds.width
        let width = max(min(EditorMetrics.readableColumnWidth, available - 2 * EditorMetrics.columnMargin), 120)
        return ColumnGeometry(
            leading: max(((available - width) / 2).rounded(), 0),
            width: width,
            top: (theme.pointsPerEm * EditorMetrics.documentTopPadding).rounded()
        )
    }

    func sizeCanvas(_ geometry: ColumnGeometry) {
        let height = geometry.top + CGFloat(index.totalHeight) + (theme.pointsPerEm * EditorMetrics.documentBottomPadding).rounded()
        let size = NSSize(width: contentView.bounds.width, height: max(height, contentView.bounds.height))
        if canvas.frame.size != size {
            canvas.setFrameSize(size)
        }
    }

    func unmountAll() {
        for block in mounted.values {
            pool.enqueue(block.view)
        }
        mounted.removeAll()
    }
}

/// The column every block sits in.
struct ColumnGeometry: Equatable {
    /// The column's leading edge and width, in the canvas.
    let leading: CGFloat
    let width: CGFloat
    /// The space above the first block.
    let top: CGFloat
}

/// A place in the list to hold still: an item and how far the top of the view is into its slot.
struct Anchor {
    let item: Int
    let offset: Double
}

/// One mounted item: its view and what drawing its chrome needs.
struct MountedBlock {
    let view: TextBlockView
    let leaf: Int
    let segment: Int
    let containers: ContainerPath
    /// The view's width, which every item of the same depth shares.
    let width: CGFloat
    let height: CGFloat
    /// The `generation` the view was filled in.
    let generation: Int
    /// Per container frame: whether the previous item sits in the same one (a quote's bar runs up through the gap), and
    /// whether this item opens it (a list item's marker goes beside it).
    let continues: [Bool]
    let opens: [Bool]
}

/// A rendered item's identity: its leaf and segment. The cache it keys is emptied whenever `generation` changes.
struct RenderKey: Hashable {
    let block: BlockID
    let segment: Int
}

/// A vertical scroller that reports when the person is dragging its knob, so anchor correction stays out of the way:
/// moving the content under a dragged knob would make it jump against the pointer.
final class BlockListScroller: NSScroller {
    private(set) var isTrackingKnob = false

    override static var isCompatibleWithOverlayScrollers: Bool { true }

    override func trackKnob(with event: NSEvent) {
        isTrackingKnob = true
        defer { isTrackingKnob = false }
        super.trackKnob(with: event)
    }
}
