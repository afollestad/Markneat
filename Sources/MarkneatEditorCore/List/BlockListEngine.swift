import MarkneatKit

/// The rendered document's model and layout, apart from its views: a scrolling list that mounts a pooled block view for
/// each display item near the visible rect, and none for the rest, so a 100 MB document costs what a screenful does.
/// Each app's list view hosts it (`BlockListHost`), handing it events and drawing what it decides.
///
/// `BlockHeightIndex` places every item. Items start out estimated (`BlockEstimator`) and are measured as they mount;
/// when a measurement changes an item's height, the item at the top of the view keeps its place on screen (anchor
/// correction) while everything around it moves, except while the person drags the scroller's knob, which would
/// otherwise fight them. Container chrome (quote bars, list markers) is drawn from each item's container path
/// (`BlockChrome`), so a quote's bar runs unbroken through the gaps between its blocks.
package final class BlockListEngine {
    /// How far past the visible rect, above and below, items stay mounted, in points: a scroll's next frames mostly show
    /// views already laid out.
    package static let overscan: CGFloat = 400

    /// The list view showing the document, which owns this engine.
    package unowned var host: (any BlockListHost)!
    package internal(set) var theme: EditorTheme
    /// Writing Tools over the document, which the canvas's coordinator works through.
    package let writingTools = WritingToolsSession()
    package var document: MarkdownDocument? {
        willSet {
            host.documentWillChange()
        }
        didSet {
            shownDrifts.removeAll()
            selectionTextCache.removeAll()
            host.documentDidChange()
        }
    }
    /// A selection across blocks, or in a block that can't hold one, which the canvas draws (`DocumentSelection`).
    package var selection: DocumentSelection? {
        didSet {
            if selection != oldValue {
                host.listSelectionDidChange()
            }
        }
    }
    package var blockSelection: BlockSelection? {
        didSet {
            if blockSelection != oldValue {
                host.listSelectionDidChange()
            }
            if (blockSelection == nil) != (oldValue == nil) {
                host.blockSelectionPresenceDidChange(blockSelection != nil)
            }
        }
    }
    /// The numbers ordered lists show, by list and item (`displayNumber`), counted as their items are first drawn.
    package var listNumbers: [UInt64: [UInt64: Int]] = [:]
    /// Set while pasted text goes into a block as typing would.
    package var isPastingText = false
    /// The HTML block or footnote showing its source to be edited rather than rendered (`BlockListEngine+RenderedBlocks.swift`).
    package var revealedBlock: BlockID?
    /// Whether each HTML block or footnote asked about renders (`showsRendered`), until it changes.
    package var rendersSource: [BlockID: Bool] = [:]
    /// How far each code block is scrolled sideways, so its segments scroll as one and it's where it was when it scrolls
    /// back into view (`codeBlockDidScroll`).
    package var codeScrollOffsets: [BlockID: CGFloat] = [:]
    /// How far each table is scrolled sideways, by table: its rows scroll as one.
    package var tableScrollOffsets: [UInt64: CGFloat] = [:]
    /// How wide each table's columns' text runs, by table, and each row's cells', by block, which the columns are sized
    /// from (`TableLayout`), until an edit to the table or a new theme; which of each table's rows they're sized from
    /// (`TableSampling`); and how they change (`TableColumnChanges`).
    package var tableColumnWidths: [UInt64: [CGFloat]] = [:]
    package var tableSampling: [UInt64: TableSampling] = [:]
    package var tableRowWidths: [BlockID: [CGFloat]] = [:]
    package var columnChanges = TableColumnChanges()
    /// Set while the list scrolls code blocks itself (placing a reused host, one segment following another): those
    /// scrolls aren't the person's, and recorded, a reused host's would replace its new block's place.
    package var isPlacingCode = false
    /// Whether blocks take the caret and typing: off while the file can't be saved.
    package var isEditable = false {
        willSet {
            if newValue != isEditable {
                // Re-showing its block would drop a composition.
                host.commitMarkedText()
                finishFrontMatterEditing(discarding: true)
            }
        }
        didSet {
            if isEditable != oldValue {
                host.editabilityDidChange()
                generation += 1
                tileBlocks()
                writingTools.availabilityDidChange()
                readAheadOfTyping()
            }
        }
    }
    /// Whether Writing Tools may read the document. Off for a locked note: it can send text to Apple's servers.
    package var allowsWritingTools = true {
        willSet {
            if newValue != allowsWritingTools {
                host.commitMarkedText()
            }
        }
        didSet {
            if allowsWritingTools != oldValue {
                writingTools.availabilityDidChange()
                host.writingToolsDidChange()
                closeLinkCardIfWritingToolsAreOff()
                // The front matter header's fields have Writing Tools of their own.
                generation += 1
                tileBlocks()
            }
        }
    }
    /// Where vertical caret moves aim, across blocks of different lengths, until the caret moves any other way.
    package var stickyX: CGFloat?
    /// The focus of the last selection `select` made, where it shows at a wrapped line's end: a selection's start, or an
    /// end the list holds, has no affinity of its own to say so (`showsUpstream`).
    var upstreamFocus: DocumentPosition?
    package let history = EditHistory()
    /// The controller showing its file here, which may be waiting to give it the keyboard (`EditorController.focus()`).
    package internal(set) weak var controller: EditorController? {
        didSet {
            if controller !== oldValue {
                host.controllerDidChange()
            }
        }
    }
    /// A long block's text as the selection's word count last read it (`EditorController.selectedWordCount()`), until
    /// the next edit or a count that reads no long block.
    package let selectionTextCache = LeafTextCache()
    /// The caret as an edit in a block began, before its text changed: where undoing the edit puts it back.
    package var caretBeforeEdit: DocumentPosition?
    /// The block's own selection the edit replaced, which undoing it selects again.
    package var selectionBeforeEdit: DocumentSelection?
    /// The block that has, or last had, the keyboard, whose selection still shows while the keyboard is elsewhere. A
    /// host sets it as a block takes the keyboard, or is given the caret without it.
    package weak var keyboardBlock: (any BlockTextHosting)? {
        didSet {
            if keyboardBlock != nil {
                keptPlace = nil
            }
            if keyboardBlock !== oldValue {
                // One selection shows at a time (`collapseBlockSelections()`). Not as the block is pooled (`nil`): its view
                // may still have the keyboard, and would tell the list its selection moved mid-commit.
                if keyboardBlock != nil, let oldValue {
                    collapseSelection(in: oldValue)
                }
                host.shownSelectionDidChange()
                readAheadOfTyping()
            }
        }
    }
    /// The selection the keyboard's last block had as its view went back to the pool (`BlockListEngine+KeptPlace.swift`).
    package var keptPlace: KeptPlace?
    /// The front matter header over item 0, once a document has shown one (`BlockListEngine+FrontMatter.swift`).
    package var frontMatterHeader: FrontMatterHeaderSession?
    package internal(set) var linkCard: LinkCardSession?
    package internal(set) var slashMenu: SlashMenuSession?
    /// How the mounted blocks whose views show more text than the document holds line up with it, until the document
    /// next changes (`BlockListEngine+ShownOffsets.swift`).
    var shownDrifts: [BlockID: KnownDrift] = [:]
    package var index = BlockHeightIndex(entries: PersistentBTree(), pointsPerEm: 15, width: 600)
    package var segmented: [BlockID: SegmentedText] = [:]
    /// Each segmented block's leaf as last known, checked by its id before use (`reshowRelinked(from:to:holding:)`).
    package var segmentedLeafHints: [BlockID: Int] = [:]
    /// A place gone to before the view had a width, as it's made (`scroll(to:leaf:)`), to go to again at its first tile
    /// with one: its blocks stood taller in the narrowest column until then.
    package var pendingPlace: (place: BlockListPlace, leaf: Int?)?
    package var mounted: [Int: MountedBlock] = [:]
    package var renderCache: [RenderKey: RenderedBlock] = [:]
    package var isTiling = false
    /// Counts document and theme changes; a mounted view or a measurement from an earlier one is stale.
    package var generation = 0
    package var prefetch: Task<Void, Never>?
    /// The parse of the block the caret is in (`BlockListEngine+ReadAhead.swift`).
    package var readAhead: (block: BlockID, task: Task<Void, Never>)?
    /// Whether `prefetch` is an idle batch (`BlockListEngine+Prefetch.swift`), which gives way to blocks near the view and
    /// waits until nothing has tiled for a while (`lastTiled`).
    package var isIdlePrefetch = false
    package var lastTiled = ContinuousClock.now
    package var idleMeasured: IdleMeasured?
    /// Where the view was scrolled when the last tile finished, to tell growth below the view from a scroll.
    package var lastTiledTop: CGFloat?
    /// The viewport's size when the last tile finished, to tell the nudge a resize gives the scroll from a scroll.
    package var lastTiledSize: CGSize?
    /// Whether the last tile left the view at the document's end, and not at its top as well.
    package var lastTiledAtEnd = false
    /// The viewport's top inset when the last tile finished, to tell the find bar opening from a scroll.
    package var lastInsetTop: CGFloat?
    /// Mounts and layouts so far, for the scroll benchmark.
    package var counters = BlockListStatistics()
    /// The open file's folder, which images' relative sources resolve in (`setImageSource`).
    package var imageDirectory: URL?
    /// Where images are kept: every window's, or a test's own.
    package var imageStore = ImageStore.shared
    /// Images loaded since the mounted blocks last laid out for them (`imageDidLoad(key:)`).
    package var loadedImages: Set<String> = []
    /// Whether this document may load images from the web, which the person allows document by document.
    package var allowsRemoteImages = false
    /// Every cell it renders reads it (`showsGoneImages`).
    let goneImages = GoneImageSwitch()
    /// The image the pointer is over, whose handle shows.
    package internal(set) var imageTarget: ImageResizeTarget?
    /// The size a drag of its handle would give, while one is under way.
    var imageResizePreview: CGRect?
    /// While a sketch is out on the app's canvas (`editSketch(_:)`).
    var editsSketch = false
    /// The blocks a handle is dragging, once lifted (`liftBlocks(_:)`).
    package internal(set) var draggedUnit: MoveUnit?
    /// Set for a list laid out on paper: the column runs the view's width past `printLeading`, with no space above the
    /// first block or below the last, since the page's margins hold the document.
    package var isPrintLayout = false
    /// Paper's column starts this far in, for the numbers of a top-level list that reach past the column's leading edge
    /// (`markerOverhang(in:theme:)`): on screen the window's margin holds them, where a page's edge would cut them.
    package var printLeading: CGFloat = 0
    /// While `document` is only a large file's start (a preview, `MarkdownParser.preview(of:)`), the whole file's size.
    private var wholeFileBytes: Int?
    package var isComplete: Bool {
        wholeFileBytes == nil
    }
    /// Below a preview's blocks, about as much height as the rest of the file will take, so the scroller's knob keeps
    /// its size and place when the rest arrives: worked out from the start's heights as they stand, so it follows a
    /// width or theme change and blocks being measured.
    package var restHeight: CGFloat {
        guard let wholeFileBytes, let document else {
            return 0
        }
        return Self.restHeight(after: document, fileBytes: wholeFileBytes, startHeight: index.totalHeight)
    }

    /// Whether the view's top is past a preview's blocks, in the height standing in for the rest.
    package var isInRest: Bool {
        restHeight > 0 && visibleTop >= contentBottom
    }

    package init(theme: EditorTheme) {
        self.theme = theme
        index.pointsPerEm = theme.pointsPerEm
        index.scales = TextScales(theme)
        history.engine = self
        writingTools.engine = self
    }

    /// Shows `document`, keeping the place of whatever block was at the top, and the caret in the block that had it, as
    /// across a reload: by identity, which a reload keeps for blocks that didn't change (`adoptingIdentities(from:)`), or
    /// by position when the block is gone or changed. Another file (`keepingPlace` false) keeps neither: its blocks'
    /// identities count from the same start, so they'd match blocks that have nothing to do with them. A document given
    /// `wholeFileBytes` is a preview of the file's start.
    package func setDocument(_ document: MarkdownDocument?, keepingPlace: Bool = true, wholeFileBytes: Int? = nil) {
        // Writing Tools' offsets are into the text this replaces.
        writingTools.personWillEdit()
        // At the very end (End or ⌘↓ while the rest parsed), the view goes to the whole file's end; elsewhere past the
        // start's blocks, it stays as far down.
        let viewport = host.viewport
        let restTop = keepingPlace && isInRest
            ? (viewport.minY >= scrollLimits.upper - 0.5 ? CGFloat.greatestFiniteMagnitude : viewport.minY)
            : nil
        let place = keepingPlace ? topPlace() : nil
        let placeBlock = place.flatMap { place in self.document.map { $0.leaves[min(place.leaf, $0.leaves.count - 1)].id } }
        // In the model's content: a block can show more (`ShownOffsets`), which no block shown afresh shows.
        let caret = keepingPlace ? caretPosition().map(contentPosition(ofShown:)) : nil
        // Before the caches go: it asks whether its block shows rendered, which would fill them from this document.
        keepPlace(acrossReload: keepingPlace)
        let previous = self.document
        stickyX = nil
        selection = nil
        blockSelection = nil
        let hadKeyboard = finishOverBlocks()
        renderCache.removeAll()
        listNumbers.removeAll()
        rendersSource.removeAll()
        forgetTableWidths()
        columnChanges = TableColumnChanges()
        if !keepingPlace {
            revealedBlock = nil
            codeScrollOffsets.removeAll()
            tableScrollOffsets.removeAll()
        }
        prefetch?.cancel()
        prefetch = nil
        stopReadingAhead()
        pendingPlace = nil
        generation += 1
        self.document = document
        self.wholeFileBytes = wholeFileBytes
        let geometry = columnGeometry()
        estimate(document, width: geometry.width)
        // Only once the new document and index are in: pooling the caret's view and moving the keyboard switch the
        // input context, which an input method answers while the main run loop turns (`release(_:)`). Views go back to
        // the pool before the keyboard moves, dropping a composition that handing off the keyboard could commit.
        unmountAll()
        if hadKeyboard {
            // The keyboard stays in the document until the caret lands again.
            host.giveKeyboardToCanvas()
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

    /// Shows what `old` did, as this list takes the file back from it (`EditorController.detach(_:)`): SwiftUI's updates
    /// went to `old` alone. `showingItsDocument` is false where this one's text is the same already, though a save since
    /// may have remade its leaves: shown afresh, it would lose a selection or composition.
    package func takeOver(from old: BlockListEngine, showingItsDocument: Bool) {
        // First: the settings below land a composition open here, which has to go into the blocks the session has.
        if showingItsDocument {
            setDocument(old.document, wholeFileBytes: old.wholeFileBytes)
        }
        setImageSource(directory: old.imageDirectory, allowsRemote: old.allowsRemoteImages)
        setTheme(old.theme)
        showsGoneImages = old.showsGoneImages
        allowsWritingTools = old.allowsWritingTools
        isEditable = old.isEditable
    }

    /// Finishes what's open over the blocks of the document being replaced, returning whether the keyboard was in the list.
    private func finishOverBlocks() -> Bool {
        finishFrontMatterEditing(discarding: true)
        // Its blocks are the document's before; the keyboard a link's card had stays in the document.
        let cardHadKeyboard = linkCardHasKeyboard
        closeOverlays()
        // A run of typing names its block by identity, which another document's blocks can share.
        history.breakTypingRun()
        return cardHadKeyboard || host.listHasKeyboard
    }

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

    package func scroll(toTop top: CGFloat) {
        pendingPlace = nil
        let limits = scrollLimits
        host.scrollViewport(toY: min(max(top, limits.lower), limits.upper))
    }

    /// About how tall the rest of the file a preview stops short of will stand: as tall per byte as the preview's own
    /// blocks, whose bytes end where its epilogue does.
    private static func restHeight(after preview: MarkdownDocument, fileBytes: Int, startHeight: Double) -> CGFloat {
        guard case .source(let epilogue) = preview.epilogue, epilogue.upperBound > 0 else {
            return 0
        }
        let rest = fileBytes - epilogue.upperBound
        return CGFloat(startHeight / Double(epilogue.upperBound) * Double(rest)).rounded()
    }

    /// Where block `id` is now, by looking: done once per reload, never per keystroke.
    package func leafIndex(of id: BlockID) -> Int? {
        document?.leaves.enumerated().first { $0.element.id == id }?.offset
    }

    package func setTheme(_ theme: EditorTheme) {
        guard theme != self.theme else {
            return
        }
        // Re-showing its block would drop a composition.
        host.commitMarkedText()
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

    /// Where the column sits: centered, at most the theme's column width, inside the side margins.
    package func columnGeometry() -> ColumnGeometry {
        let available = host.viewport.width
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

    /// The scroll positions the view takes: from the viewport's top inset above the canvas (the find bar's height, while
    /// it shows over the top) to the canvas's end.
    package var scrollLimits: (lower: CGFloat, upper: CGFloat) {
        let insets = host.viewportInsets
        let lower = -insets.top
        return (lower, max(host.canvasHeight - host.viewport.height + insets.bottom, lower))
    }

    /// The top of what shows, in the canvas: below the find bar while it shows. Anchors hold what's here still.
    package var visibleTop: CGFloat {
        host.viewport.minY + host.viewportInsets.top
    }

    /// The bottom of what shows, in the canvas: above the keyboard and its bar, which the iOS view runs beneath.
    package var visibleBottom: CGFloat {
        host.viewport.maxY - host.viewportInsets.bottom
    }

    /// Where the last block's slot ends, in the canvas.
    package var contentBottom: CGFloat {
        columnGeometry().top + CGFloat(index.totalHeight)
    }

    package func sizeCanvas(_ geometry: ColumnGeometry) {
        let bottom = isPrintLayout ? 0 : (theme.pointsPerEm * EditorMetrics.documentBottomPadding).rounded()
        let height = geometry.top + CGFloat(index.totalHeight) + restHeight + bottom
        let viewport = host.viewport
        host.sizeCanvas(CGSize(width: viewport.width, height: max(height, viewport.height)))
    }

    package func unmountAll() {
        // Unmounted before any is pooled: pooling the caret's view can turn the run loop (`release(_:)`), and a tile
        // then mustn't find views already in the pool still mounted.
        let views = mounted.values.map(\.view)
        mounted.removeAll()
        frontMatterHeader?.host.isHidden = true
        for view in views {
            enqueue(view)
        }
    }
}

package struct ColumnGeometry: Equatable {
    /// The column's leading edge and width, in the canvas.
    package let leading: CGFloat
    package let width: CGFloat
    /// The space above the first block.
    package let top: CGFloat
}
