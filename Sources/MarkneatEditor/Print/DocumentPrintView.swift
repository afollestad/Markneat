import AppKit
import MarkneatEditorCore
import MarkneatKit

/// A document laid out on paper, for File ▸ Print… and Export as PDF…: the rendered view's blocks less its front matter
/// (`MarkdownDocument.removingFrontMatter()`), its footnotes numbered and gathered after them
/// (`MarkdownDocument.gatheringFootnotes()`), at the page's width, in the light appearance whatever the Mac's, broken
/// into pages between blocks (`PrintPagination`), each page headed with the document's title and footed with its number
/// of the total.
///
/// Its one subview is a `BlockListView` in print layout. For each page, AppKit asks `rectForPage(_:)` before drawing it,
/// and the list is framed over that page's stretch of the layout and scrolled to it, so it mounts that page's blocks
/// alone: a long document costs what a page does, apart from measuring every block first (`prepare(progress:)`).
public final class DocumentPrintView: NSView {
    /// Body text on paper, as a share of the text size on screen: a screen's 15 points prints at about 11.
    static let paperScale: CGFloat = 0.75

    public let title: String
    let list: BlockListView
    /// What prints; `nil` in a view that's only drawn.
    private let printInfo: NSPrintInfo?
    /// The page the layout and its pages are cut for: Page Setup's, until the print panel changes the paper.
    private var laidOutPage: NSSize
    private var isPrepared = false
    /// The images the pages draw, held so the store's cache can't let go of them before they do.
    private var images: [DecodedImage] = []
    /// The rule above the footnotes, which a page keeps with the first of them.
    let notesRule: BlockID?
    /// Each page's stretch of the layout, top to bottom.
    private(set) var pages: [Range<CGFloat>] = []

    /// Lays `document` out for the paper and margins of `printInfo` (a copy of it, with a header and footer, is what
    /// prints), in `theme`'s fonts and spacing at paper's text size. Call `prepare(progress:)` before printing.
    public convenience init(
        document: MarkdownDocument,
        title: String,
        theme: EditorTheme,
        imageDirectory: URL?,
        allowsRemoteImages: Bool,
        printInfo: NSPrintInfo
    ) {
        let info = printInfo.copy() as? NSPrintInfo ?? NSPrintInfo()
        info.dictionary()[NSPrintInfo.AttributeKey.headerAndFooter] = true
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false
        self.init(
            document: document,
            title: title,
            theme: theme,
            imageDirectory: imageDirectory,
            allowsRemoteImages: allowsRemoteImages,
            page: Self.pageSize(of: info),
            printInfo: info
        )
    }

