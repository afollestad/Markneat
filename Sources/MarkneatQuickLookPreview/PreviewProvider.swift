import AppKit
import MarkneatKit
import QuickLookUI
import UniformTypeIdentifiers

/// Quick Look's preview of a Markdown file: the note as an exported page shows it (`PreviewPage`), which Quick Look
/// renders itself, so the extension hosts no view. `Resources/MarkneatQuickLookPreview-Info.plist` names this class.
final class PreviewProvider: QLPreviewProvider, QLPreviewingController {
    func providePreview(for request: QLFilePreviewRequest) async throws -> QLPreviewReply {
        let url = request.fileURL
        let look = ExportStyle.Look(AppSettings(), accent: Self.accent)
        let reply = QLPreviewReply(dataOfContentType: .html, contentSize: Self.contentSize) { reply in
            let page = try PreviewPage.load(url, look: look)
            reply.stringEncoding = .utf8
            reply.attachments = Self.attachments(of: page)
            return Data(page.html.utf8)
        }
        return reply
    }

    /// The size Quick Look opens the preview at when it has no size of its own to give: the reading column and its
    /// margins, at a page's proportions.
    private static let contentSize = CGSize(width: 860, height: 1_100)

    /// The app's accent as it resolves in the light and dark appearances, read from the app this extension sits in
    /// (`Markneat.app/Contents/PlugIns/`), whose asset catalog holds it; the style sheet's own red if that fails.
    private static let accent: ExportStyle.Accent = {
        let app = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard let bundle = Bundle(url: app), let color = NSColor(named: "AccentColor", bundle: bundle) else {
            return .fallback
        }
        return ExportStyle.Accent(light: hex(color, in: .aqua), dark: hex(color, in: .darkAqua))
    }()

    /// `color` in `appearance`, as `#rrggbb`: as `MarkneatEditor` resolves a theme's accent for an export, which this
    /// target doesn't link.
    private static func hex(_ color: NSColor, in appearance: NSAppearance.Name) -> String {
        var resolved: NSColor?
        NSAppearance(named: appearance)?.performAsCurrentDrawingAppearance {
            resolved = color.usingColorSpace(.sRGB)
        }
        guard let resolved else {
            return ExportStyle.Accent.fallbackHex
        }
        return ExportStyle.Accent.hex(red: resolved.redComponent, green: resolved.greenComponent, blue: resolved.blueComponent)
    }

    /// `page`'s images as Quick Look takes them, by the identifier the page's `cid:` addresses name. One that can't be
    /// read is left out, and shows as its alternative text.
    private static func attachments(of page: PreviewPage) -> [String: QLPreviewReplyAttachment] {
        var attachments: [String: QLPreviewReplyAttachment] = [:]
        for attachment in page.attachments {
            guard let data = try? Data(contentsOf: attachment.file, options: .mappedIfSafe) else {
                continue
            }
            let type = UTType(filenameExtension: attachment.file.pathExtension) ?? .image
            attachments[attachment.identifier] = QLPreviewReplyAttachment(data: data, contentType: type)
        }
        return attachments
    }
}
