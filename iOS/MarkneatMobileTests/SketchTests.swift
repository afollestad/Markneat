import ImageIO
import MarkneatKit
import MarkneatUI
import PencilKit
import Testing
import UIKit

/// Here rather than on the Mac, which says why (`Tests/MarkneatTests/SketchTests.swift`).
@MainActor
struct SketchTests {
    @Test
    func aSketchReopensFromItsPNGAtTwiceItsCanvas() throws {
        let sketch = Sketch(
            drawing: PKDrawing(strokes: [Self.stroke(from: CGPoint(x: 20, y: 30), to: CGPoint(x: 200, y: 90))]),
            canvasSize: CGSize(width: 320, height: 160)
        )
        let png = try #require(sketch.png())

        let source = try #require(CGImageSourceCreateWithData(png as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(image.width == 640)
        #expect(image.height == 320)
        let reopened = try #require(Sketch(png: png))
        #expect(reopened.canvasSize == sketch.canvasSize)
        #expect(reopened.drawing.strokes.count == 1)
        #expect(reopened.drawing.bounds == sketch.drawing.bounds)
    }

    @Test
    func darkInkIsSavedAsItsPicked() throws {
        let stroke = Self.stroke(from: CGPoint(x: 0, y: 20), to: CGPoint(x: 100, y: 20), width: 20)
        let sketch = Sketch(drawing: PKDrawing(strokes: [stroke]), canvasSize: CGSize(width: 100, height: 48))
        var png: Data?
        UITraitCollection(userInterfaceStyle: .dark).performAsCurrent { png = sketch.png() }
        let saved = try #require(png)
        let image = try #require(UIImage(data: saved)?.cgImage)
        let pixel = try Self.pixel(of: image, column: 100, row: 40)
        #expect(pixel.alpha > 230)
        #expect(pixel.red < 25)
    }

    @Test
    func theCanvasCantShrinkAboveItsLowestStroke() {
        let low = Sketch(
            drawing: PKDrawing(strokes: [Self.stroke(from: CGPoint(x: 10, y: 100), to: CGPoint(x: 50, y: 300))]),
            canvasSize: CGSize(width: 320, height: 400)
        )
        #expect(low.minimumHeight == (low.drawing.bounds.maxY + Sketch.margin).rounded(.up))
        let tall = Sketch(
            drawing: PKDrawing(strokes: [Self.stroke(from: CGPoint(x: 10, y: 100), to: CGPoint(x: 50, y: 5_000))]),
            canvasSize: CGSize(width: 320, height: 9_000)
        )
        #expect(tall.minimumHeight == SketchChunk.maxCanvasSide)
    }

    @Test
    func aStrokeTakesThePointersPressure() throws {
        var builder = SketchStrokeBuilder(ink: PKInk(.pen, color: .black), width: 4, start: 10)
        builder.add(CGPoint(x: 0, y: 0), at: 10, pressure: .tablet(1))
        builder.add(CGPoint(x: 50, y: 0), at: 10.5, pressure: .none)
        let points = Array(try #require(builder.stroke).path)
        #expect(points.map(\.size.width) == [7, 4])
        #expect(points.map(\.force) == [1, 1])
        #expect(points.map(\.timeOffset) == [0, 0.5])

        var click = SketchStrokeBuilder(ink: PKInk(.pen, color: .black), width: 4, start: 0)
        click.add(CGPoint(x: 20, y: 20), at: 0, pressure: .trackpad(0))
        let dot = PKDrawing(strokes: [try #require(click.stroke)])
        #expect(dot.bounds.contains(CGPoint(x: 20, y: 20)))
    }

    @Test
    func theEraserTakesOnlyTheInkItTouches() {
        let top = Self.stroke(from: CGPoint(x: 0, y: 20), to: CGPoint(x: 200, y: 20))
        let bottom = Self.stroke(from: CGPoint(x: 0, y: 100), to: CGPoint(x: 200, y: 100))
        let drawing = PKDrawing(strokes: [top, bottom])

        let wholeStrokes = drawing.erasingStrokes(from: CGPoint(x: 100, y: 0), to: CGPoint(x: 100, y: 40), width: 16)
        #expect(wholeStrokes.strokes.map(\.renderBounds) == [bottom.renderBounds])
        #expect(drawing.erasingStrokes(from: CGPoint(x: 100, y: 50), to: CGPoint(x: 100, y: 70), width: 16) == drawing)

        let pixels = drawing.erasing(from: CGPoint(x: 100, y: 0), to: CGPoint(x: 100, y: 40), width: 16)
        #expect(pixels.strokes.contains { $0.renderBounds == bottom.renderBounds })
        let topLeft = pixels.strokes.filter { $0.renderBounds.midY < 60 }
        #expect(topLeft.allSatisfy { $0.renderBounds.maxX < 100 || $0.renderBounds.minX > 100 })
        #expect(topLeft.contains { $0.renderBounds.minX < 50 })
        #expect(topLeft.contains { $0.renderBounds.maxX > 150 })
        #expect(drawing.erasing(from: CGPoint(x: 100, y: 50), to: CGPoint(x: 100, y: 70), width: 16) == drawing)

        // At a thick stroke's edge, past its points' reach but within its ink.
        let thick = PKDrawing(strokes: [Self.stroke(from: CGPoint(x: 0, y: 100), to: CGPoint(x: 200, y: 100), width: 26)])
        #expect(thick.erasing(from: CGPoint(x: 100, y: 122), to: CGPoint(x: 120, y: 122), width: 4) != thick)
    }

    @Test
    func theHandleStopsAtTheLowestStroke() {
        var sketch = Sketch(
            drawing: PKDrawing(strokes: [Self.stroke(from: CGPoint(x: 10, y: 20), to: CGPoint(x: 50, y: 200))]),
            canvasSize: CGSize(width: 320, height: 400)
        )
        sketch.resize(toHeight: 60)
        #expect(sketch.canvasSize.height == sketch.minimumHeight)
        #expect(sketch.canvasSize.height > 200)
    }

    private static func stroke(from start: CGPoint, to end: CGPoint, width: CGFloat = 4) -> PKStroke {
        let points = (0...10).map { step in
            let fraction = CGFloat(step) / 10
            return PKStrokePoint(
                location: CGPoint(x: start.x + (end.x - start.x) * fraction, y: start.y + (end.y - start.y) * fraction),
                timeOffset: TimeInterval(fraction), size: CGSize(width: width, height: width), opacity: 1, force: 1, azimuth: 0,
                altitude: .pi / 2
            )
        }
        return PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: points, creationDate: Date(timeIntervalSince1970: 0)))
    }

    private static func pixel(of image: CGImage, column: Int, row: Int) throws -> (red: UInt8, alpha: UInt8) {
        var bytes = [UInt8](repeating: 0, count: 4)
        let context = try #require(CGContext(
            data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: -column, y: row - image.height + 1, width: image.width, height: image.height))
        return (bytes[0], bytes[3])
    }
}
