import Foundation

/// Where ⌘-clicking a link goes, by its destination. The web and mail open in their apps, and a path relative to the
/// document opens directly too: in Markneat when it's a Markdown file, or as a file when it's a common document (a
/// PDF, an image, text, media, an office file). Any other scheme (`file:`, an app's own), or a path to anything else
/// (an app, a script, a link file, a folder or package whatever its name says), asks first, as a Markdown file from
/// anywhere could link one, unless the app previews files itself (`WindowSystem.previewsFiles`). An anchor in the same
/// document (`#…`), or nothing usable, goes nowhere.
public enum LinkTarget: Equatable, Sendable {
    case web(URL)
    case markdownFile(URL)
    case file(URL)
    case confirm(URL)
    case none

    private static let openSchemes: Set<String> = ["http", "https", "mailto"]
    /// Extensions of documents that open in a viewer or editor, running nothing. Never one a browser may open and run
    /// script from (`xml`, `svg`, `html`).
    private static let documents: Set<String> = [
        "pdf", "png", "jpg", "jpeg", "gif", "heic", "heif", "tif", "tiff", "webp", "txt", "rtf", "csv", "json", "yaml",
        "yml", "toml", "log", "mov", "mp4", "m4v", "mp3", "m4a", "wav", "aiff", "doc", "docx", "xls", "xlsx", "ppt", "pptx",
        "pages", "numbers", "key"
    ]

    /// The target of `destination`, a link's as written, in the document at `document` (relative paths resolve
    /// against its folder; with no document they go nowhere).
    public init(destination: String, document: URL?) {
        let trimmed = destination.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.unicodeScalars.first != "#" else {
            self = .none
            return
        }
        if let url = URL(string: trimmed), let scheme = url.scheme?.lowercased() {
            self = Self.openSchemes.contains(scheme) ? .web(url) : .confirm(url)
            return
        }
        // A path, percent-encoded as Markdown writes one or not; its query and anchor say nothing of the file.
        let path = AssetAwareMover.splitPath(trimmed).path
        guard let document, !path.isEmpty else {
            self = .none
            return
        }
        let decoded = path.removingPercentEncoding ?? path
        let folder = document.deletingLastPathComponent()
        let file = decoded.hasPrefix("/") ? URL(fileURLWithPath: decoded) : folder.appending(path: decoded).standardizedFileURL
        // What a symbolic link leads to is what opens; a Finder alias could lead anywhere, and a folder named as a
        // document (`x.pdf/`) is a folder, or a package that may be an app.
        let resolved = file.resolvingSymlinksInPath()
        let values = try? resolved.resourceValues(forKeys: [.isAliasFileKey, .isDirectoryKey])
        guard values?.isAliasFile != true, values?.isDirectory != true else {
            self = .confirm(file)
            return
        }
        if MarkdownFileTypes.isMarkdown(resolved) {
            self = .markdownFile(file)
        } else if Self.documents.contains(resolved.pathExtension.lowercased()) {
            self = .file(file)
        } else {
            self = .confirm(file)
        }
    }
}
