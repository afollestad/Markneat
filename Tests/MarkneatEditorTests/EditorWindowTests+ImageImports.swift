import AppKit
import MarkneatKit
import MarkneatTestSupport
import Observation
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// Images brought in by paste, drop, or Insert ▸ Image: what a pasteboard holding images and text pastes as, and the
/// copies taken back when the images don't go in.
extension EditorWindowTests {
    /// Images that don't go in leave nothing behind: a later image in the batch that can't be brought in, or a refused
    /// edit, takes back the copies already made, and an `assets` folder made for them, but not one that was there.
    @Test
    func imagesThatDontGoInLeaveNoCopies() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let elsewhere = try TemporaryFolder()
        defer { elsewhere.cleanUp() }
        let png = try Self.png(width: 4, height: 4)
        let shot = elsewhere.url.appendingPathComponent("shot.png")
        try png.write(to: shot)
        let assets = folder.url.appendingPathComponent("assets", isDirectory: true)
        let editing = Editing("Before after.\n")
        defer { editing.close() }
        editing.list.engine.setImageSource(directory: folder.url, allowsRemote: false)
        editing.place(0, 7)

        let gone = elsewhere.url.appendingPathComponent("gone.png")
        #expect(await Self.wentIn([.file(gone)], in: editing) == false)
        #expect(!FileManager.default.fileExists(atPath: assets.path))
        #expect(await Self.wentIn([.file(shot), .file(gone)], in: editing) == false)
        #expect(!FileManager.default.fileExists(atPath: assets.path))
        editing.controller.commit = { _, _ in nil }
        #expect(await Self.wentIn([.file(shot), .data(png, pathExtension: "png")], in: editing) == false)
        #expect(!FileManager.default.fileExists(atPath: assets.path))
        #expect(editing.markdown == "Before after.\n")

        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        try png.write(to: assets.appendingPathComponent("kept.png"))
        #expect(await Self.wentIn([.file(shot)], in: editing) == false)
        #expect(try FileManager.default.contentsOfDirectory(atPath: assets.path) == ["kept.png"])
    }

    /// An image file dragged from Finder, which puts no text beside it, goes in where it's let go.
    @Test
    func aDraggedImageFileGoesInWhereItIsLetGo() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let shot = folder.url.appendingPathComponent("shot.png")
        try Self.png(width: 4, height: 4).write(to: shot)
        let editing = Editing("One\n\nBefore after.\n")
        defer { editing.close() }
        editing.list.engine.setImageSource(directory: folder.url, allowsRemote: false)
        editing.place(0, 0)
        let block = try #require(editing.list.engine.mounted.values.first { $0.leaf == 1 }?.view as? TextBlockView)
        let place = block.firstRect(forCharacterRange: NSRange(location: 7, length: 0), actualRange: nil)
        let drag = Drag(of: shot, at: editing.window.convertPoint(fromScreen: CGPoint(x: place.minX, y: place.midY)))
        defer { drag.draggingPasteboard.releaseGlobally() }

        #expect(block.draggingEntered(drag) == .copy)
        #expect(block.prepareForDragOperation(drag))
        #expect(block.performDragOperation(drag))
        #expect(await editing.controller.imageImport?.value == true)
        #expect(editing.markdown == "One\n\nBefore ![shot](shot.png)after.\n")
    }

    /// A dropped file that its app deletes as the drag ends (the screenshot thumbnail's), before its copy gets to it,
    /// still goes in: it was cloned as it dropped.
    @Test
    func aDroppedFileDeletedAsTheDragEndsStillGoesIn() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let elsewhere = try TemporaryFolder()
        defer { elsewhere.cleanUp() }
        let png = try Self.png(width: 4, height: 4)
        let shot = elsewhere.url.appendingPathComponent("Screenshot 2026-11-25.png")
        try png.write(to: shot)
        let editing = Editing("Before after.\n")
        defer { editing.close() }
        editing.list.engine.setImageSource(directory: folder.url, allowsRemote: false)

        editing.place(0, 7)
        let task = try #require(editing.list.engine.insertDropped([.file(shot)]))
        try FileManager.default.removeItem(at: shot)
        #expect(await task.value)
        #expect(editing.markdown == "Before ![Screenshot 2026-11-25](assets/Screenshot-2026-11-25.png)after.\n")
        #expect(try Data(contentsOf: folder.url.appendingPathComponent("assets/Screenshot-2026-11-25.png")) == png)
    }

    /// A dropped file an app holds with unsaved edits (Preview's markup) goes in with them: its copy is the file's own
    /// coordinated read, which has the app save first, not its clone's.
    @Test
    func aDroppedFileGoesInWithItsAppsUnsavedEdits() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let elsewhere = try TemporaryFolder()
        defer { elsewhere.cleanUp() }
        let shot = elsewhere.url.appendingPathComponent("shot.png")
        try Self.png(width: 4, height: 4).write(to: shot)
        let edited = try Self.png(width: 8, height: 8)
        let editor = SavingEditor(of: shot, saving: edited)
        defer { NSFileCoordinator.removeFilePresenter(editor) }
        let editing = Editing("Before after.\n")
        defer { editing.close() }
        editing.list.engine.setImageSource(directory: folder.url, allowsRemote: false)

        editing.place(0, 7)
        let task = try #require(editing.list.engine.insertDropped([.file(shot)]))
        #expect(await task.value)
        #expect(try Data(contentsOf: folder.url.appendingPathComponent("assets/shot.png")) == edited)
    }

    /// The clones a drop holds go once its images have gone in, or once they're refused at once; a locked file isn't
    /// cloned, as its clone would be locked past removing.
    @Test
    func aDropsClonesGoAfterwards() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let elsewhere = try TemporaryFolder()
        defer { elsewhere.cleanUp() }
        let shot = elsewhere.url.appendingPathComponent("shot.png")
        try Self.png(width: 4, height: 4).write(to: shot)
        let editing = Editing("Before after.\n\n```\ncode\n```\n")
        defer { editing.close() }
        editing.list.engine.setImageSource(directory: folder.url, allowsRemote: false)

        let (held, clones) = ImageIntake.held([.file(shot)], outside: folder.url)
        let into = try #require(clones)
        #expect(held != [.file(shot)] && FileManager.default.fileExists(atPath: into.path))
        editing.place(0, 7)
        #expect(await editing.list.engine.insert(held, held: into)?.value == true)
        #expect(!FileManager.default.fileExists(atPath: into.path))

        let (refused, refusedClones) = ImageIntake.held([.file(shot)], outside: folder.url)
        let refusedInto = try #require(refusedClones)
        editing.place(1, 1)
        #expect(editing.list.engine.insert(refused, held: refusedInto) == nil)
        #expect(!FileManager.default.fileExists(atPath: refusedInto.path))

        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: shot.path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: shot.path) }
        let (lockedHeld, lockedClones) = ImageIntake.held([.file(shot)], outside: folder.url)
        #expect(lockedHeld == [.file(shot)] && lockedClones == nil)
    }

    /// Pasted TIFF, which AppKit puts on the pasteboard, is saved as PNG.
    @Test
    func pastedTIFFIsSavedAsPNG() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("markneat.test." + UUID().uuidString))
        defer { pasteboard.releaseGlobally() }
        let tiff = try #require(NSBitmapImageRep(data: try Self.png(width: 4, height: 4))?.tiffRepresentation)
        let editing = Editing("Before after.\n")
        defer { editing.close() }
        editing.list.engine.setImageSource(directory: folder.url, allowsRemote: false)
        editing.list.pasteboard = pasteboard
        pasteboard.clearContents()
        pasteboard.setData(tiff, forType: .tiff)
        editing.place(0, 7)
        editing.list.engine.paste(asPlainText: false)
        let wentIn = await editing.controller.imageImport?.value
        #expect(wentIn == true)
        #expect(editing.markdown == "Before ![](assets/image.png)after.\n")
        let saved = try Data(contentsOf: folder.url.appendingPathComponent("assets/image.png"))
        #expect(saved.starts(with: [0x89, 0x50, 0x4E, 0x47]))
        #expect(NSBitmapImageRep(data: saved)?.pixelsWide == 4)
    }

    @Test
    func pasteTakesAClipboardHoldingOnlyAnImageButPasteAsPlainTextDoesnt() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("markneat.test." + UUID().uuidString))
        defer { pasteboard.releaseGlobally() }
        let editing = Editing("Before after.\n")
        defer { editing.close() }
        editing.list.engine.setImageSource(directory: folder.url, allowsRemote: false)
        editing.list.pasteboard = pasteboard
        pasteboard.clearContents()
        pasteboard.setData(try Self.png(width: 4, height: 4), forType: .png)
        editing.place(0, 7)
        let view = try #require(editing.focused)
        let paste = NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "")
        let plain = NSMenuItem(title: "Paste as Plain Text", action: #selector(NSTextView.pasteAsPlainText(_:)), keyEquivalent: "")
        #expect(view.validateUserInterfaceItem(paste))
        #expect(!view.validateUserInterfaceItem(plain))
    }

    /// Images chosen in Insert ▸ Image's panel go in at the caret though the file was shown afresh meanwhile (a save
    /// read it back), but not into another file shown by then.
    @Test
    func imagesChosenWhileTheFileIsShownAfreshGoIn() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let shot = folder.url.appendingPathComponent("shot.png")
        try Self.png(width: 4, height: 4).write(to: shot)
        let editing = Editing("Before after.\n")
        defer { editing.close() }
        editing.list.engine.setImageSource(directory: folder.url, allowsRemote: false)
        let panel = ImagePanel()
        let edits = EditCount()
        // The insert, or not, follows straight on from the panel's answer.
        editing.controller.chooseImages = {
            let files = await panel.choose()
            panel.answered += 1
            return files
        }
        editing.controller.onEdit = { edits.count += 1 }

        editing.place(0, 7)
        editing.list.engine.chooseImagesToInsert()
        try await waitUntil { panel.isOpen }
        editing.list.setDocument(MarkdownParser.parse(SourceBuffer("Before after.\n")))
        panel.answer([shot])
        try await waitUntil { edits.count == 1 }
        #expect(editing.markdown == "Before ![shot](shot.png)after.\n")

        // The picker's own copies go once they're brought in, and when they can't be.
        let copies = try TemporaryFolder()
        defer { copies.cleanUp() }
        let copied = copies.url.appendingPathComponent("0/copied.png")
        let copy = {
            try FileManager.default.createDirectory(at: copied.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Self.png(width: 4, height: 4).write(to: copied)
        }
        try copy()
        editing.list.engine.chooseImagesToInsert()
        try await waitUntil { panel.isOpen }
        panel.answer([copied], copies: copies.url)
        try await waitUntil { edits.count == 2 }
        #expect(editing.markdown.contains("![copied](assets/copied.png)"))
        #expect(await editing.controller.imageImport?.value == true)
        #expect(!FileManager.default.fileExists(atPath: copies.url.path))

        try copy()
        editing.list.setDocument(MarkdownParser.parse(SourceBuffer("Before after.\n")), keepingPlace: false)
        editing.place(0, 7)
        editing.list.engine.chooseImagesToInsert()
        try await waitUntil { panel.isOpen }
        let other = EditorController()
        other.attach(editing.list.engine)
        editing.list.setDocument(MarkdownParser.parse(SourceBuffer("Other file.\n")), keepingPlace: false)
        editing.place(0, 5)
        panel.answer([copied], copies: copies.url)
        try await waitUntil { panel.answered == 3 }
        #expect(editing.markdown == "Other file.\n")
        #expect(!FileManager.default.fileExists(atPath: copies.url.path))
    }

    /// Plain text beside image data pastes as the text, unless it's only the image's address (as a browser's Copy Image
    /// brings), or its file's name or path.
    @Test
    func textBesideImageDataPastesAsText() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("markneat.test." + UUID().uuidString))
        defer { pasteboard.releaseGlobally() }
        let png = try Self.png(width: 4, height: 4)
        let editing = Editing("Before after.\n")
        defer { editing.close() }
        editing.list.engine.setImageSource(directory: folder.url, allowsRemote: false)
        editing.list.pasteboard = pasteboard

        pasteboard.clearContents()
        pasteboard.setData(png, forType: .png)
        pasteboard.setString(", caption", forType: .string)
        editing.place(0, 6)
        editing.list.engine.paste(asPlainText: false)
        #expect(editing.markdown == "Before, caption after.\n")
        // A drag of the same takes text too, where it hovers as where it drops.
        #expect(!BlockListView.holdsImages(pasteboard))
        #expect(!FileManager.default.fileExists(atPath: folder.url.appendingPathComponent("assets").path))

        let addresses = [
            " https://example.com/a.png\n", "blob:https://example.com/0c1d", "data:image/png;base64,iVBORw0", "/Users/someone/My Pictures/a.png",
            "IMG_1234.PNG", "Screenshot 2026-11-20 at 10.00.00.png"
        ]
        for address in addresses {
            pasteboard.clearContents()
            pasteboard.setData(png, forType: .png)
            pasteboard.setString(address, forType: .string)
            #expect(BlockListView.images(on: pasteboard) == [.data(png, pathExtension: "png")], "\(address)")
            #expect(BlockListView.holdsImages(pasteboard), "\(address)")
        }
        pasteboard.clearContents()
        pasteboard.setData(png, forType: .png)
        pasteboard.setString("Caption", forType: .string)
        #expect(BlockListView.images(on: pasteboard) == nil)
    }

    /// Files paste as images only when every one is an image: files that aren't all images paste as their names rather
    /// than leaving the others out.
    @Test
    func filesPasteAsImagesOnlyWhenAllAre() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("markneat.test." + UUID().uuidString))
        defer { pasteboard.releaseGlobally() }
        let png = try Self.png(width: 4, height: 4)
        let pictures = try ["a.png", "b.png"].map { name in
            let file = folder.url.appendingPathComponent(name)
            try png.write(to: file)
            return file
        }
        let notes = try folder.write("Notes", to: "notes.pdf")
        pasteboard.clearContents()
        pasteboard.writeObjects([pictures[0] as NSURL, notes as NSURL])
        #expect(BlockListView.images(on: pasteboard) == nil)
        #expect(!BlockListView.holdsImages(pasteboard))
        pasteboard.clearContents()
        pasteboard.writeObjects(pictures.map { $0 as NSURL })
        #expect(BlockListView.holdsImages(pasteboard))
        let names = BlockListView.images(on: pasteboard)?.map { image in
            if case .file(let url) = image {
                return url.lastPathComponent
            }
            return ""
        }
        #expect(names == ["a.png", "b.png"])
    }
}

