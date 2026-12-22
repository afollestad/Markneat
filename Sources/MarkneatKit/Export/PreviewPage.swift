import Foundation

/// A note as Quick Look shows it: `HTMLRenderer`'s HTML in an exported page's shell and style, with the images it shows
/// from disk handed over as attachments the page names by `cid:` address. Unlike an export, it loads nothing from the
/// web and runs nothing, and a large note shows only its beginning.
///
/// Quick Look's web view gives no way to hold a page to that: it runs scripts and loads from the web, and ignores a
/// content security policy the page states. So the page is made of nothing that could (`HTMLRenderer.Markup.inert`),
/// and its images name only attachments and inline data. Never write a note's own markup into it.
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

    /// The preview of the note at `url` in `look`, reading no more of the file than `sourceLimit`; of a locked one, that
    /// it's locked. Throws when the file can't be read or isn't text (`MarkdownFileError.binary`).
    public static func load(_ url: URL, look: ExportStyle.Look) throws -> PreviewPage {
        let title = url.deletingPathExtension().lastPathComponent
        do {
            let start = try MarkdownFileStart(of: url, limit: sourceLimit)
            return page(
                of: start.document,
                title: title,
                look: look,
                imagesIn: url.deletingLastPathComponent(),
                isTruncated: start.isCut
            )
        } catch MarkdownFileError.locked {
            let html = HTMLExporter.shell(title: title, css: ExportStyle.css(for: look) + lockedStyle, body: lockedBody)
            return PreviewPage(html: html, attachments: [], isTruncated: false)
        }
    }

    private static let lockedBody = "<div class=\"preview-locked\"><strong>This note is locked.</strong><br>"
        + "Open it in Markneat with its password.</div>\n"

    private static let lockedStyle = """
        main > .preview-locked { margin-top: 30vh; text-align: center; color: var(--secondary); }

        """

    /// `document` as a preview page titled `title`: its images from files (resolved in `directory`, the note's folder)
    /// attached, images from the web and ones that resolve to nothing left without an address, so their alternative
    /// text shows (as the editor loads no web image a person hasn't allowed: opening a note mustn't tell a site it
    /// was opened), as does that of a locked image, a file past the limits, or one a cloud provider evicted, which reading would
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
        var body = HTMLRenderer.html(of: document, markup: .inert) { source in
            switch ImageReference(source: source, relativeTo: directory) {
            case .data:
                return source
            case .file(let url):
                if let identifier = identifiers[url] {
                    return "cid:" + identifier
                }
                guard HTMLExporter.isCopyableImage(url), let size = heldSize(of: url), size <= min(maxImageBytes, remainingBytes),
                      !LockedImageEnvelope.isLocked(url) else {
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
        let html = HTMLExporter.shell(title: title, css: ExportStyle.css(for: look) + truncationStyle, body: body)
        return PreviewPage(html: html, attachments: attachments, isTruncated: isTruncated)
    }

    /// The truncation line's look, in the style sheet's own colors (`ExportStyle`).
    private static let truncationStyle = """
        .preview-truncated {
          margin-top: 2em; padding-top: 0.8em; border-top: 1px solid var(--rule); color: var(--secondary); font-size: 0.85em;
        }

        """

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
