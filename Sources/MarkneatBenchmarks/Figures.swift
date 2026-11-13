import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The pictures the rich fixture shows (`images/figure-N.png`), drawn into a temporary folder, so scrolling loads,
/// decodes, and lays out real images as they arrive. Each is a different size, the same every run.
enum Figures {
    static let count = 12

    /// The folder the fixture's image sources resolve in, with every figure written.
    static func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("MarkneatBenchmarkFigures", isDirectory: true)
        let images = folder.appendingPathComponent("images", isDirectory: true)
        try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
        for number in 0..<count {
            let url = images.appendingPathComponent("figure-\(number).png")
            if !FileManager.default.fileExists(atPath: url.path) {
                try png(number).write(to: url)
            }
        }
        return folder
    }

    private static func png(_ number: Int) throws -> Data {
        let width = 480 + number * 120
        let height = 300 + (number % 4) * 90
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let hue = Double(number) / Double(count)
        context.setFillColor(CGColor(red: 0.3 + 0.6 * hue, green: 0.5, blue: 0.9 - 0.6 * hue, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.6))
        context.fill(CGRect(x: width / 8, y: height / 4, width: width / 2, height: height / 2))
        let data = NSMutableData()
        guard let image = context.makeImage(),
              let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return data as Data
    }
}
