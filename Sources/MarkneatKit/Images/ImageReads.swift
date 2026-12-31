import Foundation
import ImageIO
import Synchronization
import UniformTypeIdentifiers

/// Reading a note's images, as every app's decoder does.
public enum ImageReads {
    /// A remote image larger than this isn't decoded.
    public static let maxRemoteBytes = 50 * 1_024 * 1_024
    /// The longest side an image may claim, in points: anything larger is a broken or hostile file, and sizes derived
    /// from it would overflow.
    public static let maxSide: CGFloat = 100_000
    /// The shortest side an image may claim, in points: a PDF page may be 1e-20 tall, and sizes derived from that would
    /// overflow. An SVG of a small part, drawn in metres, may be a few thousandths.
    public static let minSide: CGFloat = 0.000_001
    /// The largest file an image is read from: past this it isn't one worth showing.
    public static let maxFileBytes = 256 * 1_024 * 1_024

    /// The most bytes a bitmap may decode to: many are decoded whole for any size they're shown at, and a PNG of 32,000
    /// pixels a side, 121 KB when blank, takes gigabytes.
    public static let maxDecodedBytes = decodedLimit(memory: ProcessInfo.processInfo.physicalMemory)
    /// Held while decoding a large bitmap: a note may show many at once.
    private static let largeDecode = Mutex(())

    /// `maxDecodedBytes` for a device with `memory` bytes. An A3 page scanned at 1,200 dpi takes 1.1 GB.
    static func decodedLimit(memory: UInt64) -> Double {
        min(Double(memory / 4), 1_536 * 1_024 * 1_024)
    }

    /// `size`, when an image can sensibly have it.
    public static func sane(_ size: CGSize) -> CGSize? {
        let fits = { (side: CGFloat) in side.isFinite && side >= minSide && side <= maxSide }
        return fits(size.width) && fits(size.height) ? size : nil
    }

    /// Where files (and inline `data:` images) are read and decoded: not Swift's shared threads, which a read waiting on
    /// an iCloud download or a slow volume would hold, a few of them all, while Dispatch adds threads for blocked ones.
    public static let reads = DispatchQueue(label: "Markneat image reads", qos: .utility, attributes: .concurrent)
    /// Reads under way at once, the rest waiting their turn as suspended tasks, holding no thread: Dispatch adds a thread
    /// for each read that blocks on the disk, and a screenful of large photos read at once would hold every one's bytes
    /// and pixels together.
    public static let maxReadsAtOnce = ProcessInfo.processInfo.activeProcessorCount
    private static let readTurns = Turns(maxReadsAtOnce)

    /// `work`'s result, run on `reads` once a turn is free.
    public static func onReads<Result: Sendable>(_ work: @escaping @Sendable () -> Result) async -> Result {
        await readTurns.take()
        let result = await withCheckedContinuation { continuation in
            reads.async {
                continuation.resume(returning: work())
            }
        }
        await readTurns.give()
        return result
    }

    /// `url`'s file, when it's one an image may be read from (`readableImageFile`), a locked image's opened with its key;
    /// `nil` when `keys` lacks that.
    public static func readFile(_ url: URL, keys: NoteKeyring?) -> Data? {
        openFile(url, keys: keys)?.contents
    }

    /// `readFile(_:keys:)`, with the key that opened a locked image: what's made from it is sealed with that.
    public static func openFile(_ url: URL, keys: NoteKeyring?) -> (contents: Data, key: NoteKey?)? {
        // Read whole, not mapped: a file another app rewrites in place as it's decoded would take mapped pages from
        // under the decoder, which stops the app (`SIGBUS`). ImageIO holds as much as it decodes either way.
        readableImageFile(url, local: false).flatMap { try? LockedImageEnvelope.opened(Data(contentsOf: $0.url), with: keys) }
    }

