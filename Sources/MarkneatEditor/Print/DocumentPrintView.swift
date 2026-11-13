import AppKit
import MarkneatKit

/// A document laid out on paper, for File ▸ Print… and Export as PDF…: the rendered view's blocks at the page's width,
/// in the light appearance whatever the Mac's, broken into pages between blocks (`PrintPagination`), each page headed with
/// the document's title and footed with its number of the total.
///
/// Its one subview is a `BlockListView` in print layout. For each page, AppKit asks `rectForPage(_:)` before drawing it,
/// and the list is framed over that page's stretch of the layout and scrolled to it, so it mounts that page's blocks
/// alone: a long document costs what a page does, apart from measuring every block first (`prepare(progress:)`).
public final class DocumentPrintView: NSView {
    /// Body text on paper, as a share of the text size on screen: a screen's 15 points prints at about 11.
    static let paperScale: CGFloat = 0.75

    public let title: String
    let list: BlockListView
    private let printInfo: NSPrintInfo
    /// Each page's stretch of the layout, top to bottom.
    private(set) var pages: [Range<CGFloat>] = []

    /// Lays `document` out for the paper and margins of `printInfo` (a copy of it, with a header and footer, is what
    /// prints), in `theme`'s fonts and spacing at paper's text size. Call `prepare(progress:)` before printing.
    public init(
        document: MarkdownDocument,
        title: String,
        theme: EditorTheme,
        imageDirectory: URL?,
        allowsRemoteImages: Bool,
        printInfo: NSPrintInfo
    ) {
        self.title = title
        let info = printInfo.copy() as? NSPrintInfo ?? NSPrintInfo()
        info.dictionary()[NSPrintInfo.AttributeKey.headerAndFooter] = true
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false
        self.printInfo = info
        list = BlockListView(theme: EditorTheme(
            textSize: (theme.textSize * Self.paperScale).rounded(),
            accent: theme.accent,
            bodyFont: theme.bodyFontChoice,
            headingFont: theme.headingFontChoice,
            codeFont: theme.codeFontChoice,
            lineSpacing: theme.lineSpacing,
            columnWidth: nil
        ))
        let page = Self.pageSize(of: info)
        super.init(frame: NSRect(origin: .zero, size: page))
        appearance = NSAppearance(named: .aqua)
        list.isPrintLayout = true
        list.hasVerticalScroller = false
        list.drawsBackground = false
        list.frame = NSRect(origin: .zero, size: page)
        list.setImageSource(directory: imageDirectory, allowsRemote: allowsRemoteImages, renderingAgain: false)
        list.setDocument(document, keepingPlace: false)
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
        try await list.measureEverything { progress(0.9 * $0) }
        guard let document = list.document, list.index.count > 0 else {
            pages = []
            return
        }
        let height = Self.pageSize(of: printInfo).height
        let items = await BlockListView.printItems(of: list.index, in: document)
        try Task.checkCancellation()
        let tall = items.indices.filter { items[$0].bottom - items[$0].top > height }
        let lines = try await list.lineBottoms(ofItems: tall)
        pages = await Self.paginate(items, pageHeight: height, lineBottoms: lines)
        try Task.checkCancellation()
        setFrameSize(NSSize(width: frame.width, height: pages.last?.upperBound ?? frame.height))
        progress(1)
    }

    @concurrent
    private static func paginate(_ items: [PrintPagination.Item], pageHeight: CGFloat, lineBottoms: [Int: [CGFloat]]) async -> [Range<CGFloat>] {
        PrintPagination.pages(count: items.count, item: { items[$0] }, pageHeight: pageHeight, lineBottoms: { lineBottoms[$0] ?? [] })
    }

    /// An operation printing this view, with the print panel; or, given `pdf`, saving it there as a PDF without one.
    public func operation(savingPDFTo pdf: URL? = nil) -> NSPrintOperation {
        let info = printInfo.copy() as? NSPrintInfo ?? printInfo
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
        range.pointee = NSRange(location: 1, length: max(pages.count, 1))
        return true
    }

    /// Mounts page `page`'s blocks, then hands AppKit its stretch of the layout to draw.
    public override func rectForPage(_ page: Int) -> NSRect {
        guard page >= 1, page <= pages.count else {
            return NSRect(x: 0, y: 0, width: bounds.width, height: 0)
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
