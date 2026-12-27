import AppKit
import Testing

@testable import MarkneatEditorCore

struct TallImageTests {
    /// `NSImage` would have it drawn into a bitmap of its whole size first.
    @Test(arguments: [700, 100_000])
    @MainActor
    func aTallVectorImageDrawsOnlyWhatShows(height: CGFloat) throws {
        let drawing = VectorRep()
        let image = NSImage(size: drawing.size)
        image.addRepresentation(drawing)

        let top = try #require(Self.pixel(of: image, height: height, showing: height / 2 - 400))
        #expect(top.redComponent > 0.9 && top.blueComponent < 0.1)
        let bottom = try #require(Self.pixel(of: image, height: height, showing: height / 2 + 1))
        #expect(bottom.blueComponent > 0.9 && bottom.redComponent < 0.1)
        #expect(drawing.widest <= 1_600 && drawing.tallest <= 1_600)
    }

    /// As when a key is typed under it.
    @Test
    @MainActor
    func aTallVectorImageOutOfSightIsntDrawn() {
        let drawing = VectorRep()
        let image = NSImage(size: drawing.size)
        image.addRepresentation(drawing)
        _ = Self.pixel(of: image, height: 100_000, showing: 50_000, clip: NSRect(x: 720, y: 50_000, width: 80, height: 800))
        #expect(drawing.widest == 0)
    }

    /// The first pixel an 800 × 800 view at 2x shows of `image`, drawn 700 wide and scrolled to `top`.
    @MainActor
    private static func pixel(of image: NSImage, height: CGFloat, showing top: CGFloat, clip: NSRect = .infinite) -> NSColor? {
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 1_600, pixelsHigh: 1_600, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ), let context = NSGraphicsContext(bitmapImageRep: bitmap)?.cgContext else {
            return nil
        }
        context.scaleBy(x: 2, y: -2)
        context.translateBy(x: 0, y: -800 - top)
        context.clip(to: clip)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        image.drawUpright(in: NSRect(x: 0, y: 0, width: 700, height: height))
        return bitmap.colorAt(x: 700, y: max(0, Int(-top * 2)) + 1)
    }
}

/// Red over blue, as an SVG draws, noting the size of what it's drawn into.
private nonisolated final class VectorRep: NSImageRep {
    private(set) var widest = 0
    private(set) var tallest = 0

    override init() {
        super.init()
        size = NSSize(width: 100, height: 100)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    override func draw() -> Bool {
        let context = NSGraphicsContext.current?.cgContext
        widest = max(widest, context?.width ?? 0)
        tallest = max(tallest, context?.height ?? 0)
        NSColor.blue.setFill()
        NSRect(x: 0, y: 0, width: 100, height: 50).fill()
        NSColor.red.setFill()
        NSRect(x: 0, y: 50, width: 100, height: 50).fill()
        return true
    }
}
