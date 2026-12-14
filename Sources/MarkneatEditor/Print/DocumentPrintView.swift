import AppKit
import MarkneatEditorCore
import MarkneatKit

/// A document laid out on paper (`PaperLayout`) for File ▸ Print… and Export as PDF…, in the light appearance whatever
/// the Mac's, each page headed with the document's title and footed with its number of the total. For each page, AppKit
/// asks `rectForPage(_:)` before drawing it, which mounts that page's blocks.
public final class DocumentPrintView: NSView {
    public let title: String
    let list: BlockListView
    let paper: PaperLayout
    /// What prints; `nil` in a view that's only drawn.
    private let printInfo: NSPrintInfo?
    /// The stretch of the layout the list is mounted over (`rectForPage(_:)`).
    private var mountedPage: NSRect?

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
        let list = BlockListView(theme: PaperLayout.theme(theme))
        list.appearance = NSAppearance(named: .aqua)
        list.hasVerticalScroller = false
        list.drawsBackground = false
        list.frame = NSRect(origin: .zero, size: page)
        self.list = list
        paper = PaperLayout(
            document,
            engine: list.engine,
            imageDirectory: imageDirectory,
            allowsRemoteImages: allowsRemoteImages,
            images: images,
            page: page
        )
        super.init(frame: NSRect(origin: .zero, size: page))
        appearance = list.appearance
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

    /// Each page's stretch of the layout, top to bottom.
    var pages: [Range<CGFloat>] {
        paper.pages
    }

    /// Measures every block and loads every image, then breaks the layout into pages. Reports the share done, for a long
    /// document's progress; throws `CancellationError` when its task is cancelled.
    public func prepare(progress: (Double) -> Void = { _ in }) async throws {
        try await paper.prepare(progress: progress)
        setFrameSize(NSSize(width: frame.width, height: paper.height))
    }

    /// Lays the document out again for `info`'s page: a printer chosen in the panel may lack the paper (Markneat's panel
    /// asks for no paper controls, `NSPrintPanel.Options`, leaving them to Page Setup).
    private func layOutAgain(for info: NSPrintInfo) {
        let page = Self.pageSize(of: info)
        let list = list
        if paper.layOutAgain(for: page, framing: { list.frame = NSRect(origin: .zero, size: $0) }) {
            setFrameSize(NSSize(width: page.width, height: paper.height))
        }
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
        range.pointee = NSRange(location: 1, length: paper.pageCount)
        return true
    }

    /// Mounts page `page`'s blocks, then hands AppKit its stretch of the layout to draw.
    public override func rectForPage(_ page: Int) -> NSRect {
        let rect = paper.stretch(ofPage: page)
        guard rect.height > 0 else {
            return rect
        }
        list.frame = rect
        list.contentView.scroll(to: NSPoint(x: 0, y: rect.minY))
        list.reflectScrolledClipView(list.contentView)
        list.layoutSubtreeIfNeeded()
        mountedPage = rect
        return rect
    }

    public override func draw(_ dirtyRect: NSRect) {
        if let mountedPage {
            PageRenderer.draw(list.engine, chrome: list.canvas.chrome, page: mountedPage)
        }
    }

    public override var printJobTitle: String {
        title
    }

    public override var pageHeader: NSAttributedString {
        Self.margin(title)
    }

    public override var pageFooter: NSAttributedString {
        Self.margin("Page \(NSPrintOperation.current?.currentPage ?? 1) of \(paper.pageCount)")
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
