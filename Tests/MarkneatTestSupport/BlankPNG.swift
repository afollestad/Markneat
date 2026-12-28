import Foundation
import ImageIO
import Testing

/// A one-bit PNG, a few kilobytes at any size, with `dpi` pixels to an inch.
public func blankPNG(width: Int, height: Int, dpi: Int = 72) throws -> Data {
    let bytesPerRow = (width + 7) / 8
    let provider = try #require(CGDataProvider(data: Data(count: bytesPerRow * height) as CFData))
    let image = try #require(CGImage(
        width: width, height: height, bitsPerComponent: 1, bitsPerPixel: 1, bytesPerRow: bytesPerRow,
        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: [],
        provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
    ))
    let data = NSMutableData()
    let destination = try #require(CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil))
    let properties = [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi]
    CGImageDestinationAddImage(destination, image, properties as CFDictionary)
    try #require(CGImageDestinationFinalize(destination))
    return data as Data
}
