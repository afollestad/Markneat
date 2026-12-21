import Foundation
import MarkneatKit
import Testing

@testable import MarkneatUI

/// Strokes are tested on iOS (`iOS/MarkneatMobileTests/SketchTests.swift`): adding one to a drawing here, in a process with
/// no bundle ID, writes PencilKit's ByHost `com.apple.replicas.test` preferences, and every later run then traps.
struct SketchTests {
    @Test
    func aCanvasStaysWithinWhatAPNGShowsSharp() {
        #expect(Sketch(canvasSize: CGSize(width: 320, height: 9_000)).canvasSize == CGSize(width: 320, height: SketchChunk.maxCanvasSide))
        let wide = Sketch(canvasSize: CGSize(width: 2_400, height: 10))
        #expect(wide.canvasSize == CGSize(width: SketchChunk.maxCanvasSide, height: Sketch.shortestHeight))
        #expect(Sketch(canvasSize: CGSize(width: 320, height: 400)).minimumHeight == Sketch.shortestHeight)
        #expect(Sketch(canvasSize: CGSize(width: 320, height: 200)).png() == nil)
    }

    @Test(arguments: [
        (SketchPressure.none, 1.0, 1.0),
        (.tablet(0.5), 1.0, 0.5),
        (.tablet(0), 0.25, 0),
        (.tablet(2), 1.75, 1),
        (.trackpad(0), 1.0, 0.5),
        (.trackpad(1), 2.5, 1)
    ])
    func pressureWidensAndDarkensAPoint(pressure: SketchPressure, widthScale: CGFloat, force: CGFloat) {
        #expect(pressure.widthScale == widthScale)
        #expect(pressure.force == force)
    }

    @Test
    func theCanvasGrowsAsInkNearsItsBottom() {
        var sketch = Sketch(canvasSize: CGSize(width: 320, height: 240))
        sketch.grow(reaching: 240 - Sketch.growthZone)
        #expect(sketch.canvasSize.height == 240)
        sketch.grow(reaching: 200)
        #expect(sketch.canvasSize.height == 200 + Sketch.growth)
        sketch.grow(reaching: 100)
        #expect(sketch.canvasSize.height == 200 + Sketch.growth)
        sketch.grow(reaching: SketchChunk.maxCanvasSide)
        #expect(sketch.canvasSize.height == SketchChunk.maxCanvasSide)

        sketch.resize(toHeight: 10)
        #expect(sketch.canvasSize.height == Sketch.shortestHeight)
        sketch.resize(toHeight: 9_000)
        #expect(sketch.canvasSize.height == SketchChunk.maxCanvasSide)
    }
}
