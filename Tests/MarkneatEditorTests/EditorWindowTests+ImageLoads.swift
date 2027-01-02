import AppKit
@_spi(Benchmarks) import MarkneatEditorCore
import MarkneatKit
import MarkneatTestSupport
import Observation
import PDFKit
import SwiftUI
import Testing

@_spi(Benchmarks) @testable import MarkneatEditor

/// Images following their sources: a file edited, added, or deleted since it loaded, a web image that couldn't be reached
/// or a file that couldn't be read tried again, a print's pages cut around the images it loaded and checking their
/// files, and a web image too large dropped before it has all arrived.
extension EditorWindowTests {
    /// An image's file added after a load found nothing, edited, or deleted shows as it now is once its block is shown
    /// afresh, here by the app coming back to the front.
    @Test
    func imagesFollowTheirFiles() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let file = folder.url.appendingPathComponent("a.png")
        let key = ImageReference.file(file.standardizedFileURL).key
        let store = ImageStore()
        let loads = ImageLoads(store)
        let editing = Editing("Intro.\n")
        defer { editing.close() }
        editing.list.engine.imageStore = store
        editing.list.engine.setImageSource(directory: folder.url, allowsRemote: false)
        editing.list.setDocument(MarkdownParser.parse(SourceBuffer("![a](a.png)\n")))
        try await waitUntil { loads.count > 0 && store.entry(for: key)?.failed == true }
        let placeholder = try #require(editing.list.engine.mounted.values.first?.height)

