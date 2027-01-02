import AppKit
import MarkneatKit
import MarkneatTestSupport
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// Images: decoding one, its block taking its size once it loads, the handle over it, resizing it to a tag and back in
/// one undo step, a pasted image saved beside the file, and web images held back until the document is allowed them.
extension EditorWindowTests {
    /// `editing` over a fresh store, its file's folder `folder`, with `name` (`a.png`, 120 by 80, unless given) arriving
    /// there once it shows, and loaded as the list would.
    @discardableResult
    static func loadImage(
        in editing: Editing,
        folder: URL,
        named name: String = "a.png",
        width: Int = 120,
        height: Int = 80,
        data given: Data? = nil
    ) throws -> ImageStore {
        let store = ImageStore()
        editing.list.engine.imageStore = store
        editing.list.engine.setImageSource(directory: folder, allowsRemote: false)
        let data = try given ?? png(width: width, height: height)
        // The blocks are loading it already: a load that read it half-written would record it as broken, over `finish`.
        try data.write(to: folder.appendingPathComponent(name), options: .atomic)
        let key = ImageReference.file(folder.appendingPathComponent(name).standardizedFileURL).key
        store.finish(key, ImageDecoder.decode(data), sketch: SketchChunk.contains(data))
        editing.list.imageDidLoad(Notification(name: ImageStore.didLoad, userInfo: [ImageStore.keyInfo: key]))
        editing.list.engine.layOutLoadedImages()
        return store
    }

    @Test
    func imagesDecodeAtTheirPixelSize() throws {
        #expect(ImageDecoder.decode(try Self.png(width: 120, height: 80))?.size == CGSize(width: 120, height: 80))
        let svg = Data(#"<svg xmlns="http://www.w3.org/2000/svg" width="30" height="20"><rect width="30" height="20"/></svg>"#.utf8)
        #expect(ImageDecoder.decode(svg)?.size == CGSize(width: 30, height: 20))
        #expect(ImageDecoder.decode(Data("not an image".utf8)) == nil)
    }

    /// An image in a table cell sizes its column once it loads, in every row of the table, rather than the placeholder
    /// that showed before.
    @Test
    func anImageInATableCellSizesItsColumn() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let editing = Editing("| Picture | Name |\n| --- | --- |\n| ![a](a.png) | Red |\n")
        defer { editing.close() }
        try Self.loadImage(in: editing, folder: folder.url)
        let header = try #require(editing.list.engine.mounted.values.first { $0.leaf == 0 }?.view.textBlock.tableLook)
        let row = try #require(editing.list.engine.mounted.values.first { $0.leaf == 2 })
        #expect((row.view.textBlock.tableLook?.layout.columns.first ?? 0) >= 120)
        #expect(header.layout == row.view.textBlock.tableLook?.layout)
        #expect(row.height > 80)
    }

