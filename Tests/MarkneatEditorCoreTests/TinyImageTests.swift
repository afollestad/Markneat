import Foundation
import ImageIO
import MarkneatKit
import MarkneatTestSupport
import Testing

@testable import MarkneatEditorCore

struct TinyImageTests {
    /// Printed small, `NSImage` would take it whole.
    @Test
    func aBitmapOfTooManyPixelsIsNoImage() throws {
        let probe = { (data: Data) in
            ImageReference(source: "data:image/png;base64," + data.base64EncodedString(), relativeTo: nil).flatMap(ImageDecoder.probeSize)
        }
        let large = try blankPNG(width: 30_000, height: 30_000, dpi: 9_600)
        #expect(ImageDecoder.decode(large) == nil)
        #expect(probe(large) == nil)
        #expect(probe(try blankPNG(width: 2_100, height: 2_100, dpi: 9_600)) != nil)
    }

    /// `NSImage` passes over an entry it can't read.
    @Test
    func anIconWithATooLargeEntryBehindABrokenOneIsNoImage() throws {
        let png = try blankPNG(width: 30_000, height: 30_000)
        let junk = Data(String(repeating: "garbage!", count: 8).utf8)
        let entry = { (size: Int, offset: Int) in
            let numbers = [UInt32(size), UInt32(offset)].map { withUnsafeBytes(of: $0.littleEndian) { Data($0) } }
            return Data([0, 0, 0, 0, 1, 0, 32, 0]) + numbers[0] + numbers[1]
        }
        let header = Data([0, 0, 1, 0, 2, 0]) + entry(junk.count, 38) + entry(png.count, 38 + junk.count)
        #expect(ImageDecoder.decode(header + junk + png) == nil)
    }

    /// ImageIO reads each page again for the ones before it.
    @Test(.timeLimit(.minutes(1)))
    func aPDFOfManyPagesIsNoBitmap() throws {
        let count = 20_000
        let kids = (0..<count).map { "\($0 + 3) 0 R" }.joined(separator: " ")
        let pages = (0..<count).map { "\($0 + 3) 0 obj <</Type /Page /Parent 2 0 R /MediaBox [0 0 100 100]>> endobj" }
        let pdf = """
        %PDF-1.4
        1 0 obj <</Type /Catalog /Pages 2 0 R>> endobj
        2 0 obj <</Type /Pages /Kids [\(kids)] /Count \(count)>> endobj
        \(pages.joined(separator: "\n"))
        trailer <</Root 1 0 R>>
        %%EOF
        """
        let source = try #require(CGImageSourceCreateWithData(Data(pdf.utf8) as CFData, nil))
        #expect(!ImageReads.isBitmap(source))
    }

    /// Stretched to a line, its size in pixels would be more than an `Int` holds.
    @Test
    func aPDFPageWithNextToNoHeightIsNoImage() {
        let page = { (height: String) in
            Data("""
            %PDF-1.4
            1 0 obj <</Type /Catalog /Pages 2 0 R>> endobj
            2 0 obj <</Type /Pages /Kids [3 0 R] /Count 1>> endobj
            3 0 obj <</Type /Page /Parent 2 0 R /MediaBox [0 0 100 \(height)]>> endobj
            trailer <</Root 1 0 R>>
            %%EOF
            """.utf8)
        }
        let probe = { (data: Data) in
            ImageReference(source: "data:application/pdf;base64," + data.base64EncodedString(), relativeTo: nil).flatMap(ImageDecoder.probeSize)
        }
        #expect(ImageDecoder.decode(page("0.05")) != nil)
        #expect(probe(page("0.05")) != nil)
        let sliver = page("0.00000000000000000001")
        #expect(ImageDecoder.decode(sliver) == nil)
        #expect(probe(sliver) == nil)
    }

    @Test
    func theThinnestImageStretchedFarthestHasASide() {
        let fit = ImageFit(width: Int(ImageReads.maxSide), height: Int(ImageReads.maxSide), available: .greatestFiniteMagnitude, scale: 3)
        #expect(fit.side(for: CGSize(width: ImageReads.maxSide, height: ImageReads.minSide)) != nil)
    }

    @Test
    func aDrawingOfASmallPartInMetresIsAnImage() {
        let drawing = #"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 0.008 0.004"><circle cx="0.004" cy="0.002" r="0.001"/></svg>"#
        #expect(ImageDecoder.decode(Data(drawing.utf8)) != nil)
    }
}
