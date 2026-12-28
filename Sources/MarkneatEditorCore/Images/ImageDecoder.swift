import ImageIO
import MarkneatKit

/// Reads and decodes an image off the main actor: ImageIO for bitmaps, scaled down so a huge photo costs no more than a
/// wide window can show and turned as its EXIF orientation says, `PlatformImage` for what ImageIO doesn't read (on the Mac,
/// SVG and PDF), and a PDF's first page drawn for a platform that doesn't read PDFs either (iOS).
nonisolated package enum ImageDecoder {
    /// The longest side a bitmap is decoded at: twice a full-width column on a large display.
    package static let maxPixelSize = 3_200
    /// What a vector image is counted as costing in the cache: it holds its drawing, not pixels.
    private static let vectorBytes = 4 * 1_024 * 1_024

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
        read: @escaping @Sendable (URL) -> Data? = { ImageReads.readFile($0, keys: nil) }
    ) async -> Decode {
        switch reference {
        case .file(let url):
            return await ImageReads.onReads {
                // Stamped before it's read, so an edit made while it's read shows as a change at the next check.
                var stamp = FileStamp.of(url)
                let data = read(url)
                let image = data.flatMap { decode($0, side: side, fit: fit) }
                if image != nil, stamp == nil {
                    // The file arrived as it was read: without a stamp, nothing would check it again.
                    stamp = FileStamp.of(url)
                }
                let isSketch = image != nil && data.map(SketchChunk.contains) == true
                // There but not read (an iCloud download that failed, an I/O error, a locked image), it may read later, unchanged. So is
                // one never read (a folder named like an image, a file over `ImageReads.maxFileBytes`): each try again after
                // `retryDelay` costs a stat, a turn on the read queue, and a `didLoad` laying out the blocks showing it.
                return Decode(
                    image: image, isRetriable: data == nil && stamp != nil, stamp: stamp, isSketch: isSketch,
                    isSealed: ImageReads.readableImageFile(url, local: false).map { LockedImageEnvelope.isLocked($0.url) } == true
                )
            }
        case .data(let url):
            return Decode(image: await ImageReads.onReads { (try? Data(contentsOf: url)).flatMap { decode($0, side: side, fit: fit) } })
        case .remote(let url):
            switch await ImageReads.remoteData(url, limit: ImageReads.maxRemoteBytes) {
            case .body(let body):
                return await ImageReads.onReads { Decode(image: decode(body, side: side, fit: fit)) }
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
        /// Whether the file is a sketch that reopens to edit (`SketchChunk`).
        package var isSketch = false
        /// Whether the file is a locked image, opened or not.
        package var isSealed = false
    }

    /// `data` decoded: a bitmap with no side longer than `side` pixels, or as `fit` comes to for its size (or its own,
    /// when shorter), or a vector image.
    package static func decode(_ data: Data, side: Int = maxPixelSize, fit: ImageFit? = nil) -> DecodedImage? {
        if let bitmap = decodeBitmap(data, side: side, fit: fit) {
            return bitmap
        }
        // One too large to read, which `PlatformImage` would decode whole.
        guard CGImageSourceCreateWithData(data as CFData, nil).map(ImageReads.isBitmap) != true else {
            return nil
        }
        guard let image = PlatformImage(data: data), let size = ImageReads.sane(image.size) else {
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
    /// header, only up to `vectorLimit` bytes: `isDeferred` when it's larger, so a read allowed more could find it. A
    /// locked image (`isSealed`), opened whole with its key in `keys`, has a limit of its own (`lockedBytesPerVectorByte`).
    package static func probe(_ reference: ImageReference, vectorLimit: Int, keys: NoteKeyring? = nil) -> Probe {
        let source: CGImageSource?
        switch reference {
        case .remote:
            return Probe()
        case .file(let url):
            // Read on the main actor as a block is laid out: only an ordinary file, on this device, already downloaded. A
            // device or a pipe could block forever, and a network share or an iCloud download for seconds.
            guard let file = ImageReads.readableImageFile(url, local: true) else {
                return Probe()
            }
            source = CGImageSourceCreateWithURL(file.url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
            let isVector = source.map(ImageReads.isBitmap) != true
            if isVector, LockedImageEnvelope.isLocked(file.url) {
                let (size, isDeferred) = probeLocked(file, vectorLimit: vectorLimit, keys: keys)
                return Probe(size: size, isDeferred: isDeferred, isSealed: true)
            }
            if isVector, file.bytes <= maxProbedVectorBytes {
                guard file.bytes <= vectorLimit else {
                    return Probe(isDeferred: true)
                }
                let size = PlatformImage.make(contentsOf: file.url).map(\.size).flatMap(ImageReads.sane)
                return Probe(size: size ?? pdfSize(CGPDFDocument(file.url as CFURL)))
            }
        case .data(let url):
            let (size, isDeferred) = (try? Data(contentsOf: url)).map { probe($0, vectorLimit: vectorLimit) } ?? (nil, false)
            return Probe(size: size, isDeferred: isDeferred)
        }
        return Probe(size: source.flatMap(ImageReads.pixelSize))
    }

    /// What `probe(_:vectorLimit:keys:)` came to.
    package struct Probe: Sendable {
        package var size: CGSize?
        package var isDeferred = false
        package var isSealed = false
    }

    private static func probe(_ data: Data, vectorLimit: Int) -> (size: CGSize?, isDeferred: Bool) {
        let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
        guard source.map(ImageReads.isBitmap) != true, data.count <= maxProbedVectorBytes else {
            return (source.flatMap(ImageReads.pixelSize), false)
        }
        guard data.count <= vectorLimit else {
            return (nil, true)
        }
        return (PlatformImage(data: data).map(\.size).flatMap(ImageReads.sane) ?? pdfSize(pdfDocument(data)), false)
    }

    private static func probeLocked(_ file: (url: URL, bytes: Int), vectorLimit: Int, keys: NoteKeyring?) -> (size: CGSize?, isDeferred: Bool) {
        guard file.bytes <= maxProbedVectorBytes * lockedBytesPerVectorByte else {
            return (nil, false)
        }
        guard file.bytes <= vectorLimit * lockedBytesPerVectorByte else {
            return (nil, true)
        }
        return ImageReads.readFile(file.url, keys: keys).map { probe($0, vectorLimit: vectorLimit) } ?? (nil, false)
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
    /// How many bytes of a locked image are opened in the time one of an SVG is parsed.
    private static let lockedBytesPerVectorByte = 16

    private static func decodeBitmap(_ data: Data, side: Int, fit: ImageFit?) -> DecodedImage? {
        guard let (source, size) = ImageReads.bitmap(data) else {
            return nil
        }
        let side = fit?.side(for: size).map(decodedSide) ?? side
        guard let decoded = ImageReads.thumbnail(of: source, side: min(side, maxPixelSize)) else {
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