    /// So too in a row far down a long table, past the rows its columns are sized from first, whose text's length
    /// wouldn't have it among the rows with the most.
    @Test
    func anImageFarDownALongTableSizesItsColumn() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let rows = (0..<300).map { "| \($0 == 120 ? "![a](a.png)" : "r\($0)") | words in a cell |\n" }.joined()
        let editing = Editing("| Picture | Name |\n| --- | --- |\n" + rows)
        defer { editing.close() }
        editing.list.engine.scroll(toLeaf: 122)
        #expect(editing.list.engine.mounted.values.contains { $0.leaf == 122 })
        try Self.loadImage(in: editing, folder: folder.url)
        let layout = try #require(editing.list.engine.tableLayout(ofLeaf: 0, width: editing.list.engine.columnGeometry().width))
        #expect(layout.columns[0] >= 120)
    }

    /// Shown before it can be read, an image is a placeholder a line high; loaded, its block lays out again at its
    /// size, with no new render, and the pointer over it shows the handle.
    @Test
    func aLoadedImageGivesItsBlockItsSize() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let editing = Editing("![a](a.png)\n\nAfter.\n")
        defer { editing.close() }
        let before = try #require(editing.list.engine.mounted.values.first { $0.leaf == 0 }).height
        try Self.loadImage(in: editing, folder: folder.url)
        let block = try #require(editing.list.engine.mounted.values.first { $0.leaf == 0 })
        #expect(before < 40)
        #expect(abs(block.height - 80) < 1)
        let frame = try #require(block.view.textBlock.imageFrame(atCharacter: 0))
        #expect(frame.size == CGSize(width: 120, height: 80))
        editing.list.engine.updateImageTarget(at: block.view.textBlock.convert(NSPoint(x: frame.midX, y: frame.midY), to: editing.list.canvas))
        #expect(editing.list.imageOverlay?.target?.source == "a.png")
        editing.list.engine.updateImageTarget(at: nil)
        #expect(editing.list.imageOverlay?.target == nil)
    }

    /// A file already beside the document is measured at its size from its header, before it's loaded, so nothing on
    /// screen moves when it arrives.
    @Test
    func aLocalImageTakesItsSizeBeforeItLoads() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        try Self.png(width: 90, height: 60).write(to: folder.url.appendingPathComponent("b.png"))
        let editing = Editing("![b](b.png)\n")
        defer { editing.close() }
        let store = ImageStore()
        editing.list.engine.imageStore = store
        editing.list.engine.setImageSource(directory: folder.url, allowsRemote: false)
        #expect(abs(try #require(editing.list.engine.mounted.values.first { $0.leaf == 0 }).height - 60) < 1)
        #expect(store.image(for: ImageReference.file(folder.url.appendingPathComponent("b.png").standardizedFileURL).key) == nil)
    }

    /// A resize writes the image as a tag; alone in its paragraph, as the HTML block a saved line of it reads back as.
    /// Undo puts the Markdown back. With no caret, an image in rendered HTML once it's resized selects its block, as redo
    /// leaves it, and undo where it was HTML before too, rather than show its source with a caret at its start.
    @Test
    func resizingAnImageWritesATagAndUndoesInOneStep() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let editing = Editing("![a](a.png)\n\nSee ![a](a.png) here.\n")
        defer { editing.close() }
        try Self.loadImage(in: editing, folder: folder.url)
        func target(leaf: Int, offset: Int) -> ImageResizeTarget {
            ImageResizeTarget(rect: .zero, leaf: leaf, block: editing.document.leaves[leaf].id, offset: offset, htmlImage: nil,
                              source: "a.png", maxWidth: 400)
        }
        editing.window.makeFirstResponder(editing.list.canvas)
        #expect(editing.caret == nil && editing.list.engine.blockSelection == nil)
        editing.list.engine.resizeImage(target(leaf: 0, offset: 0), width: 60, height: 40)
        #expect(editing.list.engine.blockSelection == BlockSelection(anchor: 0, focus: 0))
        let undoManager = editing.controller.undoManager
        undoManager.undo()
        undoManager.redo()
        #expect(editing.list.engine.blockSelection == BlockSelection(anchor: 0, focus: 0))
        #expect(editing.list.engine.revealedBlock == nil)
        editing.list.engine.blockSelection = nil
        editing.list.engine.resizeImage(target(leaf: 1, offset: 4), width: 30, height: 20)
        #expect(editing.document.leaves[0].kind == .htmlBlock)
        #expect(editing.markdown == """
            <img src="a.png" alt="a" width="60" height="40">

            See <img src="a.png" alt="a" width="30" height="20"> here.

            """)
        let html = ImageResizeTarget(rect: .zero, leaf: 0, block: editing.document.leaves[0].id, offset: 0, htmlImage: 0,
                                     source: "a.png", maxWidth: 400)
        #expect(editing.caret == nil && editing.list.engine.blockSelection == nil)
        editing.list.engine.resizeImage(html, width: 90, height: 60)
        #expect(editing.markdown.hasPrefix("<img src=\"a.png\" alt=\"a\" width=\"90\" height=\"60\">\n"))
        for step in [{ undoManager.undo() }, { undoManager.redo() }, { undoManager.undo() }] {
            #expect(editing.list.engine.blockSelection == BlockSelection(anchor: 0, focus: 0))
            step()
            #expect(editing.list.engine.blockSelection == BlockSelection(anchor: 0, focus: 0))
            #expect(editing.list.engine.revealedBlock == nil)
        }
        for _ in 0..<2 {
            undoManager.undo()
        }
        #expect(editing.markdown == "![a](a.png)\n\nSee ![a](a.png) here.\n")
    }

    /// Resizing an image while the caret is in another block leaves the caret there with nothing selected, as undoing it
    /// does.
    @Test
    func resizingAnImageElsewhereLeavesTheCaret() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let editing = Editing("<img src=\"a.png\" width=\"40\" height=\"30\">\n\nWords here.\n")
        defer { editing.close() }
        try Self.loadImage(in: editing, folder: folder.url)
        editing.place(1, 3)
        let html = ImageResizeTarget(rect: .zero, leaf: 0, block: editing.document.leaves[0].id, offset: 0, htmlImage: 0,
                                     source: "a.png", maxWidth: 400)
        editing.list.engine.resizeImage(html, width: 60, height: 45)
        #expect(editing.markdown.contains(#"width="60" height="45""#))
        #expect(editing.caret == DocumentPosition(index: 1, offset: 3))
        #expect(editing.list.engine.blockSelection == nil)
        editing.controller.undoManager.undo()
        #expect(editing.markdown.contains(#"width="40" height="30""#))
        #expect(editing.caret == DocumentPosition(index: 1, offset: 3))
        #expect(editing.list.engine.blockSelection == nil)
    }

    /// Resizing the image in the caret's block keeps the keyboard there without scrolling: the caret goes back where it
    /// was, above a tall image whose handle the pointer is on too, and an image alone, now an HTML block, is selected,
    /// and stays so as it's sized again, and as that's undone, rendered still, not shown as its source.
    @Test
    func resizingAnImageKeepsTheKeyboardWhereItWas() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let editing = Editing("Caption\\\n![t](t.png)\n\n![a](a.png)\n\n" + String(repeating: "After.\n\n", count: 30))
        defer { editing.close() }
        try Self.loadImage(in: editing, folder: folder.url, named: "t.png", width: 200, height: 1200)
        let list = editing.list
        editing.place(0, 0)
        let top = try #require(list.engine.mounted.values.first { $0.leaf == 0 }).view.textBlock.frameInList.minY
        list.contentView.scroll(to: NSPoint(x: 0, y: top + 900))
        list.reflectScrolledClipView(list.contentView)
        list.tile()
        let scrolled = list.contentView.bounds.minY
        let tall = ImageResizeTarget(rect: .zero, leaf: 0, block: editing.document.leaves[0].id, offset: 8, htmlImage: nil,
                                     source: "t.png", maxWidth: 400)
        list.engine.resizeImage(tall, width: 190, height: 1140)
        #expect(editing.markdown.hasPrefix("Caption\\\n<img src=\"t.png\" alt=\"t\" width=\"190\" height=\"1140\">\n"))
        #expect(editing.caret == DocumentPosition(index: 0, offset: 0))
        #expect(abs(list.contentView.bounds.minY - scrolled) < 1)

        try Self.loadImage(in: editing, folder: folder.url)
        editing.place(1, 1)
        let alone = ImageResizeTarget(rect: .zero, leaf: 1, block: editing.document.leaves[1].id, offset: 0, htmlImage: nil,
                                      source: "a.png", maxWidth: 400)
        list.engine.resizeImage(alone, width: 60, height: 40)
        #expect(editing.document.leaves[1].kind == .htmlBlock)
        #expect(list.engine.blockSelection == BlockSelection(anchor: 1, focus: 1))
        #expect(editing.window.firstResponder === list.canvas)
        // Sized again at once, it stays selected.
        let tag = ImageResizeTarget(rect: .zero, leaf: 1, block: editing.document.leaves[1].id, offset: 0, htmlImage: 0,
                                    source: "a.png", maxWidth: 400)
        list.engine.resizeImage(tag, width: 30, height: 20)
        #expect(editing.markdown.contains(#"<img src="a.png" alt="a" width="30" height="20">"#))
        #expect(list.engine.blockSelection == BlockSelection(anchor: 1, focus: 1))
        editing.controller.undoManager.undo()
        #expect(editing.markdown.contains(#"<img src="a.png" alt="a" width="60" height="40">"#))
        #expect(list.engine.blockSelection == BlockSelection(anchor: 1, focus: 1))
        #expect(list.engine.revealedBlock == nil)
    }

    /// After a resize in the caret's block, ↓ goes on from where the caret now is, not the column the ↓ presses before
    /// kept, which the image's new width moved the caret away from.
    @Test
    func aResizeEndsARunOfVerticalMoves() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let editing = Editing(
            "A first line of text, long enough.\n\n![a](a.png) and words after the image here.\n\nThird line of text to land in, long enough too.\n"
        )
        defer { editing.close() }
        try Self.loadImage(in: editing, folder: folder.url)
        editing.place(0, 20)
        editing.press(#selector(NSResponder.moveDown(_:)))
        let landed = try #require(editing.caret)
        let target = ImageResizeTarget(rect: .zero, leaf: 1, block: editing.document.leaves[1].id, offset: 0, htmlImage: nil,
                                       source: "a.png", maxWidth: 400)
        editing.list.engine.resizeImage(target, width: 30, height: 20)
        #expect(editing.caret == landed)
        editing.press(#selector(NSResponder.moveDown(_:)))
        let after = editing.caret
        editing.place(landed.index, landed.offset)
        editing.press(#selector(NSResponder.moveDown(_:)))
        #expect(after == editing.caret)
    }

    /// Pasted image data (a screenshot) is saved in the file's `assets` folder and goes in at the caret.
    @Test
    func aPastedImageIsSavedBesideTheFile() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let editing = Editing("Before after.\n")
        defer { editing.close() }
        editing.list.engine.setImageSource(directory: folder.url, allowsRemote: false)
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("markneat.test." + UUID().uuidString))
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.setData(try Self.png(width: 4, height: 4), forType: .png)
        editing.list.pasteboard = pasteboard
        editing.place(0, 7)
        editing.list.engine.paste(asPlainText: false)
        let wentIn = await editing.controller.imageImport?.value
        #expect(wentIn == true)
        #expect(FileManager.default.fileExists(atPath: folder.url.appendingPathComponent("assets/image.png").path))
        #expect(editing.markdown == "Before ![](assets/image.png)after.\n")
    }

    /// A web image stays a placeholder, unloaded, and tells the controller, until the document is allowed them.
    @Test
    func webImagesWaitForPermission() throws {
        var blocked = 0
        let editing = Editing("Intro.\n")
        defer { editing.close() }
        let store = ImageStore()
        editing.list.engine.imageStore = store
        editing.controller.onBlockedRemoteImages = { blocked += 1 }
        editing.list.setDocument(MarkdownParser.parse(SourceBuffer("![r](https://example.invalid/r.png)\n")))
        #expect(blocked > 0)
        #expect(store.entry(for: "https://example.invalid/r.png") == nil)
    }

    /// A vector image claiming an absurd size is refused rather than overflowing what's derived from it, and a large
    /// one stays in the cache, which would let go of anything costing more than its limit as soon as it's put there.
    @Test
    func vectorImagesOfAnySizeAreSafe() {
        let absurd = Data(#"<svg xmlns="http://www.w3.org/2000/svg" width="1000000000" height="1000000000"/>"#.utf8)
        #expect(ImageDecoder.decode(absurd) == nil)
        let large = Data(#"<svg xmlns="http://www.w3.org/2000/svg" width="6000" height="4000"><rect width="6000" height="4000"/></svg>"#.utf8)
        let store = ImageStore()
        store.finish("large", ImageDecoder.decode(large))
        #expect(store.image(for: "large") != nil)
    }

    /// Code would take an image's Markdown as code: images go only into text.
    @Test
    func imagesStayOutOfCode() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let editing = Editing("```\ncode\n```\n")
        defer { editing.close() }
        editing.list.engine.setImageSource(directory: folder.url, allowsRemote: false)
        editing.place(0, 2)
        #expect(editing.list.engine.insert([.data(try Self.png(width: 4, height: 4), pathExtension: "png")]) == nil)
        #expect(editing.markdown == "```\ncode\n```\n")
    }

    /// A source naming a device, a pipe, or a folder is never read: on the main actor, one could block forever.
    @Test
    func onlyOrdinaryFilesAreRead() {
        #expect(ImageDecoder.probeSize(.file(URL(fileURLWithPath: "/dev/zero"))) == nil)
        #expect(ImageDecoder.probeSize(.file(URL(fileURLWithPath: "/tmp", isDirectory: true))) == nil)
    }

    /// An image reached through a symlink is read from the file it points at.
    @Test
    func symlinkedImagesLoad() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let file = folder.url.appendingPathComponent("real.png")
        try Self.png(width: 30, height: 20).write(to: file)
        let link = folder.url.appendingPathComponent("link.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        #expect(ImageDecoder.probeSize(.file(link)) == CGSize(width: 30, height: 20))
    }
}
