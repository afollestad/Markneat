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
}
