import Foundation
import MarkneatKit
import Testing

@testable import MarkneatEditorCore

struct TinyImageTests {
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
