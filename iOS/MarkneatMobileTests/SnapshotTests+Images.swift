import MarkneatEditorCore
import MarkneatKit
import Testing
import UIKit
import UniformTypeIdentifiers

@testable import MarkneatMobile

/// Images on touch: a tap showing an image's handle, the handle's press resizing it, and images pasted or handed over.
extension SnapshotTests {
    @Test func aTapOnAnImageShowsItsHandleWhichResizesIt() throws {
        let folder = try Self.imageFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let editor = try Editor()
        defer { editor.close() }
        editor.show("Some ![a](a.png) words\n\nNext\n", caretAt: DocumentPosition(index: 1, offset: 0))
        let view = editor.view
        try Self.loadImage(in: view, folder: folder)
        let point = try Self.imagePoint(in: view, leaf: 0, offset: 5)

        view.tappedImage(at: point)
        let target = try #require(view.canvas.imageTarget)
        #expect(target.rect.size == CGSize(width: 120, height: 80))
        // As the text interaction's tap sets it, after the tap showed the handle.
        let before = Place(DocumentPosition(index: 0, offset: 5))
        view.canvas.selectedTextRange = view.canvas.textRange(from: before, to: before)
        #expect(view.canvas.imageTarget == target)

        let handle = CGPoint(x: target.handleRect.midX, y: target.handleRect.midY)
        view.beginImageResize(at: handle)
        view.moveImageResize(to: CGPoint(x: handle.x + 3, y: handle.y + 3))
        view.endImageResize(resizing: true)
        #expect(editor.markdown == "Some ![a](a.png) words\n\nNext\n")
        #expect((view.canvas.selectedTextRange as? PlaceRange)?.lower == DocumentPosition(index: 0, offset: 6))

        view.beginImageResize(at: handle)
        view.moveImageResize(to: CGPoint(x: handle.x + 60, y: handle.y))
        #expect(view.canvas.imageResizePreview?.width == 180)
        view.endImageResize(resizing: false)
        #expect(editor.markdown == "Some ![a](a.png) words\n\nNext\n")
        #expect(view.canvas.imageResizePreview == nil)

        view.beginImageResize(at: handle)
        view.moveImageResize(to: CGPoint(x: handle.x + 60, y: handle.y))
        view.endImageResize(resizing: true)
        #expect(editor.markdown.contains(#"width="180" height="120""#))
        #expect(view.canvas.imageTarget?.rect.width == 180)

        let caret = Place(DocumentPosition(index: 1, offset: 2))
        view.canvas.selectedTextRange = view.canvas.textRange(from: caret, to: caret)
        #expect(view.canvas.imageTarget == nil)
    }

