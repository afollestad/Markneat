import Foundation

/// A note as Quick Look shows it: `HTMLRenderer`'s HTML in an exported page's shell and style, with the images it shows
/// from disk handed over as attachments the page names by `cid:` address. Unlike an export, it loads nothing from the
/// web, and a large note shows only its beginning.
public struct PreviewPage: Sendable, Equatable {
    public let html: String
    /// The image files the page shows, each once, however often it shows.
    public let attachments: [Attachment]
    /// Whether the page stops short of the note's end (`sourceLimit`), saying so in its last line.
    public let isTruncated: Bool

    /// An image file the page shows as `cid:` followed by `identifier`.
    public struct Attachment: Sendable, Hashable {
        public let identifier: String
        public let file: URL
    }

    /// How much of a note a preview reads and shows, in bytes: many screenfuls, parsed and rendered in a few
    /// milliseconds, where a 100 MB note whole would take seconds and a web view longer still to lay out.
    static let sourceLimit = 1_024 * 1_024
    /// The largest image file a preview attaches, and the most all its images may come to: attachments are read into
    /// memory and sent to Quick Look whole. An image past either shows as its alternative text.
    static let maxImageBytes = 16 * 1_024 * 1_024
    static let maxTotalImageBytes = 64 * 1_024 * 1_024

    /// What the page may load: images from its attachments and inline data, and its own style sheet. Nothing from the
    /// web, as the editor loads no web image a person hasn't allowed (opening a note mustn't tell a site it was
    /// opened), and no scripts, frames, fonts, or style sheets, which an HTML block's source, written to the page as
    /// it stands, could otherwise bring in. Dropping web images' addresses (`page(of:…)`) is for looks; this is the
    /// guard, so never loosen it.
    static let contentSecurityPolicy = "default-src 'none'; img-src cid: data:; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'"

    /// The preview of the note at `url` in `look`, reading no more of the file than `sourceLimit`. Throws when the
    /// file can't be read or isn't text (`MarkdownFileError.binary`).
    public static func load(_ url: URL, look: ExportStyle.Look) throws -> PreviewPage {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        // One byte more than shown tells a note that ends at the limit from one that goes on. A read may return less
        // than asked for before the file's end, which would pass for a whole note cut mid-character.
        var data = Data()
        while data.count <= sourceLimit, let more = try handle.read(upToCount: sourceLimit + 1 - data.count), !more.isEmpty {
            data.append(more)
        }
        let start = self.start(of: data, limit: sourceLimit)
        let decoded = try TextDecoder.decode(start.data)
        return page(
            of: MarkdownParser.parse(SourceBuffer(bytes: decoded.utf8)),
            title: url.deletingPathExtension().lastPathComponent,
            look: look,
            imagesIn: url.deletingLastPathComponent(),
            isTruncated: start.isCut
        )
    }

    /// `document` as a preview page titled `title`: its images from files (resolved in `directory`, the note's folder)
    /// attached, images from the web and ones that resolve to nothing left without an address, so their alternative
    /// text shows, as does that of a file past the limits or one a cloud provider evicted, which reading would
    /// download while the preview waits; and, when `isTruncated`, a last line saying the note goes on. Tests lower
    /// the image limits.
    static func page(
        of document: MarkdownDocument,
        title: String,
        look: ExportStyle.Look,
        imagesIn directory: URL?,
        isTruncated: Bool,
        maxImageBytes: Int = maxImageBytes,
        maxTotalImageBytes: Int = maxTotalImageBytes
    ) -> PreviewPage {
        var attachments: [Attachment] = []
        var identifiers: [URL: String] = [:]
        var remainingBytes = maxTotalImageBytes
        var body = HTMLRenderer.html(of: document) { source in
            switch ImageReference(source: source, relativeTo: directory) {
            case .data:
                return source
            case .file(let url):
                if let identifier = identifiers[url] {
                    return "cid:" + identifier
                }
                guard HTMLExporter.isCopyableImage(url), let size = heldSize(of: url), size <= min(maxImageBytes, remainingBytes) else {
                    return ""
                }
                remainingBytes -= size
                let identifier = "image\(attachments.count + 1)"
                identifiers[url] = identifier
                attachments.append(Attachment(identifier: identifier, file: url))
                return "cid:" + identifier
            case .remote, nil:
                return ""
            }
        }
        if isTruncated {
            body += "<p class=\"preview-truncated\">This preview shows the beginning of the note.</p>\n"
        }
        let policy = "<meta http-equiv=\"Content-Security-Policy\" content=\"\(contentSecurityPolicy)\">\n"
        let html = HTMLExporter.shell(title: title, css: ExportStyle.css(for: look) + truncationStyle, body: body, head: policy)
        return PreviewPage(html: html, attachments: attachments, isTruncated: isTruncated)
    }

    /// The truncation line's look, in the style sheet's own colors (`ExportStyle`).
    private static let truncationStyle = """
        .preview-truncated {
          margin-top: 2em; padding-top: 0.8em; border-top: 1px solid var(--rule); color: var(--secondary); font-size: 0.85em;
        }

        """

    /// The start of a file's `data` to show, no longer than `limit`, and whether the file goes on past it. A longer
    /// file is cut back to the end of its last whole line, so no character is split (which would read as another
    /// encoding, or none) and no line shows half; one with no line end that soon, back to a whole character.
    static func start(of data: Data, limit: Int) -> (data: Data, isCut: Bool) {
        guard data.count > limit else {
            return (data, false)
        }
        let bytes = [UInt8](data.prefix(limit))
        if bytes.starts(with: TextEncoding.utf16BigEndianBOM) || bytes.starts(with: TextEncoding.utf16LittleEndianBOM) {
            return (Data(utf16Start(of: bytes, bigEndian: bytes.starts(with: TextEncoding.utf16BigEndianBOM))), true)
        }
        if let lineEnd = bytes.lastIndex(of: 0x0A) {
            return (Data(bytes[...lineEnd]), true)
        }
        // No line end: back past a UTF-8 character's continuation bytes and the byte that starts it.
        var end = bytes.count
        while end > 0, bytes[end - 1] & 0xC0 == 0x80 {
            end -= 1
        }
        if end > 0, bytes[end - 1] >= 0xC0 {
            end -= 1
        }
        return (Data(bytes[..<end]), true)
    }

    /// UTF-16 `bytes`, a byte order mark first, cut back to the end of the last whole line; with no line end, to a
    /// whole character, a lone leading surrogate at the end dropped.
    private static func utf16Start(of bytes: [UInt8], bigEndian: Bool) -> ArraySlice<UInt8> {
        var end = bytes.count - bytes.count % 2
        let unit = { (index: Int) in
            let (high, low) = bigEndian ? (bytes[index], bytes[index + 1]) : (bytes[index + 1], bytes[index])
            return UInt16(high) << 8 | UInt16(low)
        }
        var index = end - 2
        while index >= 2 {
            if unit(index) == 0x000A {
                return bytes[..<(index + 2)]
            }
            index -= 2
        }
        if end >= 4, (0xD800...0xDBFF).contains(unit(end - 2)) {
            end -= 2
        }
        return bytes[..<end]
    }

    /// The size of the file at `url`, past any symlinks; `nil` when there's none, or its bytes aren't held on this Mac
    /// (iCloud Drive evicted them), as search skips such a file (`WorkspaceSearcher`).
    private static func heldSize(of url: URL) -> Int? {
        var info = stat()
        guard stat(url.resolvingSymlinksInPath().path, &info) == 0, info.st_flags & UInt32(SF_DATALESS) == 0 else {
            return nil
        }
        return Int(info.st_size)
    }
}
