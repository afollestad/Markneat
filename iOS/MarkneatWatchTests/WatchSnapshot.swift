import MarkneatSnapshotSupport
import SwiftUI
import Testing
import UIKit

/// Renders `view` as wide as a 46mm watch's screen and compares it against its baseline. `ImageRenderer` can't draw a
/// `List`, `ScrollView`, `NavigationStack`, or `Toggle`, so snapshot what a screen puts inside them.
func assertWatchSnapshot<V: View>(
    _ view: @autoclosure () -> V,
    named: String? = nil,
    fileID: StaticString = #fileID,
    filePath: StaticString = #filePath,
    testName: String = #function,
    line: UInt = #line,
    column: UInt = #column
) throws {
    let renderer = ImageRenderer(
        content: view()
            .frame(width: 208)
            .padding(.vertical, 8)
            .background(.black)
            .snapshotEnvironment(.dark)
            .tint(Color(uiColor: SnapshotAccent.color))
    )
    renderer.scale = 2
    let image = try #require(
        renderer.uiImage,
        "ImageRenderer drew nothing",
        sourceLocation: sourceLocation(fileID: fileID, filePath: filePath, line: line, column: column)
    )
    // Compared as its PNG stores it, as the baseline is.
    let stored = image.pngData().flatMap { UIImage(data: $0, scale: image.scale) } ?? image
    assertSnapshot(
        of: stored,
        as: .watchImage,
        named: named,
        record: snapshotRecordMode,
        fileID: fileID,
        file: filePath,
        testName: testName,
        line: line,
        column: column
    )
}

extension Snapshotting where Value == UIImage, Format == UIImage {
    /// SnapshotTesting draws no `UIImage` strategy for watchOS. A pixel differs when a channel moves by more than 2 of 255,
    /// and a tenth of a percent of them may, as iOS's screens allow.
    static var watchImage: Snapshotting {
        Snapshotting(
            pathExtension: "png",
            diffing: .diff(
                toData: { $0.pngData() ?? Data() },
                fromData: { UIImage(data: $0, scale: 2) ?? UIImage() },
                diffV2: { reference, image in
                    guard let expected = RGBAPixels(reference), let actual = RGBAPixels(image),
                          expected.width == actual.width, expected.height == actual.height else {
                        return ("The image's size differs from the baseline's", [])
                    }
                    let differing = expected.differingPixels(from: actual)
                    let allowed = expected.width * expected.height / 1000
                    return differing > allowed ? ("\(differing) pixels differ from the baseline's; \(allowed) may", []) : nil
                }
            ),
            snapshot: { $0 }
        )
    }
}

private struct RGBAPixels {
    let width: Int
    let height: Int
    let bytes: [UInt8]

    init?(_ image: UIImage) {
        guard let cgImage = image.cgImage, let space = CGColorSpace(name: CGColorSpace.sRGB) else {
            return nil
        }
        width = cgImage.width
        height = cgImage.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer in
            let context = CGContext(
                data: buffer.baseAddress,
                width: cgImage.width,
                height: cgImage.height,
                bitsPerComponent: 8,
                bytesPerRow: cgImage.width * 4,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
            context?.draw(cgImage, in: CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height))
            return context != nil
        }
        guard drawn else {
            return nil
        }
        self.bytes = bytes
    }

    func differingPixels(from other: RGBAPixels) -> Int {
        stride(from: 0, to: bytes.count, by: 4).count { pixel in
            (0..<4).contains { abs(Int(bytes[pixel + $0]) - Int(other.bytes[pixel + $0])) > 2 }
        }
    }
}
