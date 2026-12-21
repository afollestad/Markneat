import Foundation

/// A sketch as the canvas hands it over: its PNG, strokes and all (`SketchChunk`), and its canvas's size in points.
public struct SketchFile: Equatable, Sendable {
    public let png: Data
    public let size: CGSize

    public init(png: Data, size: CGSize) {
        self.png = png
        self.size = size
    }
}
