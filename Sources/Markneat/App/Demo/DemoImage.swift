#if DEBUG
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Pictures the demo notes show, drawn rather than shipped, so the repo holds no photos and every run draws the same
/// pixels.
enum DemoImage {
    enum Failure: Error {
        case couldNotDraw
        case couldNotEncode
    }

    static let gardenSize = CGSize(width: 1200, height: 750)

    /// A maple garden at dusk: sky, sun, two ridges of hills, a pond, and red and orange trees, as a PNG.
    static func garden() throws -> Data {
        let width = Int(gardenSize.width)
        let height = Int(gardenSize.height)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            throw Failure.couldNotDraw
        }
        drawGarden(in: context, size: gardenSize, space: space)
        guard let image = context.makeImage() else {
            throw Failure.couldNotDraw
        }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            throw Failure.couldNotEncode
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw Failure.couldNotEncode
        }
        return data as Data
    }

    /// Core Graphics' origin is the bottom left, so the sky is drawn from the top edge down.
    private static func drawGarden(in context: CGContext, size: CGSize, space: CGColorSpace) {
        let (width, height) = (size.width, size.height)
        let sky = [color(0.42, 0.56, 0.82), color(0.97, 0.74, 0.55)] as CFArray
        if let gradient = CGGradient(colorsSpace: space, colors: sky, locations: [0, 1]) {
            let (top, horizon) = (CGPoint(x: 0, y: height), CGPoint(x: 0, y: height * 0.35))
            context.drawLinearGradient(gradient, start: top, end: horizon, options: [.drawsAfterEndLocation])
        }
        context.setFillColor(color(1.0, 0.86, 0.55))
        context.fillEllipse(in: CGRect(x: width * 0.68, y: height * 0.55, width: height * 0.16, height: height * 0.16))

        fillRidge(in: context, size: size, base: 0.42, peaks: [0.50, 0.58, 0.47, 0.55], color: color(0.48, 0.42, 0.60))
        fillRidge(in: context, size: size, base: 0.30, peaks: [0.40, 0.34, 0.44, 0.36], color: color(0.24, 0.36, 0.30))

        context.setFillColor(color(0.18, 0.30, 0.24))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height * 0.30))
        context.setFillColor(color(0.36, 0.55, 0.72))
        context.fillEllipse(in: CGRect(x: width * 0.30, y: height * 0.05, width: width * 0.40, height: height * 0.14))

        let trees = [
            Tree(position: 0.12, scale: 1.0, leaves: color(0.80, 0.20, 0.18)),
            Tree(position: 0.24, scale: 0.8, leaves: color(0.93, 0.48, 0.20)),
            Tree(position: 0.80, scale: 1.1, leaves: color(0.86, 0.26, 0.20)),
            Tree(position: 0.91, scale: 0.75, leaves: color(0.95, 0.62, 0.24))
        ]
        for tree in trees {
            drawTree(in: context, at: CGPoint(x: width * tree.position, y: height * 0.22), size: height * 0.20 * tree.scale, leaves: tree.leaves)
        }
    }

    /// A ridge of hills from the left edge to the right, `peaks` spread evenly between, all as fractions of the height.
    private static func fillRidge(in context: CGContext, size: CGSize, base: CGFloat, peaks: [CGFloat], color: CGColor) {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: 0))
        path.addLine(to: CGPoint(x: 0, y: size.height * base))
        let step = size.width / CGFloat(peaks.count)
        for (index, peak) in peaks.enumerated() {
            let start = CGFloat(index) * step
            path.addQuadCurve(
                to: CGPoint(x: start + step, y: size.height * base),
                control: CGPoint(x: start + step / 2, y: size.height * (2 * peak - base))
            )
        }
        path.addLine(to: CGPoint(x: size.width, y: 0))
        path.closeSubpath()
        context.addPath(path)
        context.setFillColor(color)
        context.fillPath()
    }

    private static func drawTree(in context: CGContext, at base: CGPoint, size: CGFloat, leaves: CGColor) {
        context.setFillColor(color(0.30, 0.20, 0.14))
        context.fill(CGRect(x: base.x - size * 0.06, y: base.y, width: size * 0.12, height: size * 0.7))
        context.setFillColor(leaves)
        let crowns = [
            Crown(offset: CGPoint(x: 0, y: 0.95), radius: 0.45),
            Crown(offset: CGPoint(x: -0.35, y: 0.75), radius: 0.33),
            Crown(offset: CGPoint(x: 0.35, y: 0.78), radius: 0.35)
        ]
        for crown in crowns {
            let radius = size * crown.radius
            let center = CGPoint(x: base.x + size * crown.offset.x, y: base.y + size * crown.offset.y)
            context.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        }
    }

    private static func color(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> CGColor {
        CGColor(srgbRed: red, green: green, blue: blue, alpha: 1)
    }
}

/// A maple in the garden: where it stands, as a fraction of the width, how big it is, and its leaves' color.
private struct Tree {
    let position: CGFloat
    let scale: CGFloat
    let leaves: CGColor
}

/// One round of a tree's leaves: its center from the trunk's base, and its radius, both in multiples of the tree's size.
private struct Crown {
    let offset: CGPoint
    let radius: CGFloat
}
#endif