    /// `url`, past any symlinks, when it's an ordinary file small enough to be an image (not a device, a pipe, or a
    /// folder), with its size; `local` also asks that it be on this device and downloaded, for reading on the main actor.
    public static func readableImageFile(_ url: URL, local: Bool) -> (url: URL, bytes: Int)? {
        let file = url.resolvingSymlinksInPath()
        let keys: Set<URLResourceKey> = [
            .isRegularFileKey, .fileSizeKey, .volumeIsLocalKey, .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey
        ]
        guard let values = try? file.resourceValues(forKeys: keys), values.isRegularFile == true else {
            return nil
        }
        let bytes = values.fileSize ?? 0
        guard bytes <= maxFileBytes else {
            return nil
        }
        if local {
            guard values.volumeIsLocal != false, values.isUbiquitousItem != true || values.ubiquitousItemDownloadingStatus == .current else {
                return nil
            }
        }
        return (file, bytes)
    }

    /// `data` as a bitmap ImageIO reads, with its pixel size (`pixelSize(_:)`).
    public static func bitmap(_ data: Data) -> (source: CGImageSource, size: CGSize)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let size = pixelSize(source) else {
            return nil
        }
        return (source, size)
    }

    /// Whether `source` holds a bitmap, one too large to read (`pixelSize(_:)`) included, or one behind an image that can't be
    /// read, as in an icon: `NSImage` goes on to that. A PDF's images are its pages, slow to go through when there are many.
    public static func isBitmap(_ source: CGImageSource) -> Bool {
        !isType(.pdf, source) && (0..<CGImageSourceGetCount(source)).contains { claim(of: source, at: $0) != nil }
    }

    /// The first image's pixel size, turned as its orientation says, from `source`'s properties, when it can sensibly
    /// have it.
    public static func pixelSize(_ source: CGImageSource) -> CGSize? {
        claim(of: source).flatMap { $0.bytes <= maxDecodedBytes ? sane($0.size) : nil }
    }

    /// The pixel size of the image at `index`, as `pixelSize(_:)` gives the first's, and about what it takes decoded whole.
    private static func claim(of source: CGImageSource, at index: Int = 0) -> (size: CGSize, bytes: Double)? {
        guard CGImageSourceGetCount(source) > index,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else {
            return nil
        }
        // Orientations 5 through 8 turn the image a quarter, swapping its sides.
        let turned = (5...8).contains(properties[kCGImagePropertyOrientation] as? Int ?? 1)
        let size = turned ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
        let depth = max(properties[kCGImagePropertyDepth] as? Int ?? 8, 8)
        // Large scans of drawings are gray; one with alpha takes two channels.
        let channels = properties[kCGImagePropertyColorModel] as? String == kCGImagePropertyColorModelGray as String ? 2.0 : 4
        let bytes = copies(of: source, properties: properties) * Double(width) * Double(height) * channels * Double(depth) / 8
        return (size, bytes)
    }

    /// How many times over ImageIO holds an image of `source` as it decodes it, measured.
    private static func copies(of source: CGImageSource, properties: [CFString: Any]) -> Double {
        let isAnimated = CGImageSourceGetCount(source) > 1
        if isType(.webP, source) {
            return isAnimated ? 4 : 2
        }
        if CGImageSourceGetType(source) as String? == "public.jpeg-xl" {
            // A progressive one: nothing tells it from a plain one, which takes two.
            return 8
        }
        if CGImageSourceGetType(source) as String? == "public.radiance" {
            return 4
        }
        // One animated with a single frame counts one image, as a plain one does.
        let hasDelay = (properties[kCGImagePropertyPNGDictionary] as? [CFString: Any])?[kCGImagePropertyAPNGDelayTime] != nil
        return isType(.gif, source) || isType(.png, source) && (isAnimated || hasDelay) ? 2 : 1
    }

    private static func isType(_ type: UTType, _ source: CGImageSource) -> Bool {
        CGImageSourceGetType(source) as String? == type.identifier
    }

    /// `source`'s first image decoded with no side longer than `side` pixels, turned as its EXIF orientation says.
    public static func thumbnail(of source: CGImageSource, side: Int) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: side,
            kCGImageSourceShouldCacheImmediately: true
        ]
        let decode = { CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) }
        // Photos are scaled as they're read, but for a rare kind of JPEG, so a note of many needn't wait. A camera's raw one
        // is developed whole, in up to 11 times what it claims: none is refused for it, but they take turns.
        let isPhoto = isType(.jpeg, source) || isType(.heic, source)
        let isRaw = CGImageSourceGetType(source).flatMap { UTType($0 as String) }?.conforms(to: .rawImage) == true
        guard let claim = claim(of: source), isRaw || claim.bytes > maxDecodedBytes / (isPhoto ? 4 : 16) else {
            return decode()
        }
        return largeDecode.withLock { _ in decode() }
    }

    /// What a web read came to.
    public enum RemoteRead: Equatable, Sendable {
        case body(Data)
        /// The server answered, with an error, or with more than the limit.
        case refused
        /// No answer: offline, or the server can't be reached.
        case unreachable
    }

    /// The body at `url`, read only while it stays within `limit` bytes: a larger one is dropped as soon as its
    /// declared length or what has arrived passes the limit, never downloaded whole into memory first.
    public static func remoteData(_ url: URL, limit: Int) async -> RemoteRead {
        var request = URLRequest(url: url, cachePolicy: .useProtocolCachePolicy, timeoutInterval: 30)
        // As the privacy policy says: a cookie would let the site recognize the person each time the note opens.
        request.httpShouldHandleCookies = false
        let read = CappedRead(url: url, limit: limit)
        // `URLSession.shared`, whose loading tests stand in for: the read is this task's own delegate.
        let task = URLSession.shared.dataTask(with: request)
        task.delegate = read
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                read.wait(continuation)
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    private static let privateURLs = Mutex<Set<URL>>([])

    /// Keeps the web images at `urls`, which a locked note shows, out of `URLCache` until the app quits, and takes out
    /// those there: it would keep them, and their addresses, readable on disk.
    public static func keepPrivate(_ urls: [URL]) {
        let added = privateURLs.withLock { known in urls.filter { known.insert($0).inserted } }
        added.forEach { URLCache.shared.removeCachedResponse(for: URLRequest(url: $0)) }
    }

    static func isPrivate(_ url: URL) -> Bool {
        privateURLs.withLock { $0.contains(url) }
    }
}

