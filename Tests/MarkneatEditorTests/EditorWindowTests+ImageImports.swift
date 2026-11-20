import AppKit
import MarkneatKit
import MarkneatTestSupport
import Observation
import Testing

@testable import MarkneatEditor

/// Images brought in by paste, drop, or Insert ▸ Image: what a pasteboard holding images and text pastes as, and the
/// copies taken back when the images don't go in.
extension EditorWindowTests {
    /// Images that don't go in leave nothing behind: a later image in the batch that can't be brought in, or a refused
    /// edit, takes back the copies already made, and an `assets` folder made for them, but not one that was there.
    @Test
    func imagesThatDontGoInLeaveNoCopies() throws {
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
        editing.list.setImageSource(directory: folder.url, allowsRemote: false)
        editing.place(0, 7)

        let gone = elsewhere.url.appendingPathComponent("gone.png")
        #expect(!editing.list.insert([.file(gone)]))
        #expect(!FileManager.default.fileExists(atPath: assets.path))
        #expect(!editing.list.insert([.file(shot), .file(gone)]))
        #expect(!FileManager.default.fileExists(atPath: assets.path))
        editing.controller.commit = { _, _ in nil }
        #expect(!editing.list.insert([.file(shot), .data(png, pathExtension: "png")]))
        #expect(!FileManager.default.fileExists(atPath: assets.path))
        #expect(editing.markdown == "Before after.\n")

        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        try png.write(to: assets.appendingPathComponent("kept.png"))
        #expect(!editing.list.insert([.file(shot)]))
        #expect(try FileManager.default.contentsOfDirectory(atPath: assets.path) == ["kept.png"])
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
        editing.list.setImageSource(directory: folder.url, allowsRemote: false)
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
        editing.list.chooseImagesToInsert()
        try await waitUntil { panel.isOpen }
        editing.list.setDocument(MarkdownParser.parse(SourceBuffer("Before after.\n")))
        panel.answer([shot])
        try await waitUntil { edits.count == 1 }
        #expect(editing.markdown == "Before ![shot](shot.png)after.\n")

        editing.place(0, 7)
        editing.list.chooseImagesToInsert()
        try await waitUntil { panel.isOpen }
        let other = EditorController()
        other.attach(editing.list)
        editing.list.setDocument(MarkdownParser.parse(SourceBuffer("Other file.\n")), keepingPlace: false)
        editing.place(0, 5)
        panel.answer([shot])
        try await waitUntil { panel.answered == 2 }
        #expect(editing.markdown == "Other file.\n")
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
        editing.list.setImageSource(directory: folder.url, allowsRemote: false)
        editing.list.pasteboard = pasteboard

        pasteboard.clearContents()
        pasteboard.setData(png, forType: .png)
        pasteboard.setString(", caption", forType: .string)
        editing.place(0, 6)
        editing.list.paste(asPlainText: false)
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
private final class ImagePanel {
    private(set) var isOpen = false
    var answered = 0
    @ObservationIgnored private var answering: CheckedContinuation<[URL], Never>?

    func choose() async -> [URL] {
        await withCheckedContinuation { continuation in
            answering = continuation
            isOpen = true
        }
    }

    func answer(_ files: [URL]) {
        isOpen = false
        answering?.resume(returning: files)
        answering = nil
    }
}

/// Edits the rendered view has committed, observably.
@MainActor
@Observable
private final class EditCount {
    var count = 0
}
