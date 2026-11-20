import AppKit
import MarkneatKit
import MarkneatTestSupport
import Observation
import PDFKit
import Testing

@testable import MarkneatEditor

/// Images following their sources: a file edited, added, or deleted since it loaded, a web image that couldn't be reached
/// tried again, a print's pages cut around the images it loaded, and a web image too large dropped before it has all
/// arrived.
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
        editing.list.imageStore = store
        editing.list.setImageSource(directory: folder.url, allowsRemote: false)
        editing.list.setDocument(MarkdownParser.parse(SourceBuffer("![a](a.png)\n")))
        try await waitUntil { loads.count > 0 && store.entry(for: key)?.failed == true }
        let placeholder = try #require(editing.list.mounted.values.first?.height)

        func comeBack(until met: @escaping @MainActor () -> Bool) async throws {
            let before = loads.count
            editing.list.applicationDidBecomeActive(Notification(name: NSApplication.didBecomeActiveNotification))
            try await waitUntil { loads.count > before && met() }
        }
        try Self.png(width: 120, height: 80).write(to: file)
        try await comeBack { store.image(for: key)?.size == CGSize(width: 120, height: 80) }
        #expect(try #require(editing.list.mounted.values.first?.height) > placeholder)
        try Self.png(width: 60, height: 40).write(to: file)
        try await comeBack { store.image(for: key)?.size == CGSize(width: 60, height: 40) }
        try FileManager.default.removeItem(at: file)
        try await comeBack { store.entry(for: key)?.failed == true }
        #expect(store.image(for: key) == nil)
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
        clock.advance(by: ImageStore.remoteRetryDelay - .seconds(1))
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
        clock.advance(by: ImageStore.remoteRetryDelay)
        store.load(missing, afresh: true)
        store.load(broken, afresh: true)
        #expect(store.entry(for: missing.key)?.isLoading == false)
        #expect(store.entry(for: broken.key)?.isLoading == false)
        #expect(host.requests == 4)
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
        let store = early.list.imageStore
        try await early.prepare()
        #expect(store.entry(for: key)?.failed == true)
        let document = try #require(early.list.document)
        let bottom = try #require(BlockListView.printItemsNow(of: early.list.index, in: document).last?.bottom)
        try Self.png(width: 400, height: 300).write(to: file)
        // The panel's preview draws the pages; the print's own blocks load nothing afresh.
        for page in 1...early.pages.count {
            _ = early.rectForPage(page)
        }
        #expect(store.entry(for: key).map { !$0.isChecking && !$0.isLoading } == true)

        // Another print tries it again, and the file's window, under the panel, shows it afresh.
        let late = printView()
        try await late.prepare()
        #expect(late.list.imageStore.image(for: key)?.size == CGSize(width: 400, height: 300))
        let loads = ImageLoads(store)
        let editing = Editing("Intro.\n")
        defer { editing.close() }
        editing.list.imageStore = store
        editing.list.setImageSource(directory: folder.url, allowsRemote: false)
        editing.list.setDocument(MarkdownParser.parse(SourceBuffer("![late](late.png)\n")))
        try Self.png(width: 600, height: 450).write(to: file)
        editing.list.applicationDidBecomeActive(Notification(name: NSApplication.didBecomeActiveNotification))
        try await waitUntil { loads.count > 0 && store.image(for: key)?.size == CGSize(width: 600, height: 450) }

        for page in 1...early.pages.count {
            _ = early.rectForPage(page)
        }
        let pdf = try Self.printedPDF(early.operation(savingPDFTo: folder.url.appendingPathComponent("Early.pdf")))
        let text = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined(separator: "\n")
        #expect(text.contains("Zebra closing words"))
        #expect(BlockListView.printItemsNow(of: early.list.index, in: document).last?.bottom == bottom)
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
            Task { results.add(url.lastPathComponent, await ImageDecoder.remoteData(url, limit: 1_024)) }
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
private final class ImageLoads {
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
    private(set) var data: [String: ImageDecoder.RemoteRead] = [:]

    func add(_ name: String, _ result: ImageDecoder.RemoteRead) {
        data[name] = result
    }
}
