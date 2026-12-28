import ImageIO
import MarkneatEditorCore
import MarkneatKit
import MarkneatUI
import PencilKit
import Testing
import UIKit

@testable import MarkneatMobile

/// Here rather than on the Mac, per `Tests/AGENTS.md`.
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

    static func stroke(from start: CGPoint, to end: CGPoint, width: CGFloat = 4) -> PKStroke {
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

@MainActor
struct SketchScreenTests {
    @Test
    func doneGivesBackOnlyASketchThatChanged() throws {
        let original = Sketch(
            drawing: PKDrawing(strokes: [SketchTests.stroke(from: CGPoint(x: 20, y: 20), to: CGPoint(x: 200, y: 60))]),
            canvasSize: CGSize(width: 320, height: 240)
        )
        var given: [Sketch?] = []
        let unchanged = SketchScreen(editing: original, width: 500, ink: .black)
        unchanged.loadViewIfNeeded()
        unchanged.finish = { given.append($0) }
        #expect(unchanged.sketch.canvasSize.width == 320)
        #expect(unchanged.navigationItem.rightBarButtonItems?.first?.isEnabled == true)
        unchanged.end(done: true)
        unchanged.end(done: true)
        #expect(given.count == 1 && given[0] == nil)

        let blank = SketchScreen(editing: nil, width: 300, ink: .black)
        blank.loadViewIfNeeded()
        blank.finish = { given.append($0) }
        #expect(blank.navigationItem.rightBarButtonItems?.first?.isEnabled == false)
        blank.canvas.drawing = original.drawing
        #expect(blank.navigationItem.rightBarButtonItems?.first?.isEnabled == true)
        blank.end(done: true)
        #expect(given.last??.drawing.strokes.count == 1)
        #expect(given.last??.canvasSize == CGSize(width: 300, height: SketchScreen.newHeight))

        let cancelled = SketchScreen(editing: nil, width: 300, ink: .black)
        cancelled.loadViewIfNeeded()
        cancelled.finish = { given.append($0) }
        cancelled.canvas.drawing = original.drawing
        cancelled.end(done: false)
        #expect(given.count == 3 && given[2] == nil)
    }

    @Test
    func anOpenSketchIsKeptOnlyWithSomethingToKeep() throws {
        let drawing = PKDrawing(strokes: [SketchTests.stroke(from: CGPoint(x: 20, y: 20), to: CGPoint(x: 200, y: 60))])
        let png = try #require(Sketch(drawing: drawing, canvasSize: CGSize(width: 320, height: 240)).png())
        var file = SketchFile(png: png, size: CGSize(width: 320, height: 240))
        file.source = "assets/sketch.png"
        var (locked, draft) = (file, file)
        (locked.isLocked, draft.draft) = (true, UUID())

        #expect(try Self.kept(file) == nil)
        #expect(try Self.kept(file, adding: drawing)?.source == file.source)
        #expect(try Self.kept(locked, adding: drawing) == nil)
        #expect(try Self.kept(draft)?.source == file.source)
        #expect(try Self.kept(nil) == nil)
        #expect(try Self.kept(nil, adding: drawing)?.size.width == 300)
    }

    /// What's kept of the canvas opened on `file` with `strokes` drawn on it.
    private static func kept(_ file: SketchFile?, adding strokes: PKDrawing? = nil) throws -> SketchFile? {
        let screen = try SketchScreen(editing: file.map { try #require(Sketch(png: $0.png)) }, from: file, width: 300, ink: .black)
        screen.loadViewIfNeeded()
        screen.finish = { _ in }
        if let strokes {
            screen.canvas.drawing.append(strokes)
        }
        return screen.unfinished
    }

    @Test
    func theCanvasGrowsUnderInkAndItsHandleStopsAtTheInkAsOneUndoStep() {
        let screen = SketchScreen(editing: nil, width: 300, ink: .black)
        screen.loadViewIfNeeded()
        screen.canvas.drawing = PKDrawing(strokes: [SketchTests.stroke(from: CGPoint(x: 20, y: 20), to: CGPoint(x: 200, y: 220))])
        let grown = screen.sketch.canvasSize.height
        #expect(grown > SketchScreen.newHeight)

        screen.resize(toHeight: 0)
        #expect(screen.sketch.canvasSize.height == screen.sketch.minimumHeight)
        #expect(screen.handle.frame.minY == screen.canvas.frame.maxY)
        screen.canvas.history.undo()
        #expect(screen.sketch.canvasSize.height == grown)
        #expect(screen.canvas.drawing.strokes.count == 1)
    }

    @Test
    func aMarkAboveTheInkLeavesACanvasTrimmedToItAsItIs() {
        let screen = SketchScreen(editing: nil, width: 300, ink: .black)
        screen.loadViewIfNeeded()
        let low = SketchTests.stroke(from: CGPoint(x: 20, y: 20), to: CGPoint(x: 200, y: 100))
        screen.canvas.drawing = PKDrawing(strokes: [low])
        screen.resize(toHeight: 0)
        let trimmed = screen.sketch.canvasSize.height
        screen.canvas.drawing = PKDrawing(strokes: [low, SketchTests.stroke(from: CGPoint(x: 20, y: 10), to: CGPoint(x: 60, y: 10))])
        #expect(screen.sketch.canvasSize.height == trimmed)
        // As a pixel erase leaves a stroke it cuts: its pieces where it stood, before the lowest ink.
        let split = [
            SketchTests.stroke(from: CGPoint(x: 20, y: 10), to: CGPoint(x: 30, y: 10)),
            SketchTests.stroke(from: CGPoint(x: 50, y: 10), to: CGPoint(x: 60, y: 10))
        ]
        screen.canvas.drawing = PKDrawing(strokes: split + [low])
        #expect(screen.sketch.canvasSize.height == trimmed)
        let mark = SketchTests.stroke(from: CGPoint(x: 20, y: 10), to: CGPoint(x: 60, y: 10))
        screen.canvas.drawing = PKDrawing(strokes: [mark])
        #expect(screen.sketch.canvasSize.height == trimmed)
        // As the erase's Undo puts it back.
        screen.canvas.drawing = PKDrawing(strokes: [mark, low])
        #expect(screen.sketch.canvasSize.height == trimmed)
        let lower = SketchTests.stroke(from: CGPoint(x: 20, y: trimmed - 8), to: CGPoint(x: 60, y: trimmed - 8))
        screen.canvas.drawing = PKDrawing(strokes: [mark, low, lower])
        #expect(screen.sketch.canvasSize.height > trimmed)
    }

    @Test
    func undoingATrimThenAnEraseLeavesTheCanvasAsItWas() {
        let screen = SketchScreen(editing: nil, width: 300, ink: .black)
        screen.loadViewIfNeeded()
        let high = SketchTests.stroke(from: CGPoint(x: 20, y: 20), to: CGPoint(x: 200, y: 40))
        let low = SketchTests.stroke(from: CGPoint(x: 20, y: 200), to: CGPoint(x: 200, y: 220))
        screen.canvas.drawing = PKDrawing(strokes: [high, low])
        // A step each, as two touches on the handle make.
        let history = screen.canvas.history
        history.groupsByEvent = false
        let trim = {
            history.beginUndoGrouping()
            screen.resize(toHeight: 0)
            history.endUndoGrouping()
        }
        trim()
        let trimmed = screen.sketch.canvasSize.height
        screen.canvas.drawing = PKDrawing(strokes: [high])
        trim()
        history.undo()
        #expect(screen.sketch.canvasSize.height == trimmed)
        // As the erase's Undo puts the ink back.
        screen.canvas.drawing = PKDrawing(strokes: [high, low])
        #expect(screen.sketch.canvasSize.height == trimmed)
    }

    @Test
    func aTouchOnTheHandleThatLeavesTheHeightLeavesAnErasesUndoAsItWas() {
        let screen = SketchScreen(editing: nil, width: 300, ink: .black)
        screen.loadViewIfNeeded()
        let high = SketchTests.stroke(from: CGPoint(x: 20, y: 20), to: CGPoint(x: 200, y: 40))
        let low = SketchTests.stroke(from: CGPoint(x: 20, y: 200), to: CGPoint(x: 200, y: 220))
        screen.canvas.drawing = PKDrawing(strokes: [high, low])
        screen.resize(toHeight: 0)
        let trimmed = screen.sketch.canvasSize.height
        screen.canvas.drawing = PKDrawing(strokes: [high])
        screen.beginHeightDrag(at: 300)
        screen.moveHeightDrag(to: 300.2)
        screen.endHeightDrag()
        #expect(!screen.canvas.history.canRedo)
        // As the erase's Undo puts the ink back.
        screen.canvas.drawing = PKDrawing(strokes: [high, low])
        #expect(screen.sketch.canvasSize.height == trimmed)
    }

    @Test
    func aCanvasUndoneBackToItsHeightStillGrowsUnderInk() {
        let screen = SketchScreen(editing: nil, width: 300, ink: .black)
        screen.loadViewIfNeeded()
        screen.resize(toHeight: 600)
        screen.canvas.drawing = PKDrawing(strokes: [SketchTests.stroke(from: CGPoint(x: 20, y: 560), to: CGPoint(x: 60, y: 560))])
        // As Undo takes the stroke away.
        screen.canvas.drawing = PKDrawing()
        screen.canvas.history.undo()
        #expect(screen.sketch.canvasSize.height == SketchScreen.newHeight)
        screen.canvas.drawing = PKDrawing(strokes: [SketchTests.stroke(from: CGPoint(x: 20, y: 230), to: CGPoint(x: 60, y: 230))])
        #expect(screen.sketch.canvasSize.height > SketchScreen.newHeight)
    }

    @Test
    func aDragOfTheHandleIsOneUndoStep() {
        let screen = SketchScreen(editing: nil, width: 300, ink: .black)
        screen.view.frame = CGRect(x: 0, y: 0, width: 400, height: 800)
        screen.view.layoutIfNeeded()
        screen.beginHeightDrag(at: 300)
        screen.moveHeightDrag(to: 340)
        screen.moveHeightDrag(to: 400)
        screen.endHeightDrag()
        #expect(screen.sketch.canvasSize.height == SketchScreen.newHeight + 100)
        #expect(screen.handle.frame.minY == SketchScreen.inset + SketchScreen.newHeight + 100)
        screen.canvas.history.undo()
        #expect(screen.sketch.canvasSize.height == SketchScreen.newHeight)
        #expect(!screen.canvas.history.canUndo)
        screen.canvas.history.redo()
        #expect(screen.sketch.canvasSize.height == SketchScreen.newHeight + 100)
    }

    @Test
    func theHandleStaysUnderTheCanvasThatShows() throws {
        let screen = SketchScreen(editing: Sketch(canvasSize: CGSize(width: 1_600, height: 300)), width: 1_600, ink: .black)
        screen.view.frame = CGRect(x: 0, y: 0, width: 400, height: 800)
        screen.view.layoutIfNeeded()
        #expect(screen.handle.frame.minX == SketchScreen.inset)
        #expect(screen.handle.frame.maxX == 400)
        let scroll = try #require(screen.canvas.superview as? UIScrollView)
        scroll.contentOffset.x = 600
        #expect(screen.handle.frame.minX == 600)
        #expect(screen.handle.frame.maxX == 1_000)
    }
}
