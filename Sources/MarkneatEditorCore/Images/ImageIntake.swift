import Foundation
import ImageIO
import MarkneatKit
import UniformTypeIdentifiers

/// An image to bring in: a file, or image data with no file (a screenshot, an image copied in Preview).
package enum ImageImport: Equatable, Sendable {
    case file(URL)
    case data(Data, pathExtension: String)
    /// TIFF, which AppKit puts on the pasteboard, saved as PNG: saved as it is, it would be large, and few
    /// renderers show it.
    case tiff(Data)
    /// A dropped file, copied as `file` is, with a clone of it to copy instead if it's gone by then
    /// (`ImageIntake.held(_:outside:claim:)`).
    case held(URL, clone: URL)
    /// A sketch's PNG (`SketchFile`), which goes in sized to its canvas, `size` in points. `key` opened the locked one it's
    /// an edit of, and seals it in a note that isn't locked.
    case sketch(Data, size: CGSize, key: NoteKey? = nil)
}

/// What Insert ▸ Image… chose.
public struct ChosenImages: Sendable {
    public let files: [URL]
    /// The folder that holds `files`, when they're copies made for this: it goes once they're brought in, or not.
    public let copies: URL?
    /// How many were chosen when they couldn't all be loaded, which leaves `files` empty as cancelling does.
    public let failed: Int

    public init(files: [URL], copies: URL? = nil, failed: Int = 0) {
        self.files = files
        self.copies = copies
        self.failed = failed
    }

    /// How many were chosen, loaded or not.
    var count: Int {
        files.count + failed
    }
}

/// An image brought beside the document: what to write for it, and what bringing it there made.
package struct BroughtImage: Sendable {
    package let spec: ImageSpec
    package let imported: AssetImporter.Imported
    /// The size it goes in at, in points: a sketch's canvas. Not in `spec`, whose `<img>` tag would ignore the form the
    /// block it lands in needs (`MarkdownDocument.resizeImage`).
    package var size: CGSize?
}

