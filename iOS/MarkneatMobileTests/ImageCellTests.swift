import MarkneatEditorCore
import MarkneatKit
import Testing
import UIKit

struct ImageCellTests {
    /// UIKit has an attachment draw itself whole, however little of it shows.
    @Test @MainActor func aTallImageTakesABitmapOfLimitedSize() throws {
        let pixels = { (height: Int) in
            let spec = ImageSpec(source: "gone.png", alt: "", width: 400, height: height)
            let attachment = ImageCell.attachment(for: spec, context: nil, font: .systemFont(ofSize: 17))
            let bounds = CGRect(x: 0, y: 0, width: 400, height: height)
            let image = try #require(attachment.image(forBounds: bounds, textContainer: nil, characterIndex: 0))
            // Out to whole pixels.
            #expect(abs(image.size.width - bounds.width) < 1 && abs(image.size.height - bounds.height) < 1)
            return try #require(image.cgImage)
        }
        let screen = UIGraphicsImageRendererFormat.preferred().scale
        #expect(try pixels(1_500).height == Int(1_500 * screen), "As sharp as the screen")
        let tall = try pixels(100_000)
        #expect(tall.width * tall.height <= 16_100_000)
    }
}
