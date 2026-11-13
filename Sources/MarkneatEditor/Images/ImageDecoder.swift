import AppKit
import ImageIO
import MarkneatKit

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

    @concurrent
    static func decode(_ reference: ImageReference) async -> DecodedImage? {
        guard let data = await data(for: reference) else {
            return nil
        }
        return decode(data)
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

    private static func data(for reference: ImageReference) async -> Data? {
        switch reference {
        case .file(let url):
            guard let file = readableImageFile(url, local: false) else {
                return nil
            }
            return try? Data(contentsOf: file.url, options: .mappedIfSafe)
        case .data(let url):
            return try? Data(contentsOf: url)
        case .remote(let url):
            let request = URLRequest(url: url, cachePolicy: .useProtocolCachePolicy, timeoutInterval: 30)
            guard let (data, response) = try? await URLSession.shared.data(for: request), data.count <= maxRemoteBytes else {
                return nil
            }
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                return nil
            }
            return data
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