/// Brings images beside a document, for either view to write their Markdown.
package enum ImageIntake {
    /// `images` with each file that needs copying, and is on the temporary folder's volume and downloaded, given a
    /// clone in a folder of its own (`clonefile`: at once, sharing the file's storage) to copy if the file is gone by
    /// then; and that folder, when one was made. A file `AssetImporter` points at needs no clone. The file itself is
    /// still what's copied when it's there: its coordinated read has an app holding it save first (Preview's markup), as
    /// a clone's wouldn't. Any other file stays as it is: one a cloud provider evicted would download to clone, one on
    /// another volume can't be cloned, a locked one's clone would be locked past removing, and none is cloned into a
    /// document's own folder, which would point at the clone.
    package static func held(
        _ images: [ImageImport],
        outside directory: URL,
        claim: (any AssetClaim)? = nil
    ) -> (images: [ImageImport], folder: URL?) {
        let temporary = FileManager.default.temporaryDirectory
        var temporaryInfo = stat()
        guard stat(temporary.path, &temporaryInfo) == 0 else {
            return (images, nil)
        }
        var folder: URL?
        let held = images.enumerated().map { index, image -> ImageImport in
            guard case .file(let url) = image, AssetImporter.pointedAt(url, from: directory, claim: claim) == nil else {
                return image
            }
            let original = url.resolvingSymlinksInPath()
            var info = stat()
            let locked = UInt32(UF_IMMUTABLE | UF_APPEND | SF_IMMUTABLE | SF_APPEND)
            guard lstat(original.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_dev == temporaryInfo.st_dev,
                  info.st_flags & (UInt32(SF_DATALESS) | locked) == 0,
                  let into = folder ?? (try? FileManager.default.url(
                      for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: temporary, create: true
                  )) else {
                return image
            }
            folder = into
            guard AssetImporter.relativePath(of: into, from: directory) == nil else {
                return image
            }
            // A link's own name may have no extension where the file it points at does (`AssetImporter.importFile`).
            let name = url.pathExtension.isEmpty && !original.pathExtension.isEmpty
                ? url.appendingPathExtension(original.pathExtension).lastPathComponent
                : url.lastPathComponent
            let slot = into.appendingPathComponent("\(index)", isDirectory: true)
            let clone = slot.appendingPathComponent(name)
            guard (try? FileManager.default.createDirectory(at: slot, withIntermediateDirectories: false)) != nil,
                  clonefile(original.path, clone.path, 0) == 0 else {
                return image
            }
            return .held(url, clone: clone)
        }
        return (held, folder)
    }

    /// Removes `folder`, of copies made to bring in.
    package static func letGo(_ folder: URL?) {
        folder.map { try? FileManager.default.removeItem(at: $0) }
    }

    /// `images` brought beside the document in `directory`, or `nil` with nothing left behind when one can't be, or
    /// `progress` is cancelled. On a Dispatch thread: a copy can block for as long as a volume takes to answer or a cloud
    /// provider to download, which would hold one of Swift's shared threads. `key`, a locked note's, seals them.
    package static func bringIn(
        _ images: [ImageImport], into directory: URL, claim: (any AssetClaim)? = nil, key: NoteKey? = nil, progress: CopyProgress
    ) async -> [BroughtImage]? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: bringInNow(images, into: directory, claim: claim, key: key, progress: progress))
            }
        }
    }

    private nonisolated static func bringInNow(
        _ images: [ImageImport], into directory: URL, claim: (any AssetClaim)?, key: NoteKey?, progress: CopyProgress
    ) -> [BroughtImage]? {
        progress.expect(images.reduce(0) { total, image in
            switch image {
            case .file(let url), .held(_, clone: let url):
                total + AssetImporter.byteCount(of: url, into: directory, claim: claim)
            case .data(let data, _), .tiff(let data), .sketch(let data, _, _):
                total + Int64(data.count)
            }
        })
        var brought: [BroughtImage] = []
        for image in images {
            do {
                guard !progress.isCancelled else {
                    throw CocoaError(.userCancelled)
                }
                brought.append(try bringIn(image, into: directory, claim: claim, key: key, progress: progress))
            } catch {
                AssetImporter.discard(brought.map(\.imported))
                return nil
            }
        }
        return brought
    }

    /// The image `image` becomes once it's beside the document (its source there, and its name as the description).
    private nonisolated static func bringIn(
        _ image: ImageImport, into directory: URL, claim: (any AssetClaim)?, key: NoteKey?, progress: CopyProgress
    ) throws -> BroughtImage {
        switch image {
        case let .held(url, clone):
            // Gone already (a link's target too: `copyfile` would copy the dead link itself), or as it copies.
            guard FileManager.default.fileExists(atPath: url.path) else {
                return try bringIn(.file(clone), into: directory, claim: claim, key: key, progress: progress)
            }
            do {
                return try bringIn(.file(url), into: directory, claim: claim, key: key, progress: progress)
            } catch where !progress.isCancelled && !FileManager.default.fileExists(atPath: url.path) {
                return try bringIn(.file(clone), into: directory, claim: claim, key: key, progress: progress)
            }
        case .file(let url):
            let imported = try AssetImporter.importFile(url, into: directory, claim: claim, key: key, progress: progress)
            return BroughtImage(spec: ImageSpec(source: imported.source, alt: url.deletingPathExtension().lastPathComponent), imported: imported)
        case let .data(data, pathExtension):
            let imported = try AssetImporter.importData(
                data, named: "image", pathExtension: pathExtension, into: directory, claim: claim, key: key, progress: progress
            )
            return BroughtImage(spec: ImageSpec(source: imported.source, alt: ""), imported: imported)
        case let .sketch(png, size, original):
            let imported = try AssetImporter.importData(
                png, named: "sketch", pathExtension: "png", into: directory, claim: claim, key: key ?? original, progress: progress
            )
            return BroughtImage(spec: ImageSpec(source: imported.source, alt: "Sketch"), imported: imported, size: size)
        case .tiff(let tiff):
            guard let png = png(fromTIFF: tiff) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let imported = try AssetImporter.importData(png, named: "image", pathExtension: "png", into: directory, claim: claim, key: key)
            progress.advance(by: Int64(tiff.count))
            return BroughtImage(spec: ImageSpec(source: imported.source, alt: ""), imported: imported)
        }
    }

    /// `tiff`'s first image as PNG, keeping its color space and resolution.
    nonisolated package static func png(fromTIFF tiff: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(tiff as CFData, nil), CGImageSourceGetCount(source) > 0 else {
            return nil
        }
        let png = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImageFromSource(destination, source, 0, nil)
        return CGImageDestinationFinalize(destination) ? png as Data : nil
    }
}
