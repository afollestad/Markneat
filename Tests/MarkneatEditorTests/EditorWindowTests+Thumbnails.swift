import AppKit
import MarkneatKit
import MarkneatTestSupport
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// A file's thumbnail: the first page of its print layout on a small white sheet, at whatever size is asked for, with
/// no image read.
extension EditorWindowTests {
    private static func thumbnail(of markdown: String, pixelWidth: Int = 459) async throws -> Bitmap {
        let document = MarkdownParser.parse(SourceBuffer(markdown))
        return Bitmap(try #require(try await DocumentThumbnail.image(of: document, theme: EditorTheme(accent: accent), pixelWidth: pixelWidth)))
    }

    /// The page's text sits inside the sheet's margins, and a document longer than a page stops at the page's end,
    /// between blocks or between the lines of one block taller than the page: the bottom margin stays paper.
    @Test(arguments: [false, true])
    func aThumbnailShowsTheFirstPageInsideItsMargins(oneTallBlock: Bool) async throws {
        let code = "```\n" + (1...200).map { "line \($0)" }.joined(separator: "\n") + "\n```\n"
        let bitmap = try await Self.thumbnail(of: oneTallBlock ? code : Self.printedMarkdown)
        #expect(bitmap.width == 459 && bitmap.height == 594)
        let ink = try #require(bitmap.inkBounds)
        let margin = Int(DocumentThumbnail.margin)
        #expect(ink.minX >= margin && ink.maxX <= 459 - margin && ink.minY >= margin && ink.maxY <= 594 - margin)
        // The page starts at the sheet's top left, and is most of the way full.
        #expect(ink.minX < margin + 4 && ink.minY < margin + 12 && ink.maxY > 594 / 2)
    }

    /// A thumbnail is the same page at any size, not the same points on a larger sheet: a Retina icon isn't a corner.
    @Test
    func aThumbnailScalesToTheSizeAskedFor() async throws {
        let small = try #require(try await Self.thumbnail(of: Self.printedMarkdown).inkBounds)
        let large = try await Self.thumbnail(of: Self.printedMarkdown, pixelWidth: 918)
        #expect(large.width == 918 && large.height == 1_188)
        let ink = try #require(large.inkBounds)
        for (double, single) in [(ink.minX, small.minX), (ink.maxX, small.maxX), (ink.minY, small.minY), (ink.maxY, small.maxY)] {
            #expect(abs(double - 2 * single) <= 3)
        }
        #expect(DocumentThumbnail.size(fitting: CGSize(width: 256, height: 256)) == CGSize(width: 197, height: 256))
        #expect(DocumentThumbnail.size(fitting: CGSize(width: 100, height: 512)) == CGSize(width: 100, height: 129))
    }

    /// A file with nothing to show (empty, or front matter alone) is a blank sheet.
    @Test(arguments: ["", "---\ntitle: Notes\n---\n"])
    func anEmptyFilesThumbnailIsABlankSheet(_ markdown: String) async throws {
        let bitmap = try await Self.thumbnail(of: markdown)
        #expect(bitmap.width == 459 && bitmap.height == 594 && bitmap.inkBounds == nil)
    }

    @Test
    func aLockedNotesThumbnailIsALockInTheMiddleOfTheSheet() throws {
        let bitmap = Bitmap(try #require(DocumentThumbnail.lockedImage(pixelWidth: 459)))
        let ink = try #require(bitmap.inkBounds)
        #expect(bitmap.width == 459 && bitmap.height == 594)
        #expect(abs(ink.minX + ink.maxX - 459) < 20 && abs(ink.minY + ink.maxY - 594) < 60)
    }

    /// A divider, which has no text, draws its rule across the page's column.
    @Test
    func aThumbnailDrawsADividersRule() async throws {
        let ink = try #require(try await Self.thumbnail(of: "***\n").inkBounds)
        let margin = Int(DocumentThumbnail.margin)
        #expect(ink.maxY - ink.minY <= 1 && ink.minX == margin && ink.maxX >= 459 - margin - 2)
    }

    /// No image is read, whatever its address: one that names a file shows as its placeholder, not its picture.
    @Test
    func aThumbnailReadsNoImages() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let red = folder.url.appendingPathComponent("red.png")
        try Self.png(width: 200, height: 200).write(to: red)
        let onDisk = try await Self.thumbnail(of: "![Photo](\(red.absoluteString))\n")
        let placeholder = try await Self.thumbnail(of: "![Photo](missing.png)\n")
        let ink = try #require(onDisk.inkBounds)
        // A placeholder's one line, where the picture would be 200 points tall.
        #expect(ink.maxY - ink.minY < 40)
        #expect(ink == placeholder.inkBounds)
    }
}

/// A thumbnail's pixels, as 8-bit RGBA.
private struct Bitmap {
    let width: Int
    let height: Int
    private let bytes: [UInt8]

    init(_ image: CGImage) {
        width = image.width
        height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        bytes.withUnsafeMutableBytes { buffer in
            let context = CGContext(
                data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
            context?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        self.bytes = bytes
    }

    /// The box around every pixel that isn't white paper, its origin at the top left; `nil` for a blank sheet.
    var inkBounds: Box? {
        var bounds: Box?
        for row in 0..<height {
            for column in 0..<width {
                let pixel = (row * width + column) * 4
                guard bytes[pixel..<pixel + 4].contains(where: { $0 < 250 }) else {
                    continue
                }
                bounds = Box(
                    minX: min(bounds?.minX ?? column, column),
                    minY: min(bounds?.minY ?? row, row),
                    maxX: max(bounds?.maxX ?? column, column),
                    maxY: max(bounds?.maxY ?? row, row)
                )
            }
        }
        return bounds
    }

    struct Box: Equatable {
        let minX: Int
        let minY: Int
        let maxX: Int
        let maxY: Int
    }
}
