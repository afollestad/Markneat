import Foundation
import ImageIO
import MarkneatKit

extension NoteEditor {
    package enum ImageLoad: Sendable {
        /// `isLocked` is a locked image's, which a relock takes off the screen.
        case loaded(CGImage, isSketch: Bool, isLocked: Bool)
        /// From the web, which the note doesn't allow yet (`WorkspaceBrowser.allowRemoteImages(in:)`).
        case blocked
        /// Not there yet: offline, or a file sync hasn't written, as it may bring a note before its images.
        case unavailable
        /// Never to load: not an image the watch decodes (SVG, PDF), a locked one without its key, or a server
        /// that refused it.
        case unreadable
    }

    /// `image` decoded no wider than `width` pixels, so a photo never holds its full size in the watch's memory.
    package func load(_ image: ReadingImage, width: Int) async -> ImageLoad {
        guard let reference = ImageReference(source: image.source, relativeTo: folder) else {
            return .unreadable
        }
        if case .remote = reference, !allowsRemoteImages {
            return .blocked
        }
        if case .remote(let url) = reference, session.isProtected {
            ImageReads.keepPrivate([url])
        }
        return await Self.decode(reference, width: width, keys: keys)
    }

    /// Whether `image` comes from the web, which the note's allow decides.
    package func isRemote(_ image: ReadingImage) -> Bool {
        Self.isRemote(image, in: folder)
    }

    nonisolated static func hasRemoteImages(_ reading: NoteReading, in folder: URL) -> Bool {
        reading.blocks.contains { block in
            guard case .image(let image) = block.content else {
                return false
            }
            return isRemote(image, in: folder)
        }
    }

    private nonisolated static func isRemote(_ image: ReadingImage, in folder: URL) -> Bool {
        guard case .remote = ImageReference(source: image.source, relativeTo: folder) else {
            return false
        }
        return true
    }

    @concurrent
    private static func decode(_ reference: ImageReference, width: Int, keys: NoteKeyring?) async -> ImageLoad {
        switch reference {
        case .file(let url):
            return await ImageReads.onReads {
                guard let file = ImageReads.openFile(url, keys: keys) else {
                    return FileManager.default.fileExists(atPath: url.path) ? .unreadable : .unavailable
                }
                return loaded(file.contents, width: width, isLocked: file.key != nil)
            }
        case .data(let url):
            return await ImageReads.onReads {
                (try? Data(contentsOf: url)).map { loaded($0, width: width) } ?? .unreadable
            }
        case .remote(let url):
            switch await ImageReads.remoteData(url, limit: ImageReads.maxRemoteBytes) {
            case .body(let body):
                return await ImageReads.onReads { loaded(body, width: width) }
            case .refused:
                return .unreadable
            case .unreachable:
                return .unavailable
            }
        }
    }

    private nonisolated static func loaded(_ data: Data, width: Int, isLocked: Bool = false) -> ImageLoad {
        decode(data, width: width).map { .loaded($0, isSketch: SketchChunk.contains(data), isLocked: isLocked) } ?? .unreadable
    }

    /// A tall image is decoded at most `tallest` widths high, so a long strip doesn't hold a screen's width all the way.
    private nonisolated static func decode(_ data: Data, width: Int) -> CGImage? {
        guard let (source, size) = ImageReads.bitmap(data) else {
            return nil
        }
        let ratio = min(max(size.height / size.width, 1), tallest)
        return ImageReads.thumbnail(of: source, side: Int((CGFloat(width) * ratio).rounded(.up)))
    }

    private nonisolated static let tallest: CGFloat = 4
}