    @Test func anImageShownRenderedShowsItsHandleBeforeItsSource() throws {
        let folder = try Self.imageFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let editor = try Editor()
        defer { editor.close() }
        editor.show(#"<img src="a.png" width="120" height="80">"# + "\n\nNext\n", caretAt: DocumentPosition(index: 1, offset: 0))
        let view = editor.view
        try Self.loadImage(in: view, folder: folder)
        let target = try #require(view.engine.mounted.values.first { $0.leaf == 0 }).view.frameInList
        let point = CGPoint(x: target.minX + 20, y: target.minY + 20)

        view.tapped(at: point)
        #expect(view.canvas.imageTarget?.leaf == 0)
        #expect(!view.engine.holdsCaret(0))

        view.tapped(at: point)
        #expect(view.engine.holdsCaret(0))
        #expect(view.canvas.imageTarget == nil)
    }

    @Test func pasteTakesAClipboardHoldingOnlyAnImage() throws {
        let folder = try Self.imageFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let editor = try Editor()
        defer { editor.close() }
        let pasteboard = try #require(UIPasteboard(name: UIPasteboard.Name(UUID().uuidString), create: true))
        defer { UIPasteboard.remove(withName: pasteboard.name) }
        editor.view.pasteboard = pasteboard
        editor.show("Text\n", caretAt: DocumentPosition(index: 0, offset: 4))
        pasteboard.image = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { _ in }
        let paste = #selector(UIResponderStandardEditActions.paste(_:))
        #expect(editor.view.canvas.canPerformEditAction(paste) == false)

        editor.view.engine.setImageSource(directory: folder, allowsRemote: false)
        #expect(editor.view.canvas.canPerformEditAction(paste) == true)
        #expect(editor.view.canvas.canPerformEditAction(#selector(UIResponderStandardEditActions.pasteAndMatchStyle(_:))) == false)
    }

    @Test(arguments: [true, false]) func anImagesDropCaretPastAWrappedLinesEndShowsOnThatLine(caretInDroppedBlock: Bool) throws {
        let folder = try Self.imageFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let editor = try Editor()
        defer { editor.close() }
        let words = "alpha bravo charlie delta echo foxtrot golf hotel india juliet kilo lima mike november oscar papa"
        editor.show("\(words) \(words)\n\nEnd\n", caretAt: DocumentPosition(index: caretInDroppedBlock ? 0 : 1, offset: 0))
        let view = editor.view
        view.engine.setImageSource(directory: folder, allowsRemote: false)
        let block = try #require(view.engine.mounted[view.engine.item(holding: DocumentPosition(index: 0, offset: 0))]?.view.textBlock)
        var lineOne = NSRange()
        block.layoutManager.lineFragmentRect(forGlyphAt: 0, effectiveRange: &lineOne)
        let lineOneY = view.canvas.caretRect(for: Place(DocumentPosition(index: 0, offset: 0))).midY
        let geometry = view.engine.columnGeometry()

        let place = try #require(view.dropPlace(at: CGPoint(x: geometry.leading + geometry.width - 2, y: lineOneY)))
        #expect(place.position == DocumentPosition(index: 0, offset: NSMaxRange(lineOne)))
        #expect(abs(view.canvas.caretRect(for: place).midY - lineOneY) < 1)
        view.placeDropCaret(at: place)
        #expect(abs(view.canvas.caretRect(for: try #require(view.canvas.selectedTextRange).end).midY - lineOneY) < 1)
    }

    @Test func anImagesDropCaretInAnotherRowsCellShowsInThatCell() throws {
        let folder = try Self.imageFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let editor = try Editor()
        defer { editor.close() }
        editor.show("| A | B | C |\n| --- | --- | --- |\n| foo |  | bar |\n\nEnd\n", caretAt: DocumentPosition(index: 3, offset: 0))
        let view = editor.view
        view.engine.setImageSource(directory: folder, allowsRemote: false)
        let cell = DocumentPosition(index: 2, offset: 4)
        let line = view.engine.caretLine(at: cell, isEnd: false, wholeRows: false, view.engine.columnGeometry())

        let place = try #require(view.dropPlace(at: CGPoint(x: line.caretX + 4, y: (line.top + line.bottom) / 2)))
        #expect(place.position == cell)
        let caret = view.canvas.caretRect(for: place)
        #expect(abs(caret.minX - line.caretX) < 1)
        #expect(abs(caret.minY - line.top) < 1 && abs(caret.maxY - line.bottom) < 1)
    }

    /// As UIKit refuses it while a drag from another app is over the note.
    @Test func imagesDroppedWithTheKeyboardRefusedGoWhereTheyWereDropped() async throws {
        let folder = try Self.imageFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let editor = try Editor()
        defer { editor.close() }
        editor.show("One\n\nTwo\n", caretAt: DocumentPosition(index: 0, offset: 0))
        let view = editor.view
        view.engine.setImageSource(directory: folder, allowsRemote: false)
        let field = KeptField()
        try #require(view.window).addSubview(field)
        #expect(field.becomeFirstResponder())
        defer { field.removeFromSuperview() }
        let file = folder.appendingPathComponent("a.png")
        try Self.png().write(to: file)
        let provider = try #require(NSItemProvider(contentsOf: file))
        provider.suggestedName = "a.png"

        view.drop(ProvidedImages([provider]), at: Place(DocumentPosition(index: 1, offset: 3)))

        try await poll { editor.markdown == "One\n\nTwo![a](assets/a.png)\n" }
        #expect(field.isFirstResponder)
    }

    /// Opened before they loaded.
    @Test func imagesDroppedLeaveTheFindBarOpen() async throws {
        let folder = try Self.imageFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let editor = try Editor()
        defer { editor.close() }
        editor.show("One\n\nTwo\n", caretAt: DocumentPosition(index: 0, offset: 0))
        let view = editor.view
        view.engine.setImageSource(directory: folder, allowsRemote: false)
        let file = folder.appendingPathComponent("a.png")
        try Self.png().write(to: file)
        let provider = try #require(NSItemProvider(contentsOf: file))
        provider.suggestedName = "a.png"

        view.drop(ProvidedImages([provider]), at: Place(DocumentPosition(index: 1, offset: 3)))
        view.canvas.find(nil)
        #expect(view.keyboard == .findBar)

        try await poll { editor.markdown == "One\n\nTwo![a](assets/a.png)\n" }
        #expect(view.findInteraction.isFindNavigatorVisible)
        #expect(!view.canvas.isFirstResponder)
    }

    /// The second dropped before the first has loaded.
    @Test func imagesDroppedTogetherWithTheKeyboardRefusedAllGoIn() async throws {
        let folder = try Self.imageFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let editor = try Editor()
        defer { editor.close() }
        editor.show("One\n\nTwo\n", caretAt: DocumentPosition(index: 0, offset: 0))
        let view = editor.view
        view.engine.setImageSource(directory: folder, allowsRemote: false)
        let field = KeptField()
        try #require(view.window).addSubview(field)
        #expect(field.becomeFirstResponder())
        defer { field.removeFromSuperview() }

        for (leaf, name) in ["a.png", "b.png"].enumerated() {
            let file = folder.appendingPathComponent(name)
            try Self.png().write(to: file)
            let provider = try #require(NSItemProvider(contentsOf: file))
            provider.suggestedName = name
            view.drop(ProvidedImages([provider]), at: Place(DocumentPosition(index: leaf, offset: 3)))
        }

        try await poll { editor.markdown.contains("![a](assets/a.png)") && editor.markdown.contains("![b](assets/b.png)") }
    }

    @Test func imagesHandedOverAreCopiedUnderTheirNames() async throws {
        let folder = try Self.imageFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("a.png")
        try Self.png().write(to: file)
        let provider = try #require(NSItemProvider(contentsOf: file))
        provider.suggestedName = "Red square.heic"

        let images = ProvidedImages([provider])
        let files = try #require(await images.files())
        defer { try? FileManager.default.removeItem(at: images.folder) }
        #expect(files.map(\.lastPathComponent) == ["Red square.png"])
        #expect(try Data(contentsOf: files[0]) == Data(contentsOf: file))

        let chosen = ProvidedImages.gathered(files + files)
        let copies = try #require(chosen.copies)
        defer { try? FileManager.default.removeItem(at: copies) }
        #expect(!FileManager.default.fileExists(atPath: files[0].path))
        #expect(chosen.files.first == copies.appendingPathComponent("0/Red square.png"))
        // Gone already, so left for the import to refuse.
        #expect(chosen.files.last == files[0])
    }

    private static func imageFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private static func png() throws -> Data {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 120, height: 80), format: {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            return format
        }()).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 120, height: 80))
        }
        return try #require(image.pngData())
    }

    /// `a.png`, 120 by 80, beside the document in `folder`, loaded as the list would.
    private static func loadImage(in view: BlockListUIView, folder: URL) throws {
        let store = ImageStore()
        view.engine.imageStore = store
        view.engine.setImageSource(directory: folder, allowsRemote: false)
        let data = try png()
        let url = folder.appendingPathComponent("a.png")
        try data.write(to: url)
        let key = ImageReference.file(url.standardizedFileURL).key
        store.finish(key, ImageDecoder.decode(data))
        view.engine.imageDidLoad(key: key)
        view.engine.layOutLoadedImages()
        view.layoutIfNeeded()
    }

    /// Inside the image on character `offset` of leaf `leaf`, in the canvas.
    private static func imagePoint(in view: BlockListUIView, leaf: Int, offset: Int) throws -> CGPoint {
        let block = try #require(view.engine.mounted.values.first { $0.leaf == leaf }).view
        let before = view.engine.caretRect(in: block, at: offset)
        let after = view.engine.caretRect(in: block, at: offset + 1)
        return CGPoint(x: (before.minX + after.minX) / 2, y: after.maxY - 20)
    }
}

/// A field that won't give up the keyboard.
private final class KeptField: UITextField {
    override var canResignFirstResponder: Bool {
        window == nil
    }
}
