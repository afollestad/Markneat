import MarkneatEditorCore
import MarkneatKit
import MarkneatUI
import PencilKit
import SwiftUI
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
        defer { try? FileManager.default.removeItem(at: images.folder) }
        let provided = await images.chosen()
        let files = provided.files
        try #require(files.count == 1)
        #expect(provided.copies == images.folder)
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

    @Test func imagesThatCannotAllBeLoadedLeaveNoCopies() async throws {
        let folder = try Self.imageFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("a.png")
        try Self.png().write(to: file)
        let images = ProvidedImages([try #require(NSItemProvider(contentsOf: file)), Self.failingProvider()])

        let chosen = await images.chosen()
        #expect(chosen.files.isEmpty && chosen.copies == nil && chosen.failed == 2)
        #expect(!FileManager.default.fileExists(atPath: images.folder.path))
    }

    @Test func aDropThatCannotBeLoadedIsSaid() async throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let (model, window) = try await shownNote(in: profile)
        let view = try #require(model.document?.renderedEditor.engine?.host as? BlockListUIView)
        defer { window.isHidden = true }

        view.drop(ProvidedImages([Self.failingProvider()]), at: Place(DocumentPosition(index: 1, offset: 0)))
        try await readNotice("Couldn't Insert the Image", in: window)
        #expect(model.document?.renderedEditor.imagePlace == nil)
        await model.deactivate()
    }

    @Test func aDropCancelledAsItLoadsIsNoFailure() async throws {
        let (held, fail) = AsyncStream.makeStream(of: Void.self)
        let images = ProvidedImages([Self.failingProvider(after: held)])

        for load in images.progress {
            load.cancel()
        }
        fail.finish()
        let chosen = await images.chosen()
        #expect(chosen.files.isEmpty && chosen.failed == 0)
        #expect(!FileManager.default.fileExists(atPath: images.folder.path))
    }

    /// An alert of SwiftUI's would close the canvas, and the drawing with it.
    @Test func aDropThatFailsWhileASketchIsDrawnLeavesItsCanvas() async throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let (model, window) = try await shownNote(in: profile)
        let view = try #require(model.document?.renderedEditor.engine?.host as? BlockListUIView)
        defer { window.isHidden = true }
        let (held, fail) = AsyncStream.makeStream(of: Void.self)

        view.drop(ProvidedImages([Self.failingProvider(after: held)]), at: Place(DocumentPosition(index: 0, offset: 3)))
        view.engine.drawSketchToInsert()
        try await poll { Self.canvas(in: window)?.viewIfLoaded?.window != nil }
        let screen = try #require(Self.canvas(in: window))
        screen.canvas.drawing = PKDrawing(strokes: [SketchTests.stroke(from: CGPoint(x: 20, y: 20), to: CGPoint(x: 120, y: 60))])
        fail.finish()
        try await readNotice("Couldn't Insert the Image", in: window)
        #expect(screen.viewIfLoaded?.window != nil)
        screen.end(done: true, animated: false)

        try await poll {
            model.document?.session?.document.map { String(utf8: MarkdownSerializer.serialize($0).bytes).contains("sketch.png") } == true
        }
        await model.deactivate()
    }

    /// As one drawn on a newer system does.
    @Test func aSketchThisSystemCannotReadIsSaid() async throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let (model, window) = try await shownNote(in: profile)
        defer { window.isHidden = true }
        let size = CGSize(width: 40, height: 20)
        let image = try #require(UIGraphicsImageRenderer(size: size).image { _ in }.pngData())
        let png = try #require(SketchChunk.embedding(SketchChunk.Payload(canvasSize: size, drawing: Data([1, 2, 3])), in: image))

        let drawn = await model.editor.system.drawSketch(editing: SketchFile(png: png, size: size), width: 40, in: window)
        #expect(drawn == nil)
        try await readNotice("Couldn't Open the Sketch", in: window)
        await model.deactivate()
    }

    /// As a caret's blink is, starting as the notice waits for the views to settle.
    @Test func anEndlessAnimationHoldsNoNoticeBack() async throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let (model, window) = try await shownNote(in: profile)
        defer { window.isHidden = true }

        model.document?.renderedEditor.onImagesRefused?(1)
        // The notice's task runs, and waits.
        await Task.yield()
        let blink = CABasicAnimation(keyPath: "opacity")
        blink.toValue = 0.9
        blink.repeatCount = .infinity
        window.layer.add(blink, forKey: "blink")
        try await readNotice("Couldn't Insert the Image", in: window)
        await model.deactivate()
    }

    /// UIKit refuses an alert until a picker it's still loading comes up.
    @Test func aDropThatFailsAsAPickerOpensIsSaidOverIt() async throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let (model, window) = try await shownNote(in: profile)
        defer { window.isHidden = true }

        let picking = Task { await model.editor.system.chooseFolderToImport(in: window) }
        model.document?.renderedEditor.onImagesRefused?(1)
        try await readNotice("Couldn't Insert the Image", in: window)
        try await poll { MobileSystem.topController(in: window) is UIDocumentPickerViewController }
        let picker = try #require(MobileSystem.topController(in: window) as? UIDocumentPickerViewController)
        picker.delegate?.documentPickerWasCancelled?(picker)
        picker.dismiss(animated: false)
        #expect(await picking.value == nil)
        await model.deactivate()
    }

    /// Failing as the sheet of what's still coming in starts to show, which SwiftUI closes only once it's up.
    @Test func imagesStillComingInOutlastTheNoticeOfOthers() async throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let (model, window) = try await shownNote(in: profile)
        defer { window.isHidden = true }
        let editor = try #require(model.document?.renderedEditor)
        let (failing, next) = (ImageImportProgress(count: 1), ImageImportProgress(count: 1))
        editor.onImportingImages?(failing)
        editor.onImportingImages?(next)
        try await poll { window.rootViewController?.presentedViewController != nil }

        failing.finish()
        editor.onImagesRefused?(1)
        try await readNotice("Couldn't Insert the Image", in: window)

        try await poll { model.imageImport === next && window.rootViewController?.presentedViewController != nil }
        #expect(!next.copy.isCancelled)
        next.finish()
        try await poll { window.rootViewController?.presentedViewController == nil }
        await model.deactivate()
    }

    /// A note of two paragraphs open in a window shown.
    func shownNote(in profile: AppStorageProfile) async throws -> (WorkspaceWindowModel, UIWindow) {
        let model = try await openLockedNote(in: profile, text: "One\n\nTwo\n")
        let window = try shownWindow()
        window.rootViewController = UIHostingController(rootView: WorkspaceScreen(model: model))
        let editor = try #require(model.document?.renderedEditor)
        try await poll { editor.engine?.host.isInWindow == true && editor.engine?.isEditable == true }
        return (model, window)
    }

    /// Waits for the notice titled `title` to settle over everything else in `window`, then taps its OK.
    func readNotice(_ title: String, in window: UIWindow, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        var notice: UIAlertController? {
            MobileSystem.topController(in: window) as? UIAlertController
        }
        try await poll(sourceLocation: sourceLocation) { notice?.title == title && notice?.transitionCoordinator == nil }
        let alert = try #require(notice, sourceLocation: sourceLocation)
        let action = try #require(alert.actions.first, sourceLocation: sourceLocation)
        // UIKit has no public way to tap an alert's button.
        let handler = try #require(action.value(forKey: "handler"), sourceLocation: sourceLocation)
        alert.presentingViewController?.dismiss(animated: false)
        unsafeBitCast(handler as AnyObject, to: (@convention(block) (UIAlertAction) -> Void).self)(action)
    }

    private static func canvas(in window: UIWindow) -> SketchScreen? {
        (MobileSystem.topController(in: window) as? UINavigationController)?.viewControllers.first as? SketchScreen
    }

    private static func failingProvider(after held: AsyncStream<Void>? = nil) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.registerFileRepresentation(forTypeIdentifier: UTType.png.identifier, visibility: .all) { completion in
            Task {
                if let held { for await _ in held {} }
                completion(nil, false, CocoaError(.fileReadNoSuchFile))
            }
            return nil
        }
        return provider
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
        // The blocks are loading it already: a load that read it half-written would record it as broken, over `finish`.
        try data.write(to: url, options: .atomic)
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
