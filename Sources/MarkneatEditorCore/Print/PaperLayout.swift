import MarkneatKit

/// A document laid out on paper, for printing, a PDF, or a thumbnail: the rendered view's blocks less its front matter
/// (`MarkdownDocument.removingFrontMatter()`), its footnotes numbered and gathered after them
/// (`MarkdownDocument.gatheringFootnotes()`), at the page's width, broken into pages between blocks (`PrintPagination`).
///
/// It lays out through a host's list in print layout, which nobody sees. Each page is drawn by framing the list over that
/// page's stretch of the layout (`stretch(ofPage:)`) and scrolling it there, so it mounts that page's blocks alone, which
/// `PageRenderer` draws: a long document costs what a page does, apart from measuring every block first
/// (`prepare(progress:)`).
@MainActor
package final class PaperLayout {
    /// Body text on paper, as a share of the text size on screen: a screen's 15 points prints at about 11.
    package static let paperScale: CGFloat = 0.75

    package let engine: BlockListEngine
    /// The rule above the footnotes, which a page keeps with the first of them.
    package let notesRule: BlockID?
    /// The page the layout and its pages are cut for.
    package private(set) var page: CGSize
    /// Each page's stretch of the layout, top to bottom.
    package private(set) var pages: [Range<CGFloat>] = []
    private var isPrepared = false
    /// The images the pages draw, held so the store's cache can't let go of them before they do.
    private var images: [DecodedImage] = []

    /// `theme` at paper's text size, which the list laying a document out must be made with.
    package static func theme(_ theme: EditorTheme) -> EditorTheme {
        EditorTheme(
            textSize: (theme.textSize * paperScale).rounded(),
            accent: theme.accent,
            bodyFont: theme.bodyFontChoice,
            headingFont: theme.headingFontChoice,
            codeFont: theme.codeFontChoice,
            lineSpacing: theme.lineSpacing,
            columnWidth: nil
        )
    }

    /// Lays `document` out through `engine`, whose host is made with `theme(_:)` and framed to `page`, its images from
    /// `images` where that isn't the store every window shares. Call `prepare(progress:)` before drawing a page.
    package init(
        _ document: MarkdownDocument,
        engine: BlockListEngine,
        imageDirectory: URL?,
        allowsRemoteImages: Bool,
        images: ImageStore? = nil,
        page: CGSize
    ) {
        self.engine = engine
        self.page = page
        let gathered = document.removingFrontMatter().gatheringFootnotes()
        notesRule = gathered.rule
        engine.isPrintLayout = true
        // Before the list takes the document, whose first blocks it shows, and loads the images of, at once.
        if let images {
            engine.imageStore = images
        }
        engine.setImageSource(directory: imageDirectory, allowsRemote: allowsRemoteImages, renderingAgain: false)
        engine.printLeading = BlockListEngine.markerOverhang(in: gathered.document, theme: engine.theme)
        engine.setDocument(gathered.document, keepingPlace: false)
    }

    /// The layout's height: the last page's end.
    package var height: CGFloat {
        pages.last?.upperBound ?? page.height
    }

    /// The pages counted in a header or footer: a document with nothing to print (no blocks, or front matter alone)
    /// still prints its one page headed and footed.
    package var pageCount: Int {
        max(pages.count, 1)
    }

    /// Measures every block and loads every image, then breaks the layout into pages. Reports the share done, for a long
    /// document's progress; throws `CancellationError` when its task is cancelled.
    package func prepare(progress: (Double) -> Void = { _ in }) async throws {
        (pages, images) = try await engine.layOutPages(height: page.height, keepingWithNext: notesRule, progress: progress)
        isPrepared = true
        progress(1)
    }

    /// Lays the document out again for pages of `size`, on the main actor, when it isn't the size the pages were cut for:
    /// a print panel can change the paper and asks for the pages again at once. `framing` frames the host's list to the
    /// new size first. `true` when it laid out again.
    package func layOutAgain(for size: CGSize, framing: (CGSize) -> Void) -> Bool {
        guard isPrepared, size != page else {
            return false
        }
        let widthChanged = size.width != page.width
        page = size
        framing(size)
        pages = engine.layOutPagesNow(height: size.height, keepingWithNext: notesRule, remeasuring: widthChanged)
        return true
    }

    /// Page `number`'s stretch of the layout, counting from 1, which the host frames and scrolls its list over before
    /// drawing it; no height past the last page.
    package func stretch(ofPage number: Int) -> CGRect {
        guard number >= 1, number <= pages.count else {
            return number == 1 && pages.isEmpty ? CGRect(origin: .zero, size: page) : CGRect(x: 0, y: 0, width: page.width, height: 0)
        }
        let stretch = pages[number - 1]
        return CGRect(x: 0, y: stretch.lowerBound, width: page.width, height: stretch.upperBound - stretch.lowerBound)
    }
}