    /// Lays `document` out for pages of `page`'s size, its images from `images` where that isn't the store every
    /// window shares. With no `printInfo` the view is only ever drawn, never printed (`DocumentThumbnail`): making an
    /// `NSPrintInfo` asks the print system for the Mac's printers and paper, which a sandboxed extension is refused.
    init(
        document: MarkdownDocument,
        title: String,
        theme: EditorTheme,
        imageDirectory: URL?,
        allowsRemoteImages: Bool,
        images: ImageStore? = nil,
        page: NSSize,
        printInfo: NSPrintInfo?
    ) {
        self.title = title
        self.printInfo = printInfo
        list = BlockListView(theme: EditorTheme(
            textSize: (theme.textSize * Self.paperScale).rounded(),
            accent: theme.accent,
            bodyFont: theme.bodyFontChoice,
            headingFont: theme.headingFontChoice,
            codeFont: theme.codeFontChoice,
            lineSpacing: theme.lineSpacing,
            columnWidth: nil
        ))
        laidOutPage = page
        let gathered = document.removingFrontMatter().gatheringFootnotes()
        notesRule = gathered.rule
        super.init(frame: NSRect(origin: .zero, size: page))
        appearance = NSAppearance(named: .aqua)
        list.engine.isPrintLayout = true
        list.hasVerticalScroller = false
        list.drawsBackground = false
        list.frame = NSRect(origin: .zero, size: page)
        // Before the list takes the document, whose first blocks it shows, and loads the images of, at once.
        if let images {
            list.engine.imageStore = images
        }
        list.engine.setImageSource(directory: imageDirectory, allowsRemote: allowsRemoteImages, renderingAgain: false)
        list.engine.printLeading = BlockListView.markerOverhang(in: gathered.document, theme: list.theme)
        list.setDocument(gathered.document, keepingPlace: false)
        addSubview(list)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override var isFlipped: Bool { true }

    /// The page's printable size in this view's points: inside the margins, and larger by however much Page Setup's
    /// scale shrinks what prints.
    static func pageSize(of info: NSPrintInfo) -> NSSize {
        let scale = max(info.scalingFactor, 0.01)
        return NSSize(
            width: floor((info.paperSize.width - info.leftMargin - info.rightMargin) / scale),
            height: floor((info.paperSize.height - info.topMargin - info.bottomMargin) / scale)
        )
    }

    /// Measures every block and loads every image, then breaks the layout into pages. Reports the share done, for a long
    /// document's progress; throws `CancellationError` when its task is cancelled.
    public func prepare(progress: (Double) -> Void = { _ in }) async throws {
        images = try await list.measureEverything { progress(0.9 * $0) }
        guard let document = list.engine.document, list.engine.index.count > 0 else {
            pages = []
            isPrepared = true
            return
        }
        let height = laidOutPage.height
        let items = await BlockListView.printItems(of: list.engine.index, in: document, keepingWithNext: notesRule)
        try Task.checkCancellation()
        let breaking = items.indices.filter { PrintPagination.breaksBetweenLines(items[$0], pageHeight: height) }
        let lines = try await list.lineBottoms(ofItems: breaking)
        pages = await Self.paginate(items, pageHeight: height, lineBottoms: lines)
        try Task.checkCancellation()
        setFrameSize(NSSize(width: frame.width, height: pages.last?.upperBound ?? frame.height))
        isPrepared = true
        progress(1)
    }

    @concurrent
    private static func paginate(_ items: [PrintPagination.Item], pageHeight: CGFloat, lineBottoms: [Int: [CGFloat]]) async -> [Range<CGFloat>] {
        PrintPagination.pages(count: items.count, item: { items[$0] }, pageHeight: pageHeight, lineBottoms: { lineBottoms[$0] ?? [] })
    }

    /// Lays the document out again for `info`'s page, when it isn't the one the pages were cut for: the print panel can
    /// change the operation's paper (a printer chosen there that lacks it, or paper controls should the panel show them;
    /// Markneat's asks for none, `NSPrintPanel.Options`, leaving them to Page Setup), and AppKit asks for the pages again
    /// at once, so this measures on the main actor, every block for a new width: about a second per megabyte (debug).
    private func layOutAgain(for info: NSPrintInfo) {
        let page = Self.pageSize(of: info)
        guard isPrepared, page != laidOutPage else {
            return
        }
        let widthChanged = page.width != laidOutPage.width
        laidOutPage = page
        setFrameSize(NSSize(width: page.width, height: frame.height))
        list.frame = NSRect(origin: .zero, size: page)
        if widthChanged {
            list.measureEverythingNow()
        }
        guard let document = list.engine.document, list.engine.index.count > 0 else {
            pages = []
            return
        }
        let items = BlockListView.printItemsNow(of: list.engine.index, in: document, keepingWithNext: notesRule)
        let breaking = items.indices.filter { PrintPagination.breaksBetweenLines(items[$0], pageHeight: page.height) }
        let lines = list.lineBottomsNow(ofItems: breaking)
        pages = PrintPagination.pages(count: items.count, item: { items[$0] }, pageHeight: page.height, lineBottoms: { lines[$0] ?? [] })
        setFrameSize(NSSize(width: page.width, height: pages.last?.upperBound ?? page.height))
    }

    /// An operation printing this view, with the print panel; or, given `pdf`, saving it there as a PDF without one.
    public func operation(savingPDFTo pdf: URL? = nil) -> NSPrintOperation {
        let info = printInfo?.copy() as? NSPrintInfo ?? printInfo ?? NSPrintInfo()
        if let pdf {
            info.jobDisposition = .save
            info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = pdf
        }
        let operation = NSPrintOperation(view: self, printInfo: info)
        operation.jobTitle = title
        operation.showsPrintPanel = pdf == nil
        return operation
    }

    public override func knowsPageRange(_ range: NSRangePointer) -> Bool {
        if let info = NSPrintOperation.current?.printInfo {
            layOutAgain(for: info)
        }
        range.pointee = NSRange(location: 1, length: max(pages.count, 1))
        return true
    }

    /// Mounts page `page`'s blocks, then hands AppKit its stretch of the layout to draw.
    public override func rectForPage(_ page: Int) -> NSRect {
        guard page >= 1, page <= pages.count else {
            // A document with nothing to print (no blocks, or front matter alone) still prints its one page headed and
            // footed, which a page of no height would draw without.
            return page == 1 && pages.isEmpty ? NSRect(origin: .zero, size: laidOutPage) : NSRect(x: 0, y: 0, width: bounds.width, height: 0)
        }
        let stretch = pages[page - 1]
        let rect = NSRect(x: 0, y: stretch.lowerBound, width: bounds.width, height: stretch.upperBound - stretch.lowerBound)
        list.frame = rect
        list.contentView.scroll(to: NSPoint(x: 0, y: stretch.lowerBound))
        list.reflectScrolledClipView(list.contentView)
        list.layoutSubtreeIfNeeded()
        return rect
    }

    public override var printJobTitle: String {
        title
    }

    public override var pageHeader: NSAttributedString {
        Self.margin(title)
    }

    public override var pageFooter: NSAttributedString {
        Self.margin("Page \(NSPrintOperation.current?.currentPage ?? 1) of \(max(pages.count, 1))")
    }

    /// A header's or footer's line: small, gray, centered.
    private static func margin(_ text: String) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byTruncatingMiddle
        return NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 9),
            .foregroundColor: NSColor(white: 0.45, alpha: 1),
            .paragraphStyle: paragraph
        ])
    }
}
