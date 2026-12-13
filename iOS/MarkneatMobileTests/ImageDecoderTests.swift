import MarkneatEditorCore
import PDFKit
import Testing
import UIKit

/// UIKit reads no PDF, so iOS draws one itself.
struct ImageDecoderTests {
    /// A 200 × 100 page, its left half red and a blue mark on its right half, turned a quarter clockwise.
    private static func turnedPage() throws -> Data {
        let drawn = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 200, height: 100)).pdfData { context in
            context.beginPage()
            UIColor.red.setFill()
            UIRectFill(CGRect(x: 0, y: 0, width: 100, height: 100))
        }
        let document = try #require(PDFDocument(data: drawn))
        let page = try #require(document.page(at: 0))
        let mark = PDFAnnotation(bounds: CGRect(x: 140, y: 30, width: 40, height: 40), forType: .square, withProperties: nil)
        mark.color = .blue
        mark.interiorColor = .blue
        page.addAnnotation(mark)
        page.rotation = 90
        return try #require(document.dataRepresentation())
    }

    /// Read and drawn where images are, off the main thread.
    @Test func drawsATurnedPageUprightAtTheSideAsked() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).pdf")
        try Self.turnedPage().write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let decoded = try #require(await ImageDecoder.decode(.file(url), side: 400).image)
        #expect(decoded.size == CGSize(width: 100, height: 200))
        #expect(decoded.pixels == 400)
        let image = try #require(decoded.image.cgImage)
        #expect((image.width, image.height) == (200, 400))
        #expect(decoded.bytes == image.bytesPerRow * image.height)

        let rows = try Self.rows(of: image, column: 100)
        #expect(rows[50] == .red && rows[300] == .blue)
    }

    @Test func probesATurnedPagesSizeUnread() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).pdf")
        try Self.turnedPage().write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(ImageDecoder.probeSize(.file(url)) == CGSize(width: 100, height: 200))
    }

    @Test func aCropBoxPastThePageIsCutToIt() throws {
        let drawn = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 200, height: 100)).pdfData { $0.beginPage() }
        let document = try #require(PDFDocument(data: drawn))
        try #require(document.page(at: 0)).setBounds(CGRect(x: 50, y: 20, width: 200, height: 100), for: .cropBox)
        let data = try #require(document.dataRepresentation())
        #expect(ImageDecoder.decode(data, side: 300)?.size == CGSize(width: 150, height: 80))
    }

    /// Each row of `image`, from the top, at `column`, read from it redrawn into known bytes.
    private static func rows(of image: CGImage, column: Int) throws -> [Color?] {
        let (width, height) = (image.width, image.height)
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(
            data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return (0..<height).map { row in
            let pixel = (row * width + column) * 4
            switch (bytes[pixel] > 200, bytes[pixel + 2] > 200, bytes[pixel + 3] > 200) {
            case (true, false, true): return .red
            case (false, true, true): return .blue
            default: return nil
            }
        }
    }

    private enum Color {
        case red
        case blue
    }
}
