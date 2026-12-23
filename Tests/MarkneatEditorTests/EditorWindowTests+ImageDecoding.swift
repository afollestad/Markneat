import AppKit
import MarkneatKit
import MarkneatTestSupport
import Observation
import Synchronization
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// Decoding images as cheaply as showing them allows: at the size they show at, read off Swift's shared threads, a vector
/// image's size read on the main actor only when it's small, and an inline image kept under a short key.
extension EditorWindowTests {
    /// A bitmap decodes at the size its block shows it, not at the widest any window could, and again, larger, once it
    /// shows larger; a print decodes it as large as an image ever is, which leaves later loads as they were.
    @Test
    func imagesDecodeAtTheSizeTheyShow() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let file = folder.url.appendingPathComponent("a.png")
        try Self.png(width: 4_000, height: 2_000).write(to: file)
        let key = ImageReference.file(file.standardizedFileURL).key
        let editing = Editing(#"<img src="a.png" width="100">"# + "\n")
        defer { editing.close() }
        let store = ImageStore()
        let loads = ImageLoads(store)
        editing.list.engine.imageStore = store
        editing.list.engine.setImageSource(directory: folder.url, allowsRemote: false)
        try await waitUntil { loads.count == 1 }
        #expect(try pixelsWide(store.image(for: key)) == 256)
        // Shown wider: decoded again, at a step past the width asked.
        store.load(.file(file.standardizedFileURL), side: 1_100)
        try await waitUntil { loads.count == 2 }
        #expect(try pixelsWide(store.image(for: key)) == 1_280)
        // Shown smaller: what's cached does.
        store.load(.file(file.standardizedFileURL), side: 600)
        #expect(store.entry(for: key)?.isLoading == false)
        // A print waits out a window's smaller decode under way, then decodes it whole.
        store.load(.file(file.standardizedFileURL), side: 1_500)
        #expect(store.entry(for: key)?.isLoading == true)
        let printed = Tally()
        let print = Task {
            let image = await store.loadNow(.file(file.standardizedFileURL))
            printed.count = (try? pixelsWide(image?.image)) ?? -1
        }
        // Cancelled, a print asking again and again stops.
        defer { print.cancel() }
        try await waitUntil { printed.count != 0 }
        #expect(printed.count == ImageDecoder.maxPixelSize)
        // Let go of and drawn again, it decodes as the window asked, not as the print did.
        let before = loads.count
        Self.replaceLoaded(key, in: store)
        store.evict(key)
        store.load(.file(file.standardizedFileURL), side: 600)
        try await waitUntil { loads.count == before + 2 }
        #expect(try pixelsWide(store.image(for: key)) == 1_536)
    }

