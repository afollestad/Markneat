import CoreGraphics
import Foundation
import MarkneatKit
import PDFKit

nonisolated extension ImageDecoder {
    /// The first page of the PDF `data` drawn as a bitmap with no side longer than `side` pixels, or as `fit` comes to
    /// for the page's size: a vector image drawn sharper costs more pixels, never fewer, so it's drawn only as large as it
    /// shows, as a bitmap is decoded.
    static func decodePDF(_ data: Data, side: Int, fit: ImageFit?) -> DecodedImage? {
        // PDFKit, not `CGContext.drawPDFPage`, which leaves out annotations (a signature, Markup) that the Mac draws.
        // The document held to the end: a page holds it only weakly, and PDFKit doesn't support drawing a page without it.
        guard let document = PDFDocument(data: data), let page = document.page(at: 0), let size = page.pageRef.flatMap(pdfSize) else {
            return nil
        }
        let limit = min(fit?.side(for: size).map(decodedSide) ?? side, maxPixelSize)
        let scale = CGFloat(limit) / max(size.width, size.height)
        let width = max(Int((size.width * scale).rounded(.up)), 1)
        let height = max(Int((size.height * scale).rounded(.up)), 1)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return nil
        }
        context.scaleBy(x: scale, y: scale)
        page.draw(with: .cropBox, to: context)
        guard let drawn = withExtendedLifetime(document, context.makeImage) else {
            return nil
        }
        let image = PlatformImage.make(cgImage: drawn, size: size)
        // Drawn as large as an image ever is, nothing sharper could be.
        let pixels = limit < maxPixelSize ? limit : nil
        return DecodedImage(image: image, size: size, bytes: drawn.bytesPerRow * drawn.height, pixels: pixels)
    }

    static func pdfDocument(_ data: Data) -> CGPDFDocument? {
        CGDataProvider(data: data as CFData).flatMap(CGPDFDocument.init)
    }

    /// The first page's size in points, turned as its `/Rotate` says, from its crop box alone: nothing is drawn.
    static func pdfSize(_ document: CGPDFDocument?) -> CGSize? {
        document?.page(at: 1).flatMap(pdfSize)
    }

    private static func pdfSize(_ page: CGPDFPage) -> CGSize? {
        // Within the media box, as PDFKit draws it: a crop box past it is reduced to it.
        let box = page.getBoxRect(.cropBox).intersection(page.getBoxRect(.mediaBox)).size
        return ImageReads.sane(page.rotationAngle % 180 == 0 ? box : CGSize(width: box.height, height: box.width))
    }
}