        func comeBack(until met: @escaping @MainActor () -> Bool) async throws {
            let before = loads.count
            editing.list.applicationDidBecomeActive(Notification(name: NSApplication.didBecomeActiveNotification))
            try await waitUntil { loads.count > before && met() }
        }
        try Self.png(width: 120, height: 80).write(to: file)
        try await comeBack { store.image(for: key)?.size == CGSize(width: 120, height: 80) }
        let grown = try #require(editing.list.engine.mounted.values.first?.height)
        #expect(grown > placeholder)
        try Self.png(width: 60, height: 40).write(to: file)
        try await comeBack { store.image(for: key)?.size == CGSize(width: 60, height: 40) }
        #expect(try #require(editing.list.engine.mounted.values.first?.height) < grown - 20)
        try FileManager.default.removeItem(at: file)
        try await comeBack { store.entry(for: key)?.failed == true }
        #expect(store.image(for: key) == nil)
    }

    /// It shows them from when the deletion is known, here after the file was checked (as the app coming back to
    /// the front does), without rendering its blocks again, and in a view made then (as switching modes makes one).
    @Test
    func aDeletedFilesViewShowsImagesWhoseFilesWent() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let file = folder.url.appendingPathComponent("a.png")
        try Self.png(width: 120, height: 80).write(to: file)
        let key = ImageReference.file(file.standardizedFileURL).key
        let model = DeletedFile(folder: folder.url)
        let loads = ImageLoads(.shared)
        let window = NSWindow(
            contentRect: CGRect(x: -3000, y: -3000, width: 520, height: 400), styleMask: [.titled], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }
        func show() throws -> BlockListView {
            window.contentView = NSHostingView(rootView: DeletedFileView(model: model))
            settle()
            let content = try #require(window.contentView)
            return try #require(Self.listView(in: content))
        }
        func settle() {
            for _ in 0..<2 {
                window.layoutIfNeeded()
                window.contentView?.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
            }
        }
        var list = try show()
        try await waitUntil { loads.count > 0 && ImageStore.shared.image(for: key) != nil }
        let cell = try #require(Self.imageCell(in: list))
        #expect(cell.shownImage != nil)

        try FileManager.default.removeItem(at: file)
        let before = loads.count
        list.applicationDidBecomeActive(Notification(name: NSApplication.didBecomeActiveNotification))
        try await waitUntil { loads.count > before && ImageStore.shared.entry(for: key)?.failed == true }
        #expect(cell.shownImage == nil)

        // Drawn last as a placeholder, which only the switch's redraw replaces short of a scroll.
        let layouts = list.statistics.layouts
        list.engine.showsGoneImages = true
        #expect(list.statistics.layouts > layouts)
        model.isDeleted = true
        settle()
        #expect(Self.imageCell(in: list) === cell)
        #expect(cell.shownImage != nil)
        list = try show()
        #expect(Self.imageCell(in: list)?.shownImage != nil)
        model.isDeleted = false
        settle()
        #expect(Self.imageCell(in: list)?.shownImage == nil)
    }

    /// A web image whose server couldn't be reached (offline) is tried again when its block is shown afresh, once the
    /// store's retry delay has passed; drawing alone never tries it again, and nothing tries again one the server
    /// answered with something that isn't an image.
    @Test
    func aWebImageThatCouldntBeReachedIsTriedAgain() async throws {
        let host = TestImageHost(serving: try Self.png(width: 40, height: 30))
        defer { host.remove() }
        host.isOffline = true
        let reference = ImageReference.remote(host.url("a.png"))
        let clock = ManualClock()
        let store = ImageStore(clock: clock)
        let loads = ImageLoads(store)
        store.load(reference, afresh: true)
        try await waitUntil { loads.count == 1 }
        #expect(store.entry(for: reference.key)?.failed == true)
        host.isOffline = false
        clock.advance(by: ImageStore.retryDelay - .seconds(1))
        store.load(reference, afresh: true)
        #expect(store.entry(for: reference.key)?.isLoading == false)
        clock.advance(by: .seconds(1))
        store.load(reference)
        #expect(store.entry(for: reference.key)?.isLoading == false)
        store.load(reference, afresh: true)
        try await waitUntil { loads.count == 2 }
        #expect(store.entry(for: reference.key)?.size == CGSize(width: 40, height: 30))
        #expect(host.requests == 2)

        let missing = ImageReference.remote(host.url("missing.png"))
        host.status = 404
        store.load(missing, afresh: true)
        try await waitUntil { loads.count == 3 }
        let broken = ImageReference.remote(host.url("broken.png"))
        host.status = 200
        host.serving = Data("not an image".utf8)
        store.load(broken, afresh: true)
        try await waitUntil { loads.count == 4 }
        clock.advance(by: ImageStore.retryDelay)
        store.load(missing, afresh: true)
        store.load(broken, afresh: true)
        #expect(store.entry(for: missing.key)?.isLoading == false)
        #expect(store.entry(for: broken.key)?.isLoading == false)
        #expect(host.requests == 4)
    }

    /// Images whose loads finish together lay out each block showing them once, not once an image: a paragraph of
    /// hundreds of web images otherwise laid itself out again as each arrived.
    @Test
    func imagesLoadedTogetherLayOutTheirBlockOnce() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let names = (0..<200).map { "i\($0).png" }
        // The first in a paragraph of its own, so one left out of the layout leaves a block at its placeholder's height.
        let editing = Editing("![i](\(names[0]))\n\n" + names.dropFirst().map { "![i](\($0))" }.joined(separator: " ") + "\n")
        defer { editing.close() }
        let store = ImageStore()
        let loads = ImageLoads(store)
        editing.list.engine.imageStore = store
        // None is there yet: each loads, fails, and shows as a placeholder.
        editing.list.engine.setImageSource(directory: folder.url, allowsRemote: false)
        try await waitUntil { loads.count == names.count }
        editing.list.engine.layOutLoadedImages()
        func height(ofLeaf leaf: Int) throws -> CGFloat {
            try #require(editing.list.engine.mounted.values.first { $0.leaf == leaf }).height
        }
        let placeholders = (try height(ofLeaf: 0), try height(ofLeaf: 1))
        let layouts = editing.list.statistics.layouts
        let decoded = try #require(ImageDecoder.decode(try Self.png(width: 50, height: 70)))
        for name in names {
            store.finish(ImageReference.file(folder.url.appendingPathComponent(name).standardizedFileURL).key, decoded)
        }
        // The first load's post queued the layout, which runs after the last load's post and before this wait returns.
        try await waitUntil { loads.count == 2 * names.count }
        #expect(editing.list.statistics.layouts - layouts == 2)
        #expect(try height(ofLeaf: 0) > placeholders.0 + 30)
        #expect(try height(ofLeaf: 1) > placeholders.1 + 70)
    }

    /// A print tries an image that failed again before cutting its pages around it, and keeps the sizes it cut them around:
    /// an image whose file appears once the pages are cut, loaded afresh by the print's blocks or another window's, doesn't
    /// grow on them, pushing the document's end off the last.
    @Test
    func aPrintCutsItsPagesAroundTheImagesItLoaded() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let file = folder.url.appendingPathComponent("late.png")
        let key = ImageReference.file(file.standardizedFileURL).key
        let filler = (1...90).map { "Paragraph \($0) has words enough in it to wrap onto a second line at a page's width, and more." }
        // Once on the first page, whose blocks the print's list shows as it takes the document, and once far down.
        let markdown = "![late](late.png)\n\n" + filler.joined(separator: "\n\n") + "\n\n![late](late.png)\n\nZebra closing words.\n"
        func printView() -> DocumentPrintView {
            DocumentPrintView(
                document: MarkdownParser.parse(SourceBuffer(markdown)),
                title: "Late.md",
                theme: EditorTheme(accent: Self.accent),
                imageDirectory: folder.url,
                allowsRemoteImages: false,
                printInfo: Self.paper()
            )
        }
        let early = printView()
        let store = early.list.engine.imageStore
        try await early.prepare()
        #expect(store.entry(for: key)?.failed == true)
        let document = try #require(early.list.engine.document)
        let bottom = try #require(BlockListEngine.printItemsNow(of: early.list.engine.index, in: document, keepingWithNext: nil).last?.bottom)
        try Self.png(width: 400, height: 300).write(to: file)
        // The panel's preview draws the pages; the print's own blocks load nothing afresh.
        for page in 1...early.pages.count {
            _ = early.rectForPage(page)
        }
        #expect(store.entry(for: key).map { !$0.isChecking && !$0.isLoading } == true)

        // Another print tries it again, and the file's window, under the panel, shows it afresh.
        let late = printView()
        try await late.prepare()
        #expect(late.list.engine.imageStore.image(for: key)?.size == CGSize(width: 400, height: 300))
        let loads = ImageLoads(store)
        let editing = Editing("Intro.\n")
        defer { editing.close() }
        editing.list.engine.imageStore = store
        editing.list.engine.setImageSource(directory: folder.url, allowsRemote: false)
        editing.list.setDocument(MarkdownParser.parse(SourceBuffer("![late](late.png)\n")))
        // Its block checks the file as it's shown: a check still under way would read the new one half-written, or miss it.
        try await poll { store.entry(for: key).map { !$0.isChecking && !$0.isLoading } == true }
        try Self.png(width: 600, height: 450).write(to: file)
        editing.list.applicationDidBecomeActive(Notification(name: NSApplication.didBecomeActiveNotification))
        try await waitUntil { loads.count > 0 && store.image(for: key)?.size == CGSize(width: 600, height: 450) }

        for page in 1...early.pages.count {
            _ = early.rectForPage(page)
        }
        let pdf = try Self.printedPDF(early.operation(savingPDFTo: folder.url.appendingPathComponent("Early.pdf")))
        let text = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined(separator: "\n")
        #expect(text.contains("Zebra closing words"))
        #expect(BlockListEngine.printItemsNow(of: early.list.engine.index, in: document, keepingWithNext: nil).last?.bottom == bottom)
    }

    /// A file there that couldn't be read (here for want of permission, as for an iCloud download not finished or an I/O
    /// error) is tried again, unchanged, when its block is shown afresh once the store's retry delay has passed; one read
    /// that isn't an image isn't.
    @Test
    func aFileThatCouldntBeReadIsTriedAgain() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let file = folder.url.appendingPathComponent("a.png")
        try Self.png(width: 40, height: 30).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        let broken = folder.url.appendingPathComponent("b.png")
        try Data("not an image".utf8).write(to: broken)
        let (reference, other) = (ImageReference.file(file.standardizedFileURL), ImageReference.file(broken.standardizedFileURL))
        let clock = ManualClock()
        let store = ImageStore(clock: clock)
        let loads = ImageLoads(store)
        store.load(reference, afresh: true)
        store.load(other, afresh: true)
        try await waitUntil { loads.count == 2 }
        #expect(store.entry(for: reference.key)?.failed == true)
        #expect(store.entry(for: other.key)?.failed == true)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        clock.advance(by: ImageStore.retryDelay - .seconds(1))
        store.load(reference, afresh: true)
        #expect(store.entry(for: reference.key)?.isLoading == false)
        clock.advance(by: .seconds(1))
        // Shown afresh while the check before may still be under way.
        store.load(reference, afresh: true)
        store.load(other, afresh: true)
        #expect(store.entry(for: other.key)?.isLoading == false)
        try await waitUntil { loads.count == 3 }
        #expect(store.entry(for: reference.key)?.size == CGSize(width: 40, height: 30))
    }

    /// A print checks a file's image against the file though no block showing it was shown afresh (one off screen): an
    /// image edited since it loaded prints as it now is, and one deleted, as missing.
    @Test
    func aPrintChecksTheFilesOfImagesLoadedBefore() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let file = folder.url.appendingPathComponent("a.png")
        let reference = ImageReference.file(file.standardizedFileURL)
        try Self.png(width: 120, height: 80).write(to: file)
        let store = ImageStore()
        let loads = ImageLoads(store)
        store.load(reference)
        try await waitUntil { loads.count == 1 }
        #expect(await store.loadNow(reference)?.size == CGSize(width: 120, height: 80))
        try Self.png(width: 60, height: 40).write(to: file)
        #expect(await store.loadNow(reference)?.size == CGSize(width: 60, height: 40))
        try FileManager.default.removeItem(at: file)
        #expect(await store.loadNow(reference) == nil)
    }

    /// A file a load finds carrying strokes is a sketch; the same file saved without them, by an editor that dropped
    /// them, or deleted, is no longer one.
    @Test
    func aLoadTellsASketchFromAPlainImage() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let file = folder.url.appendingPathComponent("sketch.png")
        let reference = ImageReference.file(file.standardizedFileURL)
        let plain = try Self.png(width: 40, height: 20)
        let payload = SketchChunk.Payload(canvasSize: CGSize(width: 20, height: 10), drawing: Data([1, 2, 3]))
        try #require(SketchChunk.embedding(payload, in: plain)).write(to: file)
        let store = ImageStore()
        let loads = ImageLoads(store)
        store.load(reference)
        try await waitUntil { loads.count == 1 }
        #expect(store.entry(for: reference.key)?.isSketch == true)
        // A reload that couldn't read the file keeps the sketch it shows.
        store.finish(reference.key, nil, stamp: store.entry(for: reference.key)?.stamp, retriable: true)
        #expect(store.entry(for: reference.key)?.isSketch == true)
        try plain.write(to: file)
        #expect(await store.loadNow(reference) != nil)
        #expect(store.entry(for: reference.key)?.isSketch == false)
        let sketch = try #require(SketchChunk.embedding(payload, in: plain))
        try sketch.write(to: file)
        #expect(await store.loadNow(reference) != nil)
        #expect(store.entry(for: reference.key)?.isSketch == true)
        try FileManager.default.removeItem(at: file)
        #expect(await store.loadNow(reference) == nil)
        #expect(store.entry(for: reference.key)?.isSketch == false)
    }

    /// A web image larger than the limit is dropped as soon as its declared length, or what has arrived, passes it,
    /// rather than once the whole body is in memory: these bodies never end.
    @Test
    func aWebImageOverTheLimitIsDroppedBeforeItEnds() async throws {
        let streamed = TestImageHost(serving: Data(repeating: 7, count: 4_096), holdsEnd: true)
        defer { streamed.remove() }
        // Under the limit so far, but enough for the loading system to tell its type by, which it waits for.
        let declared = TestImageHost(serving: Data(repeating: 7, count: 600), holdsEnd: true, headers: ["Content-Length": "1000000"])
        defer { declared.remove() }
        let small = TestImageHost(serving: Data(repeating: 7, count: 512))
        defer { small.remove() }
        let results = RemoteReads()
        for url in [streamed.url("a.png"), declared.url("b.png"), small.url("c.png")] {
            Task { results.add(url.lastPathComponent, await ImageReads.remoteData(url, limit: 1_024)) }
        }
        try await waitUntil { results.data.count == 3 }
        #expect(results.data["a.png"] == .refused)
        #expect(results.data["b.png"] == .refused)
        #expect(results.data["c.png"] == .body(Data(repeating: 7, count: 512)))
    }
}

