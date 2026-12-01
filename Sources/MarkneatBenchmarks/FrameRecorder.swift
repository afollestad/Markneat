import AppKit
import ImageIO
import UniformTypeIdentifiers

/// With `--frames`, saves every few frames of a scenario as PNGs, and the scenario as one GIF, to look for artifacts by
/// eye.
@MainActor
final class FrameRecorder {
    /// Keeps one frame in this many, which still shows any artifact for several frames at 120 Hz.
    static let stride = 3

    private let directory: URL
    private var images: [CGImage] = []
    private var frame = 0
    private var scenario = ""

    init(directory: URL) {
        self.directory = directory
    }

    func begin(_ scenario: String) {
        self.scenario = scenario
        images = []
        frame = 0
    }

    /// In a pool of its own: the benchmark runs the run loop itself, which drains none, so each bitmap would stay until
    /// the run ends and count against its memory target.
    func capture(_ view: NSView) {
        defer { frame += 1 }
        guard frame.isMultiple(of: Self.stride) else {
            return
        }
        autoreleasepool {
            guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
                return
            }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            guard let image = bitmap.cgImage else {
                return
            }
            images.append(image)
            let folder = directory.appendingPathComponent(scenario, isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            write([image], to: folder.appendingPathComponent(String(format: "%04d.png", frame)), type: .png)
        }
    }

    func end() {
        guard !images.isEmpty else {
            return
        }
        autoreleasepool {
            write(images, to: directory.appendingPathComponent("\(scenario).gif"), type: .gif)
            images = []
        }
    }

    private func write(_ images: [CGImage], to url: URL, type: UTType) {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, images.count, nil) else {
            return
        }
        let delay = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: Double(Self.stride) / 120]] as CFDictionary
        for image in images {
            CGImageDestinationAddImage(destination, image, type == .gif ? delay : nil)
        }
        CGImageDestinationFinalize(destination)
    }
}
