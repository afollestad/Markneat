import Foundation
import ImageIO
import Synchronization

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

    /// The first image's pixel size, turned as its orientation says, from `source`'s properties.
    public static func pixelSize(_ source: CGImageSource) -> CGSize? {
        guard CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else {
            return nil
        }
        // Orientations 5 through 8 turn the image a quarter, swapping its sides.
        let turned = (5...8).contains(properties[kCGImagePropertyOrientation] as? Int ?? 1)
        return sane(turned ? CGSize(width: height, height: width) : CGSize(width: width, height: height))
    }

    /// `source`'s first image decoded with no side longer than `side` pixels, turned as its EXIF orientation says.
    public static func thumbnail(of source: CGImageSource, side: Int) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: side,
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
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
        let request = URLRequest(url: url, cachePolicy: .useProtocolCachePolicy, timeoutInterval: 30)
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
