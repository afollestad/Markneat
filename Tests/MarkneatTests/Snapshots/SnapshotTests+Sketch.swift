import AppKit
import MarkneatKit
import MarkneatSnapshotSupport
import MarkneatTestSupport
import SwiftUI
import Testing

@testable import Markneat
@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// The sketch sheet, empty (per `Tests/AGENTS.md`), and a sketch's edit badge.
extension SnapshotTests {
    @Test
    @MainActor
    func sketchSheet() throws {
        for (colorScheme, appearance) in [(ColorScheme.light, NSAppearance.Name.aqua), (.dark, .darkAqua)] {
            let model = SketchCanvasModel(editing: nil, width: 480, appearance: try #require(NSAppearance(named: appearance)))
            assertMacSnapshot(
                SketchSheet(model: model) { _ in },
                size: CGSize(width: 760, height: 340),
                named: colorScheme == .dark ? "dark" : "light",
                colorScheme: colorScheme
            )
        }
    }

    @Test
    @MainActor
    func sketchBadge() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let store = ImageStore()
        let url = folder.url.appendingPathComponent("sketch.png")
        let payload = SketchChunk.Payload(canvasSize: CGSize(width: 140, height: 90), drawing: Data([1, 2, 3]))
        let png = try #require(SketchChunk.embedding(payload, in: Self.scribble(width: 280, height: 180)))
        try png.write(to: url)
        store.finish(ImageReference.file(url.standardizedFileURL).key, ImageDecoder.decode(png), sketch: true)
        assertBothAppearances(
            SketchDocument(
                markdown: "<img src=\"sketch.png\" alt=\"Sketch\" width=\"140\" height=\"90\">\n",
                folder: folder.url,
                store: store
            ),
            // Small, so the badge is more of the picture than `verify` lets differ.
            size: CGSize(width: 200, height: 130)
        )
    }

    /// A transparent PNG with two strokes in fixed colors.
    private static func scribble(width: Int, height: Int) throws -> Data {
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let wide = CGFloat(width)
        let high = CGFloat(height)
        for (color, start, end) in [
            (NSColor(srgbRed: 0.85, green: 0.25, blue: 0.2, alpha: 1), CGPoint(x: wide * 0.1, y: high * 0.4), CGPoint(x: wide * 0.9, y: high * 0.85)),
            (NSColor(srgbRed: 0.15, green: 0.35, blue: 0.8, alpha: 1), CGPoint(x: wide * 0.1, y: high * 0.8), CGPoint(x: wide * 0.85, y: high * 0.45))
        ] {
            let path = NSBezierPath()
            path.move(to: start)
            path.curve(to: end, controlPoint1: CGPoint(x: start.x + wide * 0.3, y: end.y), controlPoint2: CGPoint(x: end.x - wide * 0.3, y: start.y))
            path.lineWidth = 8
            path.lineCapStyle = .round
            color.setStroke()
            path.stroke()
        }
        NSGraphicsContext.restoreGraphicsState()
        return try #require(rep.representation(using: .png, properties: [:]))
    }
}

/// A document showing a sketch, with the handle and badge on it as a demo's screenshot shows them.
private struct SketchDocument: NSViewRepresentable {
    let markdown: String
    let folder: URL
    let store: ImageStore
    let controller = EditorController()

    func makeNSView(context: Context) -> BlockListView {
        let list = BlockListView(theme: EditorTheme(textSize: 15, accent: SnapshotAccent.color))
        controller.showsImageHandle = true
        controller.drawSketch = { _, _ in nil }
        controller.attach(list.engine)
        list.scrollerStyle = .overlay
        list.isEditable = true
        list.engine.imageStore = store
        list.engine.setImageSource(directory: folder, allowsRemote: false)
        list.setDocument(MarkdownParser.parse(SourceBuffer(markdown)))
        return list
    }

    func updateNSView(_ view: BlockListView, context: Context) {}
}
