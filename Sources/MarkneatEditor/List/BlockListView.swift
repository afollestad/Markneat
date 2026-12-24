import AppKit
import MarkneatEditorCore
import MarkneatKit

/// The rendered document on the Mac: a scroll view over `BlockListCanvas`, hosting `BlockListEngine`, which decides what
/// mounts where, and handing it the window's events.
public final class BlockListView: NSScrollView {
    package let engine: BlockListEngine
    /// The undo manager of the fields shown over the blocks (`undoManager`).
    let fieldsUndoManager = UndoManager()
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
    var isVoiceOverOn: () -> Bool = { NSWorkspace.shared.isVoiceOverEnabled }
    var writingTools: WritingToolsSession {
        engine.writingTools
    }
    lazy var headingsRotor = NSAccessibilityCustomRotor(rotorType: .heading, itemSearchDelegate: self)
    let findClient = MarkdownFindClient()
    let textFinder = NSTextFinder()
    /// Replace All's replacements, gathered as AppKit hands them over, until they're made in one commit
    /// (`willReplaceFound(_:)`).
    var pendingReplacements: [(range: NSRange, string: String)]?
    /// Incremental search's matches, in find's offsets, sorted: the canvas highlights those on screen.
    var findMatches: [NSRange] = []
    /// Set while a press is followed (`followPress`), which runs `afterPress` once it ends.
    var isFollowingPress = false
    var afterPress: [() -> Void] = []
    private var findMatchesObservation: NSKeyValueObservation?
    /// Where a Shift-click that moved the keyboard extends from: AppKit gives the clicked view the keyboard before its
    /// `mouseDown`, which by then would find the anchor gone (`keyboardWillMove(to:)`).
    var shiftClickAnchor: DocumentPosition?
    /// Tests stand in for `NSApp.currentEvent`, which only an event the app received sets.
    var currentEvent: () -> NSEvent? = { NSApp.currentEvent }
    /// Where Copy and Paste go: the general pasteboard, or a test's own.
    var pasteboard = NSPasteboard.general
    /// Where a drag's events come from, in place of the window's queue: a test's own, as a test mustn't post events
    /// (`Tests/AGENTS.md`).
    var dragEvents: ((_ follow: (NSEvent) -> Bool) -> Void)?
    let canvas = BlockListCanvas()
    let pool = BlockViewPool<TextBlockView>()
    var controller: EditorController? {
        engine.controller
    }
    var spelling = BlockListSpelling()
    /// The drag last asked about, by sequence number, and whether it brings images (`dragHoldsImages(_:)`).
    var imageDrag: (sequence: Int, holdsImages: Bool)?
    /// The outline and handle over the image under the pointer, while there's one (`BlockListEngine+ImageResize.swift`).
    var imageOverlay: ImageResizeOverlay?
    var itemSwipes = ItemSwipeTracker()
    var itemSwipeMonitor: Any?

    public var theme: EditorTheme {
        engine.theme
    }
    /// Whether blocks take the caret and typing: off while the file can't be saved.
    public var isEditable: Bool {
        get { engine.isEditable }
        set { engine.isEditable = newValue }
    }
    /// The open file's folder, which images' relative sources resolve in (`BlockListEngine.setImageSource`).
    public var imageDirectory: URL? {
        engine.imageDirectory
    }
    /// Whether this document may load images from the web, which the person allows document by document.
    public var allowsRemoteImages: Bool {
        engine.allowsRemoteImages
    }
    public var isComplete: Bool {
        engine.isComplete
    }

    public init(theme: EditorTheme) {
        engine = BlockListEngine(theme: theme)
        super.init(frame: .zero)
        engine.host = self
        hasVerticalScroller = true
        hasHorizontalScroller = false
        autohidesScrollers = true
        borderType = .noBorder
        drawsBackground = true
        backgroundColor = .textBackgroundColor
        verticalScroller = BlockListScroller()
        documentView = canvas
        canvas.list = self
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
        canvas.writingToolsCoordinator = writingTools.makeCoordinator()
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
        if let itemSwipeMonitor {
            NSEvent.removeMonitor(itemSwipeMonitor)
        }
        if let tag = spelling.madeSearchTag {
            NSSpellChecker.shared.closeSpellDocument(withTag: tag)
        }
    }

    /// Shows `document`, keeping the place of whatever block was at the top, and the caret in the block that had it
    /// (`BlockListEngine.setDocument`).
    public func setDocument(_ document: MarkdownDocument?, keepingPlace: Bool = true, wholeFileBytes: Int? = nil) {
        engine.setDocument(document, keepingPlace: keepingPlace, wholeFileBytes: wholeFileBytes)
    }

    public func setTheme(_ theme: EditorTheme) {
        engine.setTheme(theme)
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        followSpellingNotices()
        followItemSwipes()
        controller?.applyPendingFocus()
        controller?.applyPendingCaret()
    }

    public override func tile() {
        super.tile()
        engine.tileBlocks()
    }

    public override func reflectScrolledClipView(_ clipView: NSClipView) {
        super.reflectScrolledClipView(clipView)
        engine.tileBlocks()
    }
}
