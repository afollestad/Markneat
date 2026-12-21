import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import MarkneatKit

extension ImageTests {
    @Test
    func aSketchsStrokesRideInsideItsPNG() throws {
        let png = try Self.png()
        let payload = SketchChunk.Payload(canvasSize: CGSize(width: 320, height: 120), drawing: Data("strokes".utf8))
        let sketch = try #require(SketchChunk.embedding(payload, in: png))

        #expect(SketchChunk.payload(in: sketch) == payload)
        #expect(SketchChunk.contains(sketch))
        #expect(SketchChunk.payload(in: png) == nil)
        #expect(!SketchChunk.contains(png))
        // Still an image to every reader.
        let source = try #require(CGImageSourceCreateWithData(sketch as CFData, nil))
        #expect(CGImageSourceCreateImageAtIndex(source, 0, nil)?.width == 4)

        // Saved again over itself, it keeps one chunk: the new one.
        let redrawn = SketchChunk.Payload(canvasSize: CGSize(width: 320, height: 200), drawing: Data("more".utf8))
        let again = try #require(SketchChunk.embedding(redrawn, in: sketch))
        #expect(SketchChunk.payload(in: again) == redrawn)
        #expect(again.count == sketch.count - 7 + 4)

        // A slice of a larger buffer reads the same.
        let sliced = (Data([0, 0]) + sketch).dropFirst(2)
        #expect(SketchChunk.payload(in: sliced) == payload)
    }

    @Test
    func onlyAnIntactChunkBeforeTheImageDataIsASketch() throws {
        let png = try Self.png()
        let payload = SketchChunk.Payload(canvasSize: CGSize(width: 100, height: 100), drawing: Data([1, 2, 3]))
        var sketch = try #require(SketchChunk.embedding(payload, in: png))
        let chunkData = try #require(sketch.range(of: Data("skCH".utf8)))
        sketch[chunkData.upperBound + 6] ^= 0xFF
        #expect(SketchChunk.payload(in: sketch) == nil)

        // The chunk moved past `IDAT`, where an editor appending its own would leave it.
        let intact = try #require(SketchChunk.embedding(payload, in: png))
        let start = try #require(intact.range(of: Data("skCH".utf8))).lowerBound - 4
        let length = 4 + 4 + 5 + 3 + 4
        let chunk = intact[start..<(start + length)]
        var moved = intact
        moved.removeSubrange(start..<(start + length))
        let end = try #require(moved.range(of: Data("IEND".utf8))).lowerBound - 4
        moved.insert(contentsOf: chunk, at: end)
        #expect(SketchChunk.payload(in: moved) == nil)

        #expect(SketchChunk.payload(in: Data("not a png".utf8)) == nil)
        #expect(SketchChunk.embedding(payload, in: Data("not a png".utf8)) == nil)
        let tooTall = SketchChunk.Payload(canvasSize: CGSize(width: 100, height: SketchChunk.maxCanvasSide + 1), drawing: Data([1]))
        #expect(SketchChunk.embedding(tooTall, in: png) == nil)
    }

    @Test
    func aChunkClaimingMoreBytesThanTheFileHasReadsAsNone() throws {
        var png = try Self.png()
        // The first chunk's length (IHDR's), claiming nearly 4 GB.
        png.replaceSubrange(8..<12, with: [0xFF, 0xFF, 0xFF, 0xF0])
        #expect(SketchChunk.payload(in: png) == nil)
    }

    private static func png() throws -> Data {
        let context = try #require(CGContext(
            data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        let image = try #require(context.makeImage())
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data as CFMutableData, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }
}

extension ImageTests {
    @Test(arguments: [
        ("See ![Sketch](assets/sketch.png) here.\n", 0,
         "See <img src=\"assets/sketch-2.png\" alt=\"Sketch\" width=\"320\" height=\"120\"> here.\n"),
        ("<img src=\"assets/sketch.png\" alt=\"Sketch\" width=\"300\" height=\"100\">\n\nNext\n", 0,
         "<img src=\"assets/sketch-2.png\" alt=\"Sketch\" width=\"320\" height=\"120\">\n\nNext\n"),
        ("![Sketch](assets/sketch.png)\n\nNext\n", 0,
         "<img src=\"assets/sketch-2.png\" alt=\"Sketch\" width=\"320\" height=\"120\">\n\nNext\n"),
        ("- ![Sketch](assets/sketch.png)\n  - child\n", 0,
         "- <img src=\"assets/sketch-2.png\" alt=\"Sketch\" width=\"320\"\n  height=\"120\">\n  - child\n"),
        ("- [ ] ![Sketch](assets/sketch.png)\n", 0, "- [ ] ![Sketch](assets/sketch-2.png)\n"),
        ("<img src=\"assets/sketch.png\" alt=\"Sketch\" width=\"300\"\nheight=\"100\">\ntwo\n", 0,
         "<img src=\"assets/sketch-2.png\" alt=\"Sketch\" width=\"320\"\nheight=\"120\">\ntwo\n"),
        ("> <img src=\"assets/sketch.png\" alt=\"Sketch\" width=\"300\"\n> height=\"100\">\n> two\n", 0,
         "> <img src=\"assets/sketch-2.png\" alt=\"Sketch\" width=\"320\"\n> height=\"120\">\n> two\n"),
        ("| a |\n| - |\n| b ![Sketch](assets/sketch.png) |\n", 2, "| a |\n| - |\n| b ![Sketch](assets/sketch-2.png) |\n"),
        ("| a |\n| - |\n| <img src=\"assets/sketch.png\" alt=\"Sketch\" width=\"300\" height=\"100\"> |\n", 2,
         "| a |\n| - |\n| <img src=\"assets/sketch-2.png\" alt=\"Sketch\" width=\"320\" height=\"120\"> |\n"),
        ("<p><img src=\"a.png\"> <img src=\"assets/sketch.png\" width=\"300\" height=\"100\"></p>\n", 0,
         "<p><img src=\"a.png\"> <img src=\"assets/sketch-2.png\" width=\"320\" height=\"120\"></p>\n")
    ])
    func anEditedSketchPointsItsImageAtTheNewFile(markdown: String, leaf: Int, edited: String) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        let missing = document.replaceImage("assets/other.png", inLeaf: leaf, with: "assets/sketch-2.png", width: 320, height: 120)
        #expect(!missing)
        let replaced = document.replaceImage("assets/sketch.png", inLeaf: leaf, with: "assets/sketch-2.png", width: 320, height: 120)
        #expect(replaced)
        let saved = MarkdownSerializer.serialize(document)
        #expect(String(utf8: saved.bytes) == edited)
        #expect(!saved.isReparsed && saved.unverified.isEmpty)
    }
}