    /// Emptied under memory pressure or in the background, more often than a cache too small for its images may load one
    /// again (`ImageStore.maxReloads`).
    @Test
    func anImageLoadsAgainEachTimeTheCacheIsEmptied() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let file = folder.url.appendingPathComponent("a.png")
        try Self.png(width: 40, height: 30).write(to: file)
        let reference = ImageReference.file(file.standardizedFileURL)
        let store = ImageStore()
        let loads = ImageLoads(store)
        store.load(reference)
        try await waitUntil { loads.count == 1 }
        for emptied in 1...ImageStore.maxReloads + 1 {
            Self.replaceLoaded(reference.key, in: store)
            store.emptyCache()
            #expect(store.image(for: reference.key) == nil)
            store.load(reference)
            try await waitUntil { loads.count == 2 * emptied + 1 }
        }
    }

    /// Puts an image only the cache holds in place of `key`'s, which counts as a load (`ImageLoads`). The task that loaded
    /// `key`'s can hold it past `didLoad`, and the store finds an image something holds even once its cache let go.
    private static func replaceLoaded(_ key: String, in store: ImageStore) {
        autoreleasepool {
            store.finish(key, DecodedImage(image: PlatformImage(), size: .zero, bytes: 1))
        }
    }

    /// A web image decodes whole, so showing it larger (a wider window, a print) never fetches it again.
    @Test
    func aWebImageDecodesWholeAndIsFetchedOnce() async throws {
        let host = TestImageHost(serving: try Self.png(width: 2_000, height: 1_000))
        defer { host.remove() }
        let reference = ImageReference.remote(host.url("a.png"))
        let editing = Editing(#"<img src="\#(reference.key)" width="100">"# + "\n")
        defer { editing.close() }
        let store = ImageStore()
        let loads = ImageLoads(store)
        editing.list.engine.imageStore = store
        editing.list.engine.setImageSource(directory: nil, allowsRemote: true)
        try await waitUntil { loads.count == 1 }
        #expect(try pixelsWide(store.image(for: reference.key)) == 2_000)
        store.load(reference, side: 1_800)
        #expect(store.entry(for: reference.key)?.isLoading == false)
        #expect(await store.loadNow(reference) != nil)
        #expect(host.requests == 1)
    }

    /// A file that arrives after its image's load found nothing decodes at the size it shows at, not whole.
    @Test
    func anImageThatArrivesLaterDecodesAtTheSizeItShows() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let file = folder.url.appendingPathComponent("a.png")
        let key = ImageReference.file(file.standardizedFileURL).key
        let editing = Editing(#"<img src="a.png" width="100">"# + "\n")
        defer { editing.close() }
        let store = ImageStore()
        let loads = ImageLoads(store)
        editing.list.engine.imageStore = store
        editing.list.engine.setImageSource(directory: folder.url, allowsRemote: false)
        try await waitUntil { loads.count == 1 }
        #expect(store.entry(for: key)?.failed == true)
        try Self.png(width: 4_000, height: 2_000).write(to: file)
        editing.list.applicationDidBecomeActive(Notification(name: NSApplication.didBecomeActiveNotification))
        try await waitUntil { loads.count == 2 }
        #expect(try pixelsWide(store.image(for: key)) == 256)
        #expect(try #require(store.entry(for: key)).side == 256)
    }

    /// An image written at a shape not its own decodes with enough pixels the way it's stretched more, and stays sharp.
    @Test
    func anImageStretchedToAnotherShapeDecodesForItsStretch() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let file = folder.url.appendingPathComponent("a.png")
        try Self.png(width: 2_000, height: 1_000).write(to: file)
        let key = ImageReference.file(file.standardizedFileURL).key
        let editing = Editing(#"<img src="a.png" width="200" height="200">"# + "\n")
        defer { editing.close() }
        let store = ImageStore()
        let loads = ImageLoads(store)
        editing.list.engine.imageStore = store
        editing.list.engine.setImageSource(directory: folder.url, allowsRemote: false)
        try await waitUntil { loads.count == 1 }
        let view = try #require(editing.list.engine.mounted.values.first { $0.leaf == 0 }).view.textBlock
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        #expect(store.entry(for: key)?.isLoading == false)
        let image = try #require(store.image(for: key)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        #expect(CGFloat(image.height) >= 200 * editing.window.backingScaleFactor)
    }

    /// An image in a table decodes for its column, not the whole row: two wide ones side by side each take half.
    @Test
    func anImageInATableDecodesForItsColumn() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let file = folder.url.appendingPathComponent("a.png")
        try Self.png(width: 3_000, height: 1_000).write(to: file)
        let key = ImageReference.file(file.standardizedFileURL).key
        let editing = Editing("| One | Two |\n| --- | --- |\n| ![a](a.png) | ![a](a.png) |\n")
        defer { editing.close() }
        let store = ImageStore()
        let loads = ImageLoads(store)
        editing.list.engine.imageStore = store
        editing.list.engine.setImageSource(directory: folder.url, allowsRemote: false)
        try await waitUntil { loads.count == 1 }
        let row = try #require(editing.list.engine.mounted.values.first { $0.leaf == 2 })
        let columns = try #require(row.view.textBlock.tableLook?.layout.columns)
        let scale = editing.window.backingScaleFactor
        #expect(try pixelsWide(store.image(for: key)) <= ImageDecoder.decodedSide(for: Int((columns.max() ?? 0) * scale)))
        #expect(try pixelsWide(store.image(for: key)) < ImageDecoder.decodedSide(for: Int(row.width * scale)))
        // Back from another app, it asks for the same.
        editing.list.applicationDidBecomeActive(Notification(name: NSApplication.didBecomeActiveNotification))
        #expect(try #require(store.entry(for: key)).side < ImageDecoder.decodedSide(for: Int(row.width * scale)))
    }

    /// An image drawn larger than it was decoded for, its window widened, decodes again at the size it's drawn.
    @Test
    func anImageDrawnLargerDecodesAgain() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let file = folder.url.appendingPathComponent("a.png")
        try Self.png(width: 3_000, height: 1_000).write(to: file)
        let key = ImageReference.file(file.standardizedFileURL).key
        let editing = Editing("![a](a.png)\n")
        defer { editing.close() }
        let store = ImageStore()
        let loads = ImageLoads(store)
        editing.list.engine.imageStore = store
        editing.list.engine.setImageSource(directory: folder.url, allowsRemote: false)
        try await waitUntil { loads.count == 1 }
        let narrow = try pixelsWide(store.image(for: key))
        editing.window.setContentSize(NSSize(width: 1_400, height: 400))
        editing.window.layoutIfNeeded()
        editing.list.tile()
        let view = try #require(editing.list.engine.mounted.values.first { $0.leaf == 0 }).view.textBlock
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try await waitUntil { loads.count == 2 }
        #expect(try pixelsWide(store.image(for: key)) > narrow)
    }

    /// ImageIO scales some JPEGs a pixel short of the size asked: one decoded for a side counts as decoded for it, so
    /// neither a block showing it nor a print asks for it again and again.
    @Test
    func aJPEGDecodedAPixelShortIsntDecodedAgain() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        func jpeg(_ name: String, width: Int, height: Int) throws -> ImageReference {
            let file = folder.url.appendingPathComponent(name)
            let rep = try #require(NSBitmapImageRep(data: try Self.png(width: width, height: height)))
            try #require(rep.representation(using: .jpeg, properties: [:])).write(to: file)
            return .file(file.standardizedFileURL)
        }
        let store = ImageStore()
        let loads = ImageLoads(store)
        let shown = try jpeg("a.jpg", width: 1_023, height: 767)
        store.load(shown, side: 200)
        try await waitUntil { loads.count == 1 }
        store.load(shown, side: 200)
        #expect(store.entry(for: shown.key)?.isLoading == false)
        let printed = try jpeg("b.jpg", width: 6_399, height: 4_000)
        let printedLoads = Tally()
        let print = Task {
            let image = await store.loadNow(printed)
            printedLoads.count = image == nil ? -1 : loads.count
        }
        // Cancelled, a print asking again and again stops.
        defer { print.cancel() }
        try await waitUntil { printedLoads.count != 0 || loads.count > 2 }
        #expect(printedLoads.count == 2)
    }

    /// Reading a file to decode it can wait (on an iCloud download, a slow volume): reads wait on threads of their own,
    /// never all of Swift's shared ones, which everything else in the app runs on.
    @Test
    func readingImagesLeavesSwiftsThreadsFree() async throws {
        let reads = ProcessInfo.processInfo.activeProcessorCount + 2
        let gate = DispatchSemaphore(value: 0)
        let started = Tally()
        let gaveUp = Tally()
        defer {
            for _ in 0..<reads {
                gate.signal()
            }
        }
        for index in 0..<reads {
            Task.detached {
                _ = await ImageDecoder.decode(.file(URL(fileURLWithPath: "/waiting/\(index).png"))) { _ in
                    Task { @MainActor in
                        started.count += 1
                    }
                    // Bounded, so reads that took every thread (the test runner's timers too) let them go: they say so
                    // on the main actor before the thread they held can run anything else.
                    if gate.wait(timeout: .now() + 5) == .timedOut {
                        Task { @MainActor in
                            gaveUp.count += 1
                        }
                    }
                    return nil
                }
            }
        }
        // More reads than Swift has threads: read on them, they'd hold every one, as long as the reads let through at
        // once (`ImageReads.maxReadsAtOnce`, the core count) are as many as Swift's threads.
        try await waitUntil { started.count > 0 }
        let ranWhileReading = Tally()
        Task.detached {
            await MainActor.run {
                ranWhileReading.count = gaveUp.count == 0 ? 1 : -1
            }
        }
        try await waitUntil { ranWhileReading.count != 0 }
        #expect(ranWhileReading.count == 1)
    }

    /// No more files are read at once than the Mac has cores; the rest wait their turn, holding no thread.
    @Test
    func readsTakeTurns() async throws {
        let reads = 3 * ImageReads.maxReadsAtOnce
        let gate = DispatchSemaphore(value: 0)
        let reading = ReadCount()
        let started = Tally()
        let ended = Tally()
        for index in 0..<reads {
            Task.detached {
                _ = await ImageDecoder.decode(.file(URL(fileURLWithPath: "/waiting/\(index).png"))) { _ in
                    reading.begin()
                    Task { @MainActor in
                        started.count += 1
                    }
                    _ = gate.wait(timeout: .now() + 5)
                    reading.end()
                    return nil
                }
                await MainActor.run {
                    ended.count += 1
                }
            }
        }
        try await waitUntil { started.count >= ImageReads.maxReadsAtOnce }
        for _ in 0..<reads {
            gate.signal()
        }
        try await waitUntil { ended.count == reads }
        #expect(reading.most == ImageReads.maxReadsAtOnce)
    }

    /// A vector image has no header to read its size from; one too large to parse on the main actor in a frame is
    /// measured once a block holding it is measured off it, and loads as any other until then.
    @Test
    func aLargeVectorImageIsReadForItsSizeOffTheMainActor() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let file = folder.url.appendingPathComponent("a.svg")
        let shapes = String(repeating: #"<rect width="3" height="2"/>"#, count: 12_000)
        try Data(#"<svg xmlns="http://www.w3.org/2000/svg" width="30" height="20">\#(shapes)</svg>"#.utf8).write(to: file)
        #expect(try #require(FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) > ImageDecoder.maxProbedVectorBytesOnMain)
        let reference = ImageReference.file(file.standardizedFileURL)
        let store = ImageStore()
        #expect(store.naturalSize(of: reference) == nil)
        // Laid out again on the main actor, it isn't read again there: a small file now would be.
        try Data(#"<svg xmlns="http://www.w3.org/2000/svg" width="40" height="10"/>"#.utf8).write(to: file)
        #expect(store.naturalSize(of: reference) == nil)
        let measured = await Task.detached { store.naturalSize(of: reference) }.value
        #expect(measured == CGSize(width: 40, height: 10))
        #expect(store.naturalSize(of: reference) == CGSize(width: 40, height: 10))
    }

    /// An inline image is kept under a digest of it, not the megabytes of its URL hashed at every lookup, and loads.
    @Test
    func anInlineImageIsKeptUnderAShortKey() async throws {
        let payload = try Self.png(width: 40, height: 30).base64EncodedString()
        let reference = try #require(ImageReference(source: "data:image/png;base64," + payload, relativeTo: nil))
        let otherPayload = try Self.png(width: 41, height: 30).base64EncodedString()
        let other = try #require(ImageReference(source: "data:image/png;base64," + otherPayload, relativeTo: nil))
        #expect(reference.key.utf8.count < 100)
        #expect(reference.key != other.key)
        let store = ImageStore()
        let loads = ImageLoads(store)
        store.load(reference)
        try await waitUntil { loads.count == 1 }
        #expect(store.image(for: reference.key)?.size == CGSize(width: 40, height: 30))
    }

    /// The pixels across `image`'s bitmap, as decoded.
    private func pixelsWide(_ image: NSImage?) throws -> Int {
        try #require(image?.cgImage(forProposedRect: nil, context: nil, hints: nil)).width
    }
}

/// A count, observably, for `waitUntil`.
@MainActor
@Observable
private final class Tally {
    var count = 0
}

/// Reads under way, and the most there were at once.
private nonisolated final class ReadCount: Sendable {
    private let counts = Mutex((now: 0, most: 0))

    var most: Int {
        counts.withLock { $0.most }
    }

    func begin() {
        counts.withLock { counts in
            counts.now += 1
            counts.most = max(counts.most, counts.now)
        }
    }

    func end() {
        counts.withLock { $0.now -= 1 }
    }
}
