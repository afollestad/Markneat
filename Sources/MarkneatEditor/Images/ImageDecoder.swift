import AppKit
import ImageIO
import MarkneatKit
import Synchronization

/// Reads and decodes an image off the main actor: ImageIO for bitmaps, scaled down so a huge photo costs no more than a
/// wide window can show and turned as its EXIF orientation says, and `NSImage` for what ImageIO doesn't read (SVG, PDF).
nonisolated enum ImageDecoder {
    /// The longest side a bitmap is decoded at: twice a full-width column on a large display.
    static let maxPixelSize = 3_200
    /// A remote image larger than this isn't decoded.
    static let maxRemoteBytes = 50 * 1_024 * 1_024
    /// The longest side an image may claim, in points: anything larger is a broken or hostile file, and sizes derived
    /// from it would overflow.
    static let maxSide: CGFloat = 100_000
    /// The largest file an image is read from: past this it isn't one worth showing.
    static let maxFileBytes = 256 * 1_024 * 1_024
    /// What a vector image is counted as costing in the cache: it holds its drawing, not pixels.
    private static let vectorBytes = 4 * 1_024 * 1_024

    /// `size`, when an image can sensibly have it.
    static func sane(_ size: CGSize) -> CGSize? {
        let fits = { (side: CGFloat) in side.isFinite && side > 0 && side <= maxSide }
        return fits(size.width) && fits(size.height) ? size : nil
    }

    /// The image `reference` names, decoded, or `nil` with whether trying again later could load it: only a web image
    /// whose server couldn't be reached (offline, say), not one it answered with something that isn't an image.
    @concurrent
    static func decode(_ reference: ImageReference) async -> (image: DecodedImage?, retriable: Bool) {
        let data: Data?
        switch reference {
        case .file(let url):
            // Read whole, not mapped: a file another app rewrites in place as it's decoded would take mapped pages from
            // under the decoder, which stops the app (`SIGBUS`).
            data = readableImageFile(url, local: false).flatMap { try? Data(contentsOf: $0.url) }
        case .data(let url):
            data = try? Data(contentsOf: url)
        case .remote(let url):
            switch await remoteData(url, limit: maxRemoteBytes) {
            case .body(let body):
                data = body
            case .refused:
                return (nil, false)
            case .unreachable:
                return (nil, true)
            }
        }
        return (data.flatMap(decode), false)
    }

    static func decode(_ data: Data) -> DecodedImage? {
        if let bitmap = decodeBitmap(data) {
            return bitmap
        }
        guard let image = NSImage(data: data), let size = sane(image.size) else {
            return nil
        }
        return DecodedImage(image: image, size: size, bytes: vectorBytes)
    }

    /// The image's size from its header alone, without decoding it: a bitmap's pixels (turned as its orientation says),
    /// or a small vector image's own size. `nil` for a web image, a file iCloud hasn't downloaded (reading it would wait
    /// for the download), or anything unreadable.
    static func probeSize(_ reference: ImageReference) -> CGSize? {
        let source: CGImageSource?
        switch reference {
        case .remote:
            return nil
        case .file(let url):
            // Read on the main actor as a block is laid out: only an ordinary file, on this Mac, already downloaded. A
            // device or a pipe could block forever, and a network share or an iCloud download for seconds.
            guard let file = readableImageFile(url, local: true) else {
                return nil
            }
            source = CGImageSourceCreateWithURL(file.url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
            if source.flatMap(pixelSize) == nil, file.bytes <= maxProbedVectorBytes {
                return NSImage(contentsOf: file.url).map(\.size).flatMap(sane)
            }
        case .data(let url):
            guard let data = try? Data(contentsOf: url) else {
                return nil
            }
            source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
            if source.flatMap(pixelSize) == nil, data.count <= maxProbedVectorBytes {
                return NSImage(data: data).map(\.size).flatMap(sane)
            }
        }
        return source.flatMap(pixelSize)
    }

    /// A vector image (SVG, PDF) has no header to read a size from, so one this small is read whole for it.
    private static let maxProbedVectorBytes = 2 * 1_024 * 1_024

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
    /// folder), with its size; `local` also asks that it be on this Mac and downloaded, for reading on the main actor.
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
    enum RemoteRead: Equatable, Sendable {
        case body(Data)
        /// The server answered, with an error, or with more than the limit.
        case refused
        /// No answer: offline, or the server can't be reached.
        case unreachable
    }

    /// The body at `url`, read only while it stays within `limit` bytes: a larger one is dropped as soon as its
    /// declared length or what has arrived passes the limit, never downloaded whole into memory first.
    static func remoteData(_ url: URL, limit: Int) async -> RemoteRead {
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

    private static func decodeBitmap(_ data: Data) -> DecodedImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let size = pixelSize(source) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let decoded = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return DecodedImage(image: NSImage(cgImage: decoded, size: size), size: size, bytes: decoded.bytesPerRow * decoded.height)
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
