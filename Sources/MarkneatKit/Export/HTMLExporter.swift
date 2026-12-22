import Foundation
import UniformTypeIdentifiers

/// A document as a web page of its own (File ▸ Export as HTML…): `HTMLRenderer`'s HTML in a page carrying the given
/// style sheet, with the images it shows from disk copied into a folder beside it (`assetsFolderName(for:)`), so the
/// page and its folder can go anywhere together. Images from the web stay links to the web.
public enum HTMLExporter {
    /// The page, and the image files it points into its folder for.
    public struct Page: Sendable, Equatable {
        public let html: String
        public let assets: [Asset]
    }

    /// An image file to copy beside the page, and the name the page knows it by in its folder.
    public struct Asset: Sendable, Hashable {
        public let source: URL
        public let name: String
    }

    /// Builds the page for `document` and writes it, and its images, to `destination`, off the main actor. Locked images
    /// are copied opened, with their key in `keys`.
    @concurrent
    public static func export(
        _ document: MarkdownDocument,
        title: String,
        css: String,
        imagesIn directory: URL?,
        keys: NoteKeyring? = nil,
        to destination: URL
    ) async throws {
        let folder = assetsFolderName(for: destination)
        let assetsDirectory = destination.deletingLastPathComponent().appendingPathComponent(folder, isDirectory: true)
        let page = page(
            of: document, title: title, css: css, imagesIn: directory, assetsFolder: folder, assetsDirectory: assetsDirectory, keys: keys
        )
        try write(page, keys: keys, to: destination)
    }

    /// The folder the page's images go in, beside it: as browsers save a page, `Trip_files` for `Trip.html`.
    public static func assetsFolderName(for destination: URL) -> String {
        destination.deletingPathExtension().lastPathComponent + "_files"
    }

    /// `document` as a page titled `title`, its images from files on disk (resolved in `directory`, the document's
    /// folder) pointed into `assetsFolder`, each file once, however often it shows. Given `assetsDirectory`, where
    /// that folder is on disk, a name a different file already holds there is never reused: the document's own images
    /// may live in it, and copying another over one would lose it. A locked image `keys` can't open is left as written.
    public static func page(
        of document: MarkdownDocument,
        title: String,
        css: String,
        imagesIn directory: URL?,
        assetsFolder: String,
        assetsDirectory: URL? = nil,
        keys: NoteKeyring? = nil
    ) -> Page {
        var assets: [Asset] = []
        var names: [URL: String] = [:]
        var taken: Set<String> = []
        let body = HTMLRenderer.html(of: document) { source in
            guard case .file(let url) = ImageReference(source: source, relativeTo: directory), isCopyableImage(url) else {
                return source
            }
            let isLocked = LockedImageEnvelope.isLocked(url)
            guard !isLocked || names[url] != nil || ImageReads.readFile(url, keys: keys) != nil else {
                return source
            }
            let name = names[url] ?? {
                let name = uniqueName(for: url, taken: &taken) { name in
                    guard let assetsDirectory else {
                        return true
                    }
                    let existing = assetsDirectory.appendingPathComponent(name)
                    // Compared byte for byte only when it's an image file export could have copied there itself.
                    guard !isLocked else {
                        return !FileManager.default.fileExists(atPath: existing.path)
                            || isCopyableImage(existing) && (try? Data(contentsOf: existing)) == ImageReads.readFile(url, keys: keys)
                    }
                    return !FileManager.default.fileExists(atPath: existing.path)
                        || isSameFile(existing, url)
                        || isCopyableImage(existing) && FileManager.default.contentsEqual(atPath: existing.path, andPath: url.path)
                }
                names[url] = name
                assets.append(Asset(source: url, name: name))
                return name
            }()
            return pathComponent(assetsFolder) + "/" + pathComponent(name)
        }
        return Page(html: shell(title: title, css: css, body: body), assets: assets)
    }

    /// A whole page titled `title`, carrying `css`, with `body` as its content: an export's, and a Quick Look preview's
    /// (`PreviewPage`).
    static func shell(title: String, css: String, body: String) -> String {
        """
            <!DOCTYPE html>
            <html>
            <head>
            <meta charset="utf-8">
            <meta name="viewport" content="width=device-width, initial-scale=1">
            <meta name="color-scheme" content="light dark">
            <title>\(HTMLEntities.escapeText(title))</title>
            <style>
            \(css)</style>
            </head>
            <body>
            <main>
            \(body)</main>
            </body>
            </html>

            """
    }

    /// Writes the page to `destination` and copies its images into the folder beside it, replacing files of the same
    /// names from an earlier export. An image already there, the document showing it from that folder, is left as it is:
    /// writing a copy over it would swap in a new file, parted from its hard links.
    public static func write(_ page: Page, keys: NoteKeyring? = nil, to destination: URL) throws {
        try CoordinatedFiles.write(Data(page.html.utf8), to: destination)
        guard !page.assets.isEmpty else {
            return
        }
        let folder = destination.deletingLastPathComponent().appendingPathComponent(assetsFolderName(for: destination), isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for asset in page.assets {
            let target = folder.appendingPathComponent(asset.name)
            guard !isSameFile(target, asset.source) else {
                continue
            }
            let data = try Data(contentsOf: asset.source.resolvingSymlinksInPath())
            try CoordinatedFiles.write(try LockedImageEnvelope.opened(data, with: keys).contents, to: target)
        }
    }

    /// Whether `first` and `second` are one file, past symlinks and through hard links; by path where the volume gives
    /// files no identity.
    private static func isSameFile(_ first: URL, _ second: URL) -> Bool {
        let (first, second) = (first.resolvingSymlinksInPath(), second.resolvingSymlinksInPath())
        let identity = { (url: URL) in try? url.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier }
        guard let firstIdentity = identity(first), let secondIdentity = identity(second) else {
            return first.standardizedFileURL == second.standardizedFileURL
        }
        return firstIdentity.isEqual(secondIdentity)
    }

    /// Whether `url` is an image export may copy beside the page: past any symlinks, an ordinary file of an image type,
    /// no larger than the rendered view shows (`ImageReads.maxFileBytes`). A device or a pipe would never finish reading,
    /// and any other file a document names as an image (a key, a database) mustn't end up in a folder made for sharing.
    static func isCopyableImage(_ url: URL) -> Bool {
        let file = url.resolvingSymlinksInPath()
        guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentTypeKey]),
              values.isRegularFile == true, (values.fileSize ?? .max) <= ImageReads.maxFileBytes else {
            return false
        }
        return values.contentType?.conforms(to: .image) == true
    }

    /// `url`'s file name, made unique among `taken` with a number (`photo-2.png`), ignoring case, as the file system does,
    /// and one `isFree` accepts.
    private static func uniqueName(for url: URL, taken: inout Set<String>, isFree: (String) -> Bool) -> String {
        let stem = url.deletingPathExtension().lastPathComponent
        let suffix = url.pathExtension.isEmpty ? "" : "." + url.pathExtension
        var name = stem + suffix
        var counter = 2
        while taken.contains(name.lowercased()) || !isFree(name) {
            name = "\(stem)-\(counter)\(suffix)"
            counter += 1
        }
        taken.insert(name.lowercased())
        return name
    }

    /// A path component as a URL path holds it: spaces and anything else that would end or break it percent-encoded.
    private static func pathComponent(_ name: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        // `'` too, as an HTML block's `<img src='…'>` keeps its single quotes, and `:`, which would make the folder's name
        // read as a URL scheme.
        allowed.remove(charactersIn: "/?#%':")
        return name.addingPercentEncoding(withAllowedCharacters: allowed) ?? name
    }
}
