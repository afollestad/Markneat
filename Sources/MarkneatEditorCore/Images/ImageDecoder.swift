import ImageIO
import MarkneatKit
import Synchronization

/// Reads and decodes an image off the main actor: ImageIO for bitmaps, scaled down so a huge photo costs no more than a
/// wide window can show and turned as its EXIF orientation says, `PlatformImage` for what ImageIO doesn't read (on the Mac,
/// SVG and PDF), and a PDF's first page drawn for a platform that doesn't read PDFs either (iOS).
nonisolated package enum ImageDecoder {
    /// The longest side a bitmap is decoded at: twice a full-width column on a large display.
    package static let maxPixelSize = 3_200
    /// A remote image larger than this isn't decoded.
    package static let maxRemoteBytes = 50 * 1_024 * 1_024
    /// The longest side an image may claim, in points: anything larger is a broken or hostile file, and sizes derived
    /// from it would overflow.
    package static let maxSide: CGFloat = 100_000
    /// The largest file an image is read from: past this it isn't one worth showing.
    package static let maxFileBytes = 256 * 1_024 * 1_024
    /// What a vector image is counted as costing in the cache: it holds its drawing, not pixels.
    private static let vectorBytes = 4 * 1_024 * 1_024

    /// `size`, when an image can sensibly have it.
    package static func sane(_ size: CGSize) -> CGSize? {
        let fits = { (side: CGFloat) in side.isFinite && side > 0 && side <= maxSide }
        return fits(size.width) && fits(size.height) ? size : nil
    }

    /// Where files (and inline `data:` images) are read and decoded: not Swift's shared threads, which a read waiting on
    /// an iCloud download or a slow volume would hold, a few of them all, while Dispatch adds threads for blocked ones.
    package static let reads = DispatchQueue(label: "Markneat image reads", qos: .utility, attributes: .concurrent)
    /// Reads under way at once, the rest waiting their turn as suspended tasks, holding no thread: Dispatch adds a thread
    /// for each read that blocks on the disk, and a screenful of large photos read at once would hold every one's bytes
    /// and pixels together.
    package static let maxReadsAtOnce = ProcessInfo.processInfo.activeProcessorCount
    private static let readTurns = Turns(maxReadsAtOnce)

    /// The image `reference` names, decoded with no side longer than `side` pixels, or as `fit` comes to for the size its
    /// header gives (or its own, when shorter), or `nil` with whether trying again later could load it: a web image whose
    /// server couldn't be reached (offline, say), or a file there that couldn't be read, not one that was read, or
    /// answered, with something that isn't an image. A file's comes with its stamp as the read found it (`nil` with none
    /// there), taken on `reads` too: a stat waits on a slow volume as a read does. `read` reads a file, on `reads`; a
    /// test's stand-in.
    @concurrent
    package static func decode(
        _ reference: ImageReference,
        side: Int = maxPixelSize,
        fit: ImageFit? = nil,
        read: @escaping @Sendable (URL) -> Data? = readFile
    ) async -> Decode {
        switch reference {
        case .file(let url):
            return await onReads {
                // Stamped before it's read, so an edit made while it's read shows as a change at the next check.
                var stamp = FileStamp.of(url)
                let data = read(url)
                let image = data.flatMap { decode($0, side: side, fit: fit) }
                if image != nil, stamp == nil {
                    // The file arrived as it was read: without a stamp, nothing would check it again.
                    stamp = FileStamp.of(url)
                }
                // There but not read (an iCloud download that failed, an I/O error), it may read later, unchanged. So is
                // one never read (a folder named like an image, a file over `maxFileBytes`): each try again after
                // `retryDelay` costs a stat, a turn on the read queue, and a `didLoad` laying out the blocks showing it.
                return Decode(image: image, isRetriable: data == nil && stamp != nil, stamp: stamp)
            }
        case .data(let url):
            return Decode(image: await onReads { (try? Data(contentsOf: url)).flatMap { decode($0, side: side, fit: fit) } })
        case .remote(let url):
            switch await remoteData(url, limit: maxRemoteBytes) {
            case .body(let body):
                return Decode(image: decode(body, side: side, fit: fit))
            case .refused:
                return Decode()
            case .unreachable:
                return Decode(isRetriable: true)
            }
        }
    }

    /// What `decode(_:side:fit:read:)` came to.
    package struct Decode: Sendable {
        package var image: DecodedImage?
        /// Whether a load that failed is worth trying again later: a web image's server couldn't be reached, or a file
        /// there couldn't be read.
        package var isRetriable = false
        /// A file's stamp as the read found it, `nil` with no file there (or no file).
        package var stamp: FileStamp?
    }

    /// `url`'s file, when it's one an image may be read from (`readableImageFile`).
    package static func readFile(_ url: URL) -> Data? {
        // Read whole, not mapped: a file another app rewrites in place as it's decoded would take mapped pages from
        // under the decoder, which stops the app (`SIGBUS`). ImageIO holds as much as it decodes either way.
        readableImageFile(url, local: false).flatMap { try? Data(contentsOf: $0.url) }
    }

    private static func onReads<Result: Sendable>(_ work: @escaping @Sendable () -> Result) async -> Result {
        await readTurns.take()
        let result = await withCheckedContinuation { continuation in
            reads.async {
                continuation.resume(returning: work())
            }
        }
        await readTurns.give()
        return result
    }

    /// `data` decoded: a bitmap with no side longer than `side` pixels, or as `fit` comes to for its size (or its own,
    /// when shorter), or a vector image.
    package static func decode(_ data: Data, side: Int = maxPixelSize, fit: ImageFit? = nil) -> DecodedImage? {
        if let bitmap = decodeBitmap(data, side: side, fit: fit) {
            return bitmap
        }
        guard let image = PlatformImage(data: data), let size = sane(image.size) else {
            return decodePDF(data, side: side, fit: fit)
        }
        return DecodedImage(image: image, size: size, bytes: vectorBytes)
    }

    /// The image's size from its header alone, without decoding it: a bitmap's pixels (turned as its orientation says),
    /// or a small vector image's own size. `nil` for a web image, a file iCloud hasn't downloaded (reading it would wait
    /// for the download), or anything unreadable.
    package static func probeSize(_ reference: ImageReference) -> CGSize? {
        probe(reference, vectorLimit: maxProbedVectorBytes).size
    }

    /// What reading an image's header for its size came to (`probeSize(_:)`), reading a vector image, which has no
    /// header, only up to `vectorLimit` bytes: `isDeferred` when it's larger, so a read allowed more could find it.
    package static func probe(_ reference: ImageReference, vectorLimit: Int) -> (size: CGSize?, isDeferred: Bool) {
        let source: CGImageSource?
        switch reference {
        case .remote:
            return (nil, false)
        case .file(let url):
            // Read on the main actor as a block is laid out: only an ordinary file, on this device, already downloaded. A
            // device or a pipe could block forever, and a network share or an iCloud download for seconds.
            guard let file = readableImageFile(url, local: true) else {
                return (nil, false)
            }
            source = CGImageSourceCreateWithURL(file.url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
            if source.flatMap(pixelSize) == nil, file.bytes <= maxProbedVectorBytes {
                guard file.bytes <= vectorLimit else {
                    return (nil, true)
                }
                return (PlatformImage.make(contentsOf: file.url).map(\.size).flatMap(sane) ?? pdfSize(CGPDFDocument(file.url as CFURL)), false)
            }
        case .data(let url):
            guard let data = try? Data(contentsOf: url) else {
                return (nil, false)
            }
            source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
            if source.flatMap(pixelSize) == nil, data.count <= maxProbedVectorBytes {
                guard data.count <= vectorLimit else {
                    return (nil, true)
                }
                return (PlatformImage(data: data).map(\.size).flatMap(sane) ?? pdfSize(pdfDocument(data)), false)
            }
        }
        return (source.flatMap(pixelSize), false)
    }

    /// `side` rounded up to a step, so an image shown a little larger (a window widening) isn't decoded again for every
    /// point, and no further than an image is ever decoded.
    package static func decodedSide(for side: Int) -> Int {
        let step = 256
        return min(max((side + step - 1) / step * step, step), maxPixelSize)
    }

    /// A vector image (SVG, PDF) has no header to read a size from, so one this small is read whole for it.
    package static let maxProbedVectorBytes = 2 * 1_024 * 1_024
    /// As `maxProbedVectorBytes`, on the main actor: parsing an SVG of 2 MB there takes 20–30 ms, a frame or more.
    package static let maxProbedVectorBytesOnMain = 256 * 1_024

    /// The first image's pixel size, turned as its orientation says, from `source`'s properties.
    private static func pixelSize(_ source: CGImageSource) -> CGSize? {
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

    /// `url`, past any symlinks, when it's an ordinary file small enough to be an image (not a device, a pipe, or a
    /// folder), with its size; `local` also asks that it be on this device and downloaded, for reading on the main actor.
    private static func readableImageFile(_ url: URL, local: Bool) -> (url: URL, bytes: Int)? {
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

    /// What a web read came to.
    package enum RemoteRead: Equatable, Sendable {
        case body(Data)
        /// The server answered, with an error, or with more than the limit.
        case refused
        /// No answer: offline, or the server can't be reached.
        case unreachable
    }

    /// The body at `url`, read only while it stays within `limit` bytes: a larger one is dropped as soon as its
    /// declared length or what has arrived passes the limit, never downloaded whole into memory first.
    package static func remoteData(_ url: URL, limit: Int) async -> RemoteRead {
        let request = URLRequest(url: url, cachePolicy: .useProtocolCachePolicy, timeoutInterval: 30)
        let read = CappedRead(limit: limit)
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

    private static func decodeBitmap(_ data: Data, side: Int, fit: ImageFit?) -> DecodedImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let size = pixelSize(source) else {
            return nil
        }
        let side = fit?.side(for: size).map(decodedSide) ?? side
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: min(side, maxPixelSize),
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let decoded = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        // The side asked, not the decode's own: ImageIO scales some JPEGs a pixel short of it, which would ask again forever.
        // `nil` at its own size, when that's no longer than asked: nothing sharper could be decoded from it.
        let limit = min(side, maxPixelSize)
        let pixels = max(size.width, size.height) <= CGFloat(limit) ? nil : limit
        let image = PlatformImage.make(cgImage: decoded, size: size)
        return DecodedImage(image: image, size: size, bytes: decoded.bytesPerRow * decoded.height, pixels: pixels)
    }
}

/// One web read that gives up once its body passes `limit`, as it arrives, in pieces (not byte by byte, which a
/// debug build takes seconds a megabyte over), resuming its waiter once with what it came to.
private nonisolated final class CappedRead: NSObject, URLSessionDataDelegate, Sendable {
    private struct State {
        var data = Data()
        var waiter: CheckedContinuation<ImageDecoder.RemoteRead, Never>?
        var result: ImageDecoder.RemoteRead?
    }

    private let limit: Int
    private let state = Mutex(State())

    init(limit: Int) {
        self.limit = limit
    }

    func wait(_ waiter: CheckedContinuation<ImageDecoder.RemoteRead, Never>) {
        state.withLock { state in
            if let result = state.result {
                waiter.resume(returning: result)
            } else {
                state.waiter = waiter
            }
        }
    }

    private func finish(_ result: ImageDecoder.RemoteRead) {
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
