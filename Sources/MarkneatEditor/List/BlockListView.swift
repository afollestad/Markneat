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

    /// The undo manager of the fields shown over the blocks (`undoManager`).
    let fieldsUndoManager = UndoManager()

    public private(set) var theme: EditorTheme
    var document: MarkdownDocument? {
        willSet {
            textFinder.noteClientStringWillChange()
        }
        didSet {
            findClient.document = document
            shownDrifts.removeAll()
            selectionTextCache.removeAll()
            accessibilityValueDidChange()
        }
    }
    /// A selection across blocks, or in a block that can't hold one, which the canvas draws (`DocumentSelection`).
    var selection: DocumentSelection? {
        didSet {
            if selection != oldValue {
                updateSelectionOverlay()
                selectionDidChange()
            }
        }
    }
    /// Whole blocks selected (`BlockListView+BlockSelection.swift`).
    var blockSelection: BlockSelection? {
        didSet {
            if blockSelection != oldValue {
                updateSelectionOverlay()
                selectionDidChange()
            }
            if (blockSelection == nil) != (oldValue == nil) {
                controller?.onBlockSelectionChange?(blockSelection != nil)
            }
        }
    }
    /// The document's text as its accessibility value, and the text and lines of the long blocks VoiceOver is reading,
    /// until the next edit (`BlockListView+Accessibility.swift`).
    var accessibilityValueCache: String?
    let accessibilityTextCache = LeafTextCache()
    /// What's moving the selection while a key or typing runs, the selection notices VoiceOver has had (how many, and
    /// what the last said moved it: `reportingSelectionChange(_:composing:_:)`), and what it was last told (`announce`).
    var accessibilityChange: AccessibilityTextChange?
    var selectionNotices = (count: 0, last: AccessibilityTextChange.jump)
    var lastAnnouncement: String?
    /// What VoiceOver has read of the text, kept until it changes (`BlockListView.AccessibilityReads`).
    var accessibilityReads = AccessibilityReads()
    /// A long block's text as the selection's word count last read it (`EditorController.selectedWordCount()`), until
    /// the next edit or a count that reads no long block.
    let selectionTextCache = LeafTextCache()
    /// Writing Tools over the document, which the canvas's coordinator works through (`WritingToolsSession`).
    let writingTools = WritingToolsSession()
    /// VoiceOver's Headings rotor, whose search this view answers.
    lazy var headingsRotor = NSAccessibilityCustomRotor(rotorType: .heading, itemSearchDelegate: self)
    /// Find's view of the document (`MarkdownFindClient`), and the finder showing its bar above the list.
    let findClient = MarkdownFindClient()
    let textFinder = NSTextFinder()
    /// Replace All's replacements, gathered as AppKit hands them over, until they're made in one commit
    /// (`willReplaceFound(_:)`).
    var pendingReplacements: [(range: NSRange, string: String)]?
    /// Incremental search's matches, in find's offsets, sorted: the canvas highlights those on screen.
    var findMatches: [NSRange] = []
    /// The numbers ordered lists show, by list and item (`displayNumber`), counted as their items are first drawn.
    var listNumbers: [UInt64: [UInt64: Int]] = [:]
    /// Set while pasted text goes into a block as typing would.
    var isPastingText = false
    /// The HTML block or footnote showing its source to be edited rather than rendered (`BlockListView+RenderedBlocks.swift`).
    var revealedBlock: BlockID?
    /// Whether each HTML block or footnote asked about renders (`showsRendered`), until it changes.
    var rendersSource: [BlockID: Bool] = [:]
    /// How far each code block is scrolled sideways, so its segments scroll as one and it's where it was when it scrolls
    /// back into view (`codeBlockDidScroll`).
    var codeScrollOffsets: [BlockID: CGFloat] = [:]
    /// How far each table is scrolled sideways, by table: its rows scroll as one (`BlockListView+Tables.swift`).
    var tableScrollOffsets: [UInt64: CGFloat] = [:]
    /// How wide each table's columns' text runs, by table, and each row's cells', by block, which the columns are sized
    /// from (`TableLayout`), until an edit to the table or a new theme; which of each table's rows they're sized from
    /// (`TableSampling`); and how they change (`TableColumnChanges`).
    var tableColumnWidths: [UInt64: [CGFloat]] = [:]
    var tableSampling: [UInt64: TableSampling] = [:]
    var tableRowWidths: [BlockID: [CGFloat]] = [:]
    var columnChanges = TableColumnChanges()
    /// Set while the list scrolls code blocks itself (placing a reused host, one segment following another): those
    /// scrolls aren't the person's, and recorded, a reused host's would replace its new block's place.
    var isPlacingCode = false
    /// The card a link is edited in (`BlockListView+Links.swift`), and the slash menu (`+SlashMenu.swift`), over the blocks.
    var linkCard: LinkCardSession?
    var slashMenu: SlashMenuSession?
    private var findMatchesObservation: NSKeyValueObservation?
    /// Where a Shift-click that moved the keyboard extends from: AppKit gives the clicked view the keyboard before its
    /// `mouseDown`, which by then would find the anchor gone (`keyboardWillMove(to:)`).
    var shiftClickAnchor: DocumentPosition?
    /// The block that has, or last had, the keyboard, whose selection still shows while the keyboard is elsewhere.
    weak var keyboardBlock: TextBlockView? {
        didSet {
            if keyboardBlock != nil {
                keptPlace = nil
            }
            if keyboardBlock !== oldValue {
                shownSelectionDidChange()
            }
        }
    }
    /// The selection the keyboard's last block had as its view went back to the pool (`BlockListView+KeptPlace.swift`).
    var keptPlace: KeptPlace?
    /// Where Copy and Paste go: the general pasteboard, or a test's own.
    var pasteboard = NSPasteboard.general
    /// Where a drag's events come from, in place of the window's queue: a test's own, as a test mustn't post events
    /// (`Tests/AGENTS.md`).
    var dragEvents: ((_ follow: (NSEvent) -> Bool) -> Void)?
    /// Whether blocks take the caret and typing: off while the file can't be saved.
    public var isEditable = false {
        willSet {
            if newValue != isEditable {
                // Re-showing its block would drop a composition.
                commitMarkedText()
            }
        }
        didSet {
            if isEditable != oldValue {
                if !isEditable, (window?.firstResponder as? NSView)?.isDescendant(of: canvas) == true {
                    // The caret's block stops taking it; the keyboard stays in the document, for the scroll keys.
                    window?.makeFirstResponder(canvas)
                }
                generation += 1
                tileBlocks()
                writingToolsEditabilityDidChange()
            }
        }
    }
    /// The rendered view's undo history (`EditHistory`), whose steps the controller's undo manager holds.
    let history = EditHistory()
    /// Where vertical caret moves aim, across blocks of different lengths, until the caret moves any other way.
    var stickyX: CGFloat?
    /// The caret as an edit in a block began, before its text changed: where undoing the edit puts it back.
    var caretBeforeEdit: DocumentPosition?
    /// The block's own selection the edit replaced, which undoing it selects again.
    var selectionBeforeEdit: DocumentSelection?
    var index = BlockHeightIndex(entries: PersistentBTree(), pointsPerEm: 15, width: 600)
    var segmented: [BlockID: SegmentedText] = [:]
    /// Each segmented block's leaf as last known, checked by its id before use (`reshowRelinked(from:to:holding:)`).
    var segmentedLeafHints: [BlockID: Int] = [:]
    /// A place gone to before the view had a width, as it's made (`scroll(to:leaf:)`), to go to again at its first tile
    /// with one: its blocks stood taller in the narrowest column until then.
    var pendingPlace: (place: BlockListPlace, leaf: Int?)?
    /// How the mounted blocks whose views show more text than the document holds line up with it, until the document
    /// next changes (`BlockListView+ShownOffsets.swift`).
    var shownDrifts: [BlockID: KnownDrift] = [:]
    let canvas = BlockListCanvas()
    let pool = BlockViewPool()
    var mounted: [Int: MountedBlock] = [:]
    var renderCache: [RenderKey: RenderedBlock] = [:]
    var isTiling = false
    /// Counts document and theme changes; a mounted view or a measurement from an earlier one is stale.
    var generation = 0
    var prefetch: Task<Void, Never>?
    /// Whether `prefetch` is an idle batch (`BlockListView+Tiling.swift`), which gives way to blocks near the view and
    /// waits until nothing has tiled for a while (`lastTiled`).
    var isIdlePrefetch = false
    var lastTiled = ContinuousClock.now
    var idleMeasured: IdleMeasured?
    /// The controller showing its file here, which may be waiting to give it the keyboard (`EditorController.focus()`).
    weak var controller: EditorController? {
        didSet {
            if controller !== oldValue {
                spellingFileDidChange()
            }
        }
    }
    /// Where the view was scrolled when the last tile finished, to tell growth below the view from a scroll.
    var lastTiledTop: CGFloat?
    /// The clip view's top inset when the last tile finished, to tell the find bar opening from a scroll.
    var lastInsetTop: CGFloat?
    /// Mounts and layouts so far, for the scroll benchmark (`BlockListView+Benchmarks.swift`).
    var counters = BlockListStatistics()
    /// Spelling and grammar as the person types (`BlockListView+Spelling.swift`).
    var spelling = BlockListSpelling()
    /// The open file's folder, which images' relative sources resolve in (`setImageSource`).
    public internal(set) var imageDirectory: URL?
    /// Where images are kept: every window's, or a test's own.
    var imageStore = ImageStore.shared
    /// Images loaded since the mounted blocks last laid out for them (`imageDidLoad(_:)`).
    var loadedImages: Set<String> = []
    /// The drag last asked about, by sequence number, and whether it brings images (`dragHoldsImages(_:)`).
    var imageDrag: (sequence: Int, holdsImages: Bool)?
    /// The images last set coming in (`insert(_:)`), which the next wait for, so images go in in the order they came.
    var imageImport: Task<Bool, Never>?
    /// The outline and handle over the image under the pointer, while there's one (`BlockListView+ImageResize.swift`).
    var imageOverlay: ImageResizeOverlay?
    /// Whether this document may load images from the web, which the person allows document by document.
    public internal(set) var allowsRemoteImages = false
    /// Set for a list laid out on paper (`DocumentPrintView`): the column runs the view's width past `printLeading`, with no space
    /// above the first block or below the last, since the page's margins hold the document.
    var isPrintLayout = false
    /// Paper's column starts this far in, for the numbers of a top-level list that reach past the column's leading edge
    /// (`markerOverhang(in:theme:)`): on screen the window's margin holds them, where a page's edge would cut them.
    var printLeading: CGFloat = 0
    /// Whether `document` is the whole file, or only a large file's start while the rest parses (a preview,
    /// `MarkdownParser.preview(of:)`). A caret or selection waiting for the view waits for the whole file too
    /// (`EditorController.applyPendingCaret(lookingAgain:)`).
    public private(set) var isComplete = true
    /// Below a preview's blocks, about as much height as the rest of the file will take, so the scroller's knob keeps
    /// its size and place when the rest arrives: worked out from the start's heights as they stand, so it follows a
    /// width or theme change and blocks being measured.
    var restHeight: CGFloat {
        guard !isComplete, let document else {
            return 0
        }
        return Self.restHeight(after: document, startHeight: index.totalHeight)
    }

    /// Whether the view's top is past a preview's blocks, in the height standing in for the rest.
    var isInRest: Bool {
        restHeight > 0 && visibleTop >= contentBottom
    }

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
        history.list = self
        findClient.list = self
        textFinder.client = findClient
        textFinder.findBarContainer = self
        textFinder.isIncrementalSearchingEnabled = true
        // The finder dims and outlines matches only in a single text view; across blocks, the canvas draws them.
        textFinder.incrementalSearchingShouldDimContentView = false
        findMatchesObservation = textFinder.observe(\.incrementalMatchRanges) { [weak self] _, _ in
            Task { @MainActor in
                self?.findMatchesDidChange()
            }
        }
        index.pointsPerEm = theme.pointsPerEm
        index.scales = TextScales(theme)
        setUpWritingTools()
        NotificationCenter.default.addObserver(self, selector: #selector(imageDidLoad(_:)), name: ImageStore.didLoad, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(applicationDidBecomeActive(_:)), name: NSApplication.didBecomeActiveNotification, object: nil
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// The finder holds its client and bar container unretained, and an incremental search on a background queue can
    /// outlive the view: it must find no client rather than a freed one. The spell checker keeps a document's ignored
    /// words until it's closed.
    isolated deinit {
        textFinder.noteClientStringWillChange()
        textFinder.client = nil
        textFinder.findBarContainer = nil
        if let tag = spelling.madeSearchTag {
            NSSpellChecker.shared.closeSpellDocument(withTag: tag)
        }
    }

    /// Shows `document`, keeping the place of whatever block was at the top, and the caret in the block that had it, as
    /// across a reload: by identity, which a reload keeps for blocks that didn't change (`adoptingIdentities(from:)`), or
    /// by position when the block is gone or changed. Another file (`keepingPlace` false) keeps neither: its blocks'
    /// identities count from the same start, so they'd match blocks that have nothing to do with them. A document that
    /// isn't `complete` is a preview of the file's start; a view scrolled past its blocks, into the height standing in
    /// for the rest, stays that far down as the rest arrives.
    public func setDocument(_ document: MarkdownDocument?, keepingPlace: Bool = true, complete: Bool = true) {
        // Writing Tools' offsets are into the text this replaces.
        writingTools.personWillEdit()
        // At the very end (End or ⌘↓ while the rest parsed), the view goes to the whole file's end; elsewhere past the
        // start's blocks, it stays as far down.
        let restTop = keepingPlace && isInRest
            ? (contentView.bounds.minY >= scrollLimits.upper - 0.5 ? CGFloat.greatestFiniteMagnitude : contentView.bounds.minY)
            : nil
        let place = keepingPlace ? topPlace() : nil
        let placeBlock = place.flatMap { place in self.document.map { $0.leaves[min(place.leaf, $0.leaves.count - 1)].id } }
        // In the model's content: a block can show more (`BlockListView+ShownOffsets.swift`), which no block shown afresh
        // shows.
        let caret = keepingPlace ? caretPosition().map(contentPosition(ofShown:)) : nil
        // Before the caches go: it asks whether its block shows rendered, which would fill them from this document.
        keepPlace(acrossReload: keepingPlace)
        let previous = self.document
        stickyX = nil
        selection = nil
        blockSelection = nil
        // Its blocks are the document's before; the keyboard a link's card had stays in the document.
        let cardHadKeyboard = linkCardHasKeyboard
        closeLinkCard()
        closeSlashMenu()
        // A run of typing names its block by identity, which another document's blocks can share.
        history.breakTypingRun()
        let hadKeyboard = cardHadKeyboard || (window?.firstResponder as? NSView)?.isDescendant(of: canvas) == true
        renderCache.removeAll()
        listNumbers.removeAll()
        rendersSource.removeAll()
        forgetTableWidths()
        columnChanges = TableColumnChanges()
        if !keepingPlace {
            // Another file's blocks count identities from the same start.
            revealedBlock = nil
            codeScrollOffsets.removeAll()
            tableScrollOffsets.removeAll()
        }
        prefetch?.cancel()
        prefetch = nil
        pendingPlace = nil
        generation += 1
        self.document = document
        isComplete = complete
        let geometry = columnGeometry()
        estimate(document, width: geometry.width)
        // Only once the new document and index are in: pooling the caret's view and moving the keyboard switch the
        // input context, which an input method answers while the main run loop turns (`release(_:)`). Views go back to
        // the pool before the keyboard moves, dropping a composition that handing off the keyboard could commit.
        unmountAll()
        if hadKeyboard {
            // The keyboard stays in the document until the caret lands again.
            window?.makeFirstResponder(canvas)
        }
        sizeCanvas(geometry)
        if let restTop {
            scroll(toTop: restTop)
        } else if let place {
            scroll(to: place, leaf: placeBlock.flatMap { leafIndex(of: $0) })
        }
        tileBlocks()
        if let caret {
            // In the block with the same identity, at the same text: a file read back without blanks the model held keeps
            // the caret where it was (`MarkdownDocument.position(of:in:endingRange:)`).
            restoreCaret(at: previous.flatMap { previous in document.map { $0.position(of: caret, in: previous) } } ?? caret)
        }
    }

    /// Builds the height index for `document` from estimates.
    private func estimate(_ document: MarkdownDocument?, width: CGFloat) {
        if let document {
            let built = BlockEstimator.build(document, pointsPerEm: theme.pointsPerEm, width: width, scales: index.scales)
            index = built.index
            (segmented, segmentedLeafHints) = (built.segmented, built.segmentedLeaves)
        } else {
            index = BlockHeightIndex(entries: PersistentBTree(), pointsPerEm: theme.pointsPerEm, width: width, scales: index.scales)
            (segmented, segmentedLeafHints) = ([:], [:])
        }
    }

    /// Scrolls the view's top to `top` in the canvas, as far as the view can go.
    func scroll(toTop top: CGFloat) {
        pendingPlace = nil
        let limits = scrollLimits
        contentView.scroll(to: NSPoint(x: contentView.bounds.minX, y: min(max(top, limits.lower), limits.upper)))
        reflectScrolledClipView(contentView)
    }

    /// About how tall the rest of the file a preview stops short of will stand: as tall per byte as the preview's own
    /// blocks, whose bytes end where its epilogue does.
    private static func restHeight(after preview: MarkdownDocument, startHeight: Double) -> CGFloat {
        guard case .source(let epilogue) = preview.epilogue, epilogue.upperBound > 0 else {
            return 0
        }
        let rest = preview.source.bytes.count - epilogue.upperBound
        return CGFloat(startHeight / Double(epilogue.upperBound) * Double(rest)).rounded()
    }

    /// Where block `id` is now, by looking: done once per reload, never per keystroke.
    func leafIndex(of id: BlockID) -> Int? {
        document?.leaves.enumerated().first { $0.element.id == id }?.offset
    }

    public func setTheme(_ theme: EditorTheme) {
        guard theme != self.theme else {
            return
        }
        // Re-showing its block would drop a composition.
        commitMarkedText()
        let geometry = columnGeometry()
        let anchor = captureAnchor(geometry)
        // Every height is in em, and `scales` takes it to other faces and line spacing, so heights only rescale; but each
        // of those, a text size and a column width lay text out anew (all but spacing move line breaks; spacing rounds
        // per line), so what was measured is a guess until measured again, around the view as it's left alone
        // (`schedulePrefetch`). Not for an accent, nor a resize of the view (the window's, a panel shown or hidden), which
        // rescales wrapping text frame by frame (`BlockHeightIndex.width`).
        let laysOutAlike = theme.laysOutLike(self.theme)
        if !laysOutAlike || theme.textSize != self.theme.textSize || theme.columnWidth != self.theme.columnWidth {
            index.relayOut()
        }
        if !laysOutAlike || theme.textSize != self.theme.textSize {
            index.scales = TextScales(theme)
        }
        self.theme = theme
        index.pointsPerEm = theme.pointsPerEm
        renderCache.removeAll()
        forgetTableWidths()
        prefetch?.cancel()
        prefetch = nil
        generation += 1
        tileBlocks(keeping: anchor)
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        followSpellingNotices()
        controller?.applyPendingFocus()
        controller?.applyPendingCaret()
    }

    public override func tile() {
        super.tile()
        tileBlocks()
    }

    public override func reflectScrolledClipView(_ clipView: NSClipView) {
        super.reflectScrolledClipView(clipView)
        tileBlocks()
    }

    /// Where the column sits: centered, at most the theme's column width, inside the side margins.
    func columnGeometry() -> ColumnGeometry {
        let available = contentView.bounds.width
        if isPrintLayout {
            return ColumnGeometry(leading: printLeading, width: max(available - printLeading, 120), top: 0)
        }
        let width = max(min(theme.columnWidth ?? .greatestFiniteMagnitude, available - 2 * EditorMetrics.columnMargin), 120)
        return ColumnGeometry(
            leading: max(((available - width) / 2).rounded(), 0),
            width: width,
            top: (theme.pointsPerEm * EditorMetrics.documentTopPadding).rounded()
        )
    }

    /// The scroll positions the view takes: from the clip view's top inset above the canvas (the find bar's height, while
    /// it shows over the top) to the canvas's end.
    var scrollLimits: (lower: CGFloat, upper: CGFloat) {
        let insets = contentView.contentInsets
        let lower = -insets.top
        return (lower, max(canvas.frame.height - contentView.bounds.height + insets.bottom, lower))
    }

    /// The top of what shows, in the canvas: below the find bar while it shows. Anchors hold what's here still.
    var visibleTop: CGFloat {
        contentView.bounds.minY + contentView.contentInsets.top
    }

    /// Where the last block's slot ends, in the canvas.
    var contentBottom: CGFloat {
        columnGeometry().top + CGFloat(index.totalHeight)
    }

    func sizeCanvas(_ geometry: ColumnGeometry) {
        let bottom = isPrintLayout ? 0 : (theme.pointsPerEm * EditorMetrics.documentBottomPadding).rounded()
        let height = geometry.top + CGFloat(index.totalHeight) + restHeight + bottom
        let size = NSSize(width: contentView.bounds.width, height: max(height, contentView.bounds.height))
        if canvas.frame.size != size {
            canvas.setFrameSize(size)
        }
    }

    func unmountAll() {
        // Unmounted before any is pooled: pooling the caret's view can turn the run loop (`release(_:)`), and a tile
        // then mustn't find views already in the pool still mounted.
        let views = mounted.values.map(\.view)
        mounted.removeAll()
        for view in views {
            pool.enqueue(view)
        }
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
