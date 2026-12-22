import AppKit
import MarkneatEditorCore
import MarkneatKit

/// A file's thumbnail: the first page of its document as it prints (`DocumentPrintView`), on a smaller sheet than
/// prints, so the text reads at an icon's size.
public enum DocumentThumbnail {
    /// The sheet a thumbnail shows, in points: three quarters of US Letter each way.
    public nonisolated static let pageSize = NSSize(width: 459, height: 594)
    /// The margin around the sheet's text.
    static let margin: CGFloat = 40

    /// The largest size of the sheet's shape that fits in `size`.
    public nonisolated static func size(fitting size: CGSize) -> CGSize {
        let scale = min(size.width / pageSize.width, size.height / pageSize.height)
        return CGSize(width: (pageSize.width * scale).rounded(.down), height: (pageSize.height * scale).rounded(.down))
    }

    /// The first page of `document` in `theme`, `pixelWidth` pixels wide and as tall as the sheet's shape makes it;
    /// `nil` when no image that size can be made. It reads and shows no images, from disk or the web, only where they'd
    /// be: a thumbnail is drawn for a file nobody opened, in folders nobody let Markneat read.
    public static func image(of document: MarkdownDocument, theme: EditorTheme, pixelWidth: Int) async throws -> CGImage? {
        let text = NSSize(width: pageSize.width - 2 * margin, height: pageSize.height - 2 * margin)
        let pages = DocumentPrintView(
            document: document,
            title: "",
            theme: theme,
            imageDirectory: nil,
            allowsRemoteImages: false,
            images: .loadingNothing(),
            page: text,
            printInfo: nil
        )
        try await pages.prepare()
        let sheet = Sheet(frame: NSRect(origin: .zero, size: pageSize))
        if !pages.pages.isEmpty {
            // Mounts the first page's blocks; it starts at the layout's top.
            _ = pages.rectForPage(1)
            pages.setFrameOrigin(NSPoint(x: margin, y: margin))
            sheet.addSubview(pages)
        }
        return picture(of: sheet, pixelWidth: pixelWidth)
    }

    /// A locked note's: a lock on the empty sheet.
    public static func lockedImage(pixelWidth: Int) -> CGImage? {
        let sheet = Sheet(frame: NSRect(origin: .zero, size: pageSize))
        let symbol = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 150, weight: .regular).applying(.init(hierarchicalColor: .gray)))
        if let symbol {
            let lock = NSImageView(image: symbol)
            lock.setFrameSize(symbol.size)
            lock.setFrameOrigin(NSPoint(x: (pageSize.width - symbol.size.width) / 2, y: (pageSize.height - symbol.size.height) / 2))
            sheet.addSubview(lock)
        }
        return picture(of: sheet, pixelWidth: pixelWidth)
    }

    private static func picture(of sheet: Sheet, pixelWidth: Int) -> CGImage? {
        let pixelHeight = Int((pageSize.height * CGFloat(pixelWidth) / pageSize.width).rounded())
        // A bitmap of its own size in pixels and the sheet's in points, which AppKit scales the drawing between: one
        // from the view would take the screen's scale, and a thumbnail is asked for at any.
        guard pixelWidth > 0, let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: pixelWidth, pixelsHigh: pixelHeight, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else {
            return nil
        }
        bitmap.size = pageSize
        sheet.cacheDisplay(in: sheet.bounds, to: bitmap)
        return bitmap.cgImage
    }
}

/// The paper under a thumbnail's page: white, with its origin at the top as the page's is.
private final class Sheet: NSView {
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.white.setFill()
        bounds.fill()
    }
}
