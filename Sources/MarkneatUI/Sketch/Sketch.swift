import ImageIO
import MarkneatKit
import PencilKit
import UniformTypeIdentifiers

/// A drawing on a canvas as wide as the line it goes on, saved as a transparent PNG at 2× that carries its strokes
/// (`SketchChunk`), so it reopens to edit.
nonisolated package struct Sketch: Equatable, Sendable {
    package var drawing: PKDrawing
    /// In points, at most `SketchChunk.maxCanvasSide` each way.
    package var canvasSize: CGSize

    /// Room kept below the lowest stroke, so its ink isn't cut off at the image's edge.
    package static let margin: CGFloat = 16
    /// The least height a canvas shrinks to.
    package static let shortestHeight: CGFloat = 48
    /// Pixels a point in the PNG: sharp on a Retina display wherever the note is opened.
    static let scale: CGFloat = 2

    package init(drawing: PKDrawing = PKDrawing(), canvasSize: CGSize) {
        self.drawing = drawing
        self.canvasSize = Self.clamped(canvasSize)
    }

    /// The sketch `png` carries, or `nil` for any other image, or strokes this system can't read.
    package init?(png: Data) {
        guard let payload = SketchChunk.payload(in: png), let drawing = try? PKDrawing(data: payload.drawing) else {
            return nil
        }
        self.init(drawing: drawing, canvasSize: payload.canvasSize)
    }

    /// The least height the canvas can take: its lowest stroke and the margin below it.
    package var minimumHeight: CGFloat {
        let lowest = drawing.strokes.isEmpty ? 0 : (drawing.bounds.maxY + Self.margin).rounded(.up)
        return min(max(lowest, Self.shortestHeight), SketchChunk.maxCanvasSide)
    }

    /// The PNG to save, or `nil` when the drawing is empty or can't be rendered.
    package func png() -> Data? {
        guard !drawing.strokes.isEmpty,
              let image = PlatformSketches.image(of: drawing, in: CGRect(origin: .zero, size: canvasSize), scale: Self.scale) else {
            return nil
        }
        let encoded = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(encoded as CFMutableData, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            return nil
        }
        return SketchChunk.embedding(SketchChunk.Payload(canvasSize: canvasSize, drawing: drawing.dataRepresentation()), in: encoded as Data)
    }

    private static func clamped(_ size: CGSize) -> CGSize {
        let side = { (value: CGFloat) in min(max(value.rounded(), shortestHeight), SketchChunk.maxCanvasSide) }
        return CGSize(width: side(size.width), height: side(size.height))
    }
}