/// The loads a store has finished, observably, for `waitUntil`.
@MainActor
@Observable
final class ImageLoads {
    private(set) var count = 0
    @ObservationIgnored private var observer: (any NSObjectProtocol)?

    init(_ store: ImageStore) {
        observer = NotificationCenter.default.addObserver(forName: ImageStore.didLoad, object: store, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.count += 1
            }
        }
    }

    isolated deinit {
        observer.map(NotificationCenter.default.removeObserver)
    }
}

/// Web reads' results by name, observably.
@MainActor
@Observable
private final class RemoteReads {
    private(set) var data: [String: ImageReads.RemoteRead] = [:]

    func add(_ name: String, _ result: ImageReads.RemoteRead) {
        data[name] = result
    }
}

extension EditorWindowTests {
    fileprivate static func imageCell(in list: BlockListView) -> ImageCell? {
        for block in list.engine.mounted.values {
            guard let storage = block.view.blockStorage else {
                continue
            }
            var found: ImageCell?
            storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, _, stop in
                found = AttachmentCell.of(value as? NSTextAttachment) as? ImageCell
                stop.pointee = ObjCBool(found != nil)
            }
            if let found {
                return found
            }
        }
        return nil
    }
}

@MainActor
@Observable
private final class DeletedFile {
    let folder: URL
    var isDeleted = false
    let controller = EditorController()

    init(folder: URL) {
        self.folder = folder
    }
}

private struct DeletedFileView: View {
    let model: DeletedFile

    var body: some View {
        MarkdownEditorView(RenderedEditorInputs(
            document: MarkdownParser.parse(SourceBuffer("![a](a.png)\n")),
            generation: 1,
            theme: EditorTheme(textSize: 14, accent: EditorWindowTests.accent),
            allowsWritingTools: true,
            imageDirectory: model.folder,
            showsGoneImages: model.isDeleted,
            controller: model.controller
        ))
    }
}
