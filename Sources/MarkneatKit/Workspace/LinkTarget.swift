import Foundation

/// Where ⌘-clicking a link goes, by its destination. The web and mail open in their apps, and a path relative to the
/// document opens directly too: in Markneat when it's Markdown, in its own app when it's a common document (a PDF, an
/// image, text, media, an office file). Any other scheme (`file:`, an app's own), or a path to anything else (an app, a
/// script, a link file, a folder), asks first: a Markdown file from anywhere could link one. An anchor in the same
/// document (`#…`), or nothing usable, goes nowhere.
public enum LinkTarget: Equatable, Sendable {
    case web(URL)
    case markdownFile(URL)
    case file(URL)
    case confirm(URL)
    case none

    private static let openSchemes: Set<String> = ["http", "https", "mailto"]
    /// Extensions of documents that open in a viewer or editor, running nothing.
    private static let documents: Set<String> = [
        "pdf", "png", "jpg", "jpeg", "gif", "heic", "heif", "tif", "tiff", "webp", "txt", "rtf", "csv", "json", "xml",
        "yaml", "yml", "toml", "log", "mov", "mp4", "m4v", "mp3", "m4a", "wav", "aiff", "doc", "docx", "xls", "xlsx", "ppt",
        "pptx", "pages", "numbers", "key"
    ]

    /// The target of `destination`, a link's as written, in the document at `document` (relative paths resolve
    /// against its folder; with no document they go nowhere).
    public init(destination: String, document: URL?) {
        let trimmed = destination.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else {
            self = .none
            return
        }
        if let url = URL(string: trimmed), let scheme = url.scheme?.lowercased() {
            self = Self.openSchemes.contains(scheme) ? .web(url) : .confirm(url)
            return
        }
        // A path, percent-encoded as Markdown writes one or not; its query and anchor say nothing of the file.
        let path = String(trimmed.prefix { $0 != "#" && $0 != "?" })
        guard let document, !path.isEmpty else {
            self = .none
            return
        }
        let decoded = path.removingPercentEncoding ?? path
        let folder = document.deletingLastPathComponent()
        let file = decoded.hasPrefix("/") ? URL(fileURLWithPath: decoded) : folder.appending(path: decoded).standardizedFileURL
        // What a symbolic link leads to is what opens; a Finder alias could lead anywhere.
        let resolved = file.resolvingSymlinksInPath()
        let isAlias = (try? resolved.resourceValues(forKeys: [.isAliasFileKey]))?.isAliasFile == true
        if MarkdownFileTypes.isMarkdown(resolved) {
            self = .markdownFile(file)
        } else if !isAlias, Self.documents.contains(resolved.pathExtension.lowercased()) {
            self = .file(file)
        } else {
            self = .confirm(file)
        }
    }
}
