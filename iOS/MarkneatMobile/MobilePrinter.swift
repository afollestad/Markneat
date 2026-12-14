import MarkneatEditorCore
import MarkneatKit
import MarkneatUI
import UIKit

/// Saves PDFs, and prints them through UIKit's print panel, on the paper the region uses with the Mac's default margins.
struct MobilePrinter: DocumentPrinter {
    let system: MobileSystem

    func layout(
        _ document: MarkdownDocument,
        title: String,
        theme: EditorTheme,
        imageDirectory: URL,
        allowsRemoteImages: Bool
    ) -> any PrintLayout {
        MobilePrintLayout(
            document, title: title, theme: theme, imageDirectory: imageDirectory, allowsRemoteImages: allowsRemoteImages, system: system
        )
    }
}

/// A document laid out on paper through a rendered view nobody sees, in the light appearance whatever the device's,
/// each page headed with the document's title and footed with its number of the total.
final class MobilePrintLayout: PrintLayout {
    /// Around the text, as an `NSPrintInfo` has by default; the header and footer sit in the top and bottom ones.
    static let margins = UIEdgeInsets(top: 90, left: 72, bottom: 90, right: 72)

    let title: String
    let paper: PaperLayout
    private let list: BlockListUIView
    private let system: MobileSystem

    init(
        _ document: MarkdownDocument,
        title: String,
        theme: EditorTheme,
        imageDirectory: URL?,
        allowsRemoteImages: Bool,
        system: MobileSystem
    ) {
        self.title = title
        self.system = system
        list = BlockListUIView(theme: PaperLayout.theme(theme))
        list.overrideUserInterfaceStyle = .light
        let page = Self.textSize(on: Self.regionalPaper)
        list.frame = CGRect(origin: .zero, size: page)
        paper = PaperLayout(
            document,
            engine: list.engine,
            imageDirectory: imageDirectory,
            allowsRemoteImages: allowsRemoteImages,
            page: page
        )
    }

    /// US Letter where the region uses it, A4 elsewhere, as a Mac's default paper is.
    static var regionalPaper: CGSize {
        letterRegions.contains(Locale.current.region?.identifier ?? "") ? CGSize(width: 612, height: 792) : CGSize(width: 595, height: 842)
    }

    /// Where Letter is the usual paper, as the Unicode CLDR lists them.
    private static let letterRegions: Set = ["BZ", "CA", "CL", "CO", "CR", "GT", "MX", "NI", "PA", "PH", "PR", "SV", "US", "VE"]

    /// The text's room on paper of `size`.
    static func textSize(on size: CGSize) -> CGSize {
        CGSize(
            width: max(size.width - margins.left - margins.right, 120),
            height: max(size.height - margins.top - margins.bottom, 120)
        )
    }

    func prepare(progress: (Double) -> Void) async throws {
        try await paper.prepare(progress: progress)
    }

    func run(savingPDFTo pdf: URL?, in window: UIWindow?) async -> Bool {
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: Self.regionalPaper), format: format)
        guard let pdf else {
            // The panel asks for pages off the main thread, where the list can't mount them.
            return await system.printPDF(renderer.pdfData(actions: drawPages), title: title, in: window)
        }
        do {
            try renderer.writePDF(to: pdf, withActions: drawPages)
            return true
        } catch {
            return false
        }
    }

    private var format: UIGraphicsPDFRendererFormat {
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextTitle as String: title]
        return format
    }

    private func drawPages(_ context: UIGraphicsPDFRendererContext) {
        for number in 1...paper.pageCount {
            context.beginPage()
            draw(page: number, on: context.pdfContextBounds)
        }
    }

    /// Draws page `number`, counting from 1, onto `sheet` in the current context: its header and footer in the margins,
    /// and its stretch of the layout inside them, mounted first.
    private func draw(page number: Int, on sheet: CGRect) {
        let stretch = paper.stretch(ofPage: number)
        if stretch.height > 0 {
            list.frame = CGRect(origin: .zero, size: stretch.size)
            list.contentOffset = CGPoint(x: 0, y: stretch.minY)
            list.layoutIfNeeded()
        }
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            let margins = Self.margins
            let width = sheet.width - margins.left - margins.right
            Self.margin(title, in: CGRect(x: sheet.minX + margins.left, y: sheet.minY, width: width, height: margins.top))
            Self.margin(
                "Page \(number) of \(paper.pageCount)",
                in: CGRect(x: sheet.minX + margins.left, y: sheet.maxY - margins.bottom, width: width, height: margins.bottom)
            )
            guard stretch.height > 0, let context = UIGraphicsGetCurrentContext() else {
                return
            }
            context.saveGState()
            context.translateBy(x: sheet.minX + margins.left - stretch.minX, y: sheet.minY + margins.top - stretch.minY)
            PageRenderer.draw(list.engine, chrome: list.canvas.chrome, page: stretch)
            context.restoreGState()
        }
    }

    /// A header's or footer's line, centered in `band`: small and gray, as on the Mac.
    private static func margin(_ text: String, in band: CGRect) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byTruncatingMiddle
        let line = NSAttributedString(string: text, attributes: [
            .font: UIFont.systemFont(ofSize: 9),
            .foregroundColor: UIColor(white: 0.45, alpha: 1),
            .paragraphStyle: paragraph
        ])
        let height = ceil(line.size().height)
        line.draw(in: CGRect(x: band.minX, y: band.midY - height / 2, width: band.width, height: height))
    }
}
