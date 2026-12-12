import AppKit
import MarkneatKit
import MarkneatSnapshotSupport
import MarkneatTestSupport
import SwiftUI
import Testing

@testable import Markneat
@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// Images in the rendered view: one in a line of text, one wider than the column scaled to fit it, one sized by its
/// tag, a missing file's placeholder, and a web image held back until the document is allowed them.
extension SnapshotTests {
    static let imageDocument = """
    # Images

    An icon ![badge](badge.png) sits on the line with its text.

    ![A wide banner](banner.png)

    <img src="badge.png" alt="Sized" width="32" height="32">

    ![A missing photo](missing.png)

    ![From the web](https://example.invalid/photo.png)

    """

    @Test
    @MainActor
    func renderedImages() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let store = ImageStore()
        try Self.addImage("badge.png", pixels: CGSize(width: 48, height: 48), red: 0.1, in: folder.url, to: store)
        try Self.addImage("banner.png", pixels: CGSize(width: 1_200, height: 300), red: 0.8, in: folder.url, to: store)
        assertBothAppearances(
            ImageDocument(markdown: Self.imageDocument, folder: folder.url, store: store),
            size: CGSize(width: 620, height: 560)
        )
    }

    /// A solid image with a dark band across it, in fixed colors, written to `folder` and loaded into `store` as a list would.
    private static func addImage(_ name: String, pixels: CGSize, red: CGFloat, in folder: URL, to store: ImageStore) throws {
        let width = Int(pixels.width)
        let height = Int(pixels.height)
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor(srgbRed: red, green: 0.45, blue: 0.6, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        NSColor(srgbRed: 0.12, green: 0.12, blue: 0.18, alpha: 1).setFill()
        NSRect(x: 0, y: height / 3, width: width, height: height / 3).fill()
        NSGraphicsContext.restoreGraphicsState()
        let data = try #require(rep.representation(using: .png, properties: [:]))
        let url = folder.appendingPathComponent(name)
        try data.write(to: url)
        store.finish(ImageReference.file(url.standardizedFileURL).key, ImageDecoder.decode(data))
    }
}

private struct ImageDocument: NSViewRepresentable {
    let markdown: String
    let folder: URL
    let store: ImageStore

    func makeNSView(context: Context) -> BlockListView {
        let list = BlockListView(theme: EditorTheme(textSize: 15, accent: SnapshotAccent.color))
        list.isEditable = true
        list.engine.imageStore = store
        list.engine.setImageSource(directory: folder, allowsRemote: false)
        list.setDocument(MarkdownParser.parse(SourceBuffer(markdown)))
        return list
    }

    func updateNSView(_ view: BlockListView, context: Context) {}
}