/// Insert ▸ Image's open panel, answered when the test says.
@MainActor
@Observable
final class ImagePanel {
    private(set) var isOpen = false
    var answered = 0
    @ObservationIgnored private var answering: CheckedContinuation<ChosenImages, Never>?

    func choose() async -> ChosenImages {
        await withCheckedContinuation { continuation in
            answering = continuation
            isOpen = true
        }
    }

    func answer(_ files: [URL], copies: URL? = nil) {
        isOpen = false
        answering?.resume(returning: ChosenImages(files: files, copies: copies))
        answering = nil
    }
}

/// Edits the rendered view has committed, observably.
@MainActor
@Observable
final class EditCount {
    var count = 0
}

extension EditorWindowTests {
    /// Whether `images` went in, as `BlockListEngine.insert(_:held:named:orAt:)` tells once they're copied; `nil` when refused at once.
    static func wentIn(_ images: [ImageImport], in editing: Editing) async -> Bool? {
        await editing.list.engine.insert(images)?.value
    }
}

/// An app holding a file with unsaved edits, which it saves when a coordinated read asks.
private nonisolated final class SavingEditor: NSObject, NSFilePresenter, @unchecked Sendable {
    let presentedItemURL: URL?
    let presentedItemOperationQueue = OperationQueue()
    private let edited: Data

    init(of file: URL, saving edited: Data) {
        presentedItemURL = file
        self.edited = edited
        super.init()
        NSFileCoordinator.addFilePresenter(self)
    }

    func savePresentedItemChanges(completionHandler: @escaping @Sendable ((any Error)?) -> Void) {
        do {
            if let url = presentedItemURL {
                try edited.write(to: url)
            }
            completionHandler(nil)
        } catch {
            completionHandler(error)
        }
    }
}

/// A file held over the window at `draggingLocation`, as Finder drags it.
private final class Drag: NSObject, NSDraggingInfo {
    let draggingPasteboard = NSPasteboard.withUniqueName()
    let draggingLocation: NSPoint
    let draggingSourceOperationMask: NSDragOperation = [.copy, .link, .generic, .move]
    let draggingSequenceNumber = 1
    let draggingDestinationWindow: NSWindow? = nil
    let draggedImageLocation = NSPoint.zero
    let draggedImage: NSImage? = nil
    let draggingSource: Any? = nil
    let springLoadingHighlight = NSSpringLoadingHighlight.none
    var draggingFormation = NSDraggingFormation.default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1

    init(of file: URL, at location: NSPoint) {
        draggingLocation = location
        draggingPasteboard.writeObjects([file as NSURL])
        // `NSURL` writes its address as text too, which Finder doesn't.
        let address = draggingPasteboard.data(forType: .fileURL)
        draggingPasteboard.declareTypes([.fileURL], owner: nil)
        draggingPasteboard.setData(address, forType: .fileURL)
    }

    func slideDraggedImage(to screenPoint: NSPoint) {}

    func enumerateDraggingItems(
        options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass],
        searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
    ) {}

    func resetSpringLoading() {}
}