/// One web read that gives up once its body passes `limit`, as it arrives, in pieces (not byte by byte, which a
/// debug build takes seconds a megabyte over), resuming its waiter once with what it came to.
private final class CappedRead: NSObject, URLSessionDataDelegate, Sendable {
    private struct State {
        var data = Data()
        var waiter: CheckedContinuation<ImageReads.RemoteRead, Never>?
        var result: ImageReads.RemoteRead?
    }

    private let limit: Int
    private let url: URL
    private let state = Mutex(State())

    init(url: URL, limit: Int) {
        self.limit = limit
        self.url = url
    }

    func wait(_ waiter: CheckedContinuation<ImageReads.RemoteRead, Never>) {
        state.withLock { state in
            if let result = state.result {
                waiter.resume(returning: result)
            } else {
                state.waiter = waiter
            }
        }
    }

    private func finish(_ result: ImageReads.RemoteRead) {
        state.withLock { state in
            guard state.result == nil else {
                return
            }
            state.result = result
            state.data = Data()
            state.waiter?.resume(returning: result)
            state.waiter = nil
        }
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
    ) {
        let refused = (response as? HTTPURLResponse).map { !(200..<300).contains($0.statusCode) } ?? false
        guard !refused, response.expectedContentLength <= Int64(limit) else {
            finish(.refused)
            completionHandler(.cancel)
            return
        }
        if response.expectedContentLength > 0 {
            state.withLock { $0.data.reserveCapacity(Int(response.expectedContentLength)) }
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let isOver = state.withLock { state in
            state.data.append(data)
            return state.data.count > limit
        }
        if isOver {
            finish(.refused)
            dataTask.cancel()
        }
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        willCacheResponse proposedResponse: CachedURLResponse,
        completionHandler: @escaping @Sendable (CachedURLResponse?) -> Void
    ) {
        completionHandler(ImageReads.isPrivate(url) ? nil : proposedResponse)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        finish(error == nil ? .body(state.withLock { $0.data }) : .unreachable)
    }
}

/// A fixed number of turns, taken and given back by tasks, which wait for one suspended, holding no thread.
private actor Turns {
    private var free: Int
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(_ count: Int) {
        free = count
    }

    func take() async {
        guard free == 0 else {
            free -= 1
            return
        }
        await withCheckedContinuation { waiting.append($0) }
    }

    /// Hands the turn to the longest waiting, if any.
    func give() {
        if waiting.isEmpty {
            free += 1
        } else {
            waiting.removeFirst().resume()
        }
    }
}
