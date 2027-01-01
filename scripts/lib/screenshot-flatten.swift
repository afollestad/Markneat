// Used by screenshots.sh --app-store, compiled once with `xcrun swiftc`, as `screenshot-flatten <capture.png>`. Rewrites
// the capture without its alpha channel, which App Store Connect rejects even where every pixel is opaque, as simctl's
// unmasked captures are.

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    exit(1)
}

guard CommandLine.arguments.count == 2 else {
    fail("usage: screenshot-flatten <capture.png>")
}
let url = URL(fileURLWithPath: CommandLine.arguments[1])
guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
      let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
    fail("couldn't read \(url.path)")
}
guard let space = image.colorSpace,
      let context = CGContext(
        data: nil,
        width: image.width,
        height: image.height,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: space,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
      ) else {
    fail("couldn't draw \(url.path)")
}
let (width, height) = (image.width, image.height)
context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
// iOS leaves a soft-edged black point in a top corner, which a rounded screen hides: both take the color just inside them.
let dot = 6
for isLeading in [true, false] {
    // An image's rows start at the top, a context's at the bottom.
    let inside = CGRect(x: isLeading ? dot : width - dot - 1, y: dot, width: 1, height: 1)
    if let color = image.cropping(to: inside) {
        context.draw(color, in: CGRect(x: isLeading ? 0 : width - dot, y: height - dot, width: dot, height: dot))
    }
}
guard let flat = context.makeImage(),
      let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
    fail("couldn't write \(url.path)")
}
CGImageDestinationAddImage(destination, flat, nil)
guard CGImageDestinationFinalize(destination) else {
    fail("couldn't write \(url.path)")
}
