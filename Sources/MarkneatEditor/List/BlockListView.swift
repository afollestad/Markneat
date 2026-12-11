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
    /// A long block's text as the selection's word count last read it (`EditorController.selectedWordCount()`), until
    /// the next edit or a count that reads no long block.
    let selectionTextCache = LeafTextCache()
    /// Writing Tools over the document, which the canvas's coordinator works through (`WritingToolsSession`).
    let writingTools = WritingToolsSession()
    lazy var headingsRotor = NSAccessibilityCustomRotor(rotorType: .heading, itemSearchDelegate: self)
    let findClient = MarkdownFindClient()
    let textFinder = NSTextFinder()
    /// Replace All's replacements, gathered as AppKit hands them over, until they're made in one commit
    /// (`willReplaceFound(_:)`).
    var pendingReplacements: [(range: NSRange, string: String)]?
    /// Incremental search's matches, in find's offsets, sorted: the canvas highlights those on screen.
    var findMatches: [NSRange] = []
    var linkCard: LinkCardSession?
    var slashMenu: SlashMenuSession?
    /// The front matter header over item 0, once a document has shown one (`BlockListView+FrontMatter.swift`).
    var frontMatterHeader: FrontMatterHeaderSession?
    /// Set while a press is followed (`followPress`), which runs `afterPress` once it ends.
    var isFollowingPress = false
    var afterPress: [() -> Void] = []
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
    let history = EditHistory()
    /// How the mounted blocks whose views show more text than the document holds line up with it, until the document
    /// next changes (`BlockListView+ShownOffsets.swift`).
    var shownDrifts: [BlockID: KnownDrift] = [:]
    let canvas = BlockListCanvas()
    let pool = BlockViewPool()
    /// The controller showing its file here, which may be waiting to give it the keyboard (`EditorController.focus()`).
    weak var controller: EditorController? {
        didSet {
            if controller !== oldValue {
                spellingFileDidChange()
            }
        }
    }
    var spelling = BlockListSpelling()
    /// The drag last asked about, by sequence number, and whether it brings images (`dragHoldsImages(_:)`).
    var imageDrag: (sequence: Int, holdsImages: Bool)?
    /// The images last set coming in (`insert(_:)`), which the next wait for, so images go in in the order they came.
    var imageImport: Task<Bool, Never>?
    /// The outline and handle over the image under the pointer, while there's one (`BlockListView+ImageResize.swift`).
    var imageOverlay: ImageResizeOverlay?

    public var theme: EditorTheme {
        engine.theme
    }
    /// Whether blocks take the caret and typing: off while the file can't be saved.
    public var isEditable: Bool {
        get { engine.isEditable }
        set { engine.isEditable = newValue }
    }
    /// The open file's folder, which images' relative sources resolve in (`setImageSource`).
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
